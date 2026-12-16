//
//  HomePageIcons.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The icons and widgets of the pages, side by side, each at its place in
/// its page's grid, plus the icon holding a new app's place while it installs. Only the
/// pages near the one showing are built (HomeScreenModel's `builtPages`), so
/// icons far away don't load, and only the page showing jiggles in edit mode.
struct HomePageIcons: View {
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// How many pages wide the layer is.
    let pageCount: Int
    /// The namespace Settings and app settings zoom out of icons in.
    let zoomNamespace: Namespace.ID

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    var body: some View {
        let currentPage = model.page ?? 0
        let shown = model.displayedLayout

        ZStack(alignment: .topLeading) {
            ForEach(model.visibleGridPlacements) { placement in
                if let widget = model.widget(for: placement.item), let frame = widgetFrame(of: placement.slot, in: shown) {
                    // A widget being resized shows in the frame following the
                    // finger, and settles from it into its place, over
                    // everything else on the page, as SpringBoard lifts it
                    // above the icons that make room for it.
                    let live = liveFrame(of: placement.item)
                    let showing = live ?? frame
                    HomeWidgetCell(
                        item: placement.item,
                        widget: widget,
                        size: frame.size,
                        liveSize: live?.size,
                        metrics: metrics,
                        isLifted: placement.isLifted,
                        isOnScreen: placement.slot.page == currentPage
                    )
                    .position(x: Double(placement.slot.page ?? 0) * metrics.size.width + showing.midX, y: showing.midY)
                    .zIndex(live == nil ? 0 : 1)
                } else if case .folder(let folderID) = placement.item,
                          let folder = shown.folders[folderID],
                          model.folderDrawsLarge(placement.item) {
                    // A folder drawn large takes four icons' places, and its
                    // corner follows the finger while it's resized.
                    let live = model.folderLiveFrame(placement.item)
                    let large = model.isLargeFolder(placement.item)
                    let frame = large ? folderFrame(of: placement.slot, in: shown) : nil
                    let tile = live.map(\.size)
                        ?? frame.map(\.size)
                        ?? CGSize(width: metrics.iconSize, height: metrics.iconSize)
                    let showing = live ?? frame
                    HomeFolderCell(
                        item: placement.item,
                        folder: folder,
                        isLarge: large,
                        size: tile,
                        liveFrame: live,
                        metrics: metrics,
                        isLifted: placement.isLifted,
                        isOnScreen: placement.slot.page == currentPage,
                        darkModeIcon: darkModeIcon
                    )
                    .position(
                        x: Double(placement.slot.page ?? 0) * metrics.size.width
                            + (showing?.midX ?? tileCenter(of: placement.slot, in: shown).x),
                        y: showing?.midY ?? tileCenter(of: placement.slot, in: shown).y
                    )
                    .zIndex(live == nil ? 0 : 1)
                    // Let go, a folder trades its icon for this tile in the
                    // same place, with no fade between them, which would show
                    // the wallpaper through for a frame.
                    .transition(.identity)
                } else {
                    HomeIconCell(
                        item: placement.item,
                        app: app(for: placement.item),
                        metrics: metrics,
                        showsLabel: true,
                        isLifted: placement.isLifted,
                        isOnScreen: placement.slot.page == currentPage,
                        darkModeIcon: darkModeIcon,
                        zoomNamespace: zoomNamespace
                    )
                    // The icons around it move out of its way as it grows, so
                    // it stays at the place it was picked up at.
                    .position(
                        model.folderResizeAnchor(placement.item).map { frame in
                            pagePosition(of: frame, at: placement.slot)
                        } ?? position(of: placement.slot, in: shown)
                    )
                    .zIndex(model.isResizingFolder(placement.item) ? 1 : 0)
                    // A shrinking folder trades this cell for the tile's at the
                    // end of the settle; no insertion transition may play on
                    // the hand-back (its badge and icons used to pop in).
                    // App icons keep the normal fade for install/removal.
                    .transition(placement.item.isFolder ? .identity : .opacity)
                }
            }

            // Parallel downloads: each one holds a real blank place in the
            // layout, so its pie sits exactly where its icon will land and no
            // two pies can share a spot.
            ForEach(queuePlaceholders(in: shown), id: \.job.id) { placement in
                HomeInstallingIcon(
                    metrics: metrics,
                    download: placement.job.download,
                    isWaiting: placement.job.phase == .waiting,
                    installProgressOverride: placement.job.phase == .installing
                        ? Double(coordinator.installProgress) : 0,
                    onCancel: { coordinator.cancelJob(placement.job.bundleID) }
                )
                .position(placement.center)
                .transition(.opacity)
            }

            // Legacy single install (Files import, onboarding, plist) that has
            // no queue job. A queue-driven install is drawn above instead.
            if coordinator.isInstalling && !isUpdatingInstalledApp && activeQueueJob == nil {
                HomeInstallingIcon(
                    metrics: metrics,
                    download: coordinator.downloadHelper
                )
                .position(position(of: shown.nextFreeSlot, in: shown))
                .transition(.opacity)
            }
        }
        .frame(width: metrics.size.width * Double(pageCount), height: metrics.size.height, alignment: .topLeading)
    }

    /// A queued app that is not replacing an app already on the Home Screen,
    /// with the point its pie is drawn at. When the model has written the
    /// reservation blank we use its real slot; before that write lands (or if
    /// it was skipped mid-drag) we compute sequential free slots on a working
    /// copy, so the pies are still shown and never stacked.
    private func queuePlaceholders(in layout: HomeLayout) -> [HomeQueuePlacement] {
        // Once the app is in the model its real icon replaces the reservation
        // in the same pass; don't keep drawing a pie for it, which would fall
        // back to a free slot after the blank became an icon and look like it
        // jumped.
        let installed = Set(model.apps.values.map(\.bundleIdentifier))
        let jobs = coordinator.queuedSlotJobs().filter {
            !installed.contains($0.bundleID) && !model.hasSettledInstall($0.id)
        }
        var working = layout
        return jobs.map { job in
            let blank = HomeScreenModel.installReservation(for: job.id)
            let center: CGPoint
            if let slot = layout.slot(of: blank) {
                center = self.center(of: slot, in: layout)
            } else {
                // Blank not written yet: reserve the same preferred page slot
                // on a throwaway copy so pies still show immediately, in order.
                // Use the exact same allocator as applyInstallReservations.
                // A different fallback here made the pie appear in one cell,
                // then its real reservation—and later the app—in another.
                let probe = HomeItem.blank(HomeScreenModel.installReservationPrefix + UUID().uuidString)
                working.reserveInstallSlot(probe, preferringPage: model.page, on: metrics)
                if let slot = working.slot(of: probe) {
                    center = self.center(of: slot, in: working)
                } else {
                    center = .zero
                }
            }
            return HomeQueuePlacement(job: job, center: center)
        }
    }

    /// The icon-center point for a slot, measured on a layout that contains
    /// the item at that index so it maps to a real grid place.
    private func center(of slot: HomeSlot, in layout: HomeLayout) -> CGPoint {
        guard case .page(let page, let index) = slot else { return .zero }
        let pageMetrics = layout.metrics(forPage: page, on: metrics)
        let place = layout.place(ofPage: page, index: index, on: metrics)
        let cell = pageMetrics.cellCenter(at: place)
        return CGPoint(x: Double(page) * metrics.size.width + cell.x, y: cell.y)
    }

    private struct HomeQueuePlacement: Identifiable {
        let job: NCDownloadJob
        let center: CGPoint
        var id: UUID { job.id }
    }

    /// The queue job currently in its serial install critical section, if any.
    private var activeQueueJob: NCDownloadJob? {
        guard let bundleID = coordinator.activeSourceBundleID else { return nil }
        return coordinator.downloadJob(for: bundleID)
    }

    private func app(for item: HomeItem) -> LCAppModel? {
        guard case .app(let key) = item else {
            return nil
        }
        return model.apps[key]
    }

    /// Whether the active install replaces an app already on the Home Screen.
    /// Its pie is drawn on that icon, so no extra installing slot is added.
    private var isUpdatingInstalledApp: Bool {
        guard let bundleID = coordinator.activeSourceBundleID else { return false }
        return model.apps.values.contains { $0.bundleIdentifier == bundleID }
    }

    /// The center of a frame on the page the slot is on, in this layer's
    /// coordinates.
    private func pagePosition(of frame: CGRect, at slot: HomeSlot) -> CGPoint {
        let page = slot.page ?? 0
        // An icon sits at the top of its cell, its name under it, so the cell
        // is centred below the icon's centre.
        return CGPoint(
            x: Double(page) * metrics.size.width + frame.midX,
            y: frame.midY + (metrics.cellHeight - metrics.iconSize) / 2
        )
    }

    /// The center of an icon with its name, at a slot on a page, in this
    /// layer's coordinates: at its place in the page's grid.
    private func position(of slot: HomeSlot, in shown: HomeLayout) -> CGPoint {
        guard case .page(let page, let index) = slot else {
            return .zero
        }
        let pageMetrics = shown.metrics(forPage: page, on: metrics)
        let cell = pageMetrics.cellCenter(at: shown.place(ofPage: page, index: index, on: metrics))
        return CGPoint(x: Double(page) * metrics.size.width + cell.x, y: cell.y)
    }

    /// The frame on its page of a widget being resized, following its
    /// handle or settling, or nil for any other.
    private func liveFrame(of item: HomeItem) -> CGRect? {
        guard let resize = model.widgetResize, resize.item == item else {
            return nil
        }
        return resize.frame
    }

    /// The center of a folder's tile at its place on its page, in this
    /// layer's coordinates: the icon's center, the tile carrying its name
    /// under it.
    private func tileCenter(of slot: HomeSlot, in shown: HomeLayout) -> CGPoint {
        guard case .page(let page, let index) = slot else {
            return .zero
        }
        let pageMetrics = shown.metrics(forPage: page, on: metrics)
        let center = pageMetrics.iconCenter(at: shown.place(ofPage: page, index: index, on: metrics))
        return CGPoint(x: Double(page) * metrics.size.width + center.x, y: center.y)
    }

    /// The frame on its page of a folder drawn large, or nil for one that
    /// isn't.
    private func folderFrame(of slot: HomeSlot, in shown: HomeLayout) -> CGRect? {
        guard case .page(let page, let index) = slot else {
            return nil
        }
        return shown.itemFrame(ofPage: page, index: index, on: metrics)
    }

    /// The frame on its page of the widget at a slot, or nil for an icon.
    private func widgetFrame(of slot: HomeSlot, in shown: HomeLayout) -> CGRect? {
        guard case .page(let page, let index) = slot else {
            return nil
        }
        return shown.widgetFrame(ofPage: page, index: index, on: metrics)
    }
}
