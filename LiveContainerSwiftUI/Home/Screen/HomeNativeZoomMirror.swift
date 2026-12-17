//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

/// 方案 A（纯系统驱动，零镜像、零坐标取反、零自写位移）——捏合驱动版：
///
/// 左缘右滑驱动（UIScreenEdgePanGestureRecognizer）的 handler 把
/// progress 绑定在 translation.x 的正负号上：给它真实的右侧负值，它会
/// 反向插值（界面放大）并在松手时取消回弹，所以那个驱动天生只认左缘。
/// 但系统 zoom 全屏呈现同时支持“捏合缩小返回”（用户确认双指可缩小并回桌面），
/// 这是一个独立且对称的原生关闭驱动（UIPinchGestureRecognizer 的 targets）。
/// 这里把它的 target/action 原样复制到右缘单指手势上，用滑动距离模拟捏合
/// 的 scale/velocity（scale 从 1 减小），由系统自己执行原生 zoom 缩小回图标。
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private weak var sourceRecognizer: UIGestureRecognizer?
    private var driverRecognizer: RightEdgePinchDriver?
    private weak var presentedController: UIViewController?

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, driverRecognizer != nil { return true }
        if window !== installedWindow { remove() }
        guard let source = findNativePinchGesture(in: window,
                                                   presentedController: presentedController)
        else { return false }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return false }

        let recognizer = RightEdgePinchDriver(target: nil, action: nil)
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delegate = source.delegate
        recognizer.driverWindow = window
        for pair in pairs {
            recognizer.addTarget(pair.target, action: pair.action)
        }
        // 挂在窗口上：系统的捏合识别器可能挂在不可交互的转场容器/portal 上，
        // 挂在它同一个 view 上会收不到触摸。
        window.addGestureRecognizer(recognizer)

        installedWindow = window
        sourceRecognizer = source
        driverRecognizer = recognizer
        self.presentedController = presentedController
        return true
    }

    func remove() {
        if let driverRecognizer {
            driverRecognizer.view?.removeGestureRecognizer(driverRecognizer)
        }
        driverRecognizer = nil
        sourceRecognizer = nil
        presentedController = nil
        installedWindow = nil
    }

    var isInstalled: Bool { driverRecognizer != nil }

    // MARK: Finding the system pinch-to-dismiss driver

    private func findNativePinchGesture(in window: UIWindow,
                                        presentedController: UIViewController?) -> UIPinchGestureRecognizer? {
        // 扫描完整窗口树：呈现页的捏合关闭识别器可能挂在转场容器/祖先视图
        // 或其它 window 上，而不是呈现页自己的子树里。
        var roots: [UIView] = []
        func add(_ view: UIView?) {
            guard let view, !roots.contains(where: { $0 === view }) else { return }
            roots.append(view)
        }
        add(window)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for candidate in windowScene.windows { add(candidate) }
        }
        var controller: UIViewController? = presentedController
        while let current = controller {
            add(current.viewIfLoaded)
            add(current.presentationController?.containerView)
            controller = current.parent
        }
        if let presented = presentedController {
            var ancestor = presented.viewIfLoaded?.superview
            while let view = ancestor {
                add(view)
                ancestor = view.superview
            }
            add(presented.presentedViewController?.viewIfLoaded)
        }

        var all: [UIGestureRecognizer] = []
        for root in roots {
            collectRecognizers(in: root, into: &all)
        }
        // 1) 标准 UIPinchGestureRecognizer（排除我们自己的驱动器）
        if let pinch = all.first(where: {
            $0 is UIPinchGestureRecognizer && !($0 is RightEdgePinchDriver)
                && !Self.targetPairs(of: $0).isEmpty
        }) as? UIPinchGestureRecognizer {
            return pinch
        }
        // 2) 私有子类：类名/目标方法名里带 pinch/zoom/magnif/dismiss 的
        for recognizer in all where !(recognizer is RightEdgePinchDriver) {
            let pairs = Self.targetPairs(of: recognizer)
            guard !pairs.isEmpty else { continue }
            let className = NSStringFromClass(type(of: recognizer)).lowercased()
            let looksLikePinch = className.contains("pinch") || className.contains("zoom")
                || className.contains("magnif") || className.contains("dismiss")
            let targetsLook = pairs.contains { pair in
                let selector = NSStringFromSelector(pair.action).lowercased()
                let targetClass = NSStringFromClass(type(of: pair.target)).lowercased()
                return selector.contains("pinch") || selector.contains("zoom")
                    || selector.contains("magnif") || selector.contains("dismiss")
                    || targetClass.contains("zoom") || targetClass.contains("dismiss")
            }
            if looksLikePinch || targetsLook, let pinch = recognizer as? UIPinchGestureRecognizer {
                return pinch
            }
        }
        return nil
    }

    private func collectRecognizers(in view: UIView?, into result: inout [UIGestureRecognizer]) {
        guard let view else { return }
        if let recognizers = view.gestureRecognizers {
            for recognizer in recognizers where !result.contains(where: { $0 === recognizer }) {
                result.append(recognizer)
            }
        }
        for subview in view.subviews {
            collectRecognizers(in: subview, into: &result)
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

/// 右缘单指左滑，向系统原生捏合关闭驱动上报“捏合缩小”的 scale / velocity
/// 与手指位置。不绘制任何动画，动画全部由系统 zoom 转场完成。
private final class RightEdgePinchDriver: UIPinchGestureRecognizer {
    weak var driverWindow: UIWindow?
    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var currentScale: CGFloat = 1
    private var currentVelocity: CGFloat = 0
    private var didBegin = false

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    private func physicalPoint(of touch: UITouch) -> CGPoint? {
        guard let window = driverWindow ?? (view as? UIWindow) ?? view?.window else { return nil }
        return touch.location(in: window)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let point = physicalPoint(of: touch),
           let window = driverWindow ?? view?.window,
           point.x >= window.bounds.width - 32 {
            trackedTouch = touch
            startPoint = point
            latestPoint = point
            samples = [(touch.timestamp, point)]
            didBegin = false
            currentScale = 1
            currentVelocity = 0
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first ?? trackedTouch, trackedTouch != nil,
              let point = physicalPoint(of: touch) else { return }
        latestPoint = point
        let time = touch.timestamp
        samples.append((time, point))
        samples.removeAll { time - $0.time > 0.1 }

        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        guard dx < -4, abs(dx) > abs(dy) else { return }

        let travel = -dx
        let width = max(driverWindow?.bounds.width ?? view?.window?.bounds.width ?? 390, 320)
        currentScale = max(0.08, 1 - travel / (width * 0.62))
        if let last = samples.last, let first = samples.first,
           last.time - first.time > 0.008 {
            let v = -(last.point.x - first.point.x) / (last.time - first.time)
            currentVelocity = -(v / (width * 0.62))
        }
        if !didBegin {
            didBegin = true
            state = .began
        } else {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if didBegin {
            state = .ended
        }
        clearTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if didBegin {
            state = .cancelled
        }
        clearTracking()
    }

    override func reset() {
        super.reset()
        didBegin = false
        currentScale = 1
        currentVelocity = 0
    }

    override var scale: CGFloat {
        get { currentScale }
        set { currentScale = newValue }
    }

    override var velocity: CGFloat {
        get { currentVelocity }
    }

    override var numberOfTouches: Int {
        get { trackedTouch != nil ? 2 : 0 }
    }

    override func location(ofTouch touchIndex: Int, in view: UIView?) -> CGPoint {
        guard let driverWindow = driverWindow ?? self.view?.window else {
            return super.location(ofTouch: touchIndex, in: view)
        }
        guard let view, view !== driverWindow else { return latestPoint }
        return driverWindow.convert(latestPoint, to: view)
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let driverWindow = driverWindow ?? self.view?.window else {
            return super.location(in: view)
        }
        guard let view, view !== driverWindow else { return latestPoint }
        return driverWindow.convert(latestPoint, to: view)
    }
}

/// SwiftUI bridge that installs the right-edge driver on the presented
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
            HomeGestureDiagnostics.shared.showIfNeeded(presented: presentedController, window: window)
            if mirror.install(in: window, presentedController: presentedController) { return }
            for item in workItems { item.cancel() }
            workItems.removeAll()
            for delay in [0.05, 0.12, 0.25, 0.5, 0.9, 1.5] {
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
