//
//  HomeScreenModel+Editing.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Edit mode: jiggling icons that can be dragged to a new place, into or out
/// of the dock, onto another page by holding them at the side of the screen,
/// into another icon to make or fill a folder, and around in an open folder
/// or out of it, and removed with their minus badge.
extension HomeScreenModel {
    /// Starts edit mode, as Edit Home Screen or a long press on the wallpaper do.
    func beginEditing() {
        guard !isEditing else {
            return
        }
        if isSearching {
            closeSearch()
        }
        withAnimation(HomeDesign.modeChange) {
            isEditing = true
        }
    }

    /// Starts edit mode from Edit Home Screen in an icon's long-press menu,
    /// once the menu has closed, as on iOS. Started at once, the icons would
    /// start to jiggle and get their badges under the menu's shrinking
    /// preview, which would then land on an icon already tilted.
    func beginEditingAfterMenu() {
        Task { [weak self] in
            try? await Task.sleep(for: HomeDesign.menuCloseDuration)
            self?.beginEditing()
        }
    }

    /// Ends edit mode, as Done or a tap on the wallpaper do. An icon still
    /// being dragged drops where it is, and a folder's name being typed is
    /// kept.
    func endEditing() {
        guard isEditing else {
            return
        }
        // Let go of every pending drag, drop, merge and page-turn first. A
        // delayed task firing after edit mode ended could otherwise put an
        // icon back into a drag, or leave the folder's resize settling and
        // editing unable to finish.
        stopPageTurn()
        reflowTask?.cancel()
        reflowTask = nil
        folderLeaveTask?.cancel()
        folderLeaveTask = nil
        mergeTask?.cancel()
        mergeTask = nil
        pendingTarget = nil
        pendingMerge = nil
        blockedMerge = nil
        menuDragItem = nil
        isMenuDragging = false
        if drag != nil {
            commitDrop()
        }
        // Never leave a stale drag behind: a lingering drag keeps the page's
        // scroll disabled and can keep the folder's lifted state alive after
        // editing was meant to end.
        drag = nil
        isDropping = false
        isDroppingIntoFolder = false
        pendingTarget = nil
        pendingMerge = nil
        blockedMerge = nil
        reflowTask?.cancel()
        reflowTask = nil
        mergeTask?.cancel()
        mergeTask = nil
        folderLeaveTask?.cancel()
        folderLeaveTask = nil
        if let resize = widgetResize {
            widgetResizeEnded(resize.item)
        }
        // A folder still springing into place is done with, so its handle is
        // never left holding a finished drag. The token also stops its old
        // settle task from clearing a future resize.
        if let resize = folderResize {
            if !resize.isSettling {
                folderResizeEnded(resize.item)
            }
            folderResizeToken += 1
            folderResize = nil
            folderResizePreview = nil
        }
        if let openFolderID {
            finishRenaming(openFolderID)
        }
        withAnimation(HomeDesign.modeChange) {
            isEditing = false
        }
    }

    /// Ends edit mode when the wallpaper is tapped.
    func wallpaperTapped() {
        endEditing()
    }

    // MARK: Dragging

    /// Follows the finger moving an icon in edit mode. The first call picks the
    /// icon up; `start` is where the finger first touched it, which keeps the
    /// icon in the same spot under the finger. Over an open folder, its icons
    /// make room for it; elsewhere, see `followOnHomeScreen`.
    func dragChanged(_ item: HomeItem, finger: CGPoint, start: CGPoint) {
        // An empty place holds a page's gap and is never picked up.
        guard isEditing, !item.isBlank, let metrics else {
            return
        }
        if drag == nil {
            guard let origin = layout.slot(of: item) else {
                return
            }
            let center = iconCenter(of: origin, in: layout, metrics: metrics)
            let grabOffset = CGSize(width: center.x - start.x, height: center.y - start.y)
            liftedIconCenter = center
            withAnimation(HomeDesign.reflow) {
                drag = HomeDrag(item: item, origin: origin, grabOffset: grabOffset, target: origin, preview: layout)
            }
        }
        guard let drag, drag.item == item, !isDropping else {
            return
        }
        if !drag.hasMoved, hypot(finger.x - start.x, finger.y - start.y) > HomeDesign.tapSlop {
            self.drag?.hasMoved = true
        }
        let center = CGPoint(x: finger.x + drag.grabOffset.width, y: finger.y + drag.grabOffset.height)
        liftedIconCenter = center
        if let openFolderID, isFolderShown {
            followInFolder(openFolderID, center: center, metrics: metrics)
        } else {
            followOnHomeScreen(center: center, finger: finger, metrics: metrics)
        }
    }

    /// Follows a dragged icon over the Home Screen. Held over another icon, it
    /// makes ready to go into it after a moment; elsewhere the icons make room
    /// for it once it has hovered over a place for a moment, and holding it
    /// at the side of the screen turns the page. A folder that has just let
    /// it out only makes room, until the icon has moved off it.
    private func followOnHomeScreen(center: CGPoint, finger: CGPoint, metrics: HomeMetrics) {
        bounceDockIfRefusing(at: center, metrics: metrics)

        let overDock = metrics.dockContains(center, dockContents(of: drag?.preview ?? layout))

        if overDock {
            followOverDock(center: center, metrics: metrics)
        } else {
            followOverPage(center: center, metrics: metrics)
        }
        updatePageTurn(at: finger, metrics: metrics)
    }

    /// Dock dragging, unchanged: a tight merge hit starts the hover, and an
    /// outer hold only stops its already-delayed reflow. The dock was the
    /// reference feel that formed folders easily.
    private func followOverDock(center: CGPoint, metrics: HomeMetrics) {
        let candidate = mergeCandidate(at: center, metrics: metrics)
        if candidate != blockedMerge {
            blockedMerge = nil
        }
        if let candidate, candidate != blockedMerge {
            reflowTask?.cancel()
            reflowTask = nil
            pendingTarget = nil
            scheduleMerge(into: candidate)
            return
        }

        let hold = mergeCandidate(at: center, metrics: metrics,
                                  zoneScale: HomeDesign.mergeHoldZone)
        if let hold {
            if drag?.mergeTarget != hold {
                cancelMerge()
            }
            reflowTask?.cancel()
            reflowTask = nil
            pendingTarget = nil
        } else {
            cancelMerge()
            scheduleReflow(to: dropSlot(at: center, metrics: metrics))
        }
    }

    /// Page dragging uses zContainer's original delayed-reflow state machine.
    /// The crucial difference from the Dock is NOT the hit rectangle: an
    /// immediate page `move(to:)` changes the target centres before the hover
    /// can arm, so the next drag event misses and reflows again. The Dock only
    /// schedules reflow. Do the same here: hovering an icon cancels reflow and
    /// arms the folder; everywhere else reflow is delayed, not applied now.
    /// Free-placement gaps, large folders and widgets keep their existing
    /// `dropSlot` / `rememberPlace` / `mergeCandidate` behaviour.
    private func followOverPage(center: CGPoint, metrics: HomeMetrics) {
        // Same hit zone and same hover delay as the Dock, which forms folders
        // reliably: the target icon must stay under the finger long enough for
        // the merge timer to arm. Nothing may reflow the page immediately on a
        // drag event, or the target shifts away before that can happen.
        let candidate = mergeCandidate(at: center, metrics: metrics)
        if candidate != blockedMerge {
            blockedMerge = nil
        }
        if let candidate, candidate != blockedMerge {
            reflowTask?.cancel()
            reflowTask = nil
            pendingTarget = nil
            scheduleMerge(into: candidate)
        } else {
            cancelMerge()
            rememberPlace(of: center, metrics: metrics)
            scheduleReflow(to: dropSlot(at: center, metrics: metrics))
        }
    }

    /// Keeps the place on the page the finger is over, which the icon goes
    /// down in when it's let go. It's worked out here, once a move, and used
    /// once, at the drop, so the page isn't re-laid out on every frame.
    private func rememberPlace(of center: CGPoint, metrics: HomeMetrics) {
        guard var drag, case .page(let page, _) = drag.target else {
            return
        }
        let pageMetrics = layout.metrics(forPage: page, on: metrics)
        let place = pageMetrics.gridIndex(nearest: gridPoint(for: center, metrics: pageMetrics))
        guard drag.place != place else {
            return
        }
        // Only remember where the finger is, for the drop. Reflow stays on
        // zContainer's delayed schedule: moving the preview here made the icon
        // under the finger step aside on the very next touch move, so the
        // merge hover could never arm and every pass-by pushed icons around.
        drag.place = place
        self.drag = drag
    }

    /// The page as the drag shows it: the icon at the place the finger is
    /// over, with the places between the icons left open, so the page never
    /// packs itself in order on the way to a place put down by hand. Nil for a
    /// place that isn't on a page, which is laid out as it always was.
    private func placedPreview(of drag: HomeDrag, at target: HomeSlot) -> HomeLayout? {
        guard case .page(let page, _) = target, let place = drag.place, let metrics else {
            return nil
        }
        // Free-gap placement only previews on a cell that is actually empty
        // (nothing there, or a blank gap). Over an existing icon the preview
        // must be the ordinary insertion reflow (`layout.moving`), which
        // leaves the hovered icon in place instead of making it flee — that
        // is what lets a folder merge arm on top of it, exactly like the Dock.
        guard isFreePlace(place, onPage: page, metrics: metrics) else {
            return nil
        }
        return layout.placing(drag.item, with: drag.extras, onPage: page, at: place,
                              near: liftedIconCenter, on: metrics)
    }

    /// Whether `place` on `page` currently holds nothing, or only an empty gap.
    private func isFreePlace(_ place: Int, onPage page: Int, metrics: HomeMetrics) -> Bool {
        guard page >= 0, page < layout.pages.count else { return false }
        let grid = layout.grid(forPage: page, on: metrics)
        guard let occupant = grid.item(covering: place) else { return true }
        let items = layout.pages[page]
        guard occupant < items.count else { return false }
        return items[occupant].isBlank
    }

    /// Follows a dragged icon over the open folder: the folder's icons make
    /// room for it. Held outside the folder for a moment once it's out, the
    /// folder goes back into its icon and lets the icon out onto the Home
    /// Screen. Until then, the icon stays in it wherever it's let go.
    private func followInFolder(_ id: String, center: CGPoint, metrics: HomeMetrics) {
        let folderMetrics = HomeFolderMetrics(metrics)
        if folderMetrics.holds(center) {
            folderLeaveTask?.cancel()
            folderLeaveTask = nil
            scheduleReflow(to: folderSlot(id, at: center, folderMetrics: folderMetrics))
        } else if folderLeaveTask == nil, isFolderSettled {
            reflowTask?.cancel()
            reflowTask = nil
            pendingTarget = nil
            folderLeaveTask = Task { [weak self] in
                try? await Task.sleep(for: HomeDesign.folderLeaveDelay)
                guard !Task.isCancelled else {
                    return
                }
                self?.letOutOfFolder()
            }
        }
    }

    /// Sends the open folder back into its icon while the icon dragged out of
    /// it carries on over the Home Screen. The folder's view stays, hidden,
    /// until the drop, as it holds the drag.
    private func letOutOfFolder() {
        folderLeaveTask = nil
        guard let openFolderID, let metrics else {
            return
        }
        finishRenaming(openFolderID)
        isFolderSettled = false
        withAnimation(HomeDesign.folderZoom) {
            isFolderShown = false
        } completion: { [weak self] in
            guard let self, !isFolderShown, self.openFolderID == openFolderID else {
                return
            }
            isFolderLetOut = true
        }
        blockedMerge = .folder(openFolderID)
        followOnHomeScreen(center: liftedIconCenter, finger: liftedIconCenter, metrics: metrics)
    }

    /// Notes the finger letting go of an icon it held in edit mode. A folder
    /// held and let go without moving opens, as a tap on it does, however long
    /// it was held; anything else that was picked up drops.
    func iconReleased(_ item: HomeItem) {
        // Only the icon actually in hand releases a drag. A release arriving
        // after the drag has already finished, or from another icon, must not
        // open a folder or start any other work.
        guard let drag, drag.item == item, !isDropping else {
            return
        }
        if case .folder(let id) = item, drag.hasMoved == false {
            cancelDrag()
            openFolder(id)
            return
        }
        dragEnded()
    }

    /// Drops the dragged icon where it is: it flies to its new place, settling
    /// back to size on the way, and once there the layout is saved without
    /// the folders and pages left empty. Let go over another icon it was
    /// ready to go into, it shrinks into that icon, which becomes a folder
    /// holding both, or takes it in when it is one.
    func dragEnded() {
        stopPageTurn()
        reflowTask?.cancel()
        reflowTask = nil
        pendingTarget = nil
        folderLeaveTask?.cancel()
        folderLeaveTask = nil
        mergeTask?.cancel()
        mergeTask = nil
        pendingMerge = nil
        blockedMerge = nil
        guard var drag, !isDropping, let metrics else {
            return
        }
        // Only an armed hover (same rule as the Dock) makes a folder on drop.
        // A quick-release zone merged icons that were merely dropped nearby.
        if let mergeTarget = drag.mergeTarget, let slot = drag.preview.slot(of: mergeTarget) {
            // Forming a brand-new folder from one icon dropped onto another:
            // the target icon and the dropped icon both shrink into the first
            // and second places of the new folder's icon, without the folder
            // opening. Ghosts animate them and hide the real cells meanwhile.
            if case .folder = mergeTarget {} else {
                let ghosts = newFolderFormationGhosts(target: mergeTarget, drag: drag, metrics: metrics)
                if !ghosts.isEmpty {
                    self.drag = drag
                    folderFormationGhosts = ghosts
                    isDropping = true
                    isDroppingIntoFolder = true
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard let self, self.isDropping,
                              self.drag?.mergeTarget == mergeTarget,
                              !self.folderFormationGhosts.isEmpty else { return }
                        self.commitMerge()
                    }
                    return
                }
            }
            var destination = iconCenter(of: slot, in: drag.preview, metrics: metrics)
            var dropScale = HomeDesign.intoFolderScale
            // Going into a folder that already exists, every dragged icon
            // flies into the place on that folder's tile where its mini icon
            // will show (the next free place, a cluster slot for a wide, tall
            // or large folder, and so on) and shrinks to that place's size,
            // instead of fading at the folder's center.
            if case .folder = mergeTarget {
                let places = folderDropPlaces(into: mergeTarget, drag: drag, metrics: metrics)
                if let first = places.first {
                    destination = first.center
                    dropScale = first.scale
                }
                for (offset, extra) in drag.extras.enumerated() {
                    if offset + 1 < places.count {
                        drag.landing[extra] = places[offset + 1].center
                    } else {
                        drag.landing[extra] = destination
                    }
                }
            } else {
                for extra in drag.extras {
                    drag.landing[extra] = destination
                }
            }
            dropIntoFolderScale = dropScale
            self.drag = drag
            withAnimation(HomeDesign.drop) {
                liftedIconCenter = destination
                isDropping = true
                isDroppingIntoFolder = true
            } completion: { [weak self] in
                self?.commitMerge()
            }
            return
        }
        let target = dropTarget(at: liftedIconCenter, metrics: metrics)
        // Build the final layout once, from the same place the finger is over,
        // and use it for BOTH the fly-to animation and the committed drop.
        // Previously a free cell could leave `drag.target` at the page's tail
        // slot, so the icon flew to the tail first and then snapped back to
        // `drag.place` when commitDrop re-ran `placing` — the visible bounce.
        let preview = placedPreview(of: drag, at: target)
            ?? layout.moving(drag.item, with: drag.extras, to: target)
        drag.target = target
        drag.preview = preview
        // Each icon that joined lands in its own place, after the first.
        for extra in drag.extras {
            if let slot = preview.slot(of: extra) {
                drag.landing[extra] = iconCenter(of: slot, in: preview, metrics: metrics)
            }
        }
        withAnimation(HomeDesign.reflow) {
            self.drag = drag
        }
        let destination = iconCenter(of: preview.slot(of: drag.item) ?? target, in: preview, metrics: metrics)
        withAnimation(HomeDesign.drop) {
            liftedIconCenter = destination
            isDropping = true
        } completion: { [weak self] in
            self?.commitDrop()
        }
    }

    /// Adds an icon tapped while another is held to what's being moved, as
    /// iOS does with a second finger: it leaves its place, the icons after it
    /// closing up, and flies into the stack under the finger, which counts the
    /// icons it holds. Widgets don't join, nor does a folder while the stack
    /// is in a folder.
    func joinDrag(_ item: HomeItem) {
        guard var drag, !isDropping, let metrics, item != drag.item, !drag.extras.contains(item),
              !item.isWidget, !drag.item.isWidget, !item.isBlank, let slot = drag.preview.slot(of: item) else {
            return
        }
        if item.isFolder, drag.target.folder != nil {
            return
        }
        drag.joinedFrom[item] = iconCenter(of: slot, in: drag.preview, metrics: metrics)
        drag.extras.append(item)
        if drag.mergeTarget == item || (item.isFolder && drag.mergeTarget != nil) {
            drag.mergeTarget = nil
        }
        drag.preview = placedPreview(of: drag, at: drag.target) ?? layout.moving(drag.item, with: drag.extras, to: drag.target)
        withAnimation(HomeDesign.reflow) {
            self.drag = drag
        }
    }

    // MARK: Dragging out of the menu

    /// Offers an icon for dragging out of its menu. UIKit asks as the menu
    /// opens, whether or not the icon is then dragged.
    func offerMenuDrag(of item: HomeItem) {
        menuDragItem = item
    }

    /// The empty in-process item provider every Home Screen drag carries. The
    /// drag session itself only moves the finger; the Home Screen's drop
    /// delegate drives the in-app lifted copy. Shared by app icons, folders
    /// and widgets so all of them can be picked up straight from a long press.
    func menuDragProvider(for item: HomeItem) -> NSItemProvider {
        offerMenuDrag(of: item)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: HomeIconDropDelegate.iconType.identifier, visibility: .ownProcess) { completion in
            completion(Data(), nil)
            return nil
        }
        return provider
    }

    /// Follows the finger dragging an icon out of its menu, as on iOS: the
    /// first move starts edit mode and picks the icon up, and from then on it
    /// moves like any icon dragged in edit mode.
    func menuDragMoved(to finger: CGPoint) {
        guard let item = menuDragItem, !isSearching else {
            return
        }
        if !isMenuDragging {
            isMenuDragging = true
            beginEditing()
        }
        guard drag == nil, let metrics, let origin = layout.slot(of: item) else {
            dragChanged(item, finger: finger, start: finger)
            return
        }
        // The finger may be well away from the icon by the time the drag
        // reaches the Home Screen, so the icon comes to the finger.
        dragChanged(item, finger: finger, start: iconCenter(of: origin, in: layout, metrics: metrics))
    }

    /// Drops an icon dragged out of its menu where it is.
    func menuDragEnded() {
        menuDragItem = nil
        guard isMenuDragging else {
            return
        }
        isMenuDragging = false
        dragEnded()
    }

    /// Puts the dragged icon down at once, where it was picked up.
    func cancelDrag() {
        stopPageTurn()
        reflowTask?.cancel()
        reflowTask = nil
        pendingTarget = nil
        folderLeaveTask?.cancel()
        folderLeaveTask = nil
        mergeTask?.cancel()
        mergeTask = nil
        pendingMerge = nil
        blockedMerge = nil
        drag = nil
        isDropping = false
        isDroppingIntoFolder = false
        dropIntoFolderScale = HomeDesign.intoFolderScale
        folderFormationGhosts = []
        if !isFolderShown {
            openFolderID = nil
        }
    }

    /// Saves the dragged icon's new place: the place on the page the finger
    /// was over, with the places between the icons left empty, so an icon put
    /// down by hand stays where it was put rather than packing in among the
    /// others.
    func commitDrop() {
        guard let drag else {
            return
        }
        // drag.preview is the exact layout dragEnded animated to: committing
        // it guarantees the icon stays in the cell it just flew to instead of
        // being re-placed a second time and jumping.
        finishDrop(with: drag.preview)
    }

    /// The ghosts for first forming a folder from `target` and the icons in
    /// `drag`: the target icon goes to the first place of the new icon-sized
    /// folder tile, the dropped icon to the second, any others after them.
    private func newFolderFormationGhosts(target: HomeItem, drag: HomeDrag,
                                          metrics: HomeMetrics) -> [HomeFolderFormationGhost] {
        guard let slot = drag.preview.slot(of: target) else { return [] }
        let center = iconCenter(of: slot, in: drag.preview, metrics: metrics)
        let side: Double
        switch slot {
        case .dock:
            side = metrics.dockIconSize(dockContents(of: drag.preview))
        case .page, .folder:
            side = metrics.iconSize
        }
        let tileSize = CGSize(width: side, height: side)
        let origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
        let total = 2 + drag.extras.count
        let places = HomeFolderPlaces(shape: .icon, style: .four, tileSize: tileSize).places(count: total)
        guard places.count >= 2 else { return [] }
        func rect(at index: Int) -> CGRect {
            if index < places.count { return places[index].rect }
            return places[places.count - 1].rect
        }
        let targetRect = rect(at: 0)
        var result: [HomeFolderFormationGhost] = [
            HomeFolderFormationGhost(
                item: target,
                // The icon had shrunk to make room for the glass while the
                // drop hovered over it; it carries on from exactly there.
                startCenter: center,
                startScale: side / max(metrics.iconSize, 1) * HomeDesign.mergeIconScale,
                endCenter: CGPoint(x: origin.x + targetRect.midX, y: origin.y + targetRect.midY),
                endScale: max(Double(targetRect.width) / max(Double(metrics.iconSize), 1), 0.05),
                showsGlass: true,
                glassStartScale: HomeDesign.mergeTileScale,
                glassEndScale: 1
            )
        ]
        for (offset, item) in drag.items.enumerated() {
            let rect = rect(at: 1 + offset)
            result.append(HomeFolderFormationGhost(
                item: item,
                startCenter: liftedIconCenter,
                startScale: HomeDesign.liftedScale,
                endCenter: CGPoint(x: origin.x + rect.midX, y: origin.y + rect.midY),
                endScale: max(Double(rect.width) / max(Double(metrics.iconSize), 1), 0.05)
            ))
        }
        return result
    }

    /// Where each dragged icon should land and how big it should be as it
    /// shrinks into an existing folder: the centers (in Home Screen space) and
    /// scales of the places the folder tile shows for the icons being added,
    /// in the order they go in.
    private func folderDropPlaces(into folderItem: HomeItem, drag: HomeDrag,
                                  metrics: HomeMetrics) -> [(center: CGPoint, scale: Double)] {
        guard case .folder(let id) = folderItem, let folder = drag.preview.folders[id],
              let slot = drag.preview.slot(of: folderItem) else {
            return []
        }
        let shape = folder.resolvedShape
        let style = folder.layoutStyle
        let baseCount = folder.items.count(where: { !drag.items.contains($0) })
        let finalCount = baseCount + drag.items.count
        var tileSize = CGSize(width: metrics.iconSize, height: metrics.iconSize)
        var tileOrigin = CGPoint.zero
        switch slot {
        case .page(let page, let index):
            if shape != .icon, let frame = drag.preview.itemFrame(ofPage: page, index: index, on: metrics) {
                tileSize = frame.size
                tileOrigin = frame.origin
            } else {
                let center = drag.preview.center(ofPage: page, index: index, on: metrics)
                tileSize = CGSize(width: metrics.iconSize, height: metrics.iconSize)
                tileOrigin = CGPoint(x: center.x - metrics.iconSize / 2, y: center.y - metrics.iconSize / 2)
            }
        case .dock(let index):
            let contents = dockContents(of: drag.preview)
            let side = metrics.dockIconSize(contents)
            let center = metrics.dockIconCenter(at: index, in: contents)
            tileSize = CGSize(width: side, height: side)
            tileOrigin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
        case .folder:
            return []
        }
        let places = HomeFolderPlaces(shape: shape, style: style, tileSize: tileSize)
            .places(count: max(finalCount, 1))
        guard !places.isEmpty else { return [] }
        var result: [(center: CGPoint, scale: Double)] = []
        for offset in 0..<drag.items.count {
            let index = baseCount + offset
            let rect: CGRect
            if index < places.count {
                rect = places[index].rect
            } else if let overflow = HomeFolderPlaces(shape: shape, style: style, tileSize: tileSize)
                .overflowRect(at: index, among: places) {
                rect = overflow
            } else {
                rect = places[places.count - 1].rect
            }
            let center = CGPoint(x: tileOrigin.x + rect.midX, y: tileOrigin.y + rect.midY)
            let scale = max(Double(rect.width) / max(Double(metrics.iconSize), 1), 0.05)
            result.append((center, scale))
        }
        return result
    }

    /// Puts the dropped icon into the icon it was let go over: at the end of
    /// the folder, or into a new folder made there, holding both, which then
    /// opens, as on iOS. The icons that joined it go in after it.
    private func commitMerge() {
        guard let drag, let target = drag.mergeTarget else {
            commitDrop()
            return
        }
        var merged = layout
        // Free placement: the icon's place becomes a gap rather than closing
        // up, so the icons after it on the page stay where they were instead
        // of each stepping forward one place.
        if case .page(let page, let index)? = merged.slot(of: drag.item),
           page < merged.pages.count, index < merged.pages[page].count {
            merged.pages[page][index] = .blank(UUID().uuidString)
        }
        let folder: String
        if case .folder(let id) = target {
            merged.remove(drag.item)
            merged.insert(drag.item, at: .folder(id, index: .max))
            folder = id
        } else if case .folder(let id)? = merged.makeFolder(of: target, adding: drag.item, named: HomeFolder.defaultName) {
            folder = id
        } else {
            commitDrop()
            return
        }
        for extra in drag.extras {
            merged.remove(extra)
            merged.insert(extra, at: .folder(folder, index: .max))
        }
        // A newly formed folder stays on the page as an icon (it does not
        // open): the two icons shrink into its first two places and hand over
        // to its mini icons.
        finishDrop(with: merged)
    }

    /// Saves the layout a drop leaves, without the folders and pages it left
    /// empty, staying on the page that shows, and puts the dragged icon down.
    /// A folder the icon was dragged out of, hidden since, closes for good.
    private func finishDrop(with dropped: HomeLayout) {
        var final = dropped
        final.removeEmptyFolders()
        final.dissolveSingleIconFolders()
        final.trimTrailingBlanks()
        let currentPage = page ?? 0
        let emptyPagesBefore = final.pages.prefix(currentPage).count(where: \.isEmpty)
        final.removeEmptyPages()
        layout = final
        drag = nil
        isDropping = false
        isDroppingIntoFolder = false
        dropIntoFolderScale = HomeDesign.intoFolderScale
        folderFormationGhosts = []
        if !isFolderShown {
            openFolderID = nil
        }
        page = min(max(currentPage - emptyPagesBefore, 0), final.pages.count - 1)
        HomeLayoutStorage.save(final)
        // A landing observed during the drag was intentionally deferred. Now
        // that the finger is gone, settle it into its reserved pie instead of
        // leaving the icon at reconcile's provisional append position.
        syncInstallReservations()
    }

    /// Where the dragged icon goes if dropped at `center` now: a place in the
    /// open folder while it's over it, back where it was going when it was
    /// let go beside the folder before the folder let it out, or a place on
    /// the Home Screen.
    private func dropTarget(at center: CGPoint, metrics: HomeMetrics) -> HomeSlot {
        guard let openFolderID, isFolderShown else {
            return dropSlot(at: center, metrics: metrics)
        }
        let folderMetrics = HomeFolderMetrics(metrics)
        guard folderMetrics.holds(center) else {
            return drag?.target ?? dropSlot(at: center, metrics: metrics)
        }
        return folderSlot(openFolderID, at: center, folderMetrics: folderMetrics)
    }

    /// The place in an open folder nearest to `center`, on the folder's page
    /// showing. A folder has no gaps, so a place past its last icon means its end.
    private func folderSlot(_ id: String, at center: CGPoint, folderMetrics: HomeFolderMetrics) -> HomeSlot {
        var others = layout
        if let drag {
            others.remove(drag.item)
        }
        let count = others.folders[id]?.items.count ?? 0
        let index = (folderPage ?? 0) * HomeFolder.iconsPerPage + folderMetrics.index(nearest: center)
        return .folder(id, index: min(index, count))
    }

    /// Where an icon held at `center` drops: in the dock when it's over it and
    /// the dock has room, or else on the page showing, beside the icon it's
    /// nearest to, as `slot(beside:)` says. A page has no gaps, so past its
    /// last icon means its end.
    private func dropSlot(at center: CGPoint, metrics: HomeMetrics) -> HomeSlot {
        guard let drag else {
            return .page(page ?? 0, index: 0)
        }
        var others = layout
        others.remove(drag.item)
        // An iPad's dock glass fits what it holds, so a dragged icon reaches
        // the dock where the glass would be with it inside, one place wider.
        // A widget stays on the pages, and so does an icon when the dock is
        // full.
        if !drag.item.isWidget, metrics.dockContains(center, dockContentsHolding(oneMoreThan: others)) {
            guard others.dock.count < HomeLayout.dockCapacity else {
                return drag.target
            }
            guard let spot = dockIcon(near: center, in: drag.preview, metrics: metrics) else {
                return .dock(0)
            }
            let isBefore = metrics.isDockVertical ? center.y < spot.center.y : center.x < spot.center.x
            return slot(beside: spot, isBefore: isBefore, among: others.dock, at: center, metrics: metrics) { .dock($0) }
        }
        let page = page ?? 0
        let othersOnPage = page < others.pages.count ? others.pages[page] : []
        guard let spot = pageIcon(near: center, in: drag.preview, metrics: metrics) else {
            return .page(page, index: othersOnPage.count)
        }
        return slot(beside: spot, isBefore: center.x < spot.center.x, among: othersOnPage, at: center, metrics: metrics) {
            .page(page, index: $0)
        }
    }

    /// Where the dragged icon goes when held near another, which `others`
    /// lists with the icons around it, the dragged one left out, and `place`
    /// turns a position among them into a slot: before it
    /// when held over its left half, after it over its right half. So the
    /// icon the finger moves toward stays put, and the dragged icon can reach
    /// it to go in. Over the middle of an icon it's already beside, the
    /// dragged icon stays where it is rather than swap sides as the finger
    /// wavers, and over its own place, it stays there.
    private func slot(
        beside spot: HomeIconSpot,
        isBefore: Bool,
        among others: [HomeItem],
        at center: CGPoint,
        metrics: HomeMetrics,
        place: (Int) -> HomeSlot
    ) -> HomeSlot {
        guard let drag, spot.item != drag.item, let index = others.firstIndex(of: spot.item) else {
            return place(min(spot.index, others.count))
        }
        let before = place(index)
        let after = place(index + 1)
        // Held over a widget, or holding one over something, the two trade
        // places, as on iOS: the dragged one goes where the other was, after
        // it when it came before it, and before it otherwise.
        if drag.item.isWidget || spot.item.isWidget {
            let page = page ?? 0
            let order = page < layout.pages.count ? layout.pages[page] : []
            if let dragged = order.firstIndex(of: drag.item), let held = order.firstIndex(of: spot.item) {
                return dragged < held ? after : before
            }
            return isBefore ? before : after
        }
        if isOverIcon(spot, center, metrics: metrics), drag.target == before || drag.target == after {
            return drag.target
        }
        return isBefore ? before : after
    }

    /// The icon or widget on the page showing at the place nearest to
    /// `center`, as `shown` has them, or nil when that place is free. A
    /// dragged widget is placed by its top left place, as iOS moves widgets.
    private func pageIcon(near center: CGPoint, in shown: HomeLayout, metrics: HomeMetrics) -> HomeIconSpot? {
        let current = page ?? 0
        guard current < shown.pages.count else {
            return nil
        }
        let pageMetrics = shown.metrics(forPage: current, on: metrics)
        let place = pageMetrics.gridIndex(nearest: gridPoint(for: center, metrics: pageMetrics))
        guard let index = shown.grid(forPage: current, on: metrics).item(covering: place) else {
            return nil
        }
        return HomeIconSpot(item: shown.pages[current][index], index: index, center: shown.center(ofPage: current, index: index, on: metrics))
    }

    /// The point a dragged item is placed by: its center for an icon, and for
    /// a widget the center of its top left place.
    private func gridPoint(for center: CGPoint, metrics: HomeMetrics) -> CGPoint {
        guard let drag else {
            return center
        }
        let span = HomePageGrid.span(of: drag.item, widgets: layout.widgets, folders: layout.folders)
        return CGPoint(
            x: center.x - Double(span.columns - 1) * metrics.pitch.width / 2,
            y: center.y - Double(span.rows - 1) * metrics.pitch.height / 2
        )
    }

    /// The dock icon nearest to `center`, as `shown` has the icons, or nil
    /// when the dock is empty.
    private func dockIcon(near center: CGPoint, in shown: HomeLayout, metrics: HomeMetrics) -> HomeIconSpot? {
        let contents = dockContents(of: shown)
        let spots = shown.dock.indices.map { index in
            HomeIconSpot(item: shown.dock[index], index: index, center: metrics.dockIconCenter(at: index, in: contents), size: metrics.dockIconSize(contents))
        }
        return spots.min { first, second in
            hypot(first.center.x - center.x, first.center.y - center.y) < hypot(second.center.x - center.x, second.center.y - center.y)
        }
    }

    /// Whether an icon held at `point` is over the icon at `spot` itself,
    /// rather than beside it, which is closer in for a smaller icon, as in
    /// an iPad dock whose icons have shrunk to fit.
    private func isOverIcon(_ spot: HomeIconSpot, _ point: CGPoint, metrics: HomeMetrics,
                            zoneScale: CGFloat = HomeDesign.mergeZone) -> Bool {
        let reach = (spot.size ?? metrics.iconSize) * zoneScale
        return abs(point.x - spot.center.x) <= reach && abs(point.y - spot.center.y) <= reach
    }

    /// What the dock holds with room for one more icon than `others` has in
    /// it, as far as it can hold, for telling whether the icon being dragged
    /// is over it.
    private func dockContentsHolding(oneMoreThan others: HomeLayout) -> HomeDockContents {
        HomeDockContents(icons: min(others.dock.count + 1, HomeLayout.dockCapacity), recents: dockRecents.count)
    }

    /// Bounces the iPad's dock when what's being dragged comes over it and
    /// it can't take it, as iPadOS's does on the Home Screen, once a drag:
    /// a widget, or any icon once the dock is full. Going into an icon there
    /// to make a folder still works.
    private func bounceDockIfRefusing(at center: CGPoint, metrics: HomeMetrics) {
        guard let drag, !drag.hasBouncedDock, !SharedModel.isPhone else {
            return
        }
        var others = layout
        others.remove(drag.item)
        guard drag.item.isWidget || others.dock.count >= HomeLayout.dockCapacity,
              metrics.dockContains(center, dockContentsHolding(oneMoreThan: others)) else {
            return
        }
        bounceDock()
    }

    /// The center of the icon at a slot, on screen. A slot on a page is taken
    /// to be on the page showing, and one in a folder in the open folder.
    private func iconCenter(of slot: HomeSlot, in layout: HomeLayout, metrics: HomeMetrics) -> CGPoint {
        switch slot {
        case .page(_, let index):
            layout.center(ofPage: page ?? 0, index: index, on: metrics)
        case .dock(let index):
            metrics.dockIconCenter(at: index, in: dockContents(of: layout))
        case .folder(_, let index):
            folderIconCenter(at: index, metrics: metrics)
        }
    }

    /// Makes room for the dragged icon at `target` once it has stayed there a
    /// moment.
    private func scheduleReflow(to target: HomeSlot) {
        guard target != pendingTarget else {
            return
        }
        pendingTarget = target
        reflowTask?.cancel()
        guard target != drag?.target else {
            return
        }
        reflowTask = Task { [weak self] in
            try? await Task.sleep(for: HomeDesign.reflowDelay)
            guard !Task.isCancelled else {
                return
            }
            self?.move(to: target)
        }
    }

    private func move(to target: HomeSlot) {
        guard var drag else {
            return
        }
        pendingTarget = target
        drag.target = target
        drag.preview = placedPreview(of: drag, at: target) ?? layout.moving(drag.item, with: drag.extras, to: target)
        withAnimation(HomeDesign.reflow) {
            self.drag = drag
        }
    }

    // MARK: Making and filling folders

    /// The icon a dragged one is held over closely enough to go into: an app,
    /// Settings or a folder, on the page showing or in the dock, with the
    /// dragged icon over most of it. A folder being dragged goes into
    /// nothing, as folders don't hold folders.
    private func mergeCandidate(at center: CGPoint, metrics: HomeMetrics,
                                zoneScale: CGFloat = HomeDesign.mergeZone) -> HomeItem? {
        guard let drag, !drag.holdsFolder, !drag.item.isWidget else {
            return nil
        }
        let shown = drag.preview
        let spot = if metrics.dockContains(center, dockContents(of: shown)) {
            dockIcon(near: center, in: shown, metrics: metrics)
        } else {
            // Iterate the page's real icons rather than reverse-looking-up
            // the nearest grid cell: while dragging, the dragged icon's own
            // moving slot can be that nearest cell (or a left gap), which
            // hid the icon actually under the finger and made folders hard
            // to form.
            mergePageIcon(at: center, in: shown, metrics: metrics, zoneScale: zoneScale)
        }
        guard let spot, spot.item != drag.item, !spot.item.isWidget, !spot.item.isBlank,
              isOverIcon(spot, center, metrics: metrics, zoneScale: zoneScale) else {
            return nil
        }
        return spot.item
    }

    /// The nearest real page icon whose merge zone contains `center`, used
    /// for folder hover/drop hit testing independent of grid gaps.
    private func mergePageIcon(at center: CGPoint, in shown: HomeLayout,
                               metrics: HomeMetrics, zoneScale: CGFloat) -> HomeIconSpot? {
        let current = page ?? 0
        guard current < shown.pages.count else {
            return nil
        }
        let items = shown.pages[current]
        var best: HomeIconSpot?
        var bestDistance = CGFloat.infinity
        for (index, item) in items.enumerated() where !item.isBlank {
            let iconCenter = shown.center(ofPage: current, index: index, on: metrics)
            let spot = HomeIconSpot(item: item, index: index, center: iconCenter)
            guard isOverIcon(spot, center, metrics: metrics, zoneScale: zoneScale) else {
                continue
            }
            let distance = hypot(iconCenter.x - center.x, iconCenter.y - center.y)
            if distance < bestDistance {
                bestDistance = distance
                best = spot
            }
        }
        return best
    }

    /// Makes ready to put the dragged icon into `candidate` once it has
    /// hovered there a moment. A folder takes it in at its end, where it
    /// shows on the folder's tile, without the folder opening.
    private func scheduleMerge(into candidate: HomeItem,
                               delay: Duration = HomeDesign.mergeDelay) {
        guard candidate != pendingMerge else {
            return
        }
        cancelMerge()
        pendingMerge = candidate
        mergeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, var drag = self.drag else {
                return
            }
            drag.mergeTarget = candidate
            withAnimation(HomeDesign.mergeHighlight) {
                self.drag = drag
            }
            // A folder held over doesn't open any more: the icon goes in at
            // its end, into the next free place on the folder's tile, and the
            // folder opens only when a drop makes a new one.
        }
    }

    /// Stops making ready to put the dragged icon into another.
    private func cancelMerge() {
        pendingMerge = nil
        mergeTask?.cancel()
        mergeTask = nil
        guard var drag, drag.mergeTarget != nil else {
            return
        }
        drag.mergeTarget = nil
        withAnimation(HomeDesign.mergeHighlight) {
            self.drag = drag
        }
    }

    /// Opens the folder a dragged icon has hovered over, so it can be dropped
    /// in at a place of its choosing. The icon goes in at the folder's end
    /// to begin with, so it stays in wherever it's let go while the folder is
    /// open; held outside the folder, the folder lets it out again.
    private func openFolderWithDrag(_ id: String) {
        // An icon dragged out of a folder has its drag in that folder's view,
        // which another folder opening would take away, freezing the drag.
        // It goes into the end of the folder it's held over instead, when let
        // go there.
        guard openFolderID == nil || openFolderID == id else {
            return
        }
        guard var drag, let items = layout.folders[id]?.items else {
            return
        }
        pendingMerge = nil
        mergeTask = nil
        reflowTask?.cancel()
        reflowTask = nil
        stopPageTurn()
        let target = HomeSlot.folder(id, index: items.count(where: { $0 != drag.item }))
        drag.mergeTarget = nil
        drag.target = target
        drag.preview = layout.moving(drag.item, with: drag.extras, to: target)
        pendingTarget = target
        self.drag = drag
        openFolder(id)
    }

    // MARK: Turning pages while dragging

    /// Starts turning pages while the finger holds the icon at the left or
    /// right side of the screen, and stops when it moves away.
    private func updatePageTurn(at finger: CGPoint, metrics: HomeMetrics) {
        let edge = HomeDesign.pageTurnEdge
        let direction = if metrics.dockContains(finger, dockContents) {
            0
        } else if finger.x < edge {
            -1
        } else if finger.x > metrics.size.width - edge {
            1
        } else {
            0
        }
        guard direction != pageTurnDirection else {
            return
        }
        stopPageTurn()
        pageTurnDirection = direction
        guard direction != 0 else {
            return
        }
        pageTurnTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: HomeDesign.pageTurnDelay)
                guard !Task.isCancelled else {
                    return
                }
                self?.turnPage(by: direction)
            }
        }
    }

    private func stopPageTurn() {
        pageTurnTask?.cancel()
        pageTurnTask = nil
        pageTurnDirection = 0
    }

    /// Turns to the next or previous page with the dragged icon. Past the last
    /// page a new one opens, unless the last page holds only the dragged icon.
    private func turnPage(by direction: Int) {
        guard let drag, let metrics, !isFolderShown else {
            return
        }
        let next = (page ?? 0) + direction
        let pages = drag.preview.pages
        guard next >= 0 else {
            return
        }
        if next >= pages.count {
            let lastPageHasOtherIcons = pages.last?.contains { $0 != drag.item } ?? false
            guard next == pages.count, lastPageHasOtherIcons else {
                return
            }
        }

        var others = layout
        others.remove(drag.item)
        let count = next < others.pages.count ? others.pages[next].count : 0
        let nextMetrics = others.metrics(forPage: next, on: metrics)
        let place = nextMetrics.gridIndex(nearest: gridPoint(for: liftedIconCenter, metrics: nextMetrics))
        let target = HomeSlot.page(next, index: others.grid(forPage: next, on: metrics).item(covering: place) ?? count)
        reflowTask?.cancel()
        pendingTarget = target
        cancelMerge()
        var turned = drag
        turned.target = target
        turned.place = place
        turned.preview = placedPreview(of: turned, at: target) ?? layout.moving(drag.item, with: drag.extras, to: target)
        turned.mergeTarget = nil
        withAnimation(HomeDesign.reflow) {
            self.drag = turned
            page = next
        }
    }

    // MARK: Removing

    /// Asks whether to delete the app behind an icon, or to remove a widget,
    /// as its minus badge does.
    func requestRemoval(of item: HomeItem) {
        if item.isWidget {
            pendingWidgetRemoval = item
            return
        }
        // A folder isn't deleted, only taken apart: its apps go back to the
        // Home Screen.
        if case .folder(let id) = item {
            pendingFolderRemoval = id
            return
        }
        guard case .app(let key) = item, let app = apps[key] else {
            return
        }
        pendingRemoval = app
    }

    /// Asks whether to delete an app, as Remove App does.
    func requestRemoval(of app: LCAppModel) {
        pendingRemoval = app
    }

    /// The question asked before an app is deleted.
    var removalTitle: String {
        "zc.home.deleteTitle %@".localizeWithFormat(pendingRemoval?.displayName ?? "")
    }

    /// Deletes an app, and its data unless the person chose to keep it.
    func removeApp(_ app: LCAppModel, deletingData: Bool) {
        Task {
            await coordinator.uninstall(app, deletingData: deletingData)
        }
    }

    /// Whether an icon shows a minus badge in edit mode. A folder's takes it
    /// apart, Settings can't be removed, and a shared app has to be made
    /// private again in its settings first, as in LiveContainer.
    func isRemovable(_ item: HomeItem) -> Bool {
        if item.isFolder {
            return true
        }
        guard case .app(let key) = item, let app = apps[key] else {
            return false
        }
        return !app.uiIsShared
    }

    /// The question asked before a folder is taken apart.
    var dissolveFolderTitle: String {
        let name = pendingFolderRemoval.flatMap { layout.folders[$0]?.name } ?? ""
        return "zc.home.dissolveTitle %@".localizeWithFormat(name)
    }

    /// Takes the folder apart, its apps back on the Home Screen.
    func dissolvePendingFolder() {
        guard let id = pendingFolderRemoval else {
            return
        }
        pendingFolderRemoval = nil
        withAnimation(HomeDesign.reflow) {
            layout.dissolveFolder(id)
        }
        HomeLayoutStorage.save(layout)
    }
}
