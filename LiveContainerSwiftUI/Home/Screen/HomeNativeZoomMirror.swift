//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

/// 左右边缘滑动返回，驱动的是系统 zoom 全屏呈现自带的“捏合关闭”交互
/// （`_UITransformGestureRecognizer` / `_UIPinchDismissSubInteraction.handlePinch:`）。
/// 动画、缩小、跟手、松手落回图标全部由系统原生 zoom 转场完成；
/// 这里只负责把边缘单指滑动换算成捏合关闭连续的 scale / velocity / location 输入，
/// 不做任何 layer 位移、缩放补偿、镜像或自写动画。
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private var driver: EdgePinchDismissDriver?
    private weak var nativePinch: UIGestureRecognizer?
    private weak var nativeLeftEdgePan: UIGestureRecognizer?
    /// The mirror installed on a window. The presented screen tears it down as
    /// it goes away so the single-finger edge driver can never linger on the
    /// Home Screen and keep driving the old pinch-dismiss interaction.
    private static weak var active: HomeNativeZoomMirror?

    static func tearDownActive() {
        active?.remove()
    }
    private weak var presentedController: UIViewController?
    private var retries: [DispatchWorkItem] = []
    private var leftPanSuppression: [DispatchWorkItem] = []
    private var isInstalledFlag = false
    private let gestureDelegate = EdgePinchGestureDelegate()

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if HomeEdgeDebug.isEnabled {
            HomeEdgeDebug.shared.ensureVisible()
        }
        if installedWindow === window, isInstalledFlag { return true }
        if window !== installedWindow { remove() }
        Self.active = self
        self.presentedController = presentedController

        // 系统左缘 pan 可能比捏合驱动晚装上，也可能被系统重新启用，
        // 在呈现后的几秒内持续压住它，避免左缘两个手势互相抢导致松手回弹。
        scheduleLeftPanSuppression(in: window)
        // 系统的关闭交互在呈现动画结束后才装上，按多个时间点重试。
        attempt(in: window)
        if isInstalledFlag { return true }
        retries.forEach { $0.cancel() }
        retries.removeAll()
        for delay in [0.2, 0.45, 0.8, 1.2, 1.8, 2.6, 3.6, 5.0] {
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
        guard let source = findPinchDismiss(in: window) else { return }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return }

        // 左缘系统 pan 与我们的左缘触发二选一，避免它抢走左缘手势。
        Self.disableNativeLeftEdgePans(in: window)

        let gesture = EdgePinchDismissDriver(target: nil, action: nil)
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        gesture.delegate = gestureDelegate
        gesture.driverWindow = window
        gesture.systemPinch = source
        nativePinch = source
        for pair in pairs {
            gesture.addTarget(pair.target, action: pair.action)
        }
        gesture.systemTargets = pairs.map { (target: $0.target, action: $0.action) }
        gesture.presentedController = presentedController
        if HomeEdgeDebug.isEnabled {
            for pair in pairs { HomeEdgeDebug.hookDismiss(target: pair.target, action: pair.action) }
        }
        window.addGestureRecognizer(gesture)
        driver = gesture
        installedWindow = window
        isInstalledFlag = true
        Self.active = self

    }

    func remove() {
        retries.forEach { $0.cancel() }
        retries.removeAll()
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        if let driver {
            driver.releaseSystemPinchIfNeeded()
            (driver.view ?? installedWindow)?.removeGestureRecognizer(driver)
        }
        driver = nil
        nativePinch = nil
        nativeLeftEdgePan?.isEnabled = true
        nativeLeftEdgePan = nil
        presentedController = nil
        installedWindow = nil
        isInstalledFlag = false
        if Self.active === self { Self.active = nil }
    }

    var isInstalled: Bool { isInstalledFlag }

    // MARK: 查找系统的关闭驱动

    private static func allRecognizers(in window: UIWindow) -> [UIGestureRecognizer] {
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

    private static func collect(in view: UIView, into result: inout [UIGestureRecognizer]) {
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
    private func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        for recognizer in Self.allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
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
        for recognizer in Self.allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
            if let pinch = recognizer as? UIPinchGestureRecognizer, !Self.targetPairs(of: pinch).isEmpty {
                return pinch
            }
        }
        return nil
    }

    /// 原生左缘关闭 pan：`_UIParallaxTransitionPanGestureRecognizer` → `_UIEdgePanDismissSubInteraction.handlePan:`。
    private static func findNativeLeftEdgePan(in window: UIWindow) -> UIGestureRecognizer? {
        for recognizer in allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
            if let edge = recognizer as? UIScreenEdgePanGestureRecognizer,
               edge.edges.contains(.left),
               !targetPairs(of: edge).isEmpty {
                return edge
            }
            let pairs = targetPairs(of: recognizer)
            let className = NSStringFromClass(type(of: recognizer)).lowercased()
            let matches = pairs.contains { pair in
                let selector = NSStringFromSelector(pair.action).lowercased()
                let targetClass = NSStringFromClass(type(of: pair.target)).lowercased()
                return selector.contains("handlepan")
                    && (targetClass.contains("edgepandismiss") || className.contains("parallaxtransition"))
            }
            if matches { return recognizer }
        }
        return nil
    }

    static func disableNativeLeftEdgePans(in window: UIWindow) {
        if let pan = findNativeLeftEdgePan(in: window) {
            if pan.isEnabled { pan.isEnabled = false }
        }
    }

    private func scheduleLeftPanSuppression(in window: UIWindow) {
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        for delay in [0.15, 0.4, 0.8, 1.3, 2.0, 3.0, 4.5] {
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window else { return }
                if let work { self.leftPanSuppression.removeAll { $0 === work } }
                Self.disableNativeLeftEdgePans(in: window)
            }
            if let work {
                leftPanSuppression.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
    }

    /// 左缘在导航子页面里应优先返回上一页，不抢系统的交互返回。
    static func hasPushedNavigation(in window: UIWindow) -> Bool {
        var result = false
        func visit(_ vc: UIViewController?) {
            guard !result, let vc else { return }
            if let nav = vc as? UINavigationController {
                if nav.viewControllers.count > 1 { result = true; return }
                for child in nav.viewControllers { visit(child) }
            }
            if let presented = vc.presentedViewController { visit(presented) }
            for child in vc.children { visit(child) }
        }
        visit(window.rootViewController)
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows where w !== window {
                visit(w.rootViewController)
            }
        }
        return result
    }

    // MARK: target/action 读取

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

/// 左右边缘单指滑动，伪装成系统的“捏合缩小”：scale 从 1 递减、
/// velocity 为负、中心点就是手指真实位置。它把系统的 `handlePinch:` 当作
/// 自己的 target，所以缩放、跟手、松手回图标全部由系统原生 zoom 关闭交互完成。
private final class EdgePinchDismissDriver: UIPinchGestureRecognizer {
    private enum Edge { case left, right }
    weak var driverWindow: UIWindow?
    /// The system zoom-dismiss recognizer this driver feeds when a single
    /// finger swipes in from an edge. While our edge swipe owns the gesture
    /// it is paused, so a second finger landing later (a pinch started from an
    /// edge) cannot also drive the same interaction and leave an enlarged
    /// ghost layer.
    weak var systemPinch: UIGestureRecognizer?
    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    /// The point reported to the native pinch-dismiss interaction while the
    /// edge swipe is driving it: the far side of the screen from the edge
    /// being pulled from, so the whole screen shrinks toward the direction
    /// the finger is travelling (left→right swipe shrinks and drifts right,
    /// right→left shrinks and drifts left) instead of collapsing around the
    /// finger/center. Not all the way at the opposite edge: pinning the very
    /// edge kept that side from shrinking at all, so 0.78 leaves it moving a
    /// little too while the near side leads.
    private var reportedPoint: CGPoint = .zero
    /// Pivot the shrink slightly in from the leading edge so the fitted
    /// translation keeps the whole screen inside all the way across while
    /// still leaving room to move the pinch centroid inward on release,
    /// matching the release displacement the native interaction reads as
    /// commit progress.
    private func dragAnchorX(for edge: Edge, width: CGFloat) -> CGFloat {
        edge == .left ? width * 0.25 : width * 0.75
    }
    /// Pivot at release: moved 0.25 screen-widths inward from the drag anchor.
    private func releaseAnchorX(for edge: Edge, width: CGFloat) -> CGFloat {
        edge == .left ? 0 : width
    }
    private var hasLocation = false
    private var startTimestamp: TimeInterval = 0
    private var startEdge: Edge?
    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var currentScale: CGFloat = 1
    private var currentVelocity: CGFloat = 0
    private var hasBegun = false
    private var currentTranslation: CGPoint = .zero
    /// The native pinch-dismiss targets, also called directly with one last
    /// changed update when a short swipe is released so their cached progress
    /// sees the commit values before the ended event.
    var systemTargets: [(target: AnyObject, action: Selector)] = []
    /// The screen the native zoom transition is presenting, used only by the
    /// diagnostic fallback dismiss.
    weak var presentedController: UIViewController?

    private var window: UIWindow? { driverWindow ?? (view as? UIWindow) ?? view?.window }

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    func releaseSystemPinchIfNeeded() {}

    /// 尚未开始驱动系统关闭交互时悄悄放弃跟踪（例如第二根手指落下，这是
    /// 真正的双指捏合）。绝不能把 state 设成 .cancelled：那会通知系统
    /// `_UIPinchDismissSubInteraction` 取消并瞬间跳回 1.0，造成画面闪一下。
    private func abandonBeforeDriving() {
        clearTracking()
        startEdge = nil
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        if state == .possible { state = .failed }
    }

    private func point(of touch: UITouch) -> CGPoint? {
        guard let window else { return nil }
        return touch.location(in: window)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // 真正的双指捏合必须交给系统自己的捏合识别器：只要已经跟踪了一根手指，
        // 或同时落下的手指不止一根，就立刻放弃跟踪，绝不和原生双指捏合同时去驱动
        // handlePinch:，否则会抢走系统捏合、导致界面不跟手甚至跳向错误位置。
        guard let touch = touches.first, let window, let point = point(of: touch) else { return }
        if trackedTouch != nil {
            // 已经在跟踪边缘单指滑动：如果已经开始驱动系统交互，就继续
            // 跟第一根手指（额外手指忽略，绝不能 cancel 让画面跳回）；
            // 还没开始时来了第二根手指，说明是双指捏合，悄悄让给系统。
            if !hasBegun { abandonBeforeDriving() }
            return
        }
        latestPoint = point
        reportedPoint = point
        hasLocation = true
        if touches.count > 1 || (event.allTouches?.count ?? 0) > 1 {
            abandonBeforeDriving()
            return
        }
        if let systemPinch, systemPinch.numberOfTouches > 1
            || systemPinch.state == .began || systemPinch.state == .changed {
            abandonBeforeDriving()
            return
        }
        // 不调用 super：单指捏合会被系统判失败，这里自己驱动状态。
        let width = window.bounds.width
        let edgeWidth: CGFloat = 34
        if point.x <= edgeWidth {
            if HomeNativeZoomMirror.hasPushedNavigation(in: window) { return }
            // 左缘手指刚落下就再压一次系统左缘 pan，防止它晚到抢手势。
            HomeNativeZoomMirror.disableNativeLeftEdgePans(in: window)
            startEdge = .left
        } else if point.x >= width - edgeWidth {
            startEdge = .right
        } else {
            return
        }
        trackedTouch = touch
        startPoint = point
        startTimestamp = touch.timestamp
        let startWidth = max(window.bounds.width, 320)
        let anchorX = dragAnchorX(for: startEdge ?? .left, width: startWidth)
        reportedPoint = CGPoint(x: anchorX, y: point.y)
        samples = [(touch.timestamp, point)]
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        // 只跟着开始跟踪的那根手指，别的手指移动一律忽略。
        guard let touch = touches.first(where: { $0 === trackedTouch }),
              let point = point(of: touch), let window, let edge = startEdge else { return }
        latestPoint = point
        let time = touch.timestamp
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let width = max(window.bounds.width, 320)
        let height = max(window.bounds.height, 320)
        let anchorX = dragAnchorX(for: edge, width: width)
        // Vertical following is carried by translation (the native zoom
        // negates its y); keep the centroid steady at the touch-down y.
        reportedPoint = CGPoint(x: anchorX, y: startPoint.y)

        let isHorizontal: Bool
        switch edge {
        case .right:
            isHorizontal = dx < -3 && abs(dx) > abs(dy) * 0.8
        case .left:
            isHorizontal = dx > 3 && abs(dx) > abs(dy) * 0.8
        }
        if !isHorizontal {
            if hasBegun {
                // Keep following vertical finger motion, and keep the fitted
                // translation so the screen never leaves the display.
                currentTranslation = fittedTranslation(dx: dx, dy: dy,
                                                       scale: currentScale,
                                                       anchorX: anchorX, anchorY: startPoint.y,
                                                       width: width, height: height)
                publishDebugState()
            } else {
                currentTranslation = CGPoint(x: dx, y: dy)
            }
            return
        }

        if !hasBegun {
            // 还没开始驱动系统前，如果第二根手指也在场就是双指捏合，安静放弃。
            if (event.allTouches?.count ?? 0) > 1 {
                abandonBeforeDriving()
                return
            }
            if let systemPinch, systemPinch.numberOfTouches > 1
                || systemPinch.state == .began || systemPinch.state == .changed {
                abandonBeforeDriving()
                return
            }
            // 边缘按住至少 45ms（或已明显横滑）才接管：双指捏合的第二根
            // 手指几乎总是 20–40ms 内落下的，这样永远不会先启动再被抢走
            // 造成系统关闭交互跳一下。
            let travelNow = abs(dx)
            if time - startTimestamp < 0.045 && travelNow < 16 {
                currentTranslation = CGPoint(x: dx, y: dy)
                return
            }
        }

        samples.append((time, point))
        samples.removeAll { time - $0.time > 0.1 }

        let travel = abs(dx)
        // Constant, modest shrink: the screen follows the finger through the
        // translation, and the pivot adds a steady fraction of opposite-side
        // drift for the whole swipe.
        let shrinkPerWidth: CGFloat = 1.0
        currentScale = max(0.22, 1 - travel / width * shrinkPerWidth)
        // The system applies the shrink around the pivot and then adds the
        // translation. Left unbounded, translation + pivot push the whole
        // screen off the display halfway through a long swipe, which also
        // made the release bounce. Fit the translation to the remaining room
        // so even the smallest style stays wholly on screen, pinned near the
        // far side, while still following the finger as far as it can.
        currentTranslation = fittedTranslation(dx: dx, dy: dy,
                                               scale: currentScale,
                                               anchorX: anchorX, anchorY: reportedPoint.y,
                                               width: width, height: height)
        if let last = samples.last, let first = samples.first, last.time - first.time > 0.008 {
            // Signed by the swipe direction so pulling back toward the edge
            // reports opening velocity and can cancel the dismissal.
            let deltaX = last.point.x - first.point.x
            let outward = edge == .left ? deltaX : -deltaX
            let speed = outward / (last.time - first.time)
            currentVelocity = -(speed / width) * shrinkPerWidth
        }
        publishDebugState()
        if !hasBegun {
            hasBegun = true
            if state == .possible { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    /// Translation that keeps the scaled screen inside the display with a
    /// small margin. Horizontal translation is in window space; the native
    /// zoom negates translation.y, so y is emitted as the negated finger
    /// offset and clamped by where the scaled screen would actually land.
    private func fittedTranslation(dx: CGFloat, dy: CGFloat, scale: CGFloat,
                                   anchorX: CGFloat, anchorY: CGFloat,
                                   width: CGFloat, height: CGFloat) -> CGPoint {
        let marginX = width * 0.02
        let minX = marginX - anchorX * (1 - scale)
        let maxX = (width - anchorX) * (1 - scale) - marginX
        let x = minX <= maxX ? min(max(dx, minX), maxX) : (minX + maxX) / 2

        let scaledHalf = height * scale / 2
        // Scaled-center with zero translation, then negated by the native zoom.
        let center0 = anchorY * (1 - scale) + scaledHalf
        // No inner margin: the only real requirement is that the card stays
        // wholly on screen, and a margin shrank the usable range to nothing
        // while the screen is still nearly full size (3.8.88.18 then pinned y
        // at 0 and the card stopped following the finger at all).
        let minT = center0 + scaledHalf - height
        let maxT = center0 - scaledHalf
        let wanted = -dy
        let y: CGFloat
        if minT <= maxT {
            y = min(max(wanted, minT), maxT)
        } else {
            y = wanted * 0.5
        }
        return CGPoint(x: x, y: y)
    }

    private func publishDebugState() {
        guard HomeEdgeDebug.isEnabled else { return }
        HomeEdgeDebug.shared.driverLine = String(
            format: "s %.3f t(%.0f,%.0f) c(%.0f,%.0f) v %.2f",
            currentScale, currentTranslation.x, currentTranslation.y,
            reportedPoint.x, reportedPoint.y, currentVelocity
        )
    }

    /// 用户要的是"滑一点松手就收起"，而系统捏合关闭的完成判定至今没有被
    /// 摸清（12 版能收、13–18 全回弹）。诊断包先按参数提交一次，若系统在
    /// 250ms 内没有自己收，就直接对它正在呈现的控制器发起 dismiss —— 走的
    /// 仍是 zoom 转场，不是自写动画。
    private func scheduleFallbackDismiss() {
        guard let target = presentedController else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if target.presentingViewController != nil || target.view.window != nil {
                HomeEdgeDebug.shared.markFallback()
                target.dismiss(animated: true)
            } else {
                HomeEdgeDebug.shared.markNativeClosed()
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        // A finger we never tracked (e.g. a second finger during an already
        // committed edge swipe) lifting must not finish the gesture.
        guard let touch = touches.first(where: { $0 === trackedTouch }) else { return }
        if let point = point(of: touch) {
            latestPoint = point
        }
        if hasBegun, state == .began || state == .changed {
            // 右缘单指滑动比左缘更常遇到短距离松手：系统捏合关闭的完成判定
            // 绑在捏合中心点离开起点的位移上（3.8.88.12 能收起就是因为松手把
            // 中心点移到了手指处，而后续版本把中心点固定在边缘，所以无论怎么
            // 改 scale / translation 都回弹）。松手时把中心点推进到屏幕中部，
            // 同时按新支点重算位移，让缩放后的界面仍钉在原来的屏幕范围内——
            // 视觉位置完全不变，但系统能读到已经越过完成阈值的中心点位移。
            if let window, let edge = startEdge {
                let width = max(window.bounds.width, 320)
                let height = max(window.bounds.height, 320)
                let travel = abs(latestPoint.x - startPoint.x)
                let commitTravel = max(8, width * 0.02)
                let outward: CGFloat = edge == .left ? 1 : -1
                let baseAnchorX = dragAnchorX(for: edge, width: width)
                if travel >= commitTravel {
                    // The native dismiss interaction judges completion from
                    // how far the pinch centroid moved on release (3.8.88.12
                    // finished because its centroid jumped inward to the
                    // finger, while all fixed-centroid releases bounced).
                    // Move the centroid 0.25 screen-widths inward and refit
                    // horizontal translation to the new pivot, which keeps
                    // the scaled screen pinned at the same in-screen bounds.
                    let releaseX = releaseAnchorX(for: edge, width: width)
                    currentTranslation = fittedTranslation(
                        dx: outward * width,
                        dy: latestPoint.y - startPoint.y,
                        scale: currentScale,
                        anchorX: releaseX,
                        anchorY: startPoint.y,
                        width: width,
                        height: height
                    )
                    reportedPoint = CGPoint(x: releaseX, y: startPoint.y)
                    currentVelocity = min(currentVelocity, -8.0)
                    // Deliver one changed update with the release centroid
                    // and values while the state is still `.changed`, then end.
                    for pair in systemTargets {
                        (pair.target as? NSObject)?.perform(pair.action, with: self)
                    }
                    publishDebugState()
                    scheduleFallbackDismiss()
                } else {
                    reportedPoint = CGPoint(x: baseAnchorX, y: startPoint.y)
                }
            } else {
                reportedPoint = latestPoint
            }
            state = .ended
        }
        clearTracking()
        releaseSystemPinchIfNeeded()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if hasBegun, state == .began || state == .changed {
            state = .cancelled
        }
        clearTracking()
        releaseSystemPinchIfNeeded()
    }

    override func reset() {
        super.reset()
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        startEdge = nil
        releaseSystemPinchIfNeeded()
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
        // 和 3.8.88 一样：只要收到过触摸，结束时也持续返回最后的手指位置。
        // 松手后系统收尾动画仍会读取这个位置来决定图标落点，结束后清掉
        // 就会退回 super（0,0 左上角），让缩回图标的动画变得很别扭。
        guard hasLocation, let window else { return super.location(ofTouch: touchIndex, in: view) }
        guard let view, view !== window else { return reportedPoint }
        return window.convert(reportedPoint, to: view)
    }

    override func location(in view: UIView?) -> CGPoint {
        guard hasLocation, let window else { return super.location(in: view) }
        guard let view, view !== window else { return reportedPoint }
        return window.convert(reportedPoint, to: view)
    }
}

/// 允许边缘驱动与滚动/导航等其它识别器同时识别，避免手势途中被抢而取消回弹；
/// 但绝不允许它和系统真正的双指捏合关闭识别器同时驱动同一个 zoom 关闭交互
/// （两者同时驱动会让缩放互相叠加，出现放大虚影）。边缘单指一旦开始驱动，
/// 后落下的第二根手指不会再唤醒系统捏合，松手时也不会触发系统取消回弹。
private final class EdgePinchGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if let driver = gestureRecognizer as? EdgePinchDismissDriver,
           let systemPinch = driver.systemPinch, systemPinch === otherGestureRecognizer {
            return false
        }
        if let driver = otherGestureRecognizer as? EdgePinchDismissDriver,
           let systemPinch = driver.systemPinch, systemPinch === gestureRecognizer {
            return false
        }
        return true
    }
}

/// SwiftUI bridge that installs the edge driver on the presented
/// Settings/Sources screen.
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
