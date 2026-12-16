//
//  HomeLiftedFolderCopy.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The dragged folder as it follows the finger, drawn at the size it had where
/// it was picked up: a large folder shows its whole tile with its quadrants and
/// cluster, a wide or tall one its places, so picking one up doesn't shrink it
/// back into an icon on the way.
struct HomeLiftedFolderCopy: View {
    /// The folder's item on the page.
    let item: HomeItem
    /// The folder, or nil while it's going away.
    let folder: HomeFolder?
    /// The shape its tile had where it was picked up.
    let shape: HomeFolderShape
    /// The tile's size on the page.
    let size: CGSize
    /// The folder's name, which fades with the lift exactly as an app icon's
    /// does rather than vanishing the instant it is picked up.
    var title: String = ""
    /// Whether the icons show in their dark versions.
    let darkModeIcon: Bool

    @Environment(HomeScreenModel.self) private var model
    @State private var isRaised = false

    var body: some View {
        // Same raised/dropped state HomeLiftedIconCopy uses: held it is
        // enlarged, and on release it shrinks back to its landing size in the
        // same animation that carries it there. It used to stay enlarged until
        // the copy was removed, so the real cell took over at a different
        // scale and the drop flashed.
        let isUp = isRaised && !model.isDropping
        let items = Array((folder?.items ?? []).prefix(HomeFolder.tileIcons))
        let table = HomeFolderPlaces(shape: shape, style: folder?.layoutStyle ?? .four, tileSize: size)
        let places = table.places(count: items.count)
        // Same continuous corner the resting/resizing tile uses, including
        // the wider radius of a 2x1/1x2 tile.
        let radius = HomeFolderCorner.radius(size: size, progress: shape == .icon ? 0 : 1)

        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(items.enumerated()), id: \.element.id) { index, icon in
                if places.indices.contains(index) {
                    let place = places[index]
                    HomeFolderMiniIcon(item: icon, size: place.rect.width, darkModeIcon: darkModeIcon)
                        .frame(width: place.rect.width, height: place.rect.height)
                        .offset(x: place.rect.minX, y: place.rect.minY)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .homeFolderGlass(cornerRadius: radius)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        // The folder's minus badge travels with it while dragged in edit mode,
        // as an app icon's does.
        .overlay(alignment: .topLeading) {
            if model.isEditing && !model.isDroppingIntoFolder {
                let inset = shape == .icon
                    ? HomeDesign.minusBadgeInset
                    : HomeWidgetDesign.minusBadgeInset
                HomeMinusBadge(title: title, action: {})
                    .position(x: inset, y: inset)
            }
        }
        // The name rides along while it fades, laid out under the tile as it
        // is at rest, so the fade matches an app icon's instead of cutting.
        .overlay(alignment: .top) {
            if !title.isEmpty {
                HomeIconLabel(title: title)
                    .frame(width: max(size.width, 1), height: HomeDesign.labelLineHeight)
                    .offset(y: size.height + HomeDesign.labelSpacing)
                    .opacity(isUp || model.isDroppingIntoFolder ? 0 : 1)
            }
        }
        .scaleEffect(isUp ? HomeDesign.liftedWidgetScale : 1)
        .opacity(model.isDroppingIntoFolder ? 0 : 1)
        .shadow(
            color: .black.opacity(isUp ? HomeDesign.liftedShadowOpacity : 0),
            radius: HomeDesign.liftedShadowRadius,
            y: HomeDesign.liftedShadowOffset
        )
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(HomeDesign.lift) {
                isRaised = true
            }
        }
    }
}