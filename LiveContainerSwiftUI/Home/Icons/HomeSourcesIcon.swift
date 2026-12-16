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
/// same thing. It is the iOS 26/27 App Store tile as the phone shows it: a
/// saturated azure square with the white "A" catalogue mark.
struct HomeSourcesArtwork: View {
    /// The icon's width and height.
    let size: Double
    /// The icon's corner radius.
    let cornerRadius: Double

    @Environment(\.prefersDarkAppIcons) private var isDark

    /// Azure, barely graded: the current tile is almost a flat blue, so a
    /// heavy gradient would read as a different icon.
    private var tileGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color(red: 0.11, green: 0.53, blue: 0.98),
                   Color(red: 0.05, green: 0.40, blue: 0.93)]
                : [Color(red: 0.13, green: 0.55, blue: 0.99),
                   Color(red: 0.03, green: 0.44, blue: 0.95)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        ZStack {
            tileGradient

            // The tile's own faint glass light in the upper left, kept low so
            // the mark stays the only bright shape.
            RadialGradient(
                colors: [Color.white.opacity(0.14), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: size * 0.9
            )

            NCAppStoreGlyph()
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}

/// The App Store "A" in normalized tile coordinates, so it stays crisp at
/// every icon size: two thick round-capped legs crossing just under the top
/// edge into the mark's split apex, and the crossbar through them.
private struct NCAppStoreGlyph: View {
    var body: some View {
        Canvas { context, size in
            let sx = size.width
            let sy = size.height
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: sx * x, y: sy * y)
            }

            var path = Path()
            func line(_ a: CGPoint, _ b: CGPoint) {
                path.move(to: a)
                path.addLine(to: b)
            }

            // Legs: each runs past the other's cap, which makes the rounded
            // split at the apex that the mark is known for.
            line(p(0.325, 0.700), p(0.540, 0.135))
            line(p(0.460, 0.135), p(0.675, 0.700))
            // Crossbar, wider than the legs' span, as on the tile.
            line(p(0.160, 0.530), p(0.840, 0.530))

            let style = StrokeStyle(
                lineWidth: min(sx, sy) * 0.095,
                lineCap: .round,
                lineJoin: .round
            )
            // Translucent white-blue: the tile's blue shows through the mark.
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(red: 0.96, green: 0.98, blue: 1.0).opacity(0.95),
                                  Color(red: 0.84, green: 0.91, blue: 1.0).opacity(0.92)]),
                startPoint: p(0.5, 0.12),
                endPoint: p(0.5, 0.72)
            )
            context.stroke(path, with: shading, style: style)
        }
    }
}
