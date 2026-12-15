//
//  HomeSourcesIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The Sources icon with its name under it: the same frame as Settings', so
/// the pair sits alike in the dock and on a page.
struct HomeSourcesIcon: View {
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon. Icons in the dock have none.
    let showsLabel: Bool
    /// Marks the icon as the place Sources zooms out of.
    let zoomSource: HomeZoomSource

    /// Newer versions waiting in the sources, shown as the red count badge.
    @State private var updateMonitor = NCSourceUpdateMonitor.shared

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            HomeSourcesArtwork(size: metrics.iconSize, cornerRadius: metrics.iconCornerRadius)
                // Clipped here as well as inside the artwork: the zoom's
                // snapshot takes the modifier's own shape.
                .clipShape(.rect(cornerRadius: metrics.iconCornerRadius))
                .modifier(HomeIconPointerLift(cornerRadius: metrics.iconCornerRadius))
                .modifier(zoomSource)
                .overlay(alignment: .topTrailing) {
                    if updateMonitor.badgeCount > 0 {
                        HomeSourcesCountBadge(count: updateMonitor.badgeCount,
                                              iconSize: metrics.iconSize)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.72),
                           value: updateMonitor.badgeCount)
                .onAppear { NCSourceUpdateMonitor.shared.refresh() }
            if showsLabel {
                HomeIconLabel(title: "nc.sources.title".loc)
            }
        }
    }
}

/// The iOS-style red update count on the Sources icon's top-trailing corner.
struct HomeSourcesCountBadge: View {
    let count: Int
    let iconSize: Double

    // Compact iOS-style badge: roughly a third of the icon, never the large
    // 0.46 capsule the earlier build used.
    private var diameter: Double { max(iconSize * 0.32, 15) }

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: diameter * 0.60, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, diameter * 0.22)
            .frame(minWidth: diameter, minHeight: diameter)
            .background(Color.red, in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 0.5))
            .offset(x: iconSize * 0.05, y: -iconSize * 0.05)
            .accessibilityLabel("lc.sources.segment.updatesWithCount".localizeWithFormat(Int64(count)))
    }
}

/// The Sources mark, drawn rather than taken from an image asset so every
/// place it shows — Home Screen, dock, folder mini and the zoom — draws the
/// same thing: a violet-to-blue tile with a stack of shelves and a down
/// arrow, the catalogue it opens.
struct HomeSourcesArtwork: View {
    /// The icon's width and height.
    let size: Double
    /// The icon's corner radius.
    let cornerRadius: Double

    @Environment(\.prefersDarkAppIcons) private var isDark

    /// The silver the Settings tile draws its gear with, so the two built-in
    /// icons share one material in light and dark alike.
    private var glyphGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color(white: 0.92), Color(white: 0.76)]
                : [Color(white: 0.97), Color(white: 0.85)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        ZStack {
            // The exact tile gradient HomeSettingsArtwork uses on the current
            // system: a mid-grey tile in light mode, a near-black one in dark.
            LinearGradient(
                colors: isDark
                    ? [Color(white: 0.20), Color(white: 0.12)]
                    : [Color(white: 0.50), Color(white: 0.42)],
                startPoint: .top,
                endPoint: .bottom
            )

            // Two shelves and an arrow into them: a source is a place apps
            // come from, so the mark is a shelf taking a delivery.
            VStack(spacing: size * 0.055) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: size * 0.07) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: size * 0.028, style: .continuous)
                                .frame(width: size * 0.115, height: size * 0.115)
                        }
                    }
                    .opacity(row == 0 ? 0.92 : 0.66)
                }
            }
            .foregroundStyle(glyphGradient)
            .offset(y: size * 0.10)

            Image(systemName: "arrow.down")
                .font(.system(size: size * 0.26, weight: .bold))
                .foregroundStyle(glyphGradient)
                .offset(y: -size * 0.20)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}
