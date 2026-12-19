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

    func path(in rect: CGRect) -> Path {
        let icon = CGRect(x: rect.midX - iconSize / 2, y: rect.minY, width: iconSize, height: iconSize)
        var path = Path(roundedRect: icon, cornerRadius: cornerRadius)
        if badgeCount > 0 {
            let size = HomeSourcesCountBadge.badgeSize(count: badgeCount, iconSize: iconSize)
            // The badge sits flush in the icon's top-trailing corner, inside
            // the icon's bounds; the union shape fills the rounded corner it
            // covers so the long-press preview keeps it whole.
            let badge = CGRect(x: icon.maxX - size.width,
                               y: icon.minY,
                               width: size.width, height: size.height)
            path.addRoundedRect(in: badge, cornerSize: CGSize(width: size.height / 2,
                                                              height: size.height / 2))
        }
        return path
    }
}
