//
//  HomeGestureDiagnostics.swift
//  LiveContainerSwiftUI
//

import UIKit
import ObjectiveC

/// 临时诊断：把当前所有窗口/转场容器里的手势识别器（类名、所在视图、
/// target/selector）显示在悬浮面板里，方便确认系统关闭驱动到底是什么。
@MainActor
final class HomeGestureDiagnostics {
    static let shared = HomeGestureDiagnostics()
    private var overlayWindow: UIWindow?
    private var shownKey = ""

    static func activeWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow }) ?? windows.first
    }

    static func topPresented(from root: UIViewController?) -> UIViewController? {
        var current = root
        while let next = current?.presentedViewController { current = next }
        return current
    }

    /// 从 SwiftUI 页面出现时也主动安排一次弹出，避免 HostView 没有触发安装时看不到面板。
    func scheduleShowFromPresentedView() {
        guard let window = Self.activeWindow() else { return }
        let presented = Self.topPresented(from: window.rootViewController)
        showIfNeeded(presented: presented, window: window)
    }

    func showIfNeeded(presented: UIViewController?, window: UIWindow) {
        let key = "\(ObjectIdentifier(window).hashValue)-\(ObjectIdentifier(presented ?? window).hashValue)"
        if shownKey == key { return }
        shownKey = key
        let report = makeReport(presented: presented, mainWindow: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self, weak window] in
            guard let self, let window else { return }
            self.present(report: report, over: window)
        }
    }

    private func makeReport(presented: UIViewController?, mainWindow: UIWindow) -> String {
        var lines: [String] = []
        lines.append("=== GESTURE DIAGNOSTICS ===")
        lines.append("windows: \(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.flatMap { $0 }.count)")
        if let presented {
            lines.append("presented VC: \(type(of: presented))")
            if let pc = presented.presentationController {
                lines.append("presentationController: \(type(of: pc)) container: \(pc.containerView.map { String(describing: type(of: $0)) } ?? "nil")")
            }
            var chain: [String] = []
            var v: UIView? = presented.viewIfLoaded
            while let cur = v {
                chain.append(String(describing: type(of: cur)))
                v = cur.superview
            }
            lines.append("presented view chain: " + chain.joined(separator: " > "))
        }
        var seen = Set<ObjectIdentifier>()
        let windows: [UIWindow] = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .filter { !($0.rootViewController is GestureDiagViewController) }
        for (wi, w) in windows.enumerated() {
            lines.append("--- window \(wi): \(type(of: w)) visible=\(w.isHidden ? 0 : 1) level=\(w.windowLevel.rawValue) ---")
            var views: [UIView] = []
            collectViews(w, into: &views)
            if wi == 0 || w === mainWindow {
                // 主窗口全量列出
            }
            for view in views {
                guard let recs = view.gestureRecognizers, !recs.isEmpty else { continue }
                for rec in recs {
                    let id = ObjectIdentifier(rec)
                    guard !seen.contains(id) else { continue }
                    seen.insert(id)
                    if let scroll = view as? UIScrollView, rec === scroll.panGestureRecognizer { continue }
                    var info = "\(type(of: rec)) view=\(type(of: view)) en=\(rec.isEnabled ? 1 : 0) state=\(rec.state.rawValue)"
                    if let edge = rec as? UIScreenEdgePanGestureRecognizer {
                        info += " edges=\(edge.edges.rawValue)"
                    }
                    let pairs = Self.targets(of: rec)
                    let targetDesc = pairs.map { "\(type(of: $0.0)).\(NSStringFromSelector($0.1))" }.joined(separator: ", ")
                    if !targetDesc.isEmpty { info += " targets=[\(targetDesc)]" }
                    lines.append(info)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func collectViews(_ view: UIView, into result: inout [UIView]) {
        result.append(view)
        for sub in view.subviews { collectViews(sub, into: &result) }
    }

    private static func targets(of gesture: UIGestureRecognizer) -> [(AnyObject, Selector)] {
        guard let raw = objectIvar(gesture, named: "_targets") as? [AnyObject] else { return [] }
        var result: [(AnyObject, Selector)] = []
        for item in raw {
            guard let target = objectIvar(item, named: "_target"),
                  let sel = selectorIvar(item, named: "_action") else { continue }
            result.append((target, sel))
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

    private func present(report: String, over window: UIWindow) {
        guard let scene = window.windowScene else { return }
        let overlay = UIWindow(windowScene: scene)
        overlay.windowLevel = .alert + 5
        overlay.backgroundColor = .clear
        let vc = GestureDiagViewController(report: report)
        overlay.rootViewController = vc
        overlay.isHidden = false
        overlayWindow = overlay
    }
}

@MainActor
final class GestureDiagViewController: UIViewController {
    private let report: String
    init(report: String) {
        self.report = report
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.88)
        let text = UITextView()
        text.translatesAutoresizingMaskIntoConstraints = false
        text.backgroundColor = .clear
        text.textColor = .white
        text.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        text.text = report
        text.isEditable = false
        text.isSelectable = true
        view.addSubview(text)
        let button = UIButton(type: .system)
        button.setTitle("关闭诊断", for: .normal)
        button.setTitleColor(.systemYellow, for: .normal)
        button.titleLabel?.font = .boldSystemFont(ofSize: 13)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in
            self?.view.window?.isHidden = true
        }, for: .touchUpInside)
        view.addSubview(button)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            text.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            text.topAnchor.constraint(equalTo: view.topAnchor, constant: 50),
            text.bottomAnchor.constraint(equalTo: button.topAnchor, constant: -6),
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            button.heightAnchor.constraint(equalToConstant: 36),
            button.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
    }
}
