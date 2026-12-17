//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

/// 方案 A（纯系统驱动，零镜像、零坐标取反、零位移补偿）：
///
/// SwiftUI 的 `.zoom` 全屏呈现自带系统交互关闭驱动（左缘屏幕边缘手势、下滑
/// 手势都由它驱动）。zc 原版没有任何手势代码也是靠它。这里只把系统那个
/// 关闭识别器的 target/action 原样复制到右缘 `UIScreenEdgePanGestureRecognizer`
/// （edges = .right）上，并把真实的物理手势值（右缘往左滑是负的 translation.x）
/// 直接交给系统，让系统驱动自己决定缩放、跟手方向和松手回图标。
/// 左缘原识别器不改动；不翻转窗口/主屏/壁纸/卡片，也不做任何自写补偿。
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private weak var sourceRecognizer: UIGestureRecognizer?
    private var rightRecognizer: UIScreenEdgePanGestureRecognizer?
    private weak var presentedController: UIViewController?

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, rightRecognizer != nil { return true }
        if window !== installedWindow { remove() }
        guard let source = findNativeDismissGesture(in: window,
                                                     presentedController: presentedController)
        else { return false }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return false }

        let recognizer = UIScreenEdgePanGestureRecognizer(target: nil, action: nil)
        recognizer.edges = .right
        recognizer.maximumNumberOfTouches = 1
        recognizer.minimumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delegate = source.delegate
        for pair in pairs {
            recognizer.addTarget(pair.target, action: pair.action)
        }
        window.addGestureRecognizer(recognizer)

        installedWindow = window
        sourceRecognizer = source
        rightRecognizer = recognizer
        self.presentedController = presentedController
        return true
    }

    func remove() {
        if let rightRecognizer {
            installedWindow?.removeGestureRecognizer(rightRecognizer)
        }
        rightRecognizer = nil
        sourceRecognizer = nil
        presentedController = nil
        installedWindow = nil
    }

    var isInstalled: Bool { rightRecognizer != nil }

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
