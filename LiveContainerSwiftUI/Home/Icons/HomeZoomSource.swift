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
    /// Whether this icon is the one the currently presented screen zooms
    /// back into. Only its source preview needs the mirrored-world vertical
    /// pre-flip; the other icons on the desktop stay the right way up.
    var isZoomTarget = false

    @State private var edgeFlip = HomeEdgeFlipState.shared

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let namespace {
            // While the right-edge swipe mirrors the world, the system's zoom
            // source preview is rendered from this view with its vertical
            // axis flipped (a snapshot of a negatively-scaled layer), landing
            // the icon upside down. Pre-flip the source's drawing vertically
            // in that state so the preview lands upright. The source itself
            // is hidden by the presentation while mirrored, and the flip is
            // removed with the rest of the mirrored world on restore.
            content
                .scaleEffect(x: 1, y: isZoomTarget && edgeFlip.isFlipped ? -1 : 1, anchor: .center)
                .matchedTransitionSource(id: id, in: namespace) { source in
                    source.clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
                }
        } else {
            content
        }
    }
}
