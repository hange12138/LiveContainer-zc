//
//  HomeWallpaperImage.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// What goes over the wallpaper the Home Screen shows behind everything, once
/// the wallpaper itself is drawn at the bottom of the window
/// (HomeWallpaperLayer): the blurred copy that fades in as search comes in on
/// iPhone, plus the photo and its Dark Mode dimming only until the window
/// layer is up. The sharp photo and dimming are left to the window layer, so
/// the zoom that opens a screen scales them with the wallpaper, not with the
/// Home Screen.
struct HomeWallpaperOverlay: View {
    /// Whether the wallpaper is up in the window under this, which it may not
    /// be yet, or at all on a screen it can't fill: until then the photo is
    /// drawn here, in full.
    var isBackdropUp = false

    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var system
    @Environment(HomeScreenModel.self) private var model

    var body: some View {
        let isDimmed = wallpaper.isCustom && wallpaper.dimsInDarkMode && system.isDark

        Color.clear
            .overlay {
                if !isBackdropUp, let image = wallpaper.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }

                if let blurred = wallpaper.blurredImage {
                    Image(uiImage: blurred)
                        .resizable()
                        .scaledToFill()
                        .opacity(model.searchBackdropPresence)
                }

                // Once the photo is in the window, its Dark Mode dimming is
                // drawn with it there (HomeWallpaperLayer), so the icon zoom
                // scales the dimming with the photo rather than with the
                // Home Screen.
                if !isBackdropUp {
                    Color.black
                        .opacity(isDimmed ? HomeDesign.wallpaperDimming : 0)
                }
            }
            .clipped()
            .animation(HomeDesign.modeChange, value: model.isSearching)
            .animation(HomeDesign.modeChange, value: isDimmed)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// What the Home Screen shows behind everything: its wallpaper filling the
/// screen, on black until it has loaded. While Dark Mode is on a photo is
/// dimmed, unless that's turned off. As search comes in on iPhone, the
/// blurred copy fades in over it.
struct HomeWallpaperImage: View {
    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var system
    @Environment(HomeScreenModel.self) private var model

    var body: some View {
        let isDimmed = wallpaper.isCustom && wallpaper.dimsInDarkMode && system.isDark

        Color.black
            .overlay {
                if let image = wallpaper.image {
                    ZStack {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()

                        if let blurred = wallpaper.blurredImage {
                            Image(uiImage: blurred)
                                .resizable()
                                .scaledToFill()
                                .opacity(model.searchBackdropPresence)
                        }

                        Color.black
                            .opacity(isDimmed ? HomeDesign.wallpaperDimming : 0)
                    }
                    .transition(.opacity)
                }
            }
            .clipped()
            .animation(HomeDesign.modeChange, value: wallpaper.image)
            .animation(HomeDesign.modeChange, value: model.isSearching)
            .animation(HomeDesign.modeChange, value: isDimmed)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
