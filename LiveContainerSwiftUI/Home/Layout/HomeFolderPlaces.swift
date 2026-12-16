//
//  HomeFolderPlaces.swift
//  LiveContainerSwiftUI
//

import CoreGraphics

/// The continuous corner radius a folder tile uses at a size and growth
/// progress. The resting tile, the resize follow and the lifted drag copy all
/// take it from here, so a wide or tall folder isn't rounder in one place and
/// squarer in another.
enum HomeFolderCorner {
    static func radius(size: CGSize, progress: Double) -> Double {
        let side = min(size.width, size.height)
        let small = HomeDesign.iconCornerFraction
        // A wide/tall tile is one icon deep and two long: its corner follows
        // the long side's share, as the old app's widget corners do, rather
        // than looking squarer than the large tile it grows into.
        let longest = max(size.width, size.height)
        let share = longest > side * 1.2
            ? 0.17 * (longest / max(side, 1))
            : 0.17
        let large = min(share, 0.45)
        let p = min(max(progress, 0), 1)
        return side * (small + (large - small) * p)
    }
}

/// Where a folder's icons sit on its tile, at each shape it takes: the three
/// by three of its icon, three along a wide or tall tile with the icons past
/// them gathered in the last place, and the four quadrants or the nine places
/// of a large tile. The tile draws its icons from here, and so does the zoom
/// that opens the folder, so an icon grows out of the place it was showing in
/// and goes back into it.
struct HomeFolderPlaces {
    /// One place on the tile: where it is, and whether tapping it opens the
    /// folder rather than the app, which the small ones in a cluster do.
    struct Place {
        let rect: CGRect
        let opensFolder: Bool
    }

    /// The folder's shape, and for a large one the layout its icons follow.
    let shape: HomeFolderShape
    let style: HomeFolderStyle
    /// The tile's size at that shape.
    let tileSize: CGSize

    /// The places the folder's `count` icons take, in order: as many as the
    /// tile shows one by one, then a cluster's small ones.
    func places(count: Int) -> [Place] {
        guard count > 0 else {
            return []
        }
        switch shape {
        case .icon:
            return smallRects().prefix(min(count, HomeFolderMetrics.columns * HomeFolderMetrics.columns))
                .map { Place(rect: $0, opensFolder: false) }
        case .wide, .tall:
            // Fixed three places along the long side, preserving their size
            // regardless of count: 1–2 icons show in place(s) 1/(2) with the
            // rest empty; 3 fill all three; 4+ keep the first two and turn
            // the third into a 2x2 mini cluster for the remaining icons.
            let cells = cellsAlong(division: 3)
            guard cells.count == 3 else {
                return []
            }
            if count <= 3 {
                return cells.prefix(count).map { Place(rect: $0, opensFolder: false) }
            }
            var drawn = cells.prefix(2).map { Place(rect: $0, opensFolder: false) }
            for index in 0..<min(count - 2, 4) {
                drawn.append(Place(rect: clusterRect(in: cells[2], index: index), opensFolder: true))
            }
            return drawn
        case .large:
            if style == .nine {
                let cells = gridRects()
                guard cells.count == 9 else {
                    return []
                }
                if count <= 9 {
                    return cells.prefix(count).map { Place(rect: $0, opensFolder: false) }
                }
                // The ninth place holds the icons past the first eight.
                var drawn = cells.prefix(8).map { Place(rect: $0, opensFolder: false) }
                for index in 0..<min(count - 8, 4) {
                    drawn.append(Place(rect: clusterRect(in: cells[8], index: index), opensFolder: true))
                }
                return drawn
            }
            let geometry = HomeFolderTileGeometry(size: tileSize)
            if count <= 4 {
                return (0..<count).map { Place(rect: geometry.quadrant($0), opensFolder: false) }
            }
            var drawn = (0..<3).map { Place(rect: geometry.quadrant($0), opensFolder: false) }
            for index in 0..<min(count - 3, 4) {
                drawn.append(Place(rect: clusterRect(in: geometry.quadrant(3), index: index), opensFolder: true))
            }
            return drawn
        }
    }

    /// Where the icon at `index` goes when its tile has no place for it: into
    /// the last place, and if that one holds a cluster, into its own slot, so
    /// the extra icons gather where the cluster shows them as they fade.
    func overflowRect(at index: Int, among places: [Place]) -> CGRect? {
        guard let last = places.last else {
            return nil
        }
        guard last.opensFolder else {
            return last.rect
        }
        return clusterRect(in: last.rect, index: max(index, 0) % 4)
    }

    // MARK: The places of each shape

    /// The places a folder's icons take in the glass of its icon: three by
    /// three from the top left.
    private func smallRects() -> [CGRect] {
        let side = min(tileSize.width, tileSize.height)
        let (mini68, gap68) = HomeDesign.folderMini(iconSize: 68)
        let mini = side * (mini68 / 68)
        let gap = side * (gap68 / 68)
        let columns = max(HomeFolderMetrics.columns, 1)
        let total = mini * Double(columns) + gap * Double(columns - 1)
        let origin = (side - total) / 2
        var rects: [CGRect] = []
        for index in 0..<(columns * columns) {
            let column = Double(index % columns)
            let row = Double(index / columns)
            rects.append(CGRect(
                x: origin + column * (mini + gap),
                y: origin + row * (mini + gap),
                width: mini,
                height: mini
            ))
        }
        return rects
    }

    /// The places a wide or tall tile holds along its long side, `division` of
    /// them, each as square as the tile has room for.
    private func cellsAlong(division: Int) -> [CGRect] {
        let span = shape.span
        let width = tileSize.width
        let height = tileSize.height
        let inset = min(width, height) * 0.115
        let gap = min(width, height) * 0.06
        let isAcross = span.columns >= span.rows
        let along = isAcross ? width : height
        let across = isAcross ? height : width
        let count = max(division, 1)
        let cellAlong = (along - inset * 2 - gap * Double(count - 1)) / Double(count)
        let side = min(cellAlong, across - inset * 2)
        var cells: [CGRect] = []
        for index in 0..<count {
            let start = inset + Double(index) * (cellAlong + gap)
            cells.append(isAcross
                ? CGRect(x: start, y: (height - side) / 2, width: side, height: side)
                : CGRect(x: (width - side) / 2, y: start, width: side, height: side))
        }
        return cells
    }

    /// The places nine icons take on a large tile, three by three.
    private func gridRects() -> [CGRect] {
        let side = min(tileSize.width, tileSize.height)
        let originX = (tileSize.width - side) / 2
        let originY = (tileSize.height - side) / 2
        let inset = side * 0.085
        let gap = side * 0.05
        let cell = max((side - inset * 2 - gap * 2) / 3, 0)
        var rects: [CGRect] = []
        for index in 0..<9 {
            let column = Double(index % 3)
            let row = Double(index / 3)
            rects.append(CGRect(
                x: originX + inset + column * (cell + gap),
                y: originY + inset + row * (cell + gap),
                width: cell,
                height: cell
            ))
        }
        return rects
    }

    /// Where the icon `index` of a cluster goes inside `cell`: two by two from
    /// its top left, as the old app's clusters do.
    func clusterRect(in cell: CGRect, index: Int) -> CGRect {
        let spacing = cell.width * 0.08
        let mini = (cell.width - spacing) / 2
        let slot = index % 4
        return CGRect(
            x: cell.minX + Double(slot % 2) * (mini + spacing),
            y: cell.minY + Double(slot / 2) * (mini + spacing),
            width: mini,
            height: mini
        )
    }
}