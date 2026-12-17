//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import Observation
import ObjectiveC

/// Owns the mirrored "world" while a right-edge swipe is driving the system's
/// zoom dismissal: the flipped window, the counter-flipped Home Screen, the
/// counter-flipped drawing of the presented screen and the counter-flipped
/// wallpaper. Everything is applied and undone with plain UIKit transforms on
/// the main thread, so the whole world turns around in one frame - SwiftUI's
/// own layout is never mirrored, and none of its transition snapshots are
/// taken from a mirrored view.
@MainActor
final class HomeMirrorWorld {
    static let shared = HomeMirrorWorld()

    private weak var window: UIWindow?
    private weak var cardView: UIView?
    private weak var homeWrapper: MirrorWrapperView?
    private var isWorldMirrored = false

    var isMirrored: Bool { isWorldMirrored }

    func flip(window: UIWindow, cardView: UIView?) {
        self.window = window
        self.cardView = cardView
        ensureWrapper(in: window)?.transform = CGAffineTransform(scaleX: -1, y: 1)
        cardView?.layer.sublayerTransform = CATransform3DMakeScale(-1, 1, 1)
        HomeWallpaperLayer.shared.setMirrorFlipped(true)
        isWorldMirrored = true
        UIView.performWithoutAnimation {
            window.transform = CGAffineTransform(scaleX: -1, y: 1)
        }
    }

    /// Puts the root controller's view inside a plain container once, so the
    /// mirror can be applied and removed instantaneously without touching
    /// SwiftUI at all.
    private func ensureWrapper(in window: UIWindow) -> UIView? {
        if let wrapper = homeWrapper, wrapper.superview === window { return wrapper }
        if let existing = window.subviews.compactMap({ $0 as? MirrorWrapperView }).first {
            homeWrapper = existing
            return existing
        }
        guard let rootView = window.rootViewController?.view else { return nil }
        let wrapper = MirrorWrapperView(frame: window.bounds)
        wrapper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wrapper.backgroundColor = .clear
        let index = window.subviews.firstIndex(of: rootView) ?? 0
        window.insertSubview(wrapper, at: index)
        rootView.removeFromSuperview()
        wrapper.addSubview(rootView)
        rootView.frame = wrapper.bounds
        rootView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        homeWrapper = wrapper
        return wrapper
    }

    /// Undoes everything synchronously in a single frame: the window, the Home
    /// Screen, the wallpaper and the presented screen's drawing all come back
    /// at once, so no frame is ever shown half-mirrored.
    func restore() {
        guard isWorldMirrored else { return }
        isWorldMirrored = false
        cardView?.layer.sublayerTransform = CATransform3DIdentity
        cardView = nil
        homeWrapper?.transform = .identity
        HomeWallpaperLayer.shared.setMirrorFlipped(false)
        if let window {
            UIView.performWithoutAnimation {
                window.transform = .identity
            }
        }
        window = nil
    }
}

private final class MirrorWrapperView: UIView {}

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
    private var endTime: Date?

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

    fileprivate func swipeBegan() {
        guard let window = installedWindow else { return }
        isWaitingForTransition = false
        restoreWork?.cancel()
        restoreWork = nil
        endTime = nil
        if !HomeMirrorWorld.shared.isMirrored {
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
        guard HomeMirrorWorld.shared.isMirrored else { return }
        if endTime == nil { endTime = Date() }
        scheduleSettleCheck()
    }

    private func scheduleSettleCheck() {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.checkSettled()
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private var isWaitingForTransition = false

    private func checkSettled() {
        guard HomeMirrorWorld.shared.isMirrored else { return }
        let presented = presentedController
        let elapsed = Date().timeIntervalSince(endTime ?? Date())

        // The dismissal is driven by UIKit's transition coordinator: wait for
        // its completion so the whole zoom animation - including the landing
        // on the icon - finishes in the mirrored world before it is undone.
        if !isWaitingForTransition, let coordinator = presented?.transitionCoordinator {
            isWaitingForTransition = true
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.restoreNow()
            }
        }

        let gone = presented.map { $0.viewIfLoaded?.window == nil } ?? false
        let transitioning = presented?.transitionCoordinator != nil
        let atRest = presented.map(Self.isCardAtRest) ?? true
        if elapsed > 1.6 {
            restoreNow()
        } else if !transitioning {
            if gone && elapsed > 0.15 {
                restoreNow()
            } else if elapsed > 0.5 && atRest {
                restoreNow()
            } else {
                scheduleSettleCheck()
            }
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
        endTime = nil
        isWaitingForTransition = false
        HomeMirrorWorld.shared.restore()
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
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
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
