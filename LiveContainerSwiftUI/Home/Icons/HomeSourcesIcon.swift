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
    @Environment(HomeScreenModel.self) private var model

    /// Whether the Sources screen is open: its badge shrinks and fades along
    /// with the icon's zoom instead of sitting outside the matched source.
    private var isSourcesOpen: Bool {
        if case .sources = model.presentedScreen { return true }
        return false
    }

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            HomeSourcesArtwork(size: metrics.iconSize, cornerRadius: metrics.iconCornerRadius)
                // Clipped here as well as inside the artwork: the zoom's
                // snapshot takes the modifier's own shape.
                .clipShape(.rect(cornerRadius: metrics.iconCornerRadius))
                .modifier(HomeIconPointerLift(cornerRadius: metrics.iconCornerRadius))
                .modifier(zoomSource)
                // Keep the badge OUTSIDE matchedTransitionSource: that source
                // clips its content to the icon's bounds, which cut the badge
                // at the top-right corner. It shrinks/fades with the zoom in
                // its own overlay instead.
                .overlay(alignment: .topTrailing) {
                    if updateMonitor.badgeCount > 0 {
                        HomeSourcesCountBadge(count: updateMonitor.badgeCount,
                                              iconSize: metrics.iconSize)
                            .scaleEffect(isSourcesOpen ? 0.25 : 1, anchor: .topTrailing)
                            .opacity(isSourcesOpen ? 0 : 1)
                            .transition(.scale(scale: 0.45).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.36, dampingFraction: 0.7),
                           value: updateMonitor.badgeCount)
                .animation(.spring(response: 0.32, dampingFraction: 0.82),
                           value: isSourcesOpen)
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

    /// iOS Home Screen notification badge: about 38% of the icon's width,
    /// at least 22pt across, bold digits inside.
    static func diameter(iconSize: Double) -> Double { max(iconSize * 0.38, 22) }

    /// The badge's laid-out size, so the long-press preview shape can include
    /// the whole badge instead of clipping half of it at the icon's corner.
    static func badgeSize(count: Int, iconSize: Double) -> CGSize {
        let d = diameter(iconSize: iconSize)
        guard count > 9 else { return CGSize(width: d, height: d) }
        let chars = count > 99 ? 3.0 : 2.0
        let width = max(d, chars * d * 0.60 + d * 0.44)
        return CGSize(width: width, height: d)
    }

    private var diameter: Double { Self.diameter(iconSize: iconSize) }

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: diameter * 0.60, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, count > 9 ? diameter * 0.22 : 0)
            .frame(minWidth: diameter, minHeight: diameter)
            .background(Color(red: 1.0, green: 0.23, blue: 0.19), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.18), radius: 1.2, y: 0.6)
            .offset(x: HomeSourcesCountBadge.outset(iconSize: iconSize),
                    y: -HomeSourcesCountBadge.outset(iconSize: iconSize))
            .accessibilityLabel("lc.sources.segment.updatesWithCount".localizeWithFormat(Int64(count)))
    }

    /// Outset matching the edit-mode minus badge's top-left placement,
    /// mirrored to the top-trailing corner. The badge center sits the same
    /// inset inside the icon corner, so its top/right overhang matches the
    /// 22pt minus circle.
    static func outset(iconSize: Double) -> Double {
        diameter(iconSize: iconSize) / 2 - HomeDesign.minusBadgeInset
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
