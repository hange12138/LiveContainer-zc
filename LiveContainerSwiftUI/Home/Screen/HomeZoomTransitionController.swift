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

/// Drives the reverse of the system zoom transition interactively for a
/// presented screen. The system zoom transition (used by the leading edge)
/// reduces the whole presented screen into the source icon by changing its
/// frame and corner radius under a spring. This does the same in UIKit:
///
/// - takes a snapshot of the presented view and puts it in the window over the
///   Home Screen, hiding the real view while the gesture runs;
/// - interpolates the snapshot's frame from the full screen to the source
///   icon's frame (not an affine scale, so corner radii stay circular and the
///   content keeps the same aspect morph the system transition has);
/// - retargets a spring on every touch move, so the screen follows the finger
///   with the same slight lag and carries its velocity into the release;
/// - on completion, leaves the snapshot exactly over the icon and asks the
///   caller to dismiss, so the hand-off is seamless.
///
/// Kept free of any Settings-specific state so the app launch/closing zoom
/// can reuse the same controller later.
@MainActor
final class HomeZoomTransitionController {
    /// Called with the transition's progress (0 open, 1 at the icon) every
    /// frame, for effects layered with the wallpaper.
    var onProgress: ((CGFloat) -> Void)?
    /// Called once when a release settles: `true` when it collapsed into the
    /// icon and the caller should dismiss the presented screen; `false` when
    /// it sprang back open.
    var onFinish: ((Bool) -> Void)?

    private enum Phase: Equatable {
        case idle
        case interactive
        case settling(dismiss: Bool)
    }

    private var phase: Phase = .idle
    private weak var presentedView: UIView?
    private weak var hostWindow: UIWindow?
    private var snapshotContainer: UIView?
    private var startFrame: CGRect = .zero
    private var targetFrame: CGRect = .zero
    private var targetCornerRadius: CGFloat = 0
    private var edge: HomeZoomEdge = .trailing
    private var progress: CGFloat = 0
    private var velocity: CGFloat = 0
    private var targetProgress: CGFloat = 0
    /// Spring response and damping, matching the system zoom transition's
    /// feel. While the finger is down it is tighter, then relaxes on release.
    private var response: CGFloat = 0.22
    private var damping: CGFloat = 0.86
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var isFinishingDismissal = false

    /// How much of the screen's width a full swipe travels.
    var collapseDistanceShare: CGFloat = 0.60
    /// How far along before releasing closes the screen.
    var dismissThreshold: CGFloat = 0.26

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
        hostWindow = window
        startFrame = start
        targetFrame = resolvedTarget.frame
        targetCornerRadius = max(0, resolvedTarget.cornerRadius)
        self.edge = edge
        snapshotContainer = snapshot
        progress = 0
        velocity = 0
        targetProgress = 0
        response = 0.22
        damping = 0.86
        isFinishingDismissal = false
        phase = .interactive

        presentedView.isHidden = true
        applyFrame(progress: 0)
        startDisplayLink()
        return true
    }

    /// Follows the finger. `translation` is the gesture's translation in the
    /// window's coordinates.
    func update(translation: CGPoint) {
        guard phase == .interactive else { return }
        let sign = edge.dragSign
        let width = max(startFrame.width, 320)
        let dragged = max(0, translation.x * sign)
        let raw = dragged / (width * collapseDistanceShare)
        targetProgress = min(max(raw, 0), 1)
        response = 0.22
        damping = 0.86
        if displayLink == nil { startDisplayLink() }
    }

    /// Ends the finger drag. Uses the current progress, the projected
    /// translation and the flick velocity to decide whether to collapse into
    /// the icon or spring back open.
    func end(translation: CGPoint, velocityX: CGFloat) {
        guard phase == .interactive else { return }
        let sign = edge.dragSign
        let width = max(startFrame.width, 320)
        let share = max(width * collapseDistanceShare, 1)
        let projectedX = translation.x + velocityX * 0.22
        let projected = max(0, projectedX * sign) / share
        let flicked = velocityX * sign > 650
        let passed = progress > dismissThreshold || projected > 0.42 || flicked
        settle(dismiss: passed, gestureProgressVelocity: velocityX * sign / share)
    }

    /// Cancels the interaction and springs the screen back open.
    func cancel() {
        switch phase {
        case .interactive:
            settle(dismiss: false, gestureProgressVelocity: 0)
        case .settling, .idle:
            break
        }
    }

    /// Immediately restores everything, for the presented view disappearing
    /// by another path (the Home button, the system edge swipe, etc.).
    func resetImmediately() {
        stopDisplayLink()
        let wasDismissing = isFinishingDismissal
        phase = .idle
        if let snapshotContainer {
            snapshotContainer.removeFromSuperview()
        }
        snapshotContainer = nil
        if !wasDismissing {
            presentedView?.isHidden = false
        }
        presentedView = nil
        hostWindow = nil
        isFinishingDismissal = false
        progress = 0
        velocity = 0
        targetProgress = 0
    }

    private func settle(dismiss: Bool, gestureProgressVelocity: CGFloat) {
        // Let the spring carry the finger's flick velocity into the release,
        // like the system transition's final spring.
        if abs(gestureProgressVelocity) > abs(velocity) {
            velocity = (velocity + gestureProgressVelocity) * 0.5
        }
        phase = .settling(dismiss: dismiss)
        targetProgress = dismiss ? 1 : 0
        response = dismiss ? 0.34 : 0.36
        damping = dismiss ? 0.84 : 0.86
        if displayLink == nil { startDisplayLink() }
    }

    // MARK: Animation

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        lastTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let snapshotContainer else {
            resetImmediately()
            return
        }
        let now = link.timestamp
        if lastTimestamp == 0 {
            lastTimestamp = now
            return
        }
        var dt = CGFloat(now - lastTimestamp)
        lastTimestamp = now
        dt = min(max(dt, 1.0 / 240.0), 1.0 / 30.0)

        // Integrate the spring in small fixed substeps for stability at
        // 120Hz and with large velocities.
        let step: CGFloat = 1.0 / 180.0
        var remaining = dt
        let omega = 2 * CGFloat.pi / max(response, 0.05)
        let stiffness = omega * omega
        let dampingCoefficient = 2 * damping * omega
        while remaining > 0 {
            let h = min(step, remaining)
            let acceleration = stiffness * (targetProgress - progress) - dampingCoefficient * velocity
            velocity += acceleration * h
            progress += velocity * h
            remaining -= h
        }
        progress = min(max(progress, -0.04), 1.04)

        let settled = abs(targetProgress - progress) < 0.0025 && abs(velocity) < 0.08
        if settled {
            progress = targetProgress
            velocity = 0
            applyFrame(progress: progress)
            finishSettling()
            return
        }
        applyFrame(progress: progress)
        _ = snapshotContainer
    }

    private func applyFrame(progress raw: CGFloat) {
        guard let container = snapshotContainer else { return }
        let p = min(max(raw, -0.02), 1.02)
        let frame = CGRect(
            x: startFrame.minX + (targetFrame.minX - startFrame.minX) * p,
            y: startFrame.minY + (targetFrame.minY - startFrame.minY) * p,
            width: startFrame.width + (targetFrame.width - startFrame.width) * p,
            height: startFrame.height + (targetFrame.height - startFrame.height) * p
        )
        // The system rounds progressively toward the icon's own corner
        // radius. Interpolating the frame itself (instead of scaling a fixed
        // layer) keeps the corners circular while the aspect morphs.
        let radius = max(0, targetCornerRadius * p)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.layer.bounds = CGRect(origin: .zero, size: frame.size)
        container.layer.position = CGPoint(x: frame.midX, y: frame.midY)
        container.layer.cornerRadius = radius
        container.layer.cornerCurve = .continuous
        container.layer.masksToBounds = true
        // Resize the hosted snapshot with the container; its autoresizing
        // mask also does this during layout but updating here keeps it in
        // lockstep on every display-link frame.
        for subview in container.subviews {
            subview.frame = container.bounds
        }
        CATransaction.commit()
        onProgress?(min(max(raw, 0), 1))
    }

    private func finishSettling() {
        guard case .settling(let dismiss) = phase else { return }
        phase = .idle
        stopDisplayLink()

        if dismiss {
            isFinishingDismissal = true
            let container = snapshotContainer
            presentedView?.isHidden = true
            // Ask the caller to remove the presented screen without its own
            // zoom transition playing a second time. Keep the snapshot over
            // the icon for that turn so there is no flash.
            onFinish?(true)
            container?.removeFromSuperview()
            snapshotContainer = nil
            presentedView = nil
            hostWindow = nil
            isFinishingDismissal = false
        } else {
            // Restore the real view first, then remove the snapshot at the
            // same frame, so springing back open is seamless.
            presentedView?.isHidden = false
            snapshotContainer?.removeFromSuperview()
            snapshotContainer = nil
            presentedView = nil
            hostWindow = nil
            onFinish?(false)
        }
        progress = 0
        velocity = 0
        targetProgress = 0
    }

    // MARK: Snapshot

    private static func makeSnapshot(of view: UIView, frame: CGRect, in window: UIWindow) -> UIView? {
        let container = UIView(frame: frame)
        container.backgroundColor = view.backgroundColor ?? .systemBackground
        container.isUserInteractionEnabled = false
        container.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        container.layer.bounds = CGRect(origin: .zero, size: frame.size)
        container.layer.position = CGPoint(x: frame.midX, y: frame.midY)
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
        private var recognizer: EdgeStartPanGestureRecognizer?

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
            recognizer?.edge = edge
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
            gesture.edge = edge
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
                onBegan(hostView?.enclosingViewController())
                onChanged(gesture.translation(in: gesture.view))
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                guard translation.x * edge.dragSign > 0,
                      abs(translation.x) >= abs(translation.y) else { return }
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
            guard gesture.startedNearEdge else { return false }
            let translation = gesture.translation(in: gesture.view)
            let velocity = gesture.velocity(in: gesture.view)
            let horizontal = abs(translation.x) >= abs(translation.y)
            let awayFromEdge: Bool
            switch edge {
            case .leading:
                awayFromEdge = translation.x > 0 || velocity.x > 0
            case .trailing:
                awayFromEdge = translation.x < 0 || velocity.x < 0
            }
            return horizontal && awayFromEdge && velocity.x * edge.dragSign < abs(velocity.y) * 2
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
    private let edgeReach: CGFloat = 34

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
