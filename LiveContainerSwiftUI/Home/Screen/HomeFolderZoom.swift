//
//  HomeFolderZoom.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The icons of an open folder's page showing, while the folder zooms out of
/// its icon or back into it, as on iOS: each grows from its small place on
/// the folder's icon to its place on the panel, or shrinks back, and its name
/// fades in or out. It draws icons only, without their buttons and gestures;
/// the panel's own icons take over in the same places once the folder is
/// out, and hand back to these as it closes.
struct HomeFolderZoom: View {
    /// The icons of the folder's page showing, at most nine.
    let items: [HomeItem]
    /// The folder's icon on screen, where the icons come from and go back to.
    let iconFrame: CGRect
    /// Whether the icons are out on the panel, rather than small on the icon.
    let isOut: Bool
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// Where things go in the open folder.
    let folderMetrics: HomeFolderMetrics
    /// The shape the folder's tile has, which its icons start from: an icon's
    /// three by three grid, a wide or tall tile's three places, or a large
    /// tile's quadrants and cluster.
    var shape: HomeFolderShape = .icon
    /// Which layout the large tile shows, so its icons start from the places
    /// they leave: a four's quadrants and cluster, or a nine's grid.
    var style: HomeFolderStyle = .four
    /// How many icons the folder holds in total. The tile only shows its
    /// first page, and its last place becomes a cluster as soon as the total
    /// passes the grid's capacity; counting just the visible page's icons
    /// kept the ninth place a full cell on the way back and the folder
    /// appeared to shrink into nine large icons. Nil off the first page,
    /// where the tile's places don't describe this page's icons.
    var totalCount: Int?

    @Environment(HomeScreenModel.self) private var model
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                // Each icon comes from its own place on the tile: a quadrant's
                // large icon, or one of the cluster's small ones, which start
                // smaller still. `gathers` marks an icon with no place of its
                // own, flying into the last cluster under its icons.
                let startPlace = startPlace(at: index)
                let start = startPlace.rect
                let miniScale = start.width / metrics.iconSize
                let center = isOut ? folderMetrics.iconCenter(at: index) : CGPoint(
                    x: iconFrame.minX + start.midX,
                    y: iconFrame.minY + start.midY
                )
                VStack(spacing: HomeDesign.labelSpacing) {
                    HomeIconContent(item: item, app: app(for: item), metrics: metrics, showsLabel: false, darkModeIcon: darkModeIcon)
                    HomeIconLabel(title: model.title(of: item))
                        .opacity(isOut ? 1 : 0)
                }
                .frame(width: metrics.cellWidth, height: metrics.cellHeight, alignment: .top)
                .scaleEffect(isOut ? 1 : miniScale, anchor: iconAnchor)
                // The icon being dragged keeps its place, empty: its copy is
                // under the finger.
                // Icons the tile cannot show while closed return to the
                // bottom-right cluster and fade away there instead of
                // stopping at full opacity where a sliver could peek out
                // beside the tile.
                .opacity(item == model.drag?.item ? 0
                          : (startPlace.gathers && !isOut ? 0 : 1))
                // Extra icons gather into the last cluster UNDER the icons
                // already in it, rather than covering them as they disappear.
                .zIndex(startPlace.gathers ? -1 : 0)
                // Laid out like an icon with its name, so its center sits below
                // the icon's, as the panel's icons do.
                .position(x: center.x, y: center.y - metrics.iconSize / 2 + metrics.cellHeight / 2)
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The icon's center in its view, which it grows and shrinks around.
    private var iconAnchor: UnitPoint {
        UnitPoint(x: 0.5, y: metrics.iconSize / 2 / metrics.cellHeight)
    }

    /// Where an icon starts on the folder's tile, in its own coordinates: the
    /// place the tile shows it in, from the same table the tile draws itself
    /// from, so it grows out of the place it was showing in and goes back into
    /// it, and an icon the tile has no place for comes out of the cluster it
    /// faded into.
    private func startPlace(at index: Int) -> (rect: CGRect, gathers: Bool) {
        let table = HomeFolderPlaces(shape: shape, style: style, tileSize: iconFrame.size)
        // The tile lays out the folder's total count on its first page; off
        // that page the caller passes nil and the page's own count is used.
        let count = totalCount ?? items.count
        let places = table.places(count: count)
        if places.indices.contains(index) {
            return (places[index].rect, false)
        }
        let rect = table.overflowRect(at: index - places.count, among: places)
            ?? places.last?.rect
            ?? CGRect(origin: .zero, size: iconFrame.size)
        return (rect, true)
    }

    private func app(for item: HomeItem) -> LCAppModel? {
        guard case .app(let key) = item else {
            return nil
        }
        return model.apps[key]
    }
}
