//
//  HomeEdgeDebug.swift
//  LiveContainerSwiftUI
//
//  临时诊断层（发布前必须整体删除）：把系统捏合关闭交互在边缘手势期间的
//  实时读数直接画在屏幕上，用来确定"松手回弹"和"纵向反向"到底由哪个量
//  决定，而不是继续靠猜改参数。
//

import ObjectiveC
import SwiftUI
import UIKit

@MainActor
final class HomeEdgeDebug {
    /// 诊断开关。设为 false 等同于关闭（但代码仍会编进包里，发布版要删文件）。
    static let isEnabled = true

    static let shared = HomeEdgeDebug()

    private var window: UIWindow?
    private let label = UILabel()
    private var lastFlush: CFTimeInterval = 0
    private var resultLine = "res hungry"

    /// 驱动自身当前提交给系统的值，由 EdgePinchDismissDriver 写入。
    var driverLine = ""

    private init() {}

    func ensureVisible() {
        guard Self.isEnabled, window == nil else { return }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        let hud = UIWindow(windowScene: scene)
        hud.frame = scene.coordinateSpace.bounds
        hud.windowLevel = .alert + 1
        hud.isUserInteractionEnabled = false
        hud.backgroundColor = .clear
        let host = UIViewController()
        host.view.backgroundColor = .clear
        label.numberOfLines = 0
        label.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        label.textColor = .systemYellow
        label.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        label.frame = CGRect(x: 0, y: 54, width: hud.frame.width, height: 200)
        label.autoresizingMask = [.flexibleWidth]
        label.text = "EDGE DEBUG ready"
        host.view.addSubview(label)
        hud.rootViewController = host
        hud.isHidden = false
        window = hud
    }

    func setResult(_ text: String) {
        guard Self.isEnabled else { return }
        resultLine = text
    }

    /// 每帧都会调用，内部节流，避免手势期间掉帧。
    func record(gesture: UIGestureRecognizer, target: AnyObject) {
        guard Self.isEnabled else { return }
        let now = CACurrentMediaTime()
        guard now - lastFlush >= 0.04 else { return }
        lastFlush = now
        ensureVisible()

        let view = gesture.view
        let inView = gesture.location(in: view)
        let inWindow = view.map { gesture.location(in: $0.window) } ?? inView
        // 被探针拦下的是系统自己的 `_UITransformGestureRecognizer`，它既不是
        // UIPinchGestureRecognizer 也不一定是 UIPanGestureRecognizer，所以
        // 这些量都按选择器读，读不到就记成 -1。
        let translation = pointValue(gesture, "translation") ?? CGPoint(x: -1, y: -1)
        let pinch = gesture as? UIPinchGestureRecognizer
        let scale = pinch?.scale ?? -1
        let velocity = pinch?.velocity ?? -1
        let size = view?.bounds.size ?? .zero
        let mirrored = isMirrored(gesture)
        let cls = String(describing: object_getClass(target) ?? NSObject.self)

        var lines: [String] = []
        lines.append(String(format: "scale %.3f  vel %.3f  state %d", scale, velocity, gesture.state.rawValue))
        lines.append(String(format: "locView (%.1f,%.1f)  locWin (%.1f,%.1f)",
                            inView.x, inView.y, inWindow.x, inWindow.y))
        lines.append(String(format: "tr (%.1f,%.1f)  view %.0fx%.0f  flip %@",
                            translation.x, translation.y, size.width, size.height,
                            mirrored ? "Y" : "n"))
        lines.append("tgt ".appending(cls.replacingOccurrences(of: "UIKit.", with: "")))
        if !driverLine.isEmpty {
            lines.append("drv ".appending(driverLine))
        }
        if let ivars = ivarSummary(of: target) {
            lines.append("iv ".appending(ivars))
        }
        lines.append(resultLine)
        label.text = lines.joined(separator: "\n")
    }

    func markNativeClosed() {
        setResult("res ✅ native closed")
        refreshResultLine()
    }

    func markFallback() {
        setResult("res ⚠️ fallback dismiss")
        refreshResultLine()
    }

    private func refreshResultLine() {
        guard let text = label.text else { return }
        var lines = text.components(separatedBy: "\n")
        if !lines.isEmpty { lines[lines.count - 1] = resultLine }
        label.text = lines.joined(separator: "\n")
    }

    /// 系统私有手势可能对 y 做了翻转，这里读它真实的 `_transform`。
    private func pointValue(_ gesture: UIGestureRecognizer, _ name: String) -> CGPoint? {
        let selector = NSSelectorFromString(name)
        guard gesture.responds(to: selector),
              let value = gesture.value(forKey: name) as? NSValue else { return nil }
        return value.cgPointValue
    }

    private func isMirrored(_ gesture: UIGestureRecognizer) -> Bool {
        let selector = NSSelectorFromString("_transform")
        guard gesture.responds(to: selector),
              let boxed = gesture.perform(selector)?.takeUnretainedValue(),
              let value = boxed as? NSValue else { return false }
        return value.cgAffineTransformValue.d < 0
    }

    private func ivarSummary(of object: AnyObject) -> String? {
        var classes: [AnyClass] = []
        var cursor: AnyClass? = object_getClass(object)
        while let current = cursor, current != NSObject.self {
            classes.append(current)
            cursor = class_getSuperclass(current)
        }

        let interesting = ["progress", "dismiss", "percent", "threshold", "scale", "velocity", "complete", "cancel", "finish"]
        var hits: [String] = []
        var fallback: [String] = []
        let base = Unmanaged.passUnretained(object).toOpaque()

        for cls in classes {
            var count: UInt32 = 0
            guard let list = class_copyIvarList(cls, &count) else { continue }
            for index in 0..<Int(count) {
                let ivar = list[index]
                guard let namePtr = ivar_getName(ivar), let typePtr = ivar_getTypeEncoding(ivar) else { continue }
                let name = String(cString: namePtr)
                let type = String(cString: typePtr)
                let pointer = base.advanced(by: ivar_getOffset(ivar))
                var formatted: String?
                switch type {
                case "d":
                    let value = pointer.assumingMemoryBound(to: Double.self).pointee
                    if value.isFinite { formatted = String(format: "%@=%.3f", name, value) }
                case "f":
                    let value = pointer.assumingMemoryBound(to: Float.self).pointee
                    if value.isFinite { formatted = String(format: "%@=%.3f", name, Double(value)) }
                case "q", "i":
                    let value = pointer.assumingMemoryBound(to: Int.self).pointee
                    formatted = "\(name)=\(value)"
                case "B", "c":
                    let value = pointer.assumingMemoryBound(to: UInt8.self).pointee
                    formatted = "\(name)=\(value)"
                default:
                    formatted = nil
                }
                guard let entry = formatted else { continue }
                let lower = name.lowercased()
                if interesting.contains(where: { lower.contains($0) }) {
                    hits.append(entry)
                } else if fallback.count < 4 {
                    fallback.append(entry)
                }
            }
            free(list)
        }

        let chosen = Array((hits.isEmpty ? fallback : hits).prefix(6))
        return chosen.isEmpty ? nil : chosen.joined(separator: " ")
    }

    // MARK: - 系统私有实现挂钩

    private static var hookedKeys = Set<String>()

    /// 给 `_UIPinchDismissSubInteraction.handlePinch:` 挂一层只读探针。
    static func hookDismiss(target: AnyObject, action: Selector) {
        guard isEnabled else { return }
        guard let cls: AnyClass = object_getClass(target) else { return }
        let key = NSStringFromClass(cls).appending("/").appending(NSStringFromSelector(action))
        guard !hookedKeys.contains(key) else { return }
        guard let method = class_getInstanceMethod(cls, action) else { return }
        hookedKeys.insert(key)

        typealias Hook = @convention(c) (AnyObject, Selector, UIGestureRecognizer) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Hook.self)
        let block: @convention(block) (AnyObject, UIGestureRecognizer) -> Void = { object, gesture in
            MainActor.assumeIsolated {
                HomeEdgeDebug.shared.record(gesture: gesture, target: object)
            }
            original(object, action, gesture)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
