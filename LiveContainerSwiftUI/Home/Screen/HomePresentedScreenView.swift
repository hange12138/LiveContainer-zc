//
//  HomePresentedScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The screen open over the Home Screen: zContainer's Settings, or an app's
/// settings. The Home button at the bottom goes back to the Home Screen from
/// any of its pages, or on an iPad, beside the edge the iPad's own Home
/// button is on as it's turned. Settings on an iPad wide enough for its
/// sidebar shows the button at the bottom of the sidebar instead, while that
/// edge is the bottom.
struct HomePresentedScreenView: View {
    /// Which screen to show.
    let screen: HomePresentedScreen

    @Environment(HomeScreenModel.self) private var model
    @Environment(SystemAppearance.self) private var systemAppearance
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    /// This screen's whole size, measured on iPad only and handed down as
    /// `presentedScreenSize`. It stays nil on iPhone.
    @State private var size: CGSize?
    /// How far the trailing-edge swipe has pulled the screen back toward its
    /// icon: 0 is open over the Home Screen, 1 is collapsed onto the icon.
    @State private var rightEdgeProgress: CGFloat = 0
    /// Whether a passed swipe is finishing its collapse into the icon.
    @State private var isRightEdgeDismissing = false
    @State private var measuredSize: CGSize = .zero

    var body: some View {
        let transform = collapseTransform

        Group {
            switch screen {
            case .settings:
                SettingsView()
            case .sources:
                NCSourcesView()
            case .appSettings(let app):
                HomeAppSettingsScreen(app: app)
            }
        }
        // No Home button bar over Settings, Sources or App Settings: each
        // has its own in-page back/done control, as asked.
        .homeButtonBar(isShown: false, action: model.goHome)
        .background {
            if !SharedModel.isPhone {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: sizeChanged)
            }
        }
        // Opaque, in the appearance the chosen theme resolves to, filling the
        // whole screen including status bar and home-indicator safe areas.
        // The trailing-edge swipe transforms the hosting controller's own
        // view in UIKit (PresentedCollapseLayer) rather than clipping here in
        // SwiftUI, so this background is never cut short at the safe areas.
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
        .environment(\.presentedScreenSize, size)
        // A screen presented over the Home Screen doesn't keep the tint given
        // the window's root, so it's given again for buttons and links.
        .tint(AppAccent.color)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { measuredSize = proxy.size }
                    .onChange(of: proxy.size) { _, newSize in measuredSize = newSize }
            }
            .ignoresSafeArea()
        }
        // UIKit side of the trailing-edge swipe: scale, move and round the
        // whole hosting view in Core Animation, the same shape and path the
        // system's leading-edge zoom collapse takes.
        .background {
            PresentedCollapseLayer(
                scaleX: transform.scaleX,
                scaleY: transform.scaleY,
                offset: transform.offset,
                cornerRadius: transform.cornerRadius,
                interactive: rightEdgeProgress > 0 && rightEdgeProgress < 1,
                backgroundColor: .systemBackground
            )
            .allowsHitTesting(false)
        }
        .background {
            RightEdgePanInstaller(
                enabled: supportsRightEdgeClose,
                onChanged: { translation in
                    guard !isRightEdgeDismissing else { return }
                    updateRightEdge(translation)
                },
                onEnded: { translation, velocity in
                    guard !isRightEdgeDismissing else { return }
                    let width = max(screenSize.width, 320)
                    let dragged = min(max(-min(0, translation.x), 0), width)
                    let progress = min(dragged / (width * collapseDistanceShare), 1)
                    let passed = progress > collapseThreshold || velocity < -650
                    if passed {
                        finishRightEdgeDismissal()
                    } else {
                        cancelRightEdgeDismissal()
                    }
                },
                onCancelled: {
                    guard !isRightEdgeDismissing else { return }
                    cancelRightEdgeDismissal()
                }
            )
            .frame(width: 0, height: 0)
        }
    }

    /// The screen size, measured full-screen, with the window's size as a
    /// fallback before the first layout.
    private var screenSize: CGSize {
        if measuredSize.width > 0, measuredSize.height > 0 {
            return measuredSize
        }
        return UIScreen.main.bounds.size
    }

    /// The share of the screen's width a full trailing-edge swipe travels.
    private let collapseDistanceShare: CGFloat = 0.62
    /// The share of the collapse at which letting go closes the screen.
    private let collapseThreshold: CGFloat = 0.28

    /// How the screen is drawn while the trailing-edge swipe pulls it back
    /// into its icon: scaled down to the icon's size, moved onto the icon's
    /// center and rounded like it. At progress 1 this is the icon's own frame.
    private var collapseTransform: (scaleX: CGFloat, scaleY: CGFloat, offset: CGPoint, cornerRadius: CGFloat) {
        let p = min(max(rightEdgeProgress, 0), 1)
        guard p > 0 else {
            return (1, 1, .zero, 0)
        }
        let screen = screenSize
        let width = max(screen.width, 1)
        let height = max(screen.height, 1)
        let icon = collapseTargetFrame(in: screen)
        let targetScaleX = min(max(icon.width / width, 0.01), 1)
        let targetScaleY = min(max(icon.height / height, 0.01), 1)
        let scaleX = 1 + (targetScaleX - 1) * p
        let scaleY = 1 + (targetScaleY - 1) * p
        let screenCenter = CGPoint(x: width / 2, y: height / 2)
        let offset = CGPoint(
            x: (icon.midX - screenCenter.x) * p,
            y: (icon.midY - screenCenter.y) * p
        )
        let targetRadius = min(icon.width, icon.height) * HomeDesign.iconCornerFraction
        let averageScale = max((scaleX + scaleY) / 2, 0.001)
        let cornerRadius = min(targetRadius * p / averageScale, min(width, height) / 2)
        return (scaleX, scaleY, offset, cornerRadius)
    }

    /// Where the screen collapses into: its source icon on the Home Screen if
    /// it's still there, otherwise an icon-sized square in the center.
    private func collapseTargetFrame(in screen: CGSize) -> CGRect {
        if let sourceItem = self.screen.sourceItem,
           let frame = model.iconFrame(of: sourceItem) {
            return frame
        }
        let side = min(max(min(screen.width, screen.height) * 0.16, 44), 96)
        return CGRect(x: (screen.width - side) / 2, y: (screen.height - side) / 2, width: side, height: side)
    }

    private func updateRightEdge(_ translation: CGPoint) {
        let width = max(screenSize.width, 320)
        let dragged = max(0, -min(0, translation.x))
        let progress = min(max(dragged / (width * collapseDistanceShare), 0), 1)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            rightEdgeProgress = progress
        }
        HomeWallpaperLayer.shared.setScreenZoom(progress: 1 - progress, animated: false)
    }

    private func finishRightEdgeDismissal() {
        isRightEdgeDismissing = true
        withAnimation(.spring(response: 0.30, dampingFraction: 0.90)) {
            rightEdgeProgress = 1
        }
        HomeWallpaperLayer.shared.setScreenZoom(progress: 0, animated: true, duration: 0.34)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.28))
            guard isRightEdgeDismissing else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                model.goHome()
            }
        }
    }

    private func cancelRightEdgeDismissal() {
        isRightEdgeDismissing = false
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            rightEdgeProgress = 0
        }
        HomeWallpaperLayer.shared.setScreenZoom(progress: 1, animated: true, duration: 0.36)
    }

    private func sizeChanged(_ newSize: CGSize) {
        size = newSize
    }

    /// Only the two top-level screens the user closes with an edge swipe.
    private var supportsRightEdgeClose: Bool {
        switch screen {
        case .settings, .sources:
            return true
        case .appSettings:
            return false
        }
    }
}

/// Drives the presented hosting view's own Core Animation transform and
/// corner radius for the trailing-edge collapse. Applying it to the hosting
/// view (rather than a SwiftUI clipShape) keeps the full-screen background
/// intact to every edge and avoids clipping away the safe area strips.
private struct PresentedCollapseLayer: UIViewRepresentable {
    let scaleX: CGFloat
    let scaleY: CGFloat
    let offset: CGPoint
    let cornerRadius: CGFloat
    /// A finger is driving it: apply with no implicit animation.
    let interactive: Bool
    /// Solid fill for the hosting view itself, so the screen never shows a
    /// gap at the status bar or home indicator while it collapses and rounds.
    let backgroundColor: UIColor

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: BridgeView, context: Context) {
        view.apply(scaleX: scaleX, scaleY: scaleY, offset: offset,
                   cornerRadius: cornerRadius, interactive: interactive,
                   backgroundColor: backgroundColor)
    }

    static func dismantleUIView(_ view: BridgeView, coordinator: ()) {
        view.resetTarget()
    }

    final class BridgeView: UIView {
        private weak var target: UIView?
        private var appliedScaleX: CGFloat = 1
        private var appliedScaleY: CGFloat = 1
        private var appliedOffset: CGPoint = .zero
        private var appliedRadius: CGFloat = 0
        private var hasApplied = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                resetTarget()
                return
            }
            applyCurrent(animated: false)
        }

        private var appliedBackground: UIColor = .clear

        func apply(scaleX: CGFloat, scaleY: CGFloat, offset: CGPoint,
                   cornerRadius: CGFloat, interactive: Bool,
                   backgroundColor: UIColor) {
            store(scaleX: scaleX, scaleY: scaleY, offset: offset, cornerRadius: cornerRadius)
            appliedBackground = backgroundColor
            guard window != nil else { return }
            // Interactive finger tracking is immediate; settling back or
            // finishing into the icon uses the same kind of spring the
            // system's zoom dismissal uses.
            applyCurrent(animated: !interactive)
        }

        private func store(scaleX: CGFloat, scaleY: CGFloat, offset: CGPoint, cornerRadius: CGFloat) {
            appliedScaleX = scaleX
            appliedScaleY = scaleY
            appliedOffset = offset
            appliedRadius = cornerRadius
        }

        private func resolveTarget() -> UIView? {
            if let target, target.window != nil {
                return target
            }
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController, let view = controller.view {
                    target = view
                    return view
                }
                responder = current.next
            }
            return nil
        }

        private func applyCurrent(animated: Bool) {
            guard let target = resolveTarget() else { return }
            let transform = CGAffineTransform(
                a: appliedScaleX, b: 0,
                c: 0, d: appliedScaleY,
                tx: appliedOffset.x, ty: appliedOffset.y
            )
            let masks = appliedRadius > 0.01 || abs(appliedScaleX - 1) > 0.0005 || abs(appliedScaleY - 1) > 0.0005
            let changes = {
                target.backgroundColor = self.appliedBackground
                target.transform = transform
                target.layer.cornerRadius = self.appliedRadius
                target.layer.cornerCurve = .continuous
                target.layer.masksToBounds = masks
            }
            if !animated || !hasApplied {
                UIView.performWithoutAnimation(changes)
            } else {
                UIView.animate(withDuration: 0.34, delay: 0,
                               usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: changes)
            }
            hasApplied = true
        }

        func resetTarget() {
            if let target {
                UIView.performWithoutAnimation {
                    target.transform = .identity
                    target.layer.cornerRadius = 0
                    target.layer.masksToBounds = false
                    target.backgroundColor = .clear
                }
            }
            target = nil
            hasApplied = false
        }
    }
}

/// Watches for a swipe that starts at the right edge of the window. A plain
/// pan recogniser on the window, which records where the touch began, catches
/// the swipe even when a screen's scroll view or buttons are under the finger,
/// while never interfering with the system's leading-edge zoom gesture.
private struct RightEdgePanInstaller: UIViewRepresentable {
    let enabled: Bool
    let onChanged: (CGPoint) -> Void
    let onEnded: (CGPoint, CGFloat) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.apply(enabled: enabled, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.apply(enabled: enabled, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        view.attachIfNeeded()
    }

    static func dismantleUIView(_ view: HostView, coordinator: Coordinator) {
        coordinator.remove()
    }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.remove()
            } else {
                attachIfNeeded()
            }
        }
        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var enabled = false
        private var onChanged: (CGPoint) -> Void = { _ in }
        private var onEnded: (CGPoint, CGFloat) -> Void = { _, _ in }
        private var onCancelled: () -> Void = {}
        private weak var installedWindow: UIWindow?
        private var recognizer: EdgeStartPanGestureRecognizer?

        func apply(enabled: Bool, onChanged: @escaping (CGPoint) -> Void,
                   onEnded: @escaping (CGPoint, CGFloat) -> Void,
                   onCancelled: @escaping () -> Void) {
            self.enabled = enabled
            self.onChanged = onChanged
            self.onEnded = onEnded
            self.onCancelled = onCancelled
        }

        func install(on window: UIWindow) {
            if installedWindow === window, recognizer != nil { return }
            remove()
            let gesture = EdgeStartPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            gesture.delaysTouchesBegan = false
            gesture.maximumNumberOfTouches = 1
            gesture.minimumNumberOfTouches = 1
            window.addGestureRecognizer(gesture)
            installedWindow = window
            recognizer = gesture
        }

        func remove() {
            if let recognizer {
                installedWindow?.removeGestureRecognizer(recognizer)
            }
            recognizer = nil
            installedWindow = nil
        }

        @objc private func handle(_ gesture: EdgeStartPanGestureRecognizer) {
            guard enabled else { return }
            switch gesture.state {
            case .began:
                onChanged(.zero)
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                guard translation.x < 0, abs(translation.x) >= abs(translation.y) else { return }
                onChanged(translation)
            case .ended:
                onEnded(gesture.translation(in: gesture.view),
                        gesture.velocity(in: gesture.view).x)
            case .cancelled, .failed:
                onCancelled()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let gesture = gestureRecognizer as? EdgeStartPanGestureRecognizer else {
                return false
            }
            guard gesture.startedNearTrailingEdge else { return false }
            let translation = gesture.translation(in: gesture.view)
            let velocity = gesture.velocity(in: gesture.view)
            let horizontal = abs(translation.x) >= abs(translation.y)
            let leftward = translation.x < 0 || velocity.x < 0
            return horizontal && leftward && velocity.x < abs(velocity.y) * 2
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// A pan recogniser that remembers whether the finger first touched the
/// screen within the trailing edge region.
private final class EdgeStartPanGestureRecognizer: UIPanGestureRecognizer {
    private(set) var startedNearTrailingEdge = false
    /// How far in from the trailing edge a swipe may begin.
    private let edgeReach: CGFloat = 34

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let view = view {
            let point = touch.location(in: view)
            let margin = view.bounds.width - point.x
            startedNearTrailingEdge = margin >= -8 && margin <= edgeReach
        } else {
            startedNearTrailingEdge = false
        }
        super.touchesBegan(touches, with: event)
    }
}
