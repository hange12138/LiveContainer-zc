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
        // Opaque, in the appearance the chosen theme resolves to: a screen
        // sliding back over the Home Screen is translucent otherwise, and
        // the dark Home Screen underneath makes it look like it turned dark
        // on the way. The Home window itself keeps its dark override across
        // the zoom transition, so this presented controller carries the
        // theme explicitly instead of relying on the window flipping.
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
        // Trailing-edge swipe: a UIKit screen-edge recogniser is installed on
        // the window so it never competes with the system's leading-edge back /
        // zoom-dismiss gesture. The screen itself follows the finger, shrinking
        // and travelling toward its icon with rounded corners, the same path
        // the icon's zoom takes: from the whole screen down into the icon.
        // Letting go past the threshold finishes into the icon and closes,
        // otherwise it springs back to fill the screen.
        .clipShape(
            RoundedRectangle(cornerRadius: transform.cornerRadius, style: .continuous)
        )
        .scaleEffect(x: transform.scaleX, y: transform.scaleY, anchor: .center)
        .offset(x: transform.offset.x, y: transform.offset.y)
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
        let bounds = UIScreen.main.bounds
        return bounds.size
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
        // The corner radius is applied before the non-uniform scale, so
        // divide it out to land on the icon's rounded corner on screen.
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
        // The wallpaper is under the Home Screen rather than in it, so it
        // doesn't get the system zoom; follow the swipe with its own slight
        // zoom, returning from enlarged toward rest as the screen collapses.
        HomeWallpaperLayer.shared.setScreenZoom(progress: 1 - progress, animated: false)
    }

    private func finishRightEdgeDismissal() {
        isRightEdgeDismissing = true
        withAnimation(.spring(response: 0.30, dampingFraction: 0.90)) {
            rightEdgeProgress = 1
        }
        HomeWallpaperLayer.shared.setScreenZoom(progress: 0, animated: true, duration: 0.30)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.29))
            guard isRightEdgeDismissing else { return }
            // The screen already sits exactly on its icon, so hand it over
            // without playing a second dismissal animation behind it.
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
        HomeWallpaperLayer.shared.setScreenZoom(progress: 1, animated: true, duration: 0.34)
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

/// Installs a right-edge `UIScreenEdgePanGestureRecognizer` on the window so
/// the trailing-edge swipe is recognised at the system edge without taking
/// touches from SwiftUI content or interfering with the left-edge gesture.
private struct RightEdgePanInstaller: UIViewRepresentable {
    let enabled: Bool
    let onChanged: (CGPoint) -> Void
    let onEnded: (CGPoint, CGFloat) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.apply(enabled: enabled, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.apply(enabled: enabled, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        (view as? HostView)?.attachIfNeeded()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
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
        private var recognizer: UIScreenEdgePanGestureRecognizer?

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
            let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
            gesture.edges = .right
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            gesture.delaysTouchesBegan = false
            gesture.maximumNumberOfTouches = 1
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

        @objc private func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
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
            guard enabled else { return false }
            if let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view {
                let velocity = pan.velocity(in: view)
                if abs(velocity.x) < 1 && abs(velocity.y) < 1 { return true }
                return abs(velocity.x) > abs(velocity.y) && velocity.x < 0
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
