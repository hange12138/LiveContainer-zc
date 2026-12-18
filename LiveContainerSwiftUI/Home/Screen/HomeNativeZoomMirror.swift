//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

/// 方案 A（纯系统驱动）——捏合关闭驱动版。
///
/// 诊断面板确认了系统 zoom 全屏呈现自带的三个关闭驱动：
///   _UIParallaxTransitionPanGestureRecognizer（edges = .left）→ _UIEdgePanDismissSubInteraction.handlePan:
///   UISwipeDownDismissGestureRecognizer → _UISwipeDownDismissSubInteraction.handlePan:
///   UIPinchGestureRecognizer / UITransformGestureRecognizer → _UIPinchDismissSubInteraction.handlePinch:
/// 左缘边缘驱动的 progress 绑定在 translation.x 的正负号上，从右缘喂负值只会放大
/// 并回弹，所以右缘借用的是**捏合关闭驱动**：它只认 scale / velocity / 中心点，
/// 没有左右方向语义。右缘单指左滑换算成 scale 从 1 减小，中心点就是手指真实位置，
/// 于是系统自己把卡片缩小、跟随手指向左、松手飞回图标——没有任何自写动画、
/// 没有镜像、没有坐标取反、没有位移补偿。

/// 临时调试 HUD：显示驱动是否安装、系统 handlePinch: 实际读到的 scale/velocity。
@MainActor
final class HomeEdgeDebugHUD {
    static let shared = HomeEdgeDebugHUD()
    private var window: UIWindow?
    private let label = UILabel()
    private var pending: String = ""
    private var scheduled = false

    func show(_ text: String) {
        pending = text
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.render(self.pending)
        }
    }

    private func render(_ text: String) {
        if window == nil { setUp() }
        label.text = text
        label.sizeToFit()
        let size = label.bounds.size
        let y: CGFloat = 64
        label.frame = CGRect(x: 8, y: y, width: min(max(size.width + 12, 190), 360), height: max(size.height + 8, 48))
    }

    private func setUp() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 30
        w.backgroundColor = .clear
        w.isUserInteractionEnabled = false
        let vc = UIViewController()
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled = false
        w.rootViewController = vc
        label.numberOfLines = 0
        label.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.82)
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        label.isUserInteractionEnabled = false
        vc.view.addSubview(label)
        w.isHidden = false
        self.window = w
    }
}

@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private var driver: RightEdgePinchDriver?
    private weak var presentedController: UIViewController?
    private var retries: [DispatchWorkItem] = []
    private var isInstalledFlag = false
    private static var hookedMethods = Set<String>()

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, isInstalledFlag { return true }
        if window !== installedWindow { remove() }
        self.presentedController = presentedController

        // 系统的关闭交互在呈现动画结束后才装上，按多个时间点重试。
        attempt(in: window)
        if isInstalledFlag { return true }
        retries.forEach { $0.cancel() }
        retries.removeAll()
        for delay in [0.2, 0.45, 0.8, 1.2, 1.8, 2.6, 3.6] {
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window else { return }
                if let work { self.retries.removeAll { $0 === work } }
                guard !self.isInstalledFlag else { return }
                self.attempt(in: window)
            }
            if let work {
                retries.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
        return isInstalledFlag
    }

    private func attempt(in window: UIWindow) {
        guard !isInstalledFlag else { return }
        guard let source = findPinchDismiss(in: window) else {
            HomeEdgeDebugHUD.shared.show("WAITING PINCH\nwindow=\(Int(window.bounds.width))")
            return
        }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else {
            HomeEdgeDebugHUD.shared.show("PINCH FOUND NO TARGET\n\(type(of: source))")
            return
        }
        let gesture = RightEdgePinchDriver(target: nil, action: nil)
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        gesture.driverWindow = window
        for pair in pairs {
            gesture.addTarget(pair.target, action: pair.action)
            Self.hookPinchHandler(target: pair.target, action: pair.action)
        }
        window.addGestureRecognizer(gesture)
        driver = gesture
        installedWindow = window
        isInstalledFlag = true
        let targetName = pairs.first.map { NSStringFromClass(type(of: $0.target)) } ?? "nil"
        let selName = pairs.first.map { NSStringFromSelector($0.action) } ?? "nil"
        HomeEdgeDebugHUD.shared.show("INSTALLED PINCH\nrec=\(type(of: source))\ntarget=\(targetName)\nsel=\(selName)")
    }

    func remove() {
        retries.forEach { $0.cancel() }
        retries.removeAll()
        if let driver { driver.view?.removeGestureRecognizer(driver) }
        driver = nil
        presentedController = nil
        installedWindow = nil
        isInstalledFlag = false
    }

    var isInstalled: Bool { isInstalledFlag }

    // MARK: 查找系统的关闭驱动

    private func allRecognizers(in window: UIWindow) -> [UIGestureRecognizer] {
        var roots: [UIView] = [window]
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for candidate in windowScene.windows where !roots.contains(where: { $0 === candidate }) {
                roots.append(candidate)
            }
        }
        var result: [UIGestureRecognizer] = []
        for root in roots {
            collect(in: root, into: &result)
        }
        return result
    }

    private func collect(in view: UIView, into result: inout [UIGestureRecognizer]) {
        if let recognizers = view.gestureRecognizers {
            for recognizer in recognizers where !result.contains(where: { $0 === recognizer }) {
                result.append(recognizer)
            }
        }
        for subview in view.subviews {
            collect(in: subview, into: &result)
        }
    }

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    /// 注意它不是公开的 UIPinchGestureRecognizer，不能按类型过滤，要按 target/selector 找。
    private func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        for recognizer in allRecognizers(in: window) where !(recognizer is RightEdgePinchDriver) {
            let pairs = Self.targetPairs(of: recognizer)
            let className = NSStringFromClass(type(of: recognizer)).lowercased()
            let matches = pairs.contains { pair in
                let selector = NSStringFromSelector(pair.action).lowercased()
                let targetClass = NSStringFromClass(type(of: pair.target)).lowercased()
                return selector.contains("pinch")
                    || targetClass.contains("pinchdismiss")
                    || className.contains("transformgesturerecognizer")
            }
            if matches { return recognizer }
        }
        // 其次：任何支持 pinch 的公开识别器
        for recognizer in allRecognizers(in: window) where !(recognizer is RightEdgePinchDriver) {
            if let pinch = recognizer as? UIPinchGestureRecognizer, !Self.targetPairs(of: pinch).isEmpty {
                return pinch
            }
        }
        return nil
    }

    /// 左缘关闭驱动：`_UIParallaxTransitionPanGestureRecognizer` / edges = .left。
    private func findEdgePanDismiss(in window: UIWindow) -> UIScreenEdgePanGestureRecognizer? {
        for recognizer in allRecognizers(in: window) {
            guard let edge = recognizer as? UIScreenEdgePanGestureRecognizer,
                  !(edge is RightEdgePinchDriver) else { continue }
            guard edge.edges.contains(.left), !Self.targetPairs(of: edge).isEmpty else { continue }
            return edge
        }
        return nil
    }

    // MARK: target/action 读取

    /// 临时：hook 系统的 handlePinch:，把系统实际读到的 scale/velocity/state 显示在 HUD。
    private static func hookPinchHandler(target: AnyObject, action: Selector) {
        let cls: AnyClass = object_getClass(target) ?? type(of: target)
        let key = "\(NSStringFromClass(cls))-\(NSStringFromSelector(action))"
        guard !hookedMethods.contains(key),
              let method = class_getInstanceMethod(cls, action) else { return }
        hookedMethods.insert(key)
        let original = method_getImplementation(method)
        typealias OriginalFn = @convention(c) (AnyObject, Selector, UIPinchGestureRecognizer) -> Void
        let originalFn = unsafeBitCast(original, to: OriginalFn.self)
        let block: @convention(block) (AnyObject, UIPinchGestureRecognizer) -> Void = { object, gesture in
            let scale = gesture.scale
            let velocity = gesture.velocity
            let state = gesture.state.rawValue
            let touches = gesture.numberOfTouches
            let loc = gesture.location(in: nil)
            let text = "HOOK handlePinch\nscale=\(String(format: "%.3f", scale))\nvel=\(String(format: "%.3f", velocity))\nstate=\(state) touches=\(touches)\nloc=\(Int(loc.x)),\(Int(loc.y))"
            if Thread.isMainThread {
                HomeEdgeDebugHUD.shared.show(text)
            } else {
                DispatchQueue.main.async { HomeEdgeDebugHUD.shared.show(text) }
            }
            originalFn(object, action, gesture)
        }
        let imp = imp_implementationWithBlock(block)
        method_setImplementation(method, imp)
    }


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

/// 右缘单指左滑，伪装成系统的“捏合缩小”：scale 从 1 递减、velocity 为负、
/// 中心点就是手指的真实位置。它把系统的 `handlePinch:` 当作自己的 target，
/// 所以缩放、跟手、松手回图标全部由系统原生 zoom 关闭交互完成。
private final class RightEdgePinchDriver: UIPinchGestureRecognizer {
    weak var driverWindow: UIWindow?
    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var currentScale: CGFloat = 1
    private var currentVelocity: CGFloat = 0
    private var hasBegun = false
    private var currentTranslation: CGPoint = .zero

    private var window: UIWindow? { driverWindow ?? (view as? UIWindow) ?? view?.window }

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    private func point(of touch: UITouch) -> CGPoint? {
        guard let window else { return nil }
        return touch.location(in: window)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // 不调用 super：单指捏合会被系统判失败，这里自己驱动状态。
        guard let touch = touches.first, let window, let point = point(of: touch) else { return }
        guard point.x >= window.bounds.width - 34 else { return }
        trackedTouch = touch
        startPoint = point
        latestPoint = point
        samples = [(touch.timestamp, point)]
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        HomeEdgeDebugHUD.shared.show("DRIVER began x=\(Int(point.x)) width=\(Int(window.bounds.width))")
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first ?? trackedTouch, trackedTouch != nil,
              let point = point(of: touch), let window else { return }
        latestPoint = point
        let time = touch.timestamp
        samples.append((time, point))
        samples.removeAll { time - $0.time > 0.1 }

        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        currentTranslation = CGPoint(x: dx, y: dy)
        guard dx < -3, abs(dx) > abs(dy) * 0.8 else { return }

        let width = max(window.bounds.width, 320)
        let travel = -dx
        let span = width * 0.55
        currentScale = max(0.02, 1 - travel / span)
        if let last = samples.last, let first = samples.first, last.time - first.time > 0.008 {
            let speed = -(last.point.x - first.point.x) / (last.time - first.time)
            currentVelocity = -(speed / span)
        }
        if !hasBegun {
            hasBegun = true
            if state == .possible { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
        HomeEdgeDebugHUD.shared.show("DRIVER move\ndx=\(Int(dx)) scale=\(String(format: "%.3f", currentScale))\nvel=\(String(format: "%.3f", currentVelocity))")
        if !hasBegun {
            hasBegun = true
            if state == .possible { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if hasBegun, state == .began || state == .changed {
            state = .ended
        }
        HomeEdgeDebugHUD.shared.show("DRIVER ended began=\(hasBegun) state=\(state.rawValue)")
        clearTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if hasBegun, state == .began || state == .changed {
            state = .cancelled
        }
        clearTracking()
    }

    override func reset() {
        super.reset()
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
    }

    override var scale: CGFloat {
        get { currentScale }
        set { currentScale = newValue }
    }

    // `_UITransformGestureRecognizer` 的 handlePinch: 会读取 translation / rotation
    // 等组合手势属性；补上这些 selector，避免 unrecognized selector 崩溃。
    @objc var translation: CGPoint {
        get { currentTranslation }
        set { currentTranslation = newValue }
    }

    @objc func translationInView(_ view: UIView?) -> CGPoint {
        currentTranslation
    }

    @objc func setTranslation(_ translation: CGPoint, in view: UIView?) {
        currentTranslation = translation
    }

    @objc var rotation: CGFloat {
        get { 0 }
        set { _ = newValue }
    }

    @objc func velocityInView(_ view: UIView?) -> CGPoint {
        CGPoint(x: currentVelocity * 300, y: 0)
    }

    override var velocity: CGFloat {
        get { currentVelocity }
    }

    override var numberOfTouches: Int {
        get { trackedTouch != nil ? 2 : 0 }
    }

    override func location(ofTouch touchIndex: Int, in view: UIView?) -> CGPoint {
        guard let window else { return super.location(ofTouch: touchIndex, in: view) }
        guard let view, view !== window else { return latestPoint }
        return window.convert(latestPoint, to: view)
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let window else { return super.location(in: view) }
        guard let view, view !== window else { return latestPoint }
        return window.convert(latestPoint, to: view)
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

        func install(on window: UIWindow, presentedController: UIViewController?) {
            guard enabled else { return }
            _ = mirror.install(in: window, presentedController: presentedController)
        }

        func remove() {
            mirror.remove()
        }
    }
}
