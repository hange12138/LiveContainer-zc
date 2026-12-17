//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

/// 方案 A（官方驱动，不镜像世界）：
///
/// 系统的 zoom 交互式返回由右侧边缘手势的 target/action 驱动。这里仍然把
/// 系统原来的返回驱动复制到右缘手势上，但**不再翻转窗口 / 主屏 / 壁纸 /
/// 卡片内容**。系统收到镜像后的逻辑坐标（左缘向右拖）后，会按原生 zoom
/// 动画缩小卡片并跟随“逻辑手指”向右移动；我们在系统动效之外给正在呈现的
/// 卡片叠加一个纯水平位移补偿（改 layer.position 或 layer.transform），
/// 把系统向右的位移抵消并改成真实的向左跟手位移。缩放、圆角、纵向跟手、
/// 松手后的原生 zoom 回图标全部由系统动画完成，没有任何自绘动画，也没有
/// 负行列式镜像世界。
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private weak var sourceRecognizer: UIGestureRecognizer?
    private var mirroredRecognizer: RightEdgeOfficialDriverGesture?
    private var observer: GestureDriverObserver?
    private weak var presentedController: UIViewController?

    /// 当前手势期间的位移补偿方式。
    private enum CompensationMode {
        case none
        case presentedTransform   // 系统改 presented.layer.transform，我们改 position
        case presentedPosition    // 系统改 presented 的 position/frame，我们改 transform
        case ancestor             // 系统改祖先容器，我们改 presented.position
    }

    private var mode: CompensationMode = .none
    private var active = false
    private var completed = false
    private weak var cardView: UIView?
    private var restPosition: CGPoint = .zero
    private var restTransform: CATransform3D = CATransform3DIdentity
    private var restBounds: CGRect = .zero
    private var lastCorrection: CGFloat = 0
    /// 在尚未识别系统动效方式时，我们临时改的 position.x 偏移。
    private var appliedPositionOffset: CGFloat = 0
    private var tickTimer: DispatchSourceTimer?
    private var releaseWork: DispatchWorkItem?

    // MARK: Install / remove

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, mirroredRecognizer != nil { return true }
        if window !== installedWindow { remove() }
        guard let source = findNativeDismissGesture(in: window,
                                                     presentedController: presentedController)
        else { return false }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return false }

        let recognizer = RightEdgeOfficialDriverGesture(target: nil, action: nil)
        recognizer.edges = .right
        recognizer.maximumNumberOfTouches = 1
        recognizer.minimumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delegate = source.delegate
        recognizer.mirror = self

        let observer = GestureDriverObserver(mirror: self)
        recognizer.addTarget(observer, action: #selector(GestureDriverObserver.handle(_:)))
        // 先挂观察者：在系统处理第一个事件前记录卡片初始几何。
        for pair in pairs {
            recognizer.addTarget(pair.target, action: pair.action)
        }
        window.addGestureRecognizer(recognizer)

        installedWindow = window
        sourceRecognizer = source
        mirroredRecognizer = recognizer
        self.observer = observer
        self.presentedController = presentedController
        return true
    }

    func remove() {
        stopTimer()
        releaseWork?.cancel()
        releaseWork = nil
        if let mirroredRecognizer {
            installedWindow?.removeGestureRecognizer(mirroredRecognizer)
        }
        mirroredRecognizer = nil
        sourceRecognizer = nil
        observer = nil
        presentedController = nil
        active = false
        if let card = cardView {
            card.layer.removeAnimation(forKey: "homeEdgeCorrection")
        }
        cardView = nil
        mode = .none
        lastCorrection = 0
        installedWindow = nil
    }

    var isInstalled: Bool { mirroredRecognizer != nil }

    // MARK: Gesture lifecycle

    func swipeBegan(_ gesture: UIGestureRecognizer) {
        releaseWork?.cancel()
        releaseWork = nil
        guard let gesture = gesture as? RightEdgeOfficialDriverGesture else { return }
        guard let presented = resolvedPresentedController() else { return }
        let card = presented.viewIfLoaded
        card?.layer.removeAnimation(forKey: "homeEdgeCorrection")
        card?.layer.sublayerTransform = CATransform3DIdentity
        cardView = card
        if let card {
            let model = card.layer
            restPosition = model.position
            restTransform = model.transform
            restBounds = model.bounds
        }
        mode = .none
        lastCorrection = 0
        appliedPositionOffset = 0
        completed = false
        active = true
        startTimer()
    }

    func swipeChanged(_ gesture: UIGestureRecognizer) {
        guard active, let gesture = gesture as? RightEdgeOfficialDriverGesture else { return }
        if !completed { applyCompensation(for: gesture) }
    }

    func swipeEnded(_ gesture: UIGestureRecognizer) {
        guard active else { return }
        active = false
        stopTimer()
        finishCompensation(animated: true)
    }

    private func resolvedPresentedController() -> UIViewController? {
        if let presentedController, presentedController.viewIfLoaded?.window != nil {
            return presentedController
        }
        guard let window = installedWindow else { return nil }
        var current = window.rootViewController
        while let next = current?.presentedViewController {
            current = next
        }
        presentedController = current
        return current
    }

    // MARK: Compensation

    private func startTimer() {
        stopTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.008, repeating: 0.008, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            guard let self, self.active,
                  let gesture = self.mirroredRecognizer,
                  self.cardView != nil else { return }
            self.applyCompensation(for: gesture)
        }
        timer.resume()
        tickTimer = timer
    }

    private func stopTimer() {
        tickTimer?.cancel()
        tickTimer = nil
    }

    /// 系统把物理左滑当成逻辑右拖；系统自己的水平跟手位移约等于
    /// `-physicalDelta`。我们希望卡片最终水平位移等于 `physicalDelta`，
    /// 因此需要补上 `correction = physicalDelta - systemOffset`。
    private func applyCompensation(for gesture: RightEdgeOfficialDriverGesture) {
        guard let card = cardView else { return }
        let physical = gesture.physicalDeltaX
        // 刚开始的极小位移不动，避免系统还没建立转场时改卡片位置。
        guard abs(physical) > 2 || gesture.state == .changed else { return }

        if mode == .none {
            if detectMode(card: card) {
                // 切换补偿方式前，先撤销临时 position 偏移。
                setWithoutAnimation {
                    card.layer.position = restPosition
                }
                appliedPositionOffset = 0
            }
        }

        var correction = lastCorrection
        switch mode {
        case .presentedTransform:
            // 系统的位移在 layer.transform 的 tx 中；不包含我们改的 position。
            let sysTx: CGFloat
            if let pres = card.layer.presentation() {
                sysTx = pres.affineTransform().tx
            } else {
                sysTx = card.layer.affineTransform().tx
            }
            correction = physical - sysTx
            setWithoutAnimation {
                card.layer.position.x = restPosition.x + correction
            }
        case .presentedPosition:
            // 系统改 position/frame；我们改 transform 的平移。
            let sysOffset: CGFloat
            if let pres = card.layer.presentation() {
                sysOffset = pres.position.x - restPosition.x
            } else {
                sysOffset = card.layer.position.x - restPosition.x
            }
            correction = physical - sysOffset
            setWithoutAnimation {
                card.layer.transform = CATransform3DTranslate(restTransform, correction, 0, 0)
            }
        case .ancestor:
            var sysOffset: CGFloat = 0
            var scale: CGFloat = 1
            if let pair = animatedAncestor(of: card) {
                let pres = pair.0.layer.presentation() ?? pair.0.layer
                let aff = pres.affineTransform()
                if abs(aff.tx) > 0.01 || abs(aff.a - 1) > 0.001 {
                    sysOffset = aff.tx
                    scale = max(abs(aff.a), 0.05)
                } else {
                    sysOffset = pres.position.x - pair.1.x
                    if abs(pres.bounds.width) > 1, abs(pair.0.layer.bounds.width) > 1 {
                        scale = max(abs(pres.bounds.width / pair.0.layer.bounds.width), 0.05)
                    }
                }
            } else {
                sysOffset = -physical
            }
            let local = (physical - sysOffset) / scale
            correction = local
            setWithoutAnimation {
                card.layer.position.x = restPosition.x + local
            }
        case .none:
            // 系统尚未被观测到移动；按系统逻辑位移 = -physical 预估。
            let expectedSys = -physical
            correction = physical - expectedSys
            appliedPositionOffset = correction
            setWithoutAnimation {
                card.layer.position.x = restPosition.x + correction
            }
        }
        lastCorrection = correction
    }

    /// 识别系统正在改哪个属性。返回 true 表示确定了新模式（或仍是 none 未确定）。
    @discardableResult
    private func detectMode(card: UIView) -> Bool {
        let model = card.layer
        let pres = model.presentation() ?? model
        let presAff = pres.affineTransform()
        let modelAff = model.affineTransform()
        let transformActive = abs(presAff.tx) > 0.2 || abs(presAff.ty) > 0.2
            || abs(presAff.a - 1) > 0.004 || abs(presAff.d - 1) > 0.004
            || abs(modelAff.tx) > 0.2 || abs(modelAff.ty) > 0.2
            || abs(modelAff.a - 1) > 0.004 || abs(modelAff.d - 1) > 0.004
        if transformActive {
            mode = .presentedTransform
            return true
        }
        // 我们临时改了 position；如果 presentation 的位置与我们写的不一致，
        // 说明系统在动 position/frame。
        let expected = restPosition.x + appliedPositionOffset
        if abs(pres.position.x - expected) > 0.4 || abs(pres.position.y - restPosition.y) > 0.4
            || abs(pres.bounds.width - restBounds.width) > 0.4 {
            mode = .presentedPosition
            return true
        }
        if animatedAncestor(of: card) != nil {
            mode = .ancestor
            return true
        }
        return false
    }

    /// 找第一个正被系统动画的祖先视图（跳过 presented 自己），返回视图及
    /// 它开始前的模型位置。
    private func animatedAncestor(of card: UIView) -> (UIView, CGPoint)? {
        var current = card.superview
        var depth = 0
        while let view = current, !(view is UIWindow), depth < 24 {
            if let pres = view.layer.presentation() {
                let aff = pres.affineTransform()
                if abs(aff.tx) > 0.2 || abs(aff.ty) > 0.2 || abs(aff.a - 1) > 0.004 || abs(aff.d - 1) > 0.004 {
                    return (view, CGPoint(x: pres.position.x, y: pres.position.y))
                }
                if abs(pres.position.x - view.layer.position.x) > 0.2 || abs(pres.position.y - view.layer.position.y) > 0.2 {
                    return (view, CGPoint(x: view.layer.position.x, y: view.layer.position.y))
                }
            }
            current = view.superview
            depth += 1
        }
        return nil
    }

    private func finishCompensation(animated: Bool) {
        guard let card = cardView else { return }
        card.layer.removeAnimation(forKey: "homeEdgeCorrection")
        let duration: CFTimeInterval = 0.34
        let currentPos = card.layer.position
        let currentTransform = card.layer.transform
        let restoringMode = mode

        switch restoringMode {
        case .presentedTransform, .ancestor, .none:
            if abs(currentPos.x - restPosition.x) > 0.01 {
                setWithoutAnimation {
                    card.layer.position = restPosition
                }
                if animated {
                    let anim = CABasicAnimation(keyPath: "position.x")
                    anim.fromValue = currentPos.x
                    anim.toValue = restPosition.x
                    anim.duration = duration
                    anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    card.layer.add(anim, forKey: "homeEdgeCorrection")
                }
            }
        case .presentedPosition:
            if !CATransform3DIsIdentity(currentTransform) || !CATransform3DEqualToTransform(currentTransform, restTransform) {
                setWithoutAnimation {
                    card.layer.transform = restTransform
                }
                if animated {
                    let anim = CABasicAnimation(keyPath: "transform")
                    anim.fromValue = NSValue(caTransform3D: currentTransform)
                    anim.toValue = NSValue(caTransform3D: restTransform)
                    anim.duration = duration
                    anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    card.layer.add(anim, forKey: "homeEdgeCorrection")
                }
            }
        }

        mode = .none
        lastCorrection = 0
        // 等系统回位动画基本走完再清掉引用；如果卡片提前离窗也无妨。
        let work = DispatchWorkItem { [weak self, weak card] in
            card?.layer.removeAnimation(forKey: "homeEdgeCorrection")
            self?.cardView = nil
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func setWithoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: Finding the system dismissal driver

    private func findNativeDismissGesture(in window: UIWindow,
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

/// 观察右缘手势的状态，驱动补偿的起止。
@MainActor
private final class GestureDriverObserver: NSObject {
    weak var mirror: HomeNativeZoomMirror?

    init(mirror: HomeNativeZoomMirror) {
        self.mirror = mirror
    }

    @objc func handle(_ gesture: UIGestureRecognizer) {
        switch gesture.state {
        case .began:
            mirror?.swipeBegan(gesture)
        case .changed:
            mirror?.swipeChanged(gesture)
        case .ended, .cancelled, .failed:
            mirror?.swipeEnded(gesture)
        default:
            break
        }
    }
}

/// 右缘手势：向系统驱动报告“镜像逻辑坐标”（往左滑 => 逻辑正 translation），
/// 同时记录真实物理手指位移供补偿使用。
private final class RightEdgeOfficialDriverGesture: UIScreenEdgePanGestureRecognizer {
    weak var mirror: HomeNativeZoomMirror?
    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    private var samples: [(time: TimeInterval, point: CGPoint)] = []

    var physicalDeltaX: CGFloat { latestPoint.x - startPoint.x }
    var physicalDeltaY: CGFloat { latestPoint.y - startPoint.y }

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    private func physicalPoint(of touch: UITouch) -> CGPoint? {
        guard let window = self.view as? UIWindow else { return nil }
        let inWindow = touch.location(in: window)
        if window.transform.a < 0 {
            return CGPoint(x: window.bounds.width - inWindow.x, y: inWindow.y)
        }
        return inWindow
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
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
            if mirror.install(in: window, presentedController: presentedController) { return }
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
