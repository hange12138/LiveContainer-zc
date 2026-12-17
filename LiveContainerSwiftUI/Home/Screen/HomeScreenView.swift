//
//  HomeScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// zContainer's main screen: a Home Screen like the iPhone's, on the halo
/// wallpaper it comes with or a photo chosen for it, under the real status
/// bar. It shows the apps inside zContainer on
/// pages of icons with a dock, opens them with a tap, and opens Settings, an
/// app's settings and search over itself. It is the main window's root, so it
/// also runs HomeRouter's launch checks and links.
struct HomeScreenView: View {
    @Environment(HomeScreenModel.self) private var model
    @Environment(HomeRouter.self) private var router
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var system
    /// Whether the photo is up in the window under the Home Screen, which it
    /// is drawn here in full until.
    @State private var isBackdropUp = false
    /// True while the right-edge swipe has the window mirrored horizontally so
    /// the system's zoom dismissal runs from right to left. The Home Screen
    /// flips itself back so it stays upright and the zoom source geometry the
    /// system reads is the mirrored one that matches where the icons appear.
    @State private var edgeFlip = HomeEdgeFlipState.shared
    @Namespace private var zoomNamespace

    var body: some View {
        // The wallpaper, its Dark Mode dimming and an open folder's blurred
        // backdrop are drawn at the bottom of the window; the Home Screen
        // draws only search's blur over them (or the photo itself until the
        // layer is up). A screen opened over the Home Screen zooms with the
        // system's zoom, which scales this view, so keeping those effects out
        // of it lets them follow the wallpaper's own slight zoom instead.
        let isDimmed = wallpaper.isCustom && wallpaper.dimsInDarkMode && system.isDark
        homeScreen
            .background {
                HomeWallpaperOverlay(isBackdropUp: isBackdropUp)
                HomeWallpaperLayerHost(
                    image: wallpaper.image,
                    dimmed: isDimmed,
                    folderShown: false
                ) { isUp in
                    if isBackdropUp != isUp {
                        isBackdropUp = isUp
                    }
                }
            }
            // Sits inside the flip so its reported geometry changes when the
            // Home Screen redraws unflipped; used to un-mirror the window in
            // the same frame so the desktop never flashes mirrored.
            .background(alignment: .topLeading) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minX }) { _ in
                        HomeEdgeFlipState.shared.homeGeometryDidUpdate()
                    }
            }
            .scaleEffect(x: edgeFlip.isFlipped ? -1 : 1, y: 1, anchor: .center)
            .onChange(of: edgeFlip.isFlipped) { _, flipped in
                if !flipped { HomeEdgeFlipState.shared.homeGeometryDidUpdate() }
            }
            .onChange(of: model.presentedScreen?.id) { _, screenID in
                // Remember which icon the screen zooms back into for as long
                // as it takes to put the mirrored world back; the binding may
                // clear before the dismissal animation has finished.
                if let screenID { HomeEdgeFlipState.shared.zoomTargetID = screenID }
                // Opening a screen over the Home Screen zooms the Home Screen
                // out of its icon. The wallpaper, under the Home Screen, is
                // enlarged slightly with that zoom, and comes back with it.
                HomeWallpaperLayer.shared.setScreenZoom(progress: screenID == nil ? 0 : 1, animated: true)
            }
            .onAppear {
                if let screenID = model.presentedScreen?.id {
                    HomeEdgeFlipState.shared.zoomTargetID = screenID
                }
                HomeWallpaperLayer.shared.setScreenZoom(progress: model.presentedScreen == nil ? 0 : 1, animated: false)
            }
    }

    /// The Home Screen itself: its pages, its dock, and the search over it.
    private var homeScreen: some View {
        let presence = model.searchPresence

        return ZStack {
            // The Home Screen is laid out from the screen's top left corner,
            // as on iOS. A reader that covers the whole screen reads its safe
            // area as empty, so the outer reader stays in the safe area and
            // the insets are where the whole screen sits around it.
            GeometryReader { safeArea in
                GeometryReader { screen in
                    HomeSpringboard(
                        metrics: HomeMetrics(
                            size: screen.size,
                            safeArea: Self.insets(of: safeArea.size, within: screen.frame(in: .named(Self.safeAreaSpace))),
                            isPhone: SharedModel.isPhone
                        ),
                        zoomNamespace: zoomNamespace
                    )
                }
                .ignoresSafeArea()
            }
            .coordinateSpace(.named(Self.safeAreaSpace))
            // Search's keyboard leaves the Home Screen where it is.
            .ignoresSafeArea(.keyboard)
            // Search covers the Home Screen for touches and for VoiceOver alike.
            .allowsHitTesting(!model.isSearching)
            .accessibilityHidden(model.isSearching)

            // Search's dimming covers the whole screen and only fades, so
            // it has no edge as search slides in. iPad has none.
            Color.black
                .opacity(HomeDesign.searchDimming * model.searchBackdropPresence)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if model.isSearching || model.searchPull > 0 {
                // Search slides down and fades in with the pull, and only
                // takes touches and the keyboard once it is open.
                HomeSearchView()
                    .opacity(presence)
                    .offset(y: -HomeDesign.searchPullOffset * (1 - presence))
                    .allowsHitTesting(model.isSearching)
                    .transition(.opacity)
            }

            // On iPhone, while the split screen waits for its second app, the
            // apps to open there, in its second half, over black.
            if model.isPickingSplitApp {
                GeometryReader { safeArea in
                    GeometryReader { screen in
                        HomeSplitScreenPicker(
                            size: screen.size,
                            safeArea: Self.insets(of: safeArea.size, within: screen.frame(in: .named(Self.pickerSafeAreaSpace))),
                            metrics: model.metrics ?? .reference
                        )
                    }
                    .ignoresSafeArea()
                }
                .coordinateSpace(.named(Self.pickerSafeAreaSpace))
                .ignoresSafeArea(.keyboard)
                .transition(.opacity)
            }
        }
        .animation(HomeDesign.modeChange, value: model.isPickingSplitApp)
        // The Home Screen is drawn for a dark wallpaper, whatever the
        // appearance setting. Screens opened over it keep the setting.
        .environment(\.colorScheme, .dark)
        // Edit mode's buttons take the status bar's place, and an open folder
        // blurs it away with the rest of the Home Screen, as on iOS.
        .homeStatusBarHidden(model.isEditing || model.isFolderShown)
        // The window stays dark while a Settings/App Settings zoom is open
        // too: flipping the override mid-transition re-rendered the source
        // icon in the other style and flashed the window black as the screen
        // slid back. Those presented screens carry their own
        // preferredColorScheme (HomePresentedScreenView). Only the modal
        // sheets that are not zoom transitions hand the window back.
        .background {
            HomeWindowAppearance(isDark: !(model.isAddingWidget || model.isCustomizing || onboarding.coversHomeScreen))
        }
        .homePresentations(zoomNamespace: zoomNamespace)
        .homeRouting(router, onRoute: model.handle)
        .onReceive(model.appsPublisher, perform: model.syncApps)
        // A download starting or ending reserves (or frees) its Home Screen
        // place at once, so its pie sits where its icon will land.
        .onChange(of: coordinator.downloadJobs.map(\.id)) { _, _ in
            model.syncInstallReservations()
        }
        .onReceive(NotificationCenter.default.publisher(for: .LCPhoneSplitDidChange)) { _ in
            model.phoneSplitDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .multitaskDockAddApp)) { _ in
            model.isAddingMultitaskApp = true
        }
        .onChange(of: coordinator.appSettingsCloseRequests) {
            model.closeAppSettings()
        }
    }

    /// The coordinate space of the safe area, which the whole screen is
    /// measured in to find the insets.
    private static let safeAreaSpace = "HomeSafeArea"
    /// The same, for the split screen's apps on offer.
    private static let pickerSafeAreaSpace = "HomeSplitPickerSafeArea"

    /// The safe area's insets, from its size and the whole screen's frame in
    /// its coordinates, which starts above and before it by the top and
    /// leading insets.
    private static func insets(of safeArea: CGSize, within screen: CGRect) -> EdgeInsets {
        EdgeInsets(
            top: max(-screen.minY, 0),
            leading: max(-screen.minX, 0),
            bottom: max(screen.maxY - safeArea.height, 0),
            trailing: max(screen.maxX - safeArea.width, 0)
        )
    }
}
