//
//  HomeZoomTransitionController.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Which edge drives an interactive zoom dismissal.
enum HomeZoomEdge {
    case leading
    case trailing

    /// The sign that turns a horizontal translation into a positive drag
    /// distance: rightward for a leading-edge swipe, leftward for a trailing
    /// one.
    var dragSign: CGFloat { self == .trailing ? -1 : 1 }
}

/// Where an interactive zoom dismissal lands: the Home Screen icon's frame
/// and corner radius, in the screen's coordinate space.
struct HomeZoomTarget {
    var frame: CGRect
    var cornerRadius: CGFloat

    /// A centered icon-sized target, used by the system zoom transition when
    /// the source view is no longer on screen. Kept the same here so our
    /// interactive collapse matches the system's fallback.
    static func centered(in bounds: CGRect) -> HomeZoomTarget {
        let side = min(max(min(bounds.width, bounds.height) * 0.16, 44), 96)
        return HomeZoomTarget(
            frame: CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2,
                          width: side, height: side),
            cornerRadius: side * HomeDesign.iconCornerFraction
        )
    }
}

/// Mirrors the system's interactive zoom dismissal for a presented screen
/// from the trailing edge.
///
/// The system's leading-edge dismissal has two distinct parts:
///
/// 1. **While the finger is down**, the whole presented screen shrinks in
///    place (a uniform scale with rounded corners) and follows the finger on
///    both axes, so it can be slid up and down as well as sideways. It does
///    not morph toward the icon yet.
/// 2. **On release**, the shrunken screen springs into the app's icon at its
///    Home Screen position and corner radius, carrying the finger's velocity,
///    and then the screen is dismissed without replaying another transition.
///
/// This controller implements both parts with a snapshot in the window. It is
/// kept free of Settings-specific state so app launch/closing zoom animations
/// can reuse it later.
@MainActor
final class HomeZoomTransitionController {
    /// Interactive drag progress (0 at rest, 1 at a full-width swipe), for
    /// effects layered with the wallpaper while the finger is down.
    var onProgress: ((CGFloat) -> Void)?
    /// Called when the finger is released: true if the screen will collapse
    /// into the icon, false if it will spring back open. Lets the wallpaper
    /// run its companion spring for the same duration.
    var onSettle: ((Bool) -> Void)?
    /// Called once the release animation ends: true when the caller should
    /// dismiss the presented screen, false when it sprang back open.
    var onFinish: ((Bool) -> Void)?

    private enum Phase: Equatable {
        case idle
        case interactive
        case settling
    }

    private var phase: Phase = .idle
    private weak var presentedView: UIView?
    private var snapshotContainer: UIView?
    private weak var snapshotContent: UIView?
    private var startFrame: CGRect = .zero
    private var targetFrame: CGRect = .zero
    private var targetCornerRadius: CGFloat = 0
    private var edge: HomeZoomEdge = .trailing
    private var progress: CGFloat = 0
    private var settleToken = 0
    private var isFinishingDismissal = false

    /// How much of the screen's width a full swipe travels.
    var collapseDistanceShare: CGFloat = 0.62
    /// How far along before releasing closes the screen.
    var dismissThreshold: CGFloat = 0.26

    /// Shrink while following the finger, matching the system's interactive
    /// zoom dismissal: a gentle uniform scale and progressively rounded
    /// corners. Release then springs from here into the icon.
    private let interactiveScaleReduction: CGFloat = 0.12
    private let interactiveCornerShare: CGFloat = 0.10
    private let interactiveCornerCap: CGFloat = 44
    private let settleDuration: TimeInterval = 0.40

    var isActive: Bool { phase != .idle }

    /// Begins a trailing/leading interactive collapse of `presentedView` into
    /// `target`. Returns false if there is nothing valid to animate.
    @discardableResult
    func begin(presentedView: UIView, target: HomeZoomTarget, edge: HomeZoomEdge) -> Bool {
        guard phase == .idle, !isFinishingDismissal else { return false }
        guard let window = presentedView.window, presentedView.bounds.width > 1,
              presentedView.bounds.height > 1 else { return false }
        presentedView.layoutIfNeeded()
        let start = presentedView.convert(presentedView.bounds, to: window)
        guard start.width > 1, start.height > 1 else { return false }

        let resolvedTarget: HomeZoomTarget
        if target.frame.width > 1, target.frame.height > 1 {
            resolvedTarget = target
        } else {
            resolvedTarget = .centered(in: start)
        }

        guard let snapshot = Self.makeSnapshot(of: presentedView, frame: start, in: window) else {
            return false
        }

        self.presentedView = presentedView
        startFrame = start
        targetFrame = resolvedTarget.frame
        targetCornerRadius = max(0, resolvedTarget.cornerRadius)
        self.edge = edge
        snapshotContainer = snapshot
        snapshotContent = snapshot.subviews.first
        progress = 0
        settleToken += 1
        isFinishingDismissal = false
        phase = .interactive

        presentedView.isHidden = true
        applyInteractive(translation: .zero, progress: 0)
        return true
    }

    /// Follows the finger while the screen is pulled back. `translation` is
    /// the gesture's translation in the window's coordinates; the screen
    /// follows it on both axes and shrinks with horizontal progress.
    func update(translation: CGPoint) {
        guard phase == .interactive else { return }
        let width = max(startFrame.width, 320)
        let dragged = max(0, translation.x * edge.dragSign)
        let raw = dragged / (width * collapseDistanceShare)
        progress = min(max(raw, 0), 1)
        applyInteractive(translation: translation, progress: progress)
        onProgress?(progress)
    }

    /// Ends the drag and springs either into the icon or back open.
    func end(translation: CGPoint, velocityX: CGFloat) {
        guard phase == .interactive else { return }
        let width = max(startFrame.width, 320)
        let share = max(width * collapseDistanceShare, 1)
        let dragged = max(0, translation.x * edge.dragSign)
        progress = min(max(dragged / share, 0), 1)
        applyInteractive(translation: translation, progress: progress)

        let projectedX = translation.x + velocityX * 0.22
        let projected = max(0, projectedX * edge.dragSign) / share
        let flicked = velocityX * edge.dragSign > 650
        let passed = progress > dismissThreshold || projected > 0.42 || flicked
        settle(dismiss: passed, velocityX: velocityX)
    }

    /// Cancels the interaction and springs the screen back open.
    func cancel() {
        guard phase == .interactive else { return }
        settle(dismiss: false, velocityX: 0)
    }

    /// Immediately restores everything, for the presented view disappearing
    /// by another path (the Home button, the system leading-edge swipe, etc.).
    func resetImmediately() {
        settleToken += 1
        let wasDismissing = isFinishingDismissal
        phase = .idle
        snapshotContainer?.layer.removeAllAnimations()
        if let snapshotContainer {
            UIView.performWithoutAnimation {
                snapshotContainer.removeFromSuperview()
            }
        }
        snapshotContainer = nil
        snapshotContent = nil
        if !wasDismissing {
            presentedView?.isHidden = false
        }
        presentedView = nil
        isFinishingDismissal = false
        progress = 0
    }

    // MARK: Interactive phase

    private func applyInteractive(translation: CGPoint, progress: CGFloat) {
        guard let container = snapshotContainer else { return }
        let p = min(max(progress, 0), 1)
        let scale = 1 - interactiveScaleReduction * p
        let size = CGSize(width: startFrame.width * scale, height: startFrame.height * scale)
        // The screen follows the finger on both axes: sideways while it is
        // pulled back, and up/down exactly as the finger wanders.
        let center = CGPoint(x: startFrame.midX + translation.x,
                             y: startFrame.midY + translation.y)
        let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                           width: size.width, height: size.height)
        let cornerLimit = min(interactiveCornerCap, min(startFrame.width, startFrame.height) * interactiveCornerShare)
        let radius = cornerLimit * p

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = frame
        container.layer.cornerRadius = radius
        // Let a little of the Home Screen's icon show through as the screen
        // is pulled away, so the return reads as turning back into the icon
        // instead of waiting until the very end.
        container.alpha = 1 - 0.12 * p
        snapshotContent?.frame = CGRect(origin: .zero, size: frame.size)
        CATransaction.commit()

        container.layer.cornerCurve = .continuous
        container.layer.masksToBounds = true
    }

    // MARK: Release phase

    private func settle(dismiss: Bool, velocityX: CGFloat) {
        guard phase == .interactive, let container = snapshotContainer else { return }
        phase = .settling
        settleToken += 1
        let token = settleToken
        onSettle?(dismiss)

        let finalFrame = dismiss ? targetFrame : startFrame
        let finalRadius = dismiss ? targetCornerRadius : 0
        let currentFrame = container.frame
        let currentCenter = CGPoint(x: currentFrame.midX, y: currentFrame.midY)

        // Carry the finger's flick velocity into the spring when collapsing
        // into the icon, like the system's zoom dismissal.
        let travel = hypot(finalFrame.midX - currentCenter.x, finalFrame.midY - currentCenter.y)
            + hypot(finalFrame.width - currentFrame.width, finalFrame.height - currentFrame.height) * 0.5
        let forwardVelocity = max(0, velocityX * edge.dragSign)
        let normalizedVelocity = dismiss && travel > 1
            ? min(forwardVelocity / travel, 7) : 0

        let duration = dismiss ? settleDuration : 0.34
        let damping: CGFloat = dismiss ? 0.84 : 0.88

        if dismiss {
            // The screen turns back into the icon during the return: the
            // snapshot crossfades out while it springs toward the icon, so
            // the real icon on the Home Screen is restored part-way through
            // instead of popping in only after the snapshot arrives.
            UIView.animate(withDuration: duration * 0.72, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                container.alpha = 0
            }
        }
        UIView.animate(withDuration: duration, delay: 0,
                       usingSpringWithDamping: damping,
                       initialSpringVelocity: normalizedVelocity,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            container.frame = finalFrame
            container.layer.cornerRadius = finalRadius
            if !dismiss {
                container.alpha = 1
            }
            if let content = self.snapshotContent {
                content.frame = CGRect(origin: .zero, size: finalFrame.size)
            }
        } completion: { [weak self] finished in
            guard let self, finished, self.settleToken == token, self.phase == .settling else {
                return
            }
            self.finishSettling(dismissed: dismiss)
        }
    }

    private func finishSettling(dismissed: Bool) {
        guard phase == .settling else { return }
        phase = .idle
        settleToken += 1
        if dismissed {
            isFinishingDismissal = true
            let container = snapshotContainer
            presentedView?.isHidden = true
            // The snapshot now sits exactly over the source icon. Ask the
            // caller to remove the presented screen with the system's own
            // zoom transition disabled, so no second animation plays.
            onFinish?(true)
            container?.removeFromSuperview()
            snapshotContainer = nil
            snapshotContent = nil
            presentedView = nil
            isFinishingDismissal = false
        } else {
            // Restore the real view, then remove the snapshot at the same
            // resting frame, so springing back open is seamless.
            presentedView?.isHidden = false
            snapshotContainer?.removeFromSuperview()
            snapshotContainer = nil
            snapshotContent = nil
            presentedView = nil
            onFinish?(false)
        }
        progress = 0
    }

    // MARK: Snapshot

    private static func makeSnapshot(of view: UIView, frame: CGRect, in window: UIWindow) -> UIView? {
        let container = UIView(frame: frame)
        container.backgroundColor = view.backgroundColor ?? .systemBackground
        container.isUserInteractionEnabled = false
        container.layer.cornerCurve = .continuous
        container.layer.masksToBounds = true
        container.clipsToBounds = true

        if let snapshot = view.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = container.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(snapshot)
        } else {
            // Fallback: render the view into an image view.
            let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
            let image = renderer.image { _ in
                view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
            }
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleToFill
            imageView.frame = container.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(imageView)
        }
        window.addSubview(container)
        return container
    }
}

/// Watches for a pan that begins at the chosen edge of the window. A pan on
/// the window sees the touch wherever it lands (scroll views, buttons and all)
/// while `cancelsTouchesInView = false` leaves the screen's own gestures
/// intact; it only begins once the touch started within the edge strip and is
/// moving horizontally away from that edge, so it never steals vertical
/// scrolling or the system's leading-edge zoom gesture.
struct HomeEdgePanInstaller: UIViewRepresentable {
    let edge: HomeZoomEdge
    let enabled: Bool
    /// Receives the view controller hosting the content this representable is
    /// embedded in, so the controller can snapshot exactly that screen.
    let onBegan: (UIViewController?) -> Void
    let onChanged: (CGPoint) -> Void
    let onEnded: (CGPoint, CGFloat) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.hostView = view
        context.coordinator.apply(edge: edge, enabled: enabled,
                                  onBegan: onBegan, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.hostView = view
        context.coordinator.apply(edge: edge, enabled: enabled,
                                  onBegan: onBegan, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        view.attachIfNeeded()
        view.ensureOpaqueBacking()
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
                ensureOpaqueBacking()
            }
        }

        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window)
        }

        /// The presented hosting view fills the whole screen, including the
        /// status bar and home indicator areas. Giving that view itself an
        /// opaque system background guarantees no transparent strips at the
        /// top or bottom, independent of SwiftUI's safe-area layout.
        func ensureOpaqueBacking() {
            guard let controller = enclosingViewController() else { return }
            controller.view.backgroundColor = .systemBackground
        }

        func enclosingViewController() -> UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController {
                    return controller
                }
                responder = current.next
            }
            return nil
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var hostView: HostView?
        private var edge: HomeZoomEdge = .trailing
        private var enabled = false
        private var onBegan: (UIViewController?) -> Void = { _ in }
        private var onChanged: (CGPoint) -> Void = { _ in }
        private var onEnded: (CGPoint, CGFloat) -> Void = { _, _ in }
        private var onCancelled: () -> Void = {}
        private weak var installedWindow: UIWindow?
        private var screenEdgeRecognizer: UIScreenEdgePanGestureRecognizer?
        private var fallbackRecognizer: EdgeStartPanGestureRecognizer?
        private weak var activeRecognizer: UIGestureRecognizer?
        /// Mirrors the system leading-edge zoom gesture onto the right edge.
        private let nativeMirror = HomeNativeZoomMirror()
        private var nativeMirrorWorkItems: [DispatchWorkItem] = []

        func apply(edge: HomeZoomEdge, enabled: Bool,
                   onBegan: @escaping (UIViewController?) -> Void,
                   onChanged: @escaping (CGPoint) -> Void,
                   onEnded: @escaping (CGPoint, CGFloat) -> Void,
                   onCancelled: @escaping () -> Void) {
            self.edge = edge
            self.enabled = enabled
            self.onBegan = onBegan
            self.onChanged = onChanged
            self.onEnded = onEnded
            self.onCancelled = onCancelled
            fallbackRecognizer?.edge = edge
            screenEdgeRecognizer?.edges = edge == .trailing ? .right : .left
        }

        func install(on window: UIWindow) {
            if installedWindow === window, screenEdgeRecognizer != nil || nativeMirror.isInstalled { return }
            remove()
            // The system edge-pan recogniser is the reliable primary: it is
            // the same kind of recogniser UIKit uses for edge gestures and
            // fires as soon as a pan starts at the screen edge. The window
            // pan adds a slightly wider strip for touches just inside the
            // edge; whichever begins first owns the interaction.
            let screenEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
            screenEdge.edges = edge == .trailing ? .right : .left
            screenEdge.delegate = self
            screenEdge.cancelsTouchesInView = false
            screenEdge.delaysTouchesBegan = false
            screenEdge.maximumNumberOfTouches = 1
            screenEdge.minimumNumberOfTouches = 1
            window.addGestureRecognizer(screenEdge)

            let fallback = EdgeStartPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            fallback.delegate = self
            fallback.cancelsTouchesInView = false
            fallback.delaysTouchesBegan = false
            fallback.maximumNumberOfTouches = 1
            fallback.minimumNumberOfTouches = 1
            fallback.edge = edge
            fallback.edgeReach = 56
            window.addGestureRecognizer(fallback)

            installedWindow = window
            screenEdgeRecognizer = screenEdge
            fallbackRecognizer = fallback

            // The system may create its leading-edge zoom gesture slightly
            // after our hosting view appears. Try now and again shortly after;
            // once the native mirror is installed, our own recognisers are
            // removed so the system animation owns the gesture.
            tryInstallNativeMirror(in: window)
            scheduleNativeMirrorAttempts(for: window)
        }

        private func scheduleNativeMirrorAttempts(for window: UIWindow) {
            for item in nativeMirrorWorkItems { item.cancel() }
            nativeMirrorWorkItems.removeAll()
            for delay in [0.08, 0.22, 0.45, 0.80] {
                var work: DispatchWorkItem?
                work = DispatchWorkItem { [weak self, weak window] in
                    guard let self, let window, self.installedWindow === window else { return }
                    if let work { self.nativeMirrorWorkItems.removeAll { $0 === work } }
                    self.tryInstallNativeMirror(in: window)
                }
                if let work {
                    nativeMirrorWorkItems.append(work)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                }
            }
        }

        private func tryInstallNativeMirror(in window: UIWindow) {
            guard enabled, edge == .trailing, !nativeMirror.isInstalled else { return }
            let controller = hostView?.enclosingViewController()
            guard nativeMirror.install(in: window, presentedController: controller) else { return }
            // Native system transition is now handling right-to-left swipes.
            if let screenEdgeRecognizer, let installedWindow {
                installedWindow.removeGestureRecognizer(screenEdgeRecognizer)
            }
            if let fallbackRecognizer, let installedWindow {
                installedWindow.removeGestureRecognizer(fallbackRecognizer)
            }
            screenEdgeRecognizer = nil
            fallbackRecognizer = nil
            activeRecognizer = nil
        }

        func remove() {
            for item in nativeMirrorWorkItems { item.cancel() }
            nativeMirrorWorkItems.removeAll()
            nativeMirror.remove()
            if let screenEdgeRecognizer {
                installedWindow?.removeGestureRecognizer(screenEdgeRecognizer)
            }
            if let fallbackRecognizer {
                installedWindow?.removeGestureRecognizer(fallbackRecognizer)
            }
            screenEdgeRecognizer = nil
            fallbackRecognizer = nil
            installedWindow = nil
            activeRecognizer = nil
        }

        @objc private func handle(_ gesture: UIGestureRecognizer) {
            guard enabled, let pan = gesture as? UIPanGestureRecognizer else { return }
            switch pan.state {
            case .began:
                if activeRecognizer == nil {
                    activeRecognizer = gesture
                    onBegan(hostView?.enclosingViewController())
                    onChanged(pan.translation(in: pan.view))
                }
            case .changed:
                guard activeRecognizer === gesture else { return }
                // Once the edge swipe has begun, follow the finger on both
                // axes without re-checking direction: sliding up or down
                // while held must keep moving the shrunk screen, as the
                // system's leading-edge dismissal does.
                onChanged(pan.translation(in: pan.view))
            case .ended:
                guard activeRecognizer === gesture else { return }
                activeRecognizer = nil
                onEnded(pan.translation(in: pan.view),
                        pan.velocity(in: pan.view).x)
            case .cancelled, .failed:
                guard activeRecognizer === gesture else { return }
                activeRecognizer = nil
                onCancelled()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let translation = pan.translation(in: pan.view)
            let velocity = pan.velocity(in: pan.view)

            if gestureRecognizer is UIScreenEdgePanGestureRecognizer {
                // UIKit has already checked the touch started at the edge.
                // Let it begin unless it is clearly moving the wrong way.
                return translation.x * edge.dragSign >= -1 || velocity.x * edge.dragSign >= -1
            }
            guard let gesture = gestureRecognizer as? EdgeStartPanGestureRecognizer else {
                return false
            }
            guard gesture.startedNearEdge else { return false }
            let horizontal = abs(translation.x) >= abs(translation.y) * 0.8
            let awayFromEdge: Bool
            switch edge {
            case .leading:
                awayFromEdge = translation.x > 0 || velocity.x > 0
            case .trailing:
                awayFromEdge = translation.x < 0 || velocity.x < 0
            }
            return horizontal && awayFromEdge && velocity.x * edge.dragSign < abs(velocity.y) * 3
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// Remembers which edge the first touch landed on, so a pan recogniser on the
/// window can claim only edge-started swipes after the system has decided on
/// their direction.
private final class EdgeStartPanGestureRecognizer: UIPanGestureRecognizer {
    var edge: HomeZoomEdge = .trailing
    private(set) var startedNearEdge = false
    var edgeReach: CGFloat = 34

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let view = view {
            let point = touch.location(in: view)
            let distance: CGFloat
            switch edge {
            case .leading:
                distance = point.x
            case .trailing:
                distance = view.bounds.width - point.x
            }
            startedNearEdge = distance >= -8 && distance <= edgeReach
        } else {
            startedNearEdge = false
        }
        super.touchesBegan(touches, with: event)
    }
}
