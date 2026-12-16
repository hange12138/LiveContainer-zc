//
//  HomeFolderCell.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Where a large folder's icons sit on its 2x2 tile, as the old app and zc 2.0
/// lay one out: the first three icons large in the top left, top right and
/// bottom left quadrants, and the rest small in a 2x2 cluster in the bottom
/// right. A folder of four icons or fewer fills all four quadrants instead,
/// its fourth icon where the cluster would be.
struct HomeFolderTileGeometry {
    let width: Double
    let height: Double
    /// How far in from the edges the quadrants start.
    let insetX: Double
    let insetY: Double
    /// How far apart the quadrants are.
    let spacing: Double
    /// One quadrant's side.
    let quadrant: Double
    /// Where the square quadrant layout starts in a tile that is not square,
    /// while it is being stretched between two shapes.
    let originX: Double
    let originY: Double

    init(size: CGSize) {
        width = size.width
        height = size.height
        // Lay the quadrants out in the tile's shorter side and keep that
        // square centered in the live frame. While a large folder is dragged
        // into a wide one, its height shrinks before its shape changes: taking
        // the size from the width alone left the quadrants taller than the
        // glass and sticking out of its bottom, instead of shrinking and
        // moving with it.
        let side = min(size.width, size.height)
        originX = (size.width - side) / 2
        originY = (size.height - side) / 2
        insetX = side * 0.115
        insetY = side * 0.115
        spacing = side * 0.1
        quadrant = max((side - insetX * 2 - spacing) / 2, 0)
    }

    /// The rect of the quadrant at `index`, in the tile's coordinates.
    func quadrant(_ index: Int) -> CGRect {
        CGRect(
            x: originX + insetX + Double(index % 2) * (quadrant + spacing),
            y: originY + insetY + Double(index / 2) * (quadrant + spacing),
            width: quadrant,
            height: quadrant
        )
    }

}

/// A folder drawn large, over four icons' places, as the old app draws its 2x2
/// folder: glass with its first three icons large in their quadrants and the
/// rest small in a 2x2 cluster in the bottom right, or all four quadrants
/// filled when it holds four icons or fewer. Tapping an icon in a quadrant
/// opens that app, as the App Library does; tapping the cluster, the glass or
/// the name opens the folder. In edit mode it jiggles, shows its minus badge
/// and can be dragged to a new place, or resized back to an icon by the handle
/// on its corner, the whole tile blurred while the corner follows the finger.
///
/// One view draws both sizes, so a folder's handle keeps its finger while the
/// folder shrinks back into its icon.
struct HomeFolderCell: View {
    /// The folder's item on the page.
    let item: HomeItem
    /// The folder, or nil while it's going away.
    let folder: HomeFolder?
    /// Whether it's drawn large, or is on its way there or back.
    let isLarge: Bool
    /// The tile's size on the page at its size: an icon's, or the four
    /// places' a large folder takes.
    let size: CGSize
    /// Its frame on the page as its handle drags it, or nil when it isn't
    /// being resized.
    var liveFrame: CGRect?
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// Whether this folder is being dragged. Its view stays put and hidden
    /// while a copy follows the finger, so the drag gesture on it keeps going.
    let isLifted: Bool
    /// Whether the folder is on the page showing. Only those jiggle in edit mode.
    let isOnScreen: Bool
    /// Whether the icons show in their dark versions.
    let darkModeIcon: Bool

    @Environment(HomeScreenModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isHeld = false

    /// An icon the tile draws: the item, where it sits on the tile, and
    /// whether touching it opens the folder rather than the app.
    private struct DrawnIcon: Identifiable {
        let item: HomeItem
        let rect: CGRect
        let opensFolder: Bool
        /// How solid it shows: the icons a large folder has no place for fade
        /// out as it grows.
        var opacity: Double = 1
        /// Whether this icon has no place on the tile and is fading away, so
        /// it shows under the ones that do.
        var isLeaving = false
        var id: String {
            item.id
        }
    }

    var body: some View {
        let shown = tileSize
        let radius = cornerRadius(of: shown)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        content(shown: shown, radius: radius)
            // An open folder's tile steps aside for its panel, while the name
            // stays where it is under it.
            .opacity(isOpenFolder ? 0 : 1)
            .contentShape(shape)
            .contentShape(.contextMenuPreview, shape)
            // In edit mode the folder's own drag gesture moves it. UIKit's
            // long-press context menu and drag session stay off then, as they
            // fought the first drag and could hold the folder in a stuck
            // drag; they stay on while a drag that began in the menu is
            // still running.
            .modifier(HomeFolderContextMenu(item: item, enabled: !model.isEditing || model.isMenuDragging))
            .highPriorityGesture(editDrag, including: model.isEditing ? .all : .subviews)
            .onChange(of: isHeld) { wasHeld, isHeld in
                if wasHeld && !isHeld {
                    model.iconReleased(item)
                }
            }
            // The badge and the resize handle sit over the folder, outside the
            // drag gesture, so touching them isn't taken for a drag.
            .overlay(alignment: .topLeading) {
                if model.isEditing && !isLifted {
                    HomeWidgetResizeHandle(size: shown, cornerRadius: radius) { finger, _ in
                        model.folderResizeChanged(item, finger: finger)
                    } onEnd: {
                        model.folderResizeEnded(item)
                    }
                    .transition(HomeWidgetResizeHandle.transition(size: shown, cornerRadius: radius))
                    // A folder's badge takes it apart, so it's always there
                    // in edit mode, as a small folder's is.
                    HomeMinusBadge(title: model.title(of: item), action: requestRemoval)
                        .position(x: badgeInset, y: badgeInset)
                }
            }
            // Past the largest shape the stretch deforms the whole tile with
            // its corner handle and minus badge, pinned to the top leading
            // corner, so the handle travels with the pulled corner instead of
            // staying at the unstretched size.
            .scaleEffect(x: 1 + stretch.width, y: 1 + stretch.height, anchor: .topLeading)
            // Under the tile, as far below it as an icon's name is, without
            // making the tile taller than its frame: the page centres a large
            // folder on the four places it takes. The name shifts with the
            // stretched tile's bottom edge and center but its text keeps its
            // normal size.
            .overlay(alignment: .top) {
                HomeIconLabel(title: folder?.name ?? "")
                    .frame(width: shown.width, height: HomeDesign.labelLineHeight)
                    .offset(
                        x: shown.width * stretch.width / 2,
                        y: shown.height * (1 + stretch.height) + HomeDesign.labelSpacing
                    )
                    .accessibilityHidden(true)
            }
            // Always jiggle with the page in edit mode, including while the
            // corner is dragged or settling: stopping and restarting the
            // deterministic jiggle here made it jump in phase at the hand-off
            // to the small icon cell (the top-left badge twitched upward).
            .homeJiggle(
                isActive: model.isEditing && isOnScreen && !reduceMotion && !isLifted,
                seed: jiggleSeed
            )
            .opacity(isLifted ? 0 : 1)
            .animation(nil, value: isLifted)
            .onDisappear {
                if isHeld { model.iconReleased(item) }
            }
            // A folder being opened zooms out of its tile and back into it, so
            // the tile hides and comes back at once, with no fade.
            .animation(nil, value: isOpenFolder)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(model.title(of: item))
            .accessibilityHidden(isLifted)
    }

    /// The size the tile shows at: the frame following its handle while it's
    /// resized, or its size on the page.
    /// The badge's inset from the corner. A large tile keeps the larger
    /// widget inset; as it shrinks back to an icon the inset eases to the
    /// small icon's, so the badge doesn't jump toward the corner at the end.
    private var badgeInset: Double {
        let large = HomeWidgetDesign.minusBadgeInset
        let small = HomeDesign.minusBadgeInset
        return small + (large - small) * min(max(largeProgress, 0), 1)
    }

    /// How far the tile is stretched past its size while the corner is
    /// pulled further.
    private var stretch: CGSize {
        model.folderStretch(item)
    }

    private var tileSize: CGSize {
        if let liveFrame {
            return CGSize(
                width: max(liveFrame.width, metrics.iconSize),
                height: max(liveFrame.height, metrics.iconSize)
            )
        }
        return size
    }

    /// Whether this folder's handle is being dragged, rather than the tile
    /// settling into the size it was let go at.
    private var isResizing: Bool {
        guard let resize = model.folderResize, resize.item == item else {
            return false
        }
        return !resize.isSettling
    }

    /// Whether the folder is open over the Home Screen, or zooming back into
    /// its tile, which hides meanwhile.
    private var isOpenFolder: Bool {
        guard case .folder(let id) = item, id == model.openFolderID else {
            return false
        }
        return model.isFolderShown || model.drag == nil
    }

    /// The corner radius of a tile `size`: an icon's for an icon-sized one, and
    /// the old app's 0.17 of the side once it's large.
    private func cornerRadius(of size: CGSize) -> Double {
        // Shared with the lifted drag copy, so a moving wide/tall folder
        // keeps the same corners it has at rest.
        HomeFolderCorner.radius(size: size, progress: largeProgress)
    }

    /// How far the tile is from an icon to the shape it takes: 0 at the icon,
    /// 1 once it has grown into that shape, and the share between while its
    /// corner is dragged.
    private var largeProgress: Double {
        let shown = model.folderShapeProgress(item)
        return shown.shape == .icon ? 0 : shown.progress
    }

    /// The tile at `shown`: at rest the one tile, and while its corner is
    /// dragged the morph of the two sizes, as the old app draws it.
    @ViewBuilder
    private func content(shown: CGSize, radius: Double) -> some View {
        // One tile drawn at the size the corner has it, so its icons and its
        // glass grow and shrink with it as the finger drags, as the folder in
        // the reference video does, rather than trading two fixed faces.
        tile(shown: shown, radius: radius)
            .frame(width: shown.width, height: shown.height)
    }

    /// The glass with its icons on it. Each icon opens its own app; the glass
    /// behind them, and the cluster, open the folder.
    private func tile(shown: CGSize, radius: Double) -> some View {
        let drawn = drawnItems

        return ZStack(alignment: .topLeading) {
            // The glass itself takes the taps no icon covers, and opens the
            // folder.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: openFolder)
                .frame(width: shown.width, height: shown.height)

            ForEach(drawn) { icon in
                artwork(icon.item, size: icon.rect.width)
                    .frame(width: icon.rect.width, height: icon.rect.height)
                    .contentShape(.rect)
                    .onTapGesture {
                        if icon.opensFolder {
                            openFolder()
                        } else {
                            openApp(icon.item)
                        }
                    }
                    .opacity(icon.opacity)
                    // An icon on its way into the last place passes under the
                    // icons that place shows, rather than over them.
                    .zIndex(icon.isLeaving ? -1 : 0)
                    .offset(x: icon.rect.minX, y: icon.rect.minY)
                    // Rect changes ride the same transaction as the tile
                    // frame (the finger-tracking spring while dragging and
                    // the settle spring on release), so the icons always
                    // travel with the tile and never lag in an old shape.
            }
        }
        .frame(width: shown.width, height: shown.height, alignment: .topLeading)
        .homeFolderGlass(cornerRadius: radius)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }

    /// The icons the tile draws, with the places they take at the shape it's
    /// at: an icon's three by three grid while it's small, as its icon shows
    /// them, and the places of a wide, tall or large tile once it has grown.
    /// In between each icon moves from its place in the icon to its place on
    /// the tile as the corner is dragged, so the folder's icons rearrange as
    /// it grows and shrinks.
    private var drawnItems: [DrawnIcon] {
        let items = Array((folder?.items ?? []).prefix(HomeFolder.tileIcons))
        guard !items.isEmpty else {
            return []
        }
        let shown = model.folderShapeProgress(item)
        let progress = shown.shape == .icon ? 0 : shown.progress
        let side = min(tileSize.width, tileSize.height)
        let small = smallRects(in: side)
        // The places the tile holds at the shape it is, from the same table
        // the zoom that opens it uses, so its icons leave and come back to
        // the places they were showing in.
        let table = HomeFolderPlaces(shape: shown.shape, style: folder?.layoutStyle ?? .four, tileSize: tileSize)
        let places = table.places(count: items.count)
        var drawn: [DrawnIcon] = []

        for (index, item) in items.enumerated() {
            let from = small.indices.contains(index) ? small[index] : (places.last?.rect ?? .zero)
            if places.indices.contains(index) {
                let place = places[index]
                drawn.append(DrawnIcon(
                    item: item,
                    rect: mix(from, place.rect, progress),
                    opensFolder: place.opensFolder,
                    opacity: 1
                ))
            } else if small.indices.contains(index) {
                // An icon the tile has no place for moves into the last place
                // as the tile grows, and fades out there rather than where it
                // started, so it reads as joining the cluster; shrinking, it
                // comes back out of it into its small-grid cell.
                let target = table.overflowRect(at: index, among: places) ?? from
                drawn.append(DrawnIcon(
                    item: item,
                    rect: mix(from, target, progress),
                    opensFolder: true,
                    opacity: max(1 - progress * 1.6, 0),
                    isLeaving: true
                ))
            } else {
                // A small folder only shows its first nine icons: icons past
                // the grid must stay hidden at the icon size instead of
                // piling up in its last cell while the large tile shrinks.
                let target = table.overflowRect(at: index, among: places)
                    ?? small.last ?? places.last?.rect ?? .zero
                drawn.append(DrawnIcon(
                    item: item,
                    rect: mix(small.last ?? from, target, progress),
                    opensFolder: true,
                    opacity: 0,
                    isLeaving: true
                ))
            }
        }
        return drawn
    }

    private func smallRects(in side: Double) -> [CGRect] {
        let (mini68, gap68) = HomeDesign.folderMini(iconSize: 68)
        let mini = side * (mini68 / 68)
        let gap = side * (gap68 / 68)
        let columns = max(HomeFolderMetrics.columns, 1)
        let total = mini * Double(columns) + gap * Double(columns - 1)
        let originX = (tileSize.width - total) / 2
        let originY = (tileSize.height - total) / 2
        var rects: [CGRect] = []
        for index in 0..<(columns * columns) {
            let column = Double(index % columns)
            let row = Double(index / columns)
            rects.append(CGRect(
                x: originX + column * (mini + gap),
                y: originY + row * (mini + gap),
                width: mini,
                height: mini
            ))
        }
        return rects
    }

    /// Where an icon sits on its way from `from` to `to`, `progress` of the
    /// way along.
    private func mix(_ from: CGRect, _ to: CGRect, _ progress: Double) -> CGRect {
        CGRect(
            x: from.minX + (to.minX - from.minX) * progress,
            y: from.minY + (to.minY - from.minY) * progress,
            width: from.width + (to.width - from.width) * progress,
            height: from.height + (to.height - from.height) * progress
        )
    }
    @ViewBuilder
    private func artwork(_ item: HomeItem, size: Double) -> some View {
        HomeFolderMiniIcon(item: item, size: size, darkModeIcon: darkModeIcon)
    }

    /// A number that stays the same for this folder, so it always jiggles its
    /// own way.
    private var jiggleSeed: Int {
        item.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    }

    /// In edit mode a folder is picked up as soon as the finger moves past
    /// the tap slop: no extra hold delay that could fail mid-drag and leave
    /// the folder stuck. A still tap falls through to open the folder.
    private var editDrag: some Gesture {
        DragGesture(minimumDistance: HomeDesign.tapSlop,
                    coordinateSpace: .named(HomeDesign.coordinateSpace))
            .updating($isHeld) { _, isHeld, _ in
                isHeld = true
            }
            .onChanged { value in
                model.dragChanged(item, finger: value.location, start: value.startLocation)
            }
            // Also end on the gesture's own end, so a release isn't lost if
            // the gesture state resets without reporting it, which left the
            // folder stuck in hand and edit mode unable to finish.
            .onEnded { _ in
                model.iconReleased(item)
            }
    }

    /// Opens the app behind one of the folder's icons, as the App Library opens
    /// one from a category.
    private func openApp(_ item: HomeItem) {
        guard model.drag == nil, !isResizing else {
            return
        }
        model.open(item)
    }

    private func openFolder() {
        guard model.drag == nil, !isResizing else {
            return
        }
        if case .folder(let id) = item {
            model.openFolder(id)
        }
    }

    private func requestRemoval() {
        model.requestRemoval(of: item)
    }
}


/// The folder icon's long-press menu and its drag out of that menu, switched
/// off while edit mode's own drag is active.
private struct HomeFolderContextMenu: ViewModifier {
    let item: HomeItem
    let enabled: Bool

    @Environment(HomeScreenModel.self) private var model

    func body(content: Content) -> some View {
        if enabled {
            content
                .contextMenu {
                    HomeIconMenu(item: item, app: nil)
                }
                // A folder can be carried straight out of its long-press menu,
                // as an app icon can; the Home Screen's drop delegate drives
                // the lifted folder copy.
                .onDrag {
                    model.menuDragProvider(for: item)
                } preview: {
                    Color.clear.frame(width: 1, height: 1)
                }
        } else {
            content
        }
    }
}
