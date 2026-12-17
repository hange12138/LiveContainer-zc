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
    /// Shared interactive zoom-collapse driver. It snapshots the presented
    /// view into the window and shrinks its frame into the source icon under
    /// a spring, mirroring the system's leading-edge zoom dismissal.
    @State private var collapse = HomeZoomTransitionController()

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
        // Opaque, in the appearance the chosen theme resolves to. The hosting
        // view itself is also given an opaque system background by
        // HomeEdgePanInstaller, so no safe-area strip is ever transparent.
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
        .environment(\.presentedScreenSize, size)
        // A screen presented over the Home Screen doesn't keep the tint given
        // the window's root, so it's given again for buttons and links.
        .tint(AppAccent.color)
        .background {
            HomeEdgePanInstaller(
                edge: .trailing,
                enabled: supportsRightEdgeClose,
                onBegan: { hostController in
                    beginTrailingCollapse(hostController: hostController)
                },
                onChanged: { translation in
                    collapse.update(translation: translation)
                },
                onEnded: { translation, velocityX in
                    collapse.end(translation: translation, velocityX: velocityX)
                },
                onCancelled: {
                    collapse.cancel()
                }
            )
            .frame(width: 0, height: 0)
        }
        .onDisappear {
            collapse.resetImmediately()
        }
    }

    /// The target of the trailing-edge collapse: the source icon's frame on
    /// the current Home Screen, or an empty target so the controller falls
    /// back to the center square, as the system zoom transition does.
    private func zoomTarget() -> HomeZoomTarget {
        guard let sourceItem = screen.sourceItem,
              let frame = model.iconFrame(of: sourceItem) else {
            return HomeZoomTarget(frame: .zero, cornerRadius: 0)
        }
        let radius = model.metrics?.iconCornerRadius
            ?? frame.width * HomeDesign.iconCornerFraction
        return HomeZoomTarget(frame: frame, cornerRadius: radius)
    }

    private func beginTrailingCollapse(hostController: UIViewController?) {
        guard supportsRightEdgeClose, !collapse.isActive else { return }
        guard let controller = hostController ?? fallbackPresentedController(),
              let presentedView = controller.view,
              presentedView.window != nil else { return }

        collapse.onProgress = { progress in
            // While the finger is down, the wallpaper follows the same shrink
            // as the screen being pulled back, frame by frame.
            HomeWallpaperLayer.shared.setScreenZoom(progress: 1 - progress, animated: false)
        }
        collapse.onSettle = { dismiss in
            // On release, wallpaper runs alongside the snapshot's spring:
            // back to full size if it sprang open, back to its zoomed state
            // if the screen is collapsing into the icon.
            HomeWallpaperLayer.shared.setScreenZoom(progress: dismiss ? 0 : 1,
                                                    animated: true, duration: 0.40)
        }
        collapse.onFinish = { completed in
            if completed {
                // The snapshot now sits exactly over the source icon. Remove
                // the presented screen without replaying the system zoom, so
                // the hand-off to the Home Screen has no second animation.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    model.goHome()
                }
            }
        }
        collapse.begin(presentedView: presentedView, target: zoomTarget(), edge: .trailing)
    }

    /// Finds the screen's hosting controller if the background representable's
    /// responder chain didn't reach it.
    private func fallbackPresentedController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        for window in windows {
            var controller = window.rootViewController
            while let presented = controller?.presentedViewController {
                controller = presented
            }
            if let controller, controller.view.window != nil,
               controller.view.bounds.width > 1 {
                return controller
            }
        }
        return nil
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
