//
//  HomeZoomSource.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Marks an icon as the place its screen zooms out of on iOS 18 and later,
/// such as Settings out of the Settings icon. Earlier versions open those
/// screens as sheets, and icons outside the Home Screen's pages and dock have
/// no namespace, so those stay as they are.
struct HomeZoomSource: ViewModifier {
    /// The icon's item ID, which the screen's zoom names as its source.
    let id: String
    /// The namespace the zoom is matched in, or nil when nothing zooms out of
    /// this icon.
    let namespace: Namespace.ID?
    /// The icon's corner radius, which the transition's snapshot clips to, so
    /// the icon doesn't come back square-cornered as it opens. 0 for none.
    var cornerRadius: Double = 0

    @State private var edgeFlip = HomeEdgeFlipState.shared

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let namespace {
            // While the right-edge swipe mirrors the world, SwiftUI's zoom
            // source preview snapshots this view from inside the mirrored
            // context and lands upside down. Make the source's own drawing
            // transparent in that state (the system still gets its geometry)
            // and show an identical unmarked copy in its place, which stays
            // upright because the world it is drawn in is double-flipped.
            content
                .opacity(edgeFlip.isFlipped ? 0 : 1)
                .matchedTransitionSource(id: id, in: namespace) { source in
                    source.clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
                }
                .overlay {
                    if edgeFlip.isFlipped {
                        content
                    }
                }
        } else {
            content
        }
    }
}
