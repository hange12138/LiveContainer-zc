//
//  HomeSourcesIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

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

/// The iOS 27 App Store (Sources) icon, bundled as real artwork in light and
/// dark variants so it is present immediately and switches appearance with
/// zero cache delay.
struct HomeSourcesArtwork: View {
    /// The icon's width and height.
    let size: Double
    /// The icon's corner radius.
    let cornerRadius: Double

    @Environment(\.prefersDarkAppIcons) private var isDark

    var body: some View {
        Image(uiImage: Self.image(isDark: isDark))
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
    }

    /// The bundled iOS 27 App Store tile for the requested appearance.
    static func image(isDark: Bool) -> UIImage {
        let name = isDark ? "SystemAppStore27Dark" : "SystemAppStore27Light"
        return UIImage(named: name) ?? UIImage()
    }
}
