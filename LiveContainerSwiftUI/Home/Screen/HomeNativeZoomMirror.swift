//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

/// Mirrors the system's leading-edge interactive zoom dismissal onto the
/// trailing edge, without touching the original gesture.
///
/// The screen opened by SwiftUI's zoom transition is closed by a system pan
/// recogniser whose handler expects a left-to-right drag. We look up that
/// recogniser, copy its target/action pairs onto a `UIScreenEdgePanGestureRecognizer`
/// configured for the right edge, and present mirrored translation/velocity to
/// the system handler while leaving the touch location physical. The handler
/// therefore sees positive inward progress for a leftward swipe, while the
/// screen's follow-finger position moves left with the finger instead of
/// mirroring the left edge's rightward slide. The original left-edge recogniser
/// stays completely untouched.
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    private weak var sourceRecognizer: UIGestureRecognizer?
    private var mirroredRecognizer: UIScreenEdgePanGestureRecognizer?

    /// Installs the mirrored recogniser if the system's leading-edge zoom
    /// gesture can be found. Returns true when a native mirror is in place.
    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, mirroredRecognizer != nil { return true }
        guard let source = findNativeLeadingGesture(in: window,
                                                     presentedController: presentedController)
        else { return false }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return false }

        let mirrored = MirroredRightEdgePanGestureRecognizer(target: nil, action: nil)
        mirrored.edges = .right
        mirrored.maximumNumberOfTouches = 1
        mirrored.minimumNumberOfTouches = 1
        mirrored.cancelsTouchesInView = false
        mirrored.delaysTouchesBegan = false
        mirrored.delegate = source.delegate
        for pair in pairs {
            mirrored.addTarget(pair.target, action: pair.action)
        }
        // The source recogniser is left untouched; this is a copy of its
        // target/action pairs on a mirrored right-edge recogniser.
        window.addGestureRecognizer(mirrored)
        installedWindow = window
        sourceRecognizer = source
        mirroredRecognizer = mirrored
        return true
    }

    /// Removes the mirrored recogniser. The original system recogniser was
    /// never modified.
    func remove() {
        if let mirroredRecognizer {
            installedWindow?.removeGestureRecognizer(mirroredRecognizer)
        }
        mirroredRecognizer = nil
        sourceRecognizer = nil
        installedWindow = nil
    }

    var isInstalled: Bool { mirroredRecognizer != nil }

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

/// A right-edge pan that reports mirrored coordinates to the system's
/// leading-edge zoom handler: physical leftward movement becomes positive
/// translation.x, and positions are reflected around the window's width.
private final class MirroredRightEdgePanGestureRecognizer: UIScreenEdgePanGestureRecognizer {
    override func translation(in view: UIView?) -> CGPoint {
        var value = super.translation(in: view)
        value.x = -value.x
        return value
    }

    override func velocity(in view: UIView?) -> CGPoint {
        var value = super.velocity(in: view)
        value.x = -value.x
        return value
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
