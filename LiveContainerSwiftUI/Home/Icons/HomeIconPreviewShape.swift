//
//  HomeIconPreviewShape.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The part of an icon's view that lifts when its long-press menu opens: the
/// icon alone, at the top center, without its name, as on the iOS Home Screen.
struct HomeIconPreviewShape: Shape {
    /// The icon's width and height.
    let iconSize: Double
    /// The icon's corner radius.
    let cornerRadius: Double
    /// A count badge drawn over the icon's top-trailing corner, which the
    /// preview must include or the menu clip cuts half of it off.
    var badgeCount: Int = 0
    /// Includes the empty label-height below the icon in the preview's bounds,
    /// so lifting the snapshot from the dock does not raise the visible icon.
    var includesBelowIconSpace = false

    func path(in rect: CGRect) -> Path {
        let icon = CGRect(x: rect.midX - iconSize / 2, y: rect.minY, width: iconSize, height: iconSize)
        var path = Path(roundedRect: icon, cornerRadius: cornerRadius)
        if includesBelowIconSpace {
            path.addRect(CGRect(x: icon.minX, y: icon.minY, width: iconSize, height: rect.height))
        }
        if badgeCount > 0 {
            let size = HomeSourcesCountBadge.badgeSize(count: badgeCount, iconSize: iconSize)
            let outset = HomeSourcesCountBadge.outset(iconSize: iconSize)
            // Match the badge's mirrored top-trailing placement and union it
            // with the icon so the long-press preview keeps the whole badge.
            let badge = CGRect(x: icon.maxX + outset - size.width,
                               y: icon.minY - outset,
                               width: size.width, height: size.height)
            path.addRoundedRect(in: badge, cornerSize: CGSize(width: size.height / 2,
                                                              height: size.height / 2))
        }
        return path
    }
}
