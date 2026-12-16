//
//  HomePresentedScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The screen open over the Home Screen: zContainer's Settings, or an app's
/// settings. The Home button at the bottom goes back to the Home Screen from
/// any of its pages, or on an iPad, beside the edge the iPad's own Home
/// button is on as it's turned. Settings on an iPad wide enough for its
/// sidebar shows the button at the bottom of the sidebar instead, while that
/// edge is the bottom.
struct HomePresentedScreenView: View {
    /// Which screen to show.
    let screen: HomePresentedScreen

    @Environment(HomeScreenModel.self) private var model
    @Environment(SystemAppearance.self) private var systemAppearance
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    /// This screen's whole size, measured on iPad only and handed down as
    /// `presentedScreenSize`. It stays nil on iPhone.
    @State private var size: CGSize?
    /// How far the screen follows a finger swiping in from the trailing edge,
    /// mirroring the system's leading-edge back gesture.
    @State private var rightEdgeDragOffset: CGFloat = 0
    var body: some View {
        Group {
            switch screen {
            case .settings:
                SettingsView()
            case .sources:
                NCSourcesView()
            case .appSettings(let app):
                HomeAppSettingsScreen(app: app)
            }
        }
        // No Home button bar over Settings, Sources or App Settings: each
        // has its own in-page back/done control, as asked.
        .homeButtonBar(isShown: false, action: model.goHome)
        .background {
            if !SharedModel.isPhone {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: sizeChanged)
            }
        }
        // Opaque, in the appearance the chosen theme resolves to: a screen
        // sliding back over the Home Screen is translucent otherwise, and
        // the dark Home Screen underneath makes it look like it turned dark
        // on the way. The Home window itself keeps its dark override across
        // the zoom transition, so this presented controller carries the
        // theme explicitly instead of relying on the window flipping.
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
        .environment(\.presentedScreenSize, size)
        // A screen presented over the Home Screen doesn't keep the tint given
        // the window's root, so it's given again for buttons and links.
        .tint(AppAccent.color)
        // Right-edge swipe: a UIKit screen-edge recogniser is installed on the
        // window so it never competes with the system's leading-edge back /
        // zoom-dismiss gesture. The whole screen (opaque background included)
        // follows the finger, and releasing past the threshold dismisses with
        // the same zoom transition.
        .offset(x: rightEdgeDragOffset)
        .background {
            RightEdgePanInstaller(
                enabled: supportsRightEdgeClose,
                onChanged: { translation in
                    let x = min(0, translation.x)
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        rightEdgeDragOffset = x
                    }
                },
                onEnded: { translation, velocity in
                    let width = max(UIScreen.main.bounds.width, 320)
                    let passed = -min(0, translation.x) > width * 0.28 || velocity < -650
                    if passed {
                        model.goHome()
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            rightEdgeDragOffset = 0
                        }
                    }
                },
                onCancelled: {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        rightEdgeDragOffset = 0
                    }
                }
            )
            .frame(width: 0, height: 0)
        }
    }

    private func sizeChanged(_ newSize: CGSize) {
        size = newSize
    }

    /// Only the two top-level screens the user closes with an edge swipe.
    private var supportsRightEdgeClose: Bool {
        switch screen {
        case .settings, .sources:
            return true
        case .appSettings:
            return false
        }
    }
}

/// Installs a right-edge `UIScreenEdgePanGestureRecognizer` on the window so
/// the trailing-edge swipe is recognised at the system edge without taking
/// touches from SwiftUI content or interfering with the left-edge gesture.
private struct RightEdgePanInstaller: UIViewRepresentable {
    let enabled: Bool
    let onChanged: (CGPoint) -> Void
    let onEnded: (CGPoint, CGFloat) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.apply(enabled: enabled, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.apply(enabled: enabled, onChanged: onChanged,
                                  onEnded: onEnded, onCancelled: onCancelled)
        (view as? HostView)?.attachIfNeeded()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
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
            }
        }
        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var enabled = false
        private var onChanged: (CGPoint) -> Void = { _ in }
        private var onEnded: (CGPoint, CGFloat) -> Void = { _, _ in }
        private var onCancelled: () -> Void = {}
        private weak var installedWindow: UIWindow?
        private var recognizer: UIScreenEdgePanGestureRecognizer?

        func apply(enabled: Bool, onChanged: @escaping (CGPoint) -> Void,
                   onEnded: @escaping (CGPoint, CGFloat) -> Void,
                   onCancelled: @escaping () -> Void) {
            self.enabled = enabled
            self.onChanged = onChanged
            self.onEnded = onEnded
            self.onCancelled = onCancelled
        }

        func install(on window: UIWindow) {
            if installedWindow === window, recognizer != nil { return }
            remove()
            let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
            gesture.edges = .right
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            gesture.delaysTouchesBegan = false
            gesture.maximumNumberOfTouches = 1
            window.addGestureRecognizer(gesture)
            installedWindow = window
            recognizer = gesture
        }

        func remove() {
            if let recognizer {
                installedWindow?.removeGestureRecognizer(recognizer)
            }
            recognizer = nil
            installedWindow = nil
        }

        @objc private func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard enabled else { return }
            switch gesture.state {
            case .began:
                onChanged(.zero)
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                guard translation.x < 0, abs(translation.x) >= abs(translation.y) else { return }
                onChanged(translation)
            case .ended:
                onEnded(gesture.translation(in: gesture.view),
                        gesture.velocity(in: gesture.view).x)
            case .cancelled, .failed:
                onCancelled()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled else { return false }
            if let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view {
                let velocity = pan.velocity(in: view)
                if abs(velocity.x) < 1 && abs(velocity.y) < 1 { return true }
                return abs(velocity.x) > abs(velocity.y) && velocity.x < 0
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
