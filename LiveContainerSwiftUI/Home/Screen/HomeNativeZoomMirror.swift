//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import Observation
import ObjectiveC

/// The Home Screen flips itself horizontally while the right-edge swipe is
/// driving the system's zoom dismissal, so the whole world the system sees is
/// a mirror image of the real one: the right edge becomes the leading edge,
/// a leftward drag becomes a rightward one, and the system's own zoom
/// dismissal therefore shrinks the screen toward its icon from right to left.
/// The Home Screen's own SwiftUI content counter-flips so it stays upright.
@MainActor
@Observable
final class HomeEdgeFlipState {
    static let shared = HomeEdgeFlipState()
    var isFlipped = false
    /// Called once the Home Screen has drawn its unflipped layout, so the
    /// window can be un-mirrored in the very same frame.
    @ObservationIgnored var onUnflipped: (() -> Void)?

    /// The Home Screen's geometry changed. Once it has redrawn unflipped,
    /// hand control back to whoever is waiting to un-mirror the window.
    func homeGeometryDidUpdate() {
        guard !isFlipped, let callback = onUnflipped else { return }
        onUnflipped = nil
        callback()
    }
}

/// Owns the mirrored "world" while a right-edge swipe is driving the system's
/// zoom dismissal: the flipped window, the counter-flipped drawing of the
/// presented screen and the counter-flipped wallpaper. It is a singleton so
/// the hand-back that waits for SwiftUI to redraw the Home Screen unflipped
/// still completes even after the swipe's host view has been torn down.
@MainActor
final class HomeMirrorWorld {
    static let shared = HomeMirrorWorld()

    private weak var window: UIWindow?
    private weak var cardView: UIView?
    private var isWorldMirrored = false
    private var isRestoring = false
    private var fallback: DispatchWorkItem?

    var isMirrored: Bool { isWorldMirrored }

    func flip(window: UIWindow, cardView: UIView?) {
        fallback?.cancel()
        fallback = nil
        isRestoring = false
        HomeEdgeFlipState.shared.onUnflipped = nil
        self.window = window
        self.cardView = cardView
        cardView?.layer.sublayerTransform = CATransform3DMakeScale(-1, 1, 1)
        HomeWallpaperLayer.shared.setMirrorFlipped(true)
        isWorldMirrored = true
        HomeEdgeFlipState.shared.isFlipped = true
        UIView.performWithoutAnimation {
            window.transform = CGAffineTransform(scaleX: -1, y: 1)
        }
    }

    /// Puts the world back. The window is un-mirrored in the same frame the
    /// Home Screen finishes redrawing itself unflipped, so the desktop is
    /// never shown mirrored on the way back.
    func restore() {
        guard isWorldMirrored, !isRestoring else { return }
        isRestoring = true
        if HomeEdgeFlipState.shared.isFlipped {
            HomeEdgeFlipState.shared.onUnflipped = { [weak self] in
                self?.finish()
            }
            HomeEdgeFlipState.shared.isFlipped = false
            let work = DispatchWorkItem { [weak self] in
                self?.finish()
            }
            fallback = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        } else {
            finish()
        }
    }

    private func finish() {
        guard isWorldMirrored || isRestoring else { return }
        isWorldMirrored = false
        isRestoring = false
        HomeEdgeFlipState.shared.onUnflipped = nil
        fallback?.cancel()
        fallback = nil
        cardView?.layer.sublayerTransform = CATransform3DIdentity
        cardView = nil
        HomeWallpaperLayer.shared.setMirrorFlipped(false)
        if let window {
            UIView.performWithoutAnimation {
                window.transform = .identity
            }
        }
        window = nil
    }
}

/// Mirrors the system's leading-edge interactive zoom dismissal onto the
/// trailing edge, without touching the original gesture.
///
/// The screen opened by SwiftUI's zoom transition is closed by a system pan
/// recogniser whose handler expects a left-to-right drag. We look up that
/// recogniser, copy its target/action pairs onto a `UIScreenEdgePanGestureRecognizer`
/// configured for the right edge, and report the finger's travel in the
/// mirrored coordinate space the system expects (a physical leftward drag is
/// a logical rightward one). While the swipe is in flight the window is
/// flipped horizontally so that logical space and the screen are mirror
/// images: the native handler runs completely unchanged and its motion is
/// seen from right to left. The content of the presented screen, the Home
/// Screen and the wallpaper are counter-flipped so nothing reads backwards.
/// The original left-edge recogniser stays completely untouched.
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private weak var sourceRecognizer: UIGestureRecognizer?
    private var mirroredRecognizer: MirroredRightEdgePanGestureRecognizer?
    /// Gesture recognisers don't keep their targets alive, so the observer is
    /// held here for as long as the mirrored recogniser exists.
    private var flipObserver: HomeEdgeFlipObserver?
    private weak var presentedController: UIViewController?

    private var restoreWork: DispatchWorkItem?
    private var landingPollWork: DispatchWorkItem?
    private var isLandingCoverShown = false
    private var endTime: Date?
    private var isFlipped = false
    private var isPreArmed = false

    /// Installs the mirrored recogniser if the system's leading-edge zoom
    /// gesture can be found. Returns true when a native mirror is in place.
    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, mirroredRecognizer != nil {
            if self.presentedController == nil { self.presentedController = presentedController }
            return true
        }
        guard let source = findNativeLeadingGesture(in: window,
                                                     presentedController: presentedController)
        else { return false }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return false }

        let mirrored = MirroredRightEdgePanGestureRecognizer(target: nil, action: nil)
        mirrored.mirror = self
        mirrored.edges = .right
        mirrored.maximumNumberOfTouches = 1
        mirrored.minimumNumberOfTouches = 1
        mirrored.cancelsTouchesInView = false
        mirrored.delaysTouchesBegan = false
        mirrored.delegate = source.delegate
        // The observer goes first so the window is already mirrored when the
        // system's handler receives the same gesture event.
        let observer = HomeEdgeFlipObserver(mirror: self)
        flipObserver = observer
        mirrored.addTarget(observer, action: #selector(HomeEdgeFlipObserver.handle(_:)))
        for pair in pairs {
            mirrored.addTarget(pair.target, action: pair.action)
        }
        // The source recogniser is left untouched; this is a copy of its
        // target/action pairs on a mirrored right-edge recogniser.
        window.addGestureRecognizer(mirrored)
        installedWindow = window
        sourceRecognizer = source
        mirroredRecognizer = mirrored
        self.presentedController = presentedController
        return true
    }

    /// Removes the mirrored recogniser. The original system recogniser was
    /// never modified.
    func remove() {
        restoreNow()
        isPreArmed = false
        if HomeMirrorWorld.shared.isMirrored {
            HomeMirrorWorld.shared.restore()
        } else if !isFlipped {
            HomeEdgeFlipState.shared.onUnflipped = nil
            HomeEdgeFlipState.shared.isFlipped = false
        }
        if let mirroredRecognizer {
            installedWindow?.removeGestureRecognizer(mirroredRecognizer)
        }
        mirroredRecognizer = nil
        flipObserver = nil
        sourceRecognizer = nil
        presentedController = nil
        installedWindow = nil
    }

    var isInstalled: Bool { mirroredRecognizer != nil }

    // MARK: Mirroring the world while the swipe is in flight

    /// Called as soon as a finger lands on the trailing edge, before a swipe
    /// is recognised. Flipping the Home Screen's SwiftUI content right away
    /// means its mirrored geometry is already laid out by the time the system
    /// asks where the zoom source (the icon) is, so the zoom lands on it.
    /// The Home Screen is behind the opaque presented screen at this point,
    /// so nothing visible changes yet.
    fileprivate func edgeTouchBegan() {
        guard !HomeMirrorWorld.shared.isMirrored else { return }
        isPreArmed = true
        HomeEdgeFlipState.shared.isFlipped = true
    }

    fileprivate func edgeTouchAborted() {
        guard !HomeMirrorWorld.shared.isMirrored, isPreArmed else { return }
        isPreArmed = false
        HomeEdgeFlipState.shared.isFlipped = false
    }

    fileprivate func swipeBegan() {
        isPreArmed = false
        guard let window = installedWindow else { return }
        restoreWork?.cancel()
        restoreWork = nil
        stopLandingPoll()
        endTime = nil
        if !HomeMirrorWorld.shared.isMirrored {
            isFlipped = true
            let controller = presentedController ?? topPresentedController(in: window)
            presentedController = controller
            var cardView: UIView?
            if let host = controller?.viewIfLoaded, host.window != nil, host.bounds.width > 0 {
                cardView = host
            }
            HomeMirrorWorld.shared.flip(window: window, cardView: cardView)
        }
    }

    fileprivate func swipeEnded() {
        guard isFlipped || HomeMirrorWorld.shared.isMirrored else { return }
        if endTime == nil { endTime = Date() }
        scheduleSettleCheck()
        startLandingPoll()
    }

    /// Watches the dismissing card as it finishes shrinking. Once it is nearly
    /// gone (the system is about to show its flipped landing preview), cover
    /// the icon's place with the upright snapshot kept from before opening.
    private func startLandingPoll() {
        stopLandingPoll()
        pollLanding()
    }

    private func stopLandingPoll() {
        landingPollWork?.cancel()
        landingPollWork = nil
        isLandingCoverShown = false
        HomeLandingIconOverlay.shared.hide()
    }

    private func pollLanding() {
        guard isFlipped || HomeMirrorWorld.shared.isMirrored, endTime != nil else { return }
        if let presented = presentedController {
            let gone = presented.viewIfLoaded?.window == nil
            var scale: CGFloat = 1
            if let layer = presented.viewIfLoaded?.layer, let current = layer.presentation() {
                scale = abs(current.affineTransform().a)
            }
            if gone || scale < 0.16 {
                HomeLandingIconOverlay.shared.show()
                isLandingCoverShown = true
            } else if isLandingCoverShown && scale > 0.3 {
                HomeLandingIconOverlay.shared.hide()
                isLandingCoverShown = false
            }
        } else {
            HomeLandingIconOverlay.shared.show()
            isLandingCoverShown = true
        }
        let work = DispatchWorkItem { [weak self] in
            self?.pollLanding()
        }
        landingPollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008, execute: work)
    }

    private func scheduleSettleCheck() {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.checkSettled()
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func checkSettled() {
        guard isFlipped || HomeMirrorWorld.shared.isMirrored else { return }
        let presented = presentedController
        let gone = presented.map { $0.viewIfLoaded?.window == nil } ?? false
        // A dismissing screen can leave the window before its zoom animation
        // has finished, so don't restore the world while the transition is
        // still running: the animation (and any snapshot it lands with) must
        // still be seen inside the mirrored world.
        let transitioning = presented?.transitionCoordinator != nil
        let elapsed = Date().timeIntervalSince(endTime ?? Date())
        let atRest = presented.map(Self.isCardAtRest) ?? true
        if gone && !transitioning && elapsed > 0.12 {
            restoreNow()
        } else if elapsed > 0.55 && (atRest || elapsed > 1.2) && !transitioning {
            restoreNow()
        } else if elapsed > 1.8 {
            restoreNow()
        } else {
            scheduleSettleCheck()
        }
    }

    /// Whether the presented screen is back at its full-screen resting
    /// transform, which it is once a cancelled swipe has sprung back.
    private static func isCardAtRest(_ controller: UIViewController) -> Bool {
        guard let layer = controller.viewIfLoaded?.layer,
              let presented = layer.presentation() else { return true }
        let transform = presented.affineTransform()
        return abs(transform.a - 1) < 0.003
            && abs(transform.d - 1) < 0.003
            && abs(transform.tx) < 0.75
            && abs(transform.ty) < 0.75
    }

    private func restoreNow() {
        restoreWork?.cancel()
        restoreWork = nil
        stopLandingPoll()
        endTime = nil
        isPreArmed = false
        isFlipped = false
        if HomeMirrorWorld.shared.isMirrored {
            HomeMirrorWorld.shared.restore()
        } else {
            HomeEdgeFlipState.shared.onUnflipped = nil
            HomeEdgeFlipState.shared.isFlipped = false
        }
    }

    private func topPresentedController(in window: UIWindow) -> UIViewController? {
        var current = window.rootViewController
        while let next = current?.presentedViewController {
            current = next
        }
        return current
    }

    // MARK: Finding the system gesture

    private func findNativeLeadingGesture(in window: UIWindow,
                                          presentedController: UIViewController?) -> UIGestureRecognizer? {
        var controllers: [UIViewController] = []
        if let presentedController { controllers.append(presentedController) }
        var current: UIViewController? = presentedController
        while let controller = current {
            if !controllers.contains(where: { $0 === controller }) {
                controllers.append(controller)
            }
            current = controller.parent
        }
        if let root = window.rootViewController {
            var walker: UIViewController? = root
            while let controller = walker {
                if !controllers.contains(where: { $0 === controller }) {
                    controllers.append(controller)
                }
                walker = controller.presentedViewController
            }
        }

        // Prefer a navigation controller's interactive pop recogniser: that is
        // exactly what drives SwiftUI's zoom dismissal.
        for controller in controllers {
            var navigation: UINavigationController? = controller as? UINavigationController
            if navigation == nil { navigation = controller.navigationController }
            if navigation == nil { navigation = controller.parent as? UINavigationController }
            if let gesture = navigation?.interactivePopGestureRecognizer,
               gesture.isEnabled,
               !Self.targetPairs(of: gesture).isEmpty {
                return gesture
            }
        }

        // Otherwise scan the presented view hierarchy and the window for the
        // system's left-edge screen-pan recogniser.
        var candidates: [UIGestureRecognizer] = []
        for controller in controllers {
            collectEdgeRecognizers(in: controller.view, into: &candidates)
        }
        collectEdgeRecognizers(in: window, into: &candidates)
        return candidates.first {
            guard let edge = $0 as? UIScreenEdgePanGestureRecognizer else { return false }
            return edge.edges.contains(.left) && !Self.targetPairs(of: $0).isEmpty
        }
    }

    private func collectEdgeRecognizers(in view: UIView?, into result: inout [UIGestureRecognizer]) {
        guard let view else { return }
        if let recognizers = view.gestureRecognizers {
            result.append(contentsOf: recognizers)
        }
        for subview in view.subviews {
            collectEdgeRecognizers(in: subview, into: &result)
        }
    }

    // MARK: Private target/action extraction

    private struct TargetAction {
        let target: AnyObject
        let action: Selector
    }

    private static func targetPairs(of gesture: UIGestureRecognizer) -> [TargetAction] {
        guard let rawTargets = objectIvar(gesture, named: "_targets") as? [AnyObject] else {
            return []
        }
        var result: [TargetAction] = []
        for rawTarget in rawTargets {
            guard let target = objectIvar(rawTarget, named: "_target"),
                  let action = selectorIvar(rawTarget, named: "_action") else { continue }
            result.append(TargetAction(target: target, action: action))
        }
        return result
    }

    private static func objectIvar(_ object: AnyObject, named name: String) -> AnyObject? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                return object_getIvar(object, ivar) as AnyObject?
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }

    private static func selectorIvar(_ object: AnyObject, named name: String) -> Selector? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                let offset = ivar_getOffset(ivar)
                let pointer = Unmanaged.passUnretained(object).toOpaque().advanced(by: offset)
                return pointer.assumingMemoryBound(to: Selector.self).pointee
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }
}

/// Shows an upright snapshot of the opened screen's icon above everything
/// while a mirrored right-edge dismissal lands. In the mirrored world the
/// system's zoom landing preview is rendered vertically flipped; this covers
/// it with the icon as it looked before the screen opened, until the mirrored
/// world is restored.
@MainActor
final class HomeLandingIconOverlay {
    static let shared = HomeLandingIconOverlay()

    private var image: UIImage?
    private var iconRect: CGRect = .zero
    private weak var hostWindow: UIWindow?
    private var overlayWindow: UIWindow?
    private var imageView: UIImageView?

    func prepare(for screen: HomePresentedScreen, model: HomeScreenModel) {
        hide()
        if #available(iOS 18.0, *), let item = screen.sourceItem,
           let frame = model.iconFrame(of: item), frame.width > 1, frame.height > 1,
           let window = Self.keyWindow(), window.bounds.width > 0 {
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = UIScreen.main.scale
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(bounds: frame, format: format)
            let snapshot = renderer.image { _ in
                window.drawHierarchy(in: frame, afterScreenUpdates: false)
            }
            image = snapshot
            iconRect = frame
            hostWindow = window
        } else {
            image = nil
            hostWindow = nil
        }
    }

    func show() {
        if let overlayWindow, !overlayWindow.isHidden { return }
        guard let image, let host = hostWindow ?? Self.keyWindow() else { return }
        if overlayWindow == nil {
            let window: UIWindow
            if let scene = host.windowScene {
                window = UIWindow(windowScene: scene)
            } else {
                window = UIWindow(frame: host.bounds)
            }
            window.windowLevel = UIWindow.Level(rawValue: host.windowLevel.rawValue + 1)
            window.backgroundColor = .clear
            window.isUserInteractionEnabled = false
            let controller = UIViewController()
            controller.view.backgroundColor = .clear
            controller.view.isUserInteractionEnabled = false
            let view = UIImageView()
            view.isUserInteractionEnabled = false
            controller.view.addSubview(view)
            window.rootViewController = controller
            overlayWindow = window
            imageView = view
        }
        imageView?.image = image
        imageView?.frame = iconRect
        overlayWindow?.frame = host.bounds
        overlayWindow?.isHidden = false
    }

    func hide() {
        overlayWindow?.isHidden = true
        overlayWindow = nil
        imageView = nil
    }

    private static func keyWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first { $0.isKeyWindow } ?? windows.first
    }
}

/// Tells the mirror when the right-edge swipe starts and ends.
@MainActor
private final class HomeEdgeFlipObserver: NSObject {
    weak var mirror: HomeNativeZoomMirror?

    init(mirror: HomeNativeZoomMirror) {
        self.mirror = mirror
    }

    @objc func handle(_ gesture: UIGestureRecognizer) {
        switch gesture.state {
        case .began:
            mirror?.swipeBegan()
        case .ended, .cancelled, .failed:
            mirror?.swipeEnded()
        default:
            break
        }
    }
}

/// A right-edge pan whose reported translation, velocity and location are
/// given in the mirrored coordinate space the system's leading-edge handler
/// expects: the swipe is measured from the screen's right edge, so a physical
/// leftward drag is reported as positive rightward travel. The values are
/// taken from the finger's physical screen positions, independent of any
/// view flip, so the numbers stay continuous while the window is mirrored.
private final class MirroredRightEdgePanGestureRecognizer: UIScreenEdgePanGestureRecognizer {
    weak var mirror: HomeNativeZoomMirror?
    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    private var samples: [(time: TimeInterval, point: CGPoint)] = []

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    /// The finger's position in ordinary screen terms, independent of whether
    /// the window is currently mirrored. `UITouch.location(in:)` reports in
    /// the window's own (mirrored) coordinate space once the window is
    /// flipped, so undo that flip here.
    private func physicalPoint(of touch: UITouch) -> CGPoint? {
        guard let window = self.view as? UIWindow else { return nil }
        let inWindow = touch.location(in: window)
        if window.transform.a < 0 {
            return CGPoint(x: window.bounds.width - inWindow.x, y: inWindow.y)
        }
        return inWindow
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // A fresh touch sequence always starts from its own first touch:
        // anything left over from a previous swipe must never leak in.
        if let touch = touches.first, let point = physicalPoint(of: touch) {
            trackedTouch = touch
            startPoint = point
            latestPoint = point
            samples = [(touch.timestamp, point)]
            if let window = self.view as? UIWindow,
               point.x >= window.bounds.width - 30 {
                mirror?.edgeTouchBegan()
            }
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first ?? trackedTouch, let point = physicalPoint(of: touch) {
            if trackedTouch !== touch {
                trackedTouch = touch
                startPoint = point
                samples = [(touch.timestamp, point)]
            }
            latestPoint = point
            let time = touch.timestamp
            samples.append((time, point))
            samples.removeAll { time - $0.time > 0.12 }
        }
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let wasPossible = state == .possible || state == .failed
        super.touchesEnded(touches, with: event)
        if wasPossible { mirror?.edgeTouchAborted() }
        // Keep the tracking data: the system's handler reads the final travel
        // and speed while it completes the dismissal. It is cleared when the
        // gesture resets, and overwritten by the next touch that begins.
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        let wasPossible = state == .possible || state == .failed
        super.touchesCancelled(touches, with: event)
        if wasPossible { mirror?.edgeTouchAborted() }
    }

    override func reset() {
        super.reset()
        clearTracking()
    }

    override func translation(in view: UIView?) -> CGPoint {
        guard trackedTouch != nil else { return .zero }
        // Logical (mirrored) space: x grows from the physical right edge to
        // the left; y is unchanged.
        return CGPoint(x: -(latestPoint.x - startPoint.x), y: latestPoint.y - startPoint.y)
    }

    override func velocity(in view: UIView?) -> CGPoint {
        guard let last = samples.last, let first = samples.first else { return .zero }
        let elapsed = last.time - first.time
        guard elapsed > 0.008 else { return .zero }
        let vx = (last.point.x - first.point.x) / elapsed
        let vy = (last.point.y - first.point.y) / elapsed
        return CGPoint(x: -vx, y: vy)
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let window = self.view as? UIWindow, trackedTouch != nil else {
            return super.location(in: view)
        }
        let logical = CGPoint(x: window.bounds.width - latestPoint.x, y: latestPoint.y)
        guard let view, view !== window else { return logical }
        return window.convert(logical, to: view)
    }
}

/// SwiftUI bridge that installs the native right-edge mirror on the presented
/// Settings/Sources screen. It also keeps the presented controller's backing
/// opaque so no safe-area strip is transparent.
@MainActor
struct HomeNativeZoomHost: UIViewRepresentable {
    let enabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.enabled = enabled
        context.coordinator.hostView = view
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.hostView = view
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
            coordinator?.install(on: window, presentedController: enclosingViewController())
        }

        func enclosingViewController() -> UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }

        func ensureOpaqueBacking() {
            guard let controller = enclosingViewController() else { return }
            controller.view.backgroundColor = .systemBackground
        }
    }

    @MainActor
    final class Coordinator {
        weak var hostView: HostView?
        var enabled = false
        private let mirror = HomeNativeZoomMirror()
        private var workItems: [DispatchWorkItem] = []

        func install(on window: UIWindow, presentedController: UIViewController?) {
            guard enabled else { return }
            if mirror.install(in: window, presentedController: presentedController) { return }
            // The system may create its leading-edge gesture shortly after the
            // view appears. Retry briefly without installing any custom
            // animation fallback.
            for item in workItems { item.cancel() }
            workItems.removeAll()
            for delay in [0.05, 0.12, 0.25, 0.5, 0.9] {
                var work: DispatchWorkItem?
                work = DispatchWorkItem { [weak self, weak window] in
                    guard let self, self.enabled, let window else { return }
                    if let work { self.workItems.removeAll { $0 === work } }
                    let controller = self.hostView?.enclosingViewController() ?? presentedController
                    _ = self.mirror.install(in: window, presentedController: controller)
                }
                if let work {
                    workItems.append(work)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                }
            }
        }

        func remove() {
            for item in workItems { item.cancel() }
            workItems.removeAll()
            mirror.remove()
        }
    }
}
