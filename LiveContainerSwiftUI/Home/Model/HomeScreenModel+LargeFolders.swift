//
//  HomeScreenModel+LargeFolders.swift
//  LiveContainerSwiftUI
//

import CoreGraphics
import SwiftUI

extension HomeScreenModel {
    // MARK: Resizing

    /// Follows a large folder's handle as it's dragged: the corner goes with
    /// the finger, and the places the folder takes go with how far the finger
    /// has been pulled — across for wide, down for tall, both for the large
    /// tile. The icons after it make room at the shape it's heading for, as
    /// they do for a widget. Nothing is saved until it's let go, and one
    /// folder is resized at a time.
    func folderResizeChanged(_ item: HomeItem, finger: CGPoint) {
        guard isEditing, drag == nil, let metrics, case .folder(let id) = item,
              let folder = layout.folders[id], case .page(let page, let index)? = layout.slot(of: item) else {
            return
        }
        if let resize = folderResize {
            if resize.isSettling {
                // The last one is still springing into place: the finger on a
                // handle now takes over, so the corner is never left dead.
                folderResize = nil
                folderResizePreview = nil
            } else if resize.item != item {
                return
            }
        }
        if folderResize == nil {
            let frames = folderFrames(ofPage: page, index: index, folder: folder, on: metrics)
            guard let resize = HomeFolderResize(item: item, id: id, folder: folder, frames: frames,
                                               iconSize: metrics.iconSize) else {
                return
            }
            folderResize = resize
            folderResizePreview = layout
        }
        guard var resize = folderResize else {
            return
        }
        let wasShape = resize.shape
        resize.follow(finger)
        withAnimation(HomeWidgetDesign.folderResizeTracking) {
            folderResize = resize
        }
        if resize.shape != wasShape {
            // The icons make room on the same short spring the corner moves
            // on, rather than a long one of their own that they'd still be
            // riding when the next shape came: that was what made a fast drag
            // stutter. The longer spring is left to the settle at the end.
            var preview = layout
            let oldGrid = layout.grid(forPage: page, on: metrics)
            preview.folders[id]?.shape = resize.shape
            preview.folders[id]?.isLarge = resize.shape.isLarge
            preview.reflowKeepingPlaces(keeping: item, from: oldGrid, onPage: page, on: metrics)
            withAnimation(HomeWidgetDesign.folderResizeTracking) {
                folderResizePreview = preview
            }
        }
    }

    /// Lets go of a folder's handle: it takes the shape the icons made room
    /// for, growing into its own places or shrinking back into its icon, and
    /// the layout is saved if the shape changed.
    func folderResizeEnded(_ item: HomeItem) {
        guard let resize = folderResize, resize.item == item, !resize.isSettling,
              case .folder(let id) = item else {
            return
        }
        // The layout it's saved into is the one that stood before the drag, so
        // the folder keeps the place it was picked up at rather than wherever
        // the preview had pushed it.
        var settled = layout
        if let metrics, case .page(let page, _)? = layout.slot(of: item) {
            let oldGrid = layout.grid(forPage: page, on: metrics)
            settled.folders[id]?.shape = resize.shape
            settled.folders[id]?.isLarge = resize.shape.isLarge
            settled.reflowKeepingPlaces(keeping: item, from: oldGrid, onPage: page, on: metrics)
        } else {
            settled.folders[id]?.shape = resize.shape
            settled.folders[id]?.isLarge = resize.shape.isLarge
            settled.respill(keeping: item)
        }
        // The tile finishes the move it was making, in the same breath the
        // icons take its new places, and only then is the resize let go of, so
        // nothing jumps back to an old shape on the way.
        var settling = resize
        settling.isSettling = true
        settling.settle(into: resize.frames[resize.shape] ?? resize.frame)
        withAnimation(HomeWidgetDesign.folderResizeSettle) {
            folderResize = settling
            layout = settled
        }
        if resize.shape != resize.originalShape {
            HomeLayoutStorage.save(settled)
        }
        folderResizeToken += 1
        let token = folderResizeToken
        Task { @MainActor [weak self] in
            // As long as the spring takes to come to rest.
            try? await Task.sleep(for: .seconds(0.45))
            // A folder never stays between its shapes: once the spring has
            // come to rest its handle is let go of, whatever else went on.
            guard let self, self.folderResizeToken == token,
                  self.folderResize?.isSettling == true else {
                return
            }
            // The tile has come to rest exactly on the icon. Let the resize go
            // without an animation: inside one, handing the large tile cell
            // back to the icon cell replayed their insertion transitions, so
            // the folder's icons and badge popped larger for a frame.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.folderResize = nil
                self.folderResizePreview = nil
            }
        }
    }

    /// The frame a folder takes at each shape its page has room for, its top
    /// left place kept where it is: its icon, two places across, two down, and
    /// the four of a large folder.
    func folderFrames(ofPage page: Int, index: Int, folder: HomeFolder, on metrics: HomeMetrics) -> [HomeFolderShape: CGRect] {
        let pageMetrics = layout.metrics(forPage: page, on: metrics)
        let grid = layout.grid(forPage: page, on: metrics)
        guard index < grid.origins.count, let origin = grid.origins[index] else {
            return [:]
        }
        var frames: [HomeFolderShape: CGRect] = [:]
        let side = pageMetrics.iconSize
        // The icon image's center, NOT the cell's: cellCenter is pushed down
        // by the label, and every widgetFrame below starts at the icon image's
        // top. Using the cell center here made the resize origin too low, so
        // the tile walked down as it grew and jumped back up on settle.
        let center = pageMetrics.iconCenter(at: origin)
        frames[.icon] = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        let columns = max(pageMetrics.columns, 1)
        let rows = max(pageMetrics.rows, 1)
        let column = origin % columns
        let row = origin / columns
        for shape in HomeFolderShape.allCases where shape != .icon {
            let span = shape == .large ? folder.layoutStyle.span : shape.span
            guard column + span.columns <= columns, row + span.rows <= rows else {
                continue
            }
            frames[shape] = pageMetrics.widgetFrame(origin: origin, span: span)
        }
        return frames
    }

    /// Whether the folder `item` is drawn large now: the layout's own shape
    /// for it, whatever its handle is doing.
    func isLargeFolder(_ item: HomeItem) -> Bool {
        guard case .folder(let id) = item else {
            return false
        }
        return layout.folders[id]?.takesLargeTile ?? false
    }

    /// Whether the folder takes the four places of a large folder, whose two
    /// layouts its menu offers. A wide or tall one keeps the layout it has.
    func isFourPlaceFolder(_ item: HomeItem) -> Bool {
        guard case .folder(let id) = item else {
            return false
        }
        return layout.folders[id]?.resolvedShape == .large
    }

    /// The shape a folder's tile is drawn at now, and how far it has come
    /// from an icon to that shape, for its icons to rearrange as it grows and
    /// shrinks.
    func folderShapeProgress(_ item: HomeItem) -> (shape: HomeFolderShape, progress: Double) {
        guard case .folder(let id) = item else {
            return (.icon, 0)
        }
        let resting = layout.folders[id]?.resolvedShape ?? .icon
        guard let resize = folderResize, resize.item == item else {
            return (resting, resting == .icon ? 0 : 1)
        }
        guard resize.shape != .icon else {
            return (.icon, 0)
        }
        let icon = resize.frames[.icon] ?? resize.frame
        let target = resize.frames[resize.shape] ?? resize.frame
        // Progress follows the axis the shape actually grows on. A tall
        // (1x2) folder never changes width, so a width-only measure saw zero
        // span and snapped to 1 immediately: its icons jumped into the
        // stretched layout while the tile was still one row high, looking
        // like a tiny folder. Wide measures across, tall down, and a large
        // tile takes whichever axis has come further.
        let horizontal: Double? = {
            let span = target.width - icon.width
            guard span > 0 else { return nil }
            return min(max((resize.frame.width - icon.width) / span, 0), 1)
        }()
        let vertical: Double? = {
            let span = target.height - icon.height
            guard span > 0 else { return nil }
            return min(max((resize.frame.height - icon.height) / span, 0), 1)
        }()
        let progress = max(horizontal ?? 0, vertical ?? 0, (horizontal == nil && vertical == nil) ? 1 : 0)
        return (resize.shape, progress)
    }

    /// Where a folder being resized stays put on its page: the frame it was
    /// picked up at, so the icons reflowing around it don't move it under the
    /// finger.
    func folderResizeAnchor(_ item: HomeItem) -> CGRect? {
        guard let resize = folderResize, resize.item == item else {
            return nil
        }
        return resize.frames[resize.originalShape]
    }

    /// Whether the folder `item`'s corner handle is being dragged.
    func isResizingFolder(_ item: HomeItem) -> Bool {
        folderResize?.item == item
    }

    /// Switches a large folder to another layout, as its menu's two style
    /// buttons do, and saves it at once: the icons after it make room for
    /// the places the new style takes.
    func setFolderStyle(_ style: HomeFolderStyle, for item: HomeItem) {
        guard case .folder(let id) = item, var folder = layout.folders[id],
              folder.resolvedShape == .large, folder.layoutStyle != style else {
            return
        }
        var updated = layout
        folder.style = style
        updated.folders[id] = folder
        updated.respill(keeping: item)
        withAnimation(HomeDesign.reflow) {
            layout = updated
        }
        HomeLayoutStorage.save(updated)
    }

    /// How far the folder gives past its largest shape while its handle is
    /// pulled further, across and down, as a share of itself.
    func folderStretch(_ item: HomeItem) -> CGSize {
        guard let resize = folderResize, resize.item == item else {
            return CGSize(width: 0, height: 0)
        }
        return CGSize(width: resize.stretchX, height: resize.stretchY)
    }

    /// Whether the folder `item` is drawn as a tile, rather than as an icon:
    /// it takes more than an icon's place, or its handle is being dragged,
    /// which follows the finger from an icon's look all the way there.
    func folderDrawsLarge(_ item: HomeItem) -> Bool {
        if let resize = folderResize, resize.item == item {
            return true
        }
        if case .folder(let id) = item {
            return layout.folders[id]?.takesLargeTile ?? false
        }
        return false
    }

    /// The folder `item` as it shows now, when it's drawn large, or nil for
    /// anything else.
    func largeFolder(_ item: HomeItem) -> HomeFolder? {
        guard isLargeFolder(item), case .folder(let id) = item else {
            return nil
        }
        return displayedLayout.folders[id]
    }

    /// The frame a folder follows while its handle is dragged, or nil for a
    /// folder that isn't being resized.
    func folderLiveFrame(_ item: HomeItem) -> CGRect? {
        guard let resize = folderResize, resize.item == item else {
            return nil
        }
        return resize.frame
    }
}
