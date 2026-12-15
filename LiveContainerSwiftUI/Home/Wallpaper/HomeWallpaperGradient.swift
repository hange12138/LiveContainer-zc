//
//  HomeWallpaperGradient.swift
//  LiveContainerSwiftUI
//
//  The Home Screen's default wallpaper, drawn in code instead of shipping a
//  picture: a deep NContainer-blue field with the halo's glow above centre,
//  the same blue as the N mark and the accent colour. Rendering it keeps the
//  app smaller and lets it fit whatever screen asks for it.
//

import UIKit

enum HomeWallpaperGradient {
    /// The blue the glow is made of, the accent's #4D71F2 family.
    private static let glow: (CGFloat, CGFloat, CGFloat) = (0x4D / 255, 0x71 / 255, 0xF2 / 255)
    /// The field behind it, a deep blue that keeps labels readable.
    private static let fieldTop: (CGFloat, CGFloat, CGFloat) = (0x12 / 255, 0x1C / 255, 0x46 / 255)
    private static let fieldBottom: (CGFloat, CGFloat, CGFloat) = (0x07 / 255, 0x0A / 255, 0x1B / 255)
    /// The glow's core, a touch brighter than the accent itself.
    private static let glowCore: (CGFloat, CGFloat, CGFloat) = (0x7E / 255, 0x9C / 255, 0xFF / 255)

    /// The wallpaper, `size` points at `scale`, or nil if it can't be drawn.
    /// Safe to call off the main thread: it only touches Core Graphics.
    static func image(size: CGSize, scale: CGFloat) -> UIImage? {
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width > 0, height > 0 else {
            return nil
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))

        // The field: lighter at the top, where the glow sits.
        let fieldColors = [
            color(fieldTop, 1),
            color(fieldBottom, 1)
        ] as CFArray
        if let field = CGGradient(colorsSpace: space, colors: fieldColors, locations: [0, 1]) {
            context.drawLinearGradient(
                field,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }

        // The halo: a wide soft glow above centre, then a brighter core.
        let center = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.36)
        let widest = max(rect.width, rect.height)
        drawGlow(
            in: context, space: space, center: center, radius: widest * 0.78,
            stops: [(glow, 0.40), (glow, 0.15), (glow, 0.0)]
        )
        drawGlow(
            in: context, space: space, center: center, radius: widest * 0.34,
            stops: [(glowCore, 0.26), (glow, 0.20), (glow, 0.0)]
        )

        guard let drawn = context.makeImage() else {
            return nil
        }
        return UIImage(cgImage: drawn)
    }

    private static func drawGlow(
        in context: CGContext,
        space: CGColorSpace,
        center: CGPoint,
        radius: CGFloat,
        stops: [((CGFloat, CGFloat, CGFloat), CGFloat)]
    ) {
        let colors = stops.map { color($0.0, $0.1) } as CFArray
        let locations = stops.indices.map { CGFloat($0) / CGFloat(max(stops.count - 1, 1)) }
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) else {
            return
        }
        context.drawRadialGradient(
            gradient,
            startCenter: center, startRadius: 0,
            endCenter: center, endRadius: radius,
            options: []
        )
    }

    private static func color(_ rgb: (CGFloat, CGFloat, CGFloat), _ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
    }
}
