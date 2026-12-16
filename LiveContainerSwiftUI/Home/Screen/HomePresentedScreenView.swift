//
//  HomePresentedScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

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
    /// The width used to recognise a swipe that starts at the trailing edge.
    @State private var screenWidth: CGFloat = 0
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
        .background {
            Color.clear
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                    screenWidth = width
                }
        }
        // Swipe in from the trailing edge closes Settings and Sources with
        // the same animated dismissal as the leading-edge back gesture.
        .simultaneousGesture(rightEdgeCloseGesture)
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

    private var rightEdgeCloseGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onEnded { value in
                guard supportsRightEdgeClose, screenWidth > 0 else { return }
                let startedAtEdge = value.startLocation.x >= screenWidth - 28
                let movedLeft = value.translation.width <= -60
                let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.4
                guard startedAtEdge, movedLeft, horizontal else { return }
                model.goHome()
            }
    }
}
