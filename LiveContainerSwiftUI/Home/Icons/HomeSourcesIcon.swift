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
/// same thing. It mirrors the iOS 26/27 App Store tile: a bright blue
/// gradient with the rounded "A" catalogue mark in translucent white.
struct HomeSourcesArtwork: View {
    /// The icon's width and height.
    let size: Double
    /// The icon's corner radius.
    let cornerRadius: Double

    @Environment(\.prefersDarkAppIcons) private var isDark

    private var tileGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color(red: 0.10, green: 0.60, blue: 0.96),
                   Color(red: 0.02, green: 0.24, blue: 0.74)]
                : [Color(red: 0.16, green: 0.74, blue: 1.00),
                   Color(red: 0.02, green: 0.34, blue: 0.94)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        ZStack {
            tileGradient

            // Liquid-glass top light: a soft specular bloom rather than a
            // hard gloss stripe, matching the iOS 27 translucent tiles.
            RadialGradient(
                colors: [Color.white.opacity(0.22), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: size * 0.95
            )

            NCAppStoreGlyph()
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(0.16),
                        radius: size * 0.018,
                        x: 0, y: size * 0.012)
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}

/// The App Store "A" built from rounded strokes, in normalized tile
/// coordinates so it stays crisp at every icon size.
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

            // Two diagonals meeting in the split rounded apex, the crossbar,
            // and the short detached lower-left leg of the mark.
            line(p(0.485, 0.255), p(0.372, 0.585))
            line(p(0.535, 0.255), p(0.628, 0.705))
            line(p(0.285, 0.585), p(0.648, 0.585))
            line(p(0.385, 0.638), p(0.350, 0.698))

            let style = StrokeStyle(
                lineWidth: min(sx, sy) * 0.082,
                lineCap: .round,
                lineJoin: .round
            )
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color.white, Color(white: 0.88)]),
                startPoint: p(0.5, 0.22),
                endPoint: p(0.5, 0.72)
            )
            context.stroke(path, with: shading, style: style)
        }
    }
}
