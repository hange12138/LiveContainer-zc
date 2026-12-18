//
//  HomeScreenModel.swift
//  LiveContainerSwiftUI
//

import Combine
import SwiftUI

/// The Home Screen's state: the layout of the icons, the page showing, edit
/// mode and the icon being dragged, search, and the screens and questions
/// that open over it. It keeps the layout in line with the installed apps and
/// saves it whenever it changes. Opening, editing, searching and moving
/// between pages live in this type's extensions; the AppLaunchCoordinator does
/// the installing, launching and removing.
@MainActor
@Observable
final class HomeScreenModel {
    /// Launches, installs and removes apps.
    @ObservationIgnored let coordinator: AppLaunchCoordinator
    /// The installed apps and the hidden-app state.
    @ObservationIgnored let sharedModel: SharedModel
    /// Where everything sits on the current screen, which the main window's
    /// Home Screen hands over whenever the screen's size changes. Dragging and
    /// the launch zoom read it. Views don't follow its changes; on iPad they
    /// read `padMetrics` instead.
    @ObservationIgnored var metrics: HomeMetrics?
    /// The same as `metrics` on iPad, where views follow it: search, so its
    /// panels and icons fit a window as it is resized or rotated, and the
    /// wallpaper preview until Settings has measured itself. It stays nil on
    /// iPhone, where those views keep reading `metrics` and so keep the size
    /// they opened with, as they always have.
    var padMetrics: HomeMetrics?

    /// The apps the Home Screen shows, by their Home Screen key. Hidden apps
    /// aren't among them.
    private(set) var apps: [String: LCAppModel] = [:]
    /// Jobs whose real icon has already replaced their reservation. Needed
    /// when a source's bundle id differs from the installed app's: filtering
    /// by that source id alone would otherwise allocate the same job again.
    @ObservationIgnored private var settledInstallJobIDs = Set<UUID>()
    /// Where the icons are, as saved.
    var layout: HomeLayout

    /// The page showing, as the paging scroll view reports it.
    var page: Int? = 0
    /// The pages whose icons are built: the page showing and its neighbors,
    /// and while the pages move, every page they pass on the way. Pages
    /// further away have no views, so their icons don't load or jiggle.
    var builtPages = -1...1
    /// Whether the page dots show in place of "Search", which they do while
    /// the pages move.
    var showsPageDots = false
    @ObservationIgnored var pageDotsTask: Task<Void, Never>?
    /// Whether a finger is scrubbing along the page dots, which keeps them up.
    @ObservationIgnored var isScrubbingPages = false

    /// Whether the icons jiggle and can be moved and removed.
    var isEditing = false
    /// The icon being dragged in edit mode, or nil.
    var drag: HomeDrag?
    /// Where the dragged icon's center is, on screen. Only the dragged icon's
    /// copy reads it, so moving the finger doesn't redraw the other icons.
    var liftedIconCenter: CGPoint = .zero
    /// Whether the dragged icon has been let go and is flying to its place,
    /// settling back to the size and look of the icon it is about to become.
    var isDropping = false
    /// Whether the dragged icon has been let go over another icon and is
    /// shrinking into the folder it makes or joins there.
    var isDroppingIntoFolder = false
    /// How small a dropped icon gets as it shrinks into the folder place it
    /// is going to: the size of that place on the folder's tile over an
    /// icon's size, so it lands exactly on the spot the mini icon appears.
    var dropIntoFolderScale: Double = HomeDesign.intoFolderScale
    /// While a new folder is forming from a drop onto another icon: the
    /// target icon and all dropped icons flying from full size into their
    /// slots on the new folder's tile. Empty at every other time.
    var folderFormationGhosts: [HomeFolderFormationGhost] = []
    @ObservationIgnored var pendingMerge: HomeItem?
    @ObservationIgnored var mergeTask: Task<Void, Never>?
    @ObservationIgnored var folderLeaveTask: Task<Void, Never>?
    /// A folder that has just let the dragged icon out, which the icon goes
    /// into again only once it has moved off the folder's icon, so the folder
    /// doesn't open again at once under a finger still over it.
    @ObservationIgnored var blockedMerge: HomeItem?

    /// The folder open over the Home Screen, by its id, or nil.
    var openFolderID: String?
    /// Whether the open folder shows, out of its icon. It goes back into its
    /// icon before `openFolderID` clears, and while an icon dragged out of it
    /// is still being moved, when the folder's view stays, hidden, holding
    /// the drag.
    var isFolderShown = false
    /// Whether the open folder has finished zooming out of its icon, when its
    /// panel's own icons, which can be tapped and dragged, take over from
    /// the ones that zoom.
    var isFolderSettled = false
    /// Whether the open folder has gone back into its icon for an icon dragged
    /// out of it. Its view stays to hold that drag, but draws nothing, rather
    /// than a copy of the folder's icon where it was as the Home Screen moves.
    var isFolderLetOut = false
    /// The page of the open folder that shows, as its paging scroll view
    /// reports it.
    var folderPage: Int? = 0
    /// Whether the open folder's name is being typed.
    var isEditingFolderName = false
    @ObservationIgnored var pendingTarget: HomeSlot?
    /// The icon whose menu last opened, which UIKit offers for dragging out of
    /// the menu.
    @ObservationIgnored var menuDragItem: HomeItem?
    /// Whether an icon dragged out of its menu is moving across the Home
    /// Screen. Icon menus keep their actions until it is dropped.
    var isMenuDragging = false
    @ObservationIgnored var reflowTask: Task<Void, Never>?
    @ObservationIgnored var pageTurnDirection = 0
    @ObservationIgnored var pageTurnTask: Task<Void, Never>?

    /// Whether search is open over the Home Screen.
    var isSearching = false
    /// How far a pull down on the pages has brought search in, from 0 to 1,
    /// while the finger is still down. Search follows it until the pull ends.
    var searchPull = 0.0
    /// What the person typed into search.
    var searchText = ""

    /// The screen open over the Home Screen, such as Settings.
    var presentedScreen: HomePresentedScreen?
    /// Whether a screen covers the Home Screen completely, from the moment it
    /// opens until it has closed. The status bar then follows that screen's
    /// appearance instead of the Home Screen's dark one.
    var isCoveredByScreen = false

    /// The app the person asked to remove, while the question shows.
    var pendingRemoval: LCAppModel?
    /// The widget the person asked to remove, while the question shows.
    var pendingWidgetRemoval: HomeItem?
    /// The folder asked to be taken apart, by its id, whose question shows.
    var pendingFolderRemoval: String?
    /// The widget being resized by its handle in edit mode, or settling at
    /// its size once let go, or nil.
    var widgetResize: HomeWidgetResize?
    /// The folder being resized by its corner handle in edit mode, or nil.
    var folderResize: HomeFolderResize?
    /// Bumped whenever the resize is settled or let go, so a settle task from
    /// an earlier resize can't clear a newer one.
    var folderResizeToken = 0
    /// The layout as a folder's resize would leave it, while it's dragged.
    var folderResizePreview: HomeLayout?
    /// The layout with that widget at the size the other icons make room
    /// for. It's apart from the resize, which follows the finger with a
    /// quicker spring than the icons make room with.
    var widgetResizePreview: HomeLayout?
    /// Whether the widget gallery is open, from edit mode's Edit menu.
    var isAddingWidget = false
    /// Whether Customize is open, from edit mode's Edit menu.
    var isCustomizing = false
    /// Whether Files is open to pick an IPA to install.
    var isChoosingIPA = false
    /// How to add an app once the screen over the Home Screen has closed,
    /// as Settings' Add App row asks.
    @ObservationIgnored var pendingAddition: HomeAddition?
    /// Whether the question asking for an install link shows.
    var isEnteringInstallURL = false
    /// The install link being typed.
    var installURL = ""
    /// An app asked to go on the iPhone's own Home Screen from its long-press
    /// menu, for AppShortcutPresenter to put there.
    var shortcutRequest: AppShortcutRequest?

    /// The app zooming open from its icon, just before zContainer turns into it.
    var launchZoom: HomeLaunchZoom?
    /// On iPhone, whether the split screen's first half holds an app and the
    /// second waits for one, which the Home Screen then offers there.
    var isPickingSplitApp = false
    /// The container of the app in the split screen's first half, which the
    /// apps offered for the second leave out.
    var splitFirstDataUUID: String?
    /// Whether an app picked for the split screen is on its way.
    var isOpeningSplitApp = false
    /// Whether the apps the multitask dock's plus offers show.
    var isAddingMultitaskApp = false
    @ObservationIgnored var launchZoomContinuation: CheckedContinuation<Void, Never>?

    /// The recent apps the iPad's dock keeps, as saved, including any that
    /// went into the dock since and don't show; `dockRecents` are those that do.
    var dockRecentsStore = HomeDockRecents()
    /// Whether the iPad's dock shows recent apps, as Settings > Appearance
    /// says. The Home Screen view keeps it up to date.
    var showsDockRecents = HomeDockRecents.isEnabled
    /// How many times the iPad's dock has bounced, for being full when an
    /// icon was held over it. The dock bounces each time it goes up.
    var dockBounces = 0
    /// The icon whose screen, Settings or an app's settings, zooms out of its
    /// place among the dock's recent apps rather than out of its own icon,
    /// while the screen it was opened with shows.
    var zoomsFromRecent: HomeItem?

    /// Loads the saved layout, or makes the first one from LiveContainer's
    /// custom order or the install order, and brings it in line with the apps.
    /// When zContainer comes back from an app, it opens on the page the app
    /// was opened from, as iOS does.
    init(coordinator: AppLaunchCoordinator) {
        self.coordinator = coordinator
        sharedModel = coordinator.sharedModel
        let apps = coordinator.sharedModel.apps
        if let saved = HomeLayoutStorage.load() {
            layout = saved
        } else {
            layout = .firstLaunch(apps: apps, customOrder: HomeLayoutStorage.legacyCustomOrder())
            HomeLayoutStorage.save(layout)
        }
        let returnPage = min(HomeLayoutStorage.takeReturnPage(), max(layout.pages.count - 1, 0))
        page = returnPage
        builtPages = (returnPage - 1)...(returnPage + 1)
        syncApps(apps)
        loadDockRecents()
        observeDownloadJobs()
    }

    /// Tracks the download queue outside any one SwiftUI `onChange`, so a
    /// reservation is written the moment a job is added or changes phase
    /// even while the Sources page covers the Home Screen. `withObservation`
    /// fires once per change, so re-register from its `onChange`.
    private func observeDownloadJobs() {
        withObservationTracking {
            for job in coordinator.downloadJobs {
                _ = job.id
                _ = job.phase
                _ = job.isUpdate
            }
            // Finished installs hold their blank until the icon settles.
            for (jobID, landing) in coordinator.pendingLanding {
                _ = jobID
                _ = landing.bundleID
                _ = landing.homeKey
                _ = landing.order
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.syncInstallReservations()
                self.observeDownloadJobs()
            }
        }
    }

    /// Reports every change to the list of apps the Home Screen shows. The
    /// Home Screen view passes each new list to `syncApps(_:)`.
    var appsPublisher: Published<[LCAppModel]>.Publisher {
        sharedModel.$apps
    }

    /// The layout on screen: the saved one, or while an icon is dragged, the
    /// one with the icon where it would drop.
    var displayedLayout: HomeLayout {
        widgetResizePreview ?? folderResizePreview ?? drag?.preview ?? layout
    }

    /// Whether an icon joined the one being dragged. Its place where the
    /// stack would land stays empty, its view hidden there, until it lands.
    private func isJoined(_ item: HomeItem) -> Bool {
        drag?.extras.contains(item) == true
    }

    /// The icons on the pages and where each one shows.
    var gridPlacements: [HomePlacement] {
        gridPlacements(onPages: nil)
    }

    /// The same, for the pages from `pages` on only, so a Home Screen of many
    /// pages doesn't lay out every one of them on each frame of a drag.
    func gridPlacements(onPages pages: ClosedRange<Int>?) -> [HomePlacement] {
        let shown = displayedLayout
        var placements: [HomePlacement] = []
        placements.reserveCapacity(HomePageGrid.maximumPlaces * max(pages?.count ?? 1, 1))
        let wanted = pages ?? 0...(shown.pages.count - 1)
        var emittedDragged = false
        for page in wanted where shown.pages.indices.contains(page) {
            let items = shown.pages[page]
            for (index, item) in items.enumerated() where !item.isBlank {
                if let drag, item == drag.item {
                    // Keep the dragged icon's placement in its original spot
                    // in the ForEach instead of removing and appending it.
                    // Reordering the array mid-gesture made SwiftUI rebuild
                    // the cell on the first drag, dropping the drag; small
                    // folders hit it every time.
                    let slot = drag.target.page != nil ? drag.target : drag.origin
                    placements.append(HomePlacement(item: item, slot: slot, isLifted: true))
                    emittedDragged = true
                } else {
                    placements.append(HomePlacement(item: item, slot: .page(page, index: index), isLifted: isJoined(item)))
                }
            }
        }
        if let drag, drag.origin.page != nil, !emittedDragged {
            let slot = drag.target.page != nil ? drag.target : drag.origin
            placements.append(HomePlacement(item: drag.item, slot: slot, isLifted: true))
        }
        return placements
    }

    /// The icons in a folder and where each one shows. An icon dragged out of
    /// the folder keeps its view here, hidden, so its drag goes on.
    func folderPlacements(_ id: String) -> [HomePlacement] {
        let items = displayedLayout.folders[id]?.items ?? []
        var placements: [HomePlacement] = []
        var emittedDragged = false
        for (index, item) in items.enumerated() {
            if let drag, item == drag.item {
                let slot = drag.target.folder == id ? drag.target : drag.origin
                placements.append(HomePlacement(item: item, slot: slot, isLifted: true))
                emittedDragged = true
            } else {
                placements.append(HomePlacement(item: item, slot: .folder(id, index: index), isLifted: isJoined(item)))
            }
        }
        if let drag, drag.origin.folder == id, !emittedDragged {
            let slot = drag.target.folder == id ? drag.target : drag.origin
            placements.append(HomePlacement(item: drag.item, slot: slot, isLifted: true))
        }
        return placements
    }

    /// The icons on the pages that are built, and the icon being dragged,
    /// whose view has to stay so its drag gesture goes on. The page showing
    /// and its neighbors always count as built, even before `builtPages`
    /// catches up with a new page.
    var visibleGridPlacements: [HomePlacement] {
        let current = page ?? 0
        let built = min(builtPages.lowerBound, current - 1)...max(builtPages.upperBound, current + 1)
        return gridPlacements(onPages: built)
    }

    /// The icons in the dock and where each one shows.
    var dockPlacements: [HomePlacement] {
        let shown = displayedLayout
        var placements: [HomePlacement] = []
        var emittedDragged = false
        for (index, item) in shown.dock.enumerated() {
            if let drag, item == drag.item {
                let slot = drag.target.isInDock ? drag.target : drag.origin
                placements.append(HomePlacement(item: item, slot: slot, isLifted: true))
                emittedDragged = true
            } else {
                placements.append(HomePlacement(item: item, slot: .dock(index), isLifted: isJoined(item)))
            }
        }
        if let drag, drag.origin.isInDock, !emittedDragged {
            let slot = drag.target.isInDock ? drag.target : drag.origin
            placements.append(HomePlacement(item: drag.item, slot: slot, isLifted: true))
        }
        return placements
    }

    /// How many pages there are to swipe through. A queued download already
    /// holds a blank place in the layout, so it counts through `pages`; only
    /// the legacy single install (a file or link) needs a page counted here.
    var pageCount: Int {
        let layout = displayedLayout
        var count = layout.pages.count

        if coordinator.isInstalling {
            let activeInQueue = coordinator.activeSourceBundleID
                .flatMap { coordinator.downloadJob(for: $0) } != nil
            let updatesExisting = coordinator.activeSourceBundleID.map { bundleID in
                apps.values.contains { $0.bundleIdentifier == bundleID }
            } ?? false
            if !activeInQueue && !updatesExisting, let page = layout.nextFreeSlot.page {
                count = max(count, page + 1)
            }
        }
        return max(count, 1)
    }

    /// The id prefix of the blank that holds a queued download's place.
    static var installReservationPrefix: String { HomeItem.installReservationPrefix }

    /// The blank holding `jobID`'s place while it downloads.
    static func installReservation(for jobID: UUID) -> HomeItem {
        .blank(installReservationPrefix + jobID.uuidString)
    }

    /// Reserves a place for every queued download and drops the places whose
    /// download ended, so each pie sits in a real, stable slot and the icon
    /// it installs lands there instead of at the next free slot.
    func syncInstallReservations() {
        // Never re-lay the page out under a finger.
        guard drag == nil, !isDropping else { return }
        var updated = layout
        // A landing can arrive after installIpaFile published the app. Settle
        // here as well as in syncApps, because this observation is the next
        // callback in that ordering; applying blanks alone cannot move an app
        // that reconcile already appended somewhere else.
        settleInstallReservations(in: &updated, apps: sharedModel.apps)
        applyInstallReservations(in: &updated)
        guard updated != layout else { return }
        withAnimation(HomeDesign.reflow) {
            layout = updated
        }
        HomeLayoutStorage.save(updated)
    }

    /// Whether a job's pie has already become its real app icon.
    func hasSettledInstall(_ jobID: UUID) -> Bool {
        settledInstallJobIDs.contains(jobID)
    }

    /// Adds the blanks the queue needs and removes the ones it no longer
    /// does. Returns whether the layout changed.
    @discardableResult
    private func applyInstallReservations(in layout: inout HomeLayout) -> Bool {
        let before = layout
        let jobs = coordinator.queuedSlotJobs()
        // Blanks still wanted: active downloads plus installs that finished
        // but whose icon has not replaced its blank yet. The latter survive
        // their queue job being removed.
        var wanted = Set(jobs.map { Self.installReservationPrefix + $0.id.uuidString })
        for jobID in coordinator.pendingLanding.keys {
            wanted.insert(Self.installReservationPrefix + jobID.uuidString)
        }

        for page in layout.pages.indices {
            layout.pages[page].removeAll { item in
                guard case .blank(let id) = item else { return false }
                return id.hasPrefix(Self.installReservationPrefix) && !wanted.contains(id)
            }
        }

        // Every active non-update job owns a slot, even when another copy
        // with the same bundle id is already installed: choosing "install
        // another copy" creates a new home key and must still land in its pie,
        // not at reconcile's first free cell at the top of the page.
        for job in jobs where !settledInstallJobIDs.contains(job.id) {
            let blank = Self.installReservation(for: job.id)
            guard layout.slot(of: blank) == nil else { continue }
            // Fill a gap the user left on the visible page first, so the pie
            // appears in an actual empty cell near the top rather than after
            // the last icon; only a page with no gap grows at its end.
            layout.reserveInstallSlot(blank, preferringPage: page, on: metrics ?? .reference)
        }
        layout.removeEmptyPages()
        return layout != before
    }

    /// Turns a reservation back into the icon it held a place for, once that
    /// app is on the screen: the icon moves from wherever the install put it
    /// into its pie's place. Finished installs are read from `pendingLanding`
    /// too, because their queue job may already have been removed.
    ///
    /// Takes the same app list `reconcile` is about to be given, so the key
    /// written here is one reconcile keeps: reading the live data manager
    /// while reconciling against an older publish let reconcile filter the
    /// freshly placed icon out, and the app then came back at the next free
    /// slot — one place past its pie.
    private func settleInstallReservations(in layout: inout HomeLayout, apps newApps: [LCAppModel]) {
        var keyByBundle: [String: String] = [:]
        var unplacedKeys: [String] = []
        let availableKeys = Set(newApps.compactMap(\.homeKey))
        for app in newApps {
            guard let key = app.homeKey else { continue }
            // Only keys not already on the screen are candidates: a key that
            // is already placed is either this install's update or another
            // copy, and must never be pulled out of its own cell to fill a pie.
            if layout.slot(of: .app(key)) == nil, !unplacedKeys.contains(key) {
                unplacedKeys.append(key)
                if keyByBundle[app.bundleIdentifier] == nil {
                    keyByBundle[app.bundleIdentifier] = key
                }
            }
        }

        // Finished installs settle first, each into its own pie. A still
        // downloading/waiting job must never consume another app's new key:
        // that fallback is what put the first-finished app into an earlier
        // job's slot ("the third download jumped to the front").
        struct Placement {
            let id: UUID
            let bundleID: String
            let homeKey: String?
            let isLanded: Bool
        }
        var placements: [Placement] = coordinator.pendingLanding
            .sorted { ($0.value.order, $0.key.uuidString) < ($1.value.order, $1.key.uuidString) }
            .map { Placement(id: $0.key, bundleID: $0.value.bundleID,
                             homeKey: $0.value.homeKey, isLanded: true) }

        let landedIDs = Set(placements.map(\.id))
        for job in coordinator.queuedSlotJobs() where !landedIDs.contains(job.id) {
            // Covers an install whose app published just before its landing
            // record was written; resolved by bundle id below.
            placements.append(Placement(id: job.id, bundleID: job.bundleID,
                                        homeKey: nil, isLanded: false))
        }

        // pendingLanding order equals serial install (append) order, so the
        // first landed pie pairs with the first not-yet-placed new home key.
        // If an app key was appended by reconcile at the page's front cell
        // (a first free cell), `replace` removes it from there and restores
        // it into its own pie cell, so it can never remain at the front.
        for placement in placements {
            let blank = Self.installReservation(for: placement.id)
            // No blank means an update, which already sits at its own icon.
            guard layout.slot(of: blank) != nil else {
                if coordinator.pendingLanding[placement.id] != nil {
                    coordinator.acknowledgeLanding(placement.id)
                }
                continue
            }

            var key: String?
            // The exact key remains eligible even if reconcile already put it
            // at the page's first free cell. `replace` removes that provisional
            // icon and puts it back into this job's blank.
            if let exact = placement.homeKey, availableKeys.contains(exact) {
                key = exact
            } else if let byBundle = keyByBundle[placement.bundleID] {
                key = byBundle
            } else if placement.isLanded, let next = unplacedKeys.first {
                // A source can report a different bundle id than the built
                // app, or homeKey can differ from the record. Installs are
                // serial, so the earliest landed pie owns the earliest new
                // key. Only finished installs use this fallback; an active
                // download can never steal a new icon.
                key = next
            }

            guard let key else {
                // The app list has not published this install yet: keep the
                // pie and landing record for the next sync.
                continue
            }
            unplacedKeys.removeAll { $0 == key }
            keyByBundle = keyByBundle.filter { $0.value != key }
            layout.replace(blank, with: .app(key))
            settledInstallJobIDs.insert(placement.id)
            if coordinator.pendingLanding[placement.id] != nil {
                coordinator.acknowledgeLanding(placement.id)
            }
        }
        layout.removeEmptyPages()
    }

    /// Brings the layout in line with the apps the Home Screen shows: new
    /// apps take the next free slot, and removed or hidden apps leave theirs.
    /// When that leaves fewer pages, the last one shows instead of one that
    /// is gone.
    func syncApps(_ newApps: [LCAppModel]) {
        defer {
            clampPage()
        }
        var lookup: [String: LCAppModel] = [:]
        var keys: [String] = []
        for app in newApps {
            guard let key = app.homeKey, lookup[key] == nil else {
                continue
            }
            lookup[key] = app
            keys.append(key)
        }
        apps = lookup

        var updated = layout
        // Settle finished downloads BEFORE reconciling: the blank becomes its
        // app in place, so reconcile sees that key as already placed and does
        // not append it at the end first (which moved every icon and replayed
        // a second animation — the "installed icon jumps and icons scatter").
        settleInstallReservations(in: &updated, apps: newApps)
        updated.reconcile(withAppKeys: keys)
        applyInstallReservations(in: &updated)
        if updated != layout {
            withAnimation(HomeDesign.reflow) {
                layout = updated
            }
            HomeLayoutStorage.save(updated)
        }
        // A folder whose last app went away closes with it, and one that lost
        // its last page shows the page now last.
        if let openFolderID, updated.folders[openFolderID] == nil, drag == nil {
            self.openFolderID = nil
            isFolderShown = false
        } else if let openFolderID, let folder = updated.folders[openFolderID], let folderPage, folderPage >= folder.pageCount {
            self.folderPage = folder.pageCount - 1
        }

        guard var drag else {
            return
        }
        if updated.slot(of: drag.item) == nil {
            cancelDrag()
        } else {
            // An icon that joined and has gone since stays gone.
            drag.extras.removeAll { updated.slot(of: $0) == nil }
            drag.preview = updated.moving(drag.item, with: drag.extras, to: drag.target)
            self.drag = drag
        }
    }

    /// Ends edit mode, closes search and closes the screen open over the Home
    /// Screen, so it shows what a link just started, such as an install.
    func showHomeScreen() {
        presentedScreen = nil
        if isSearching {
            closeSearch()
        }
        if isEditing {
            endEditing()
        }
    }

    /// Follows a link zContainer was opened with: links that do something in
    /// an app, or bring up zContainer, show the Home Screen, as do
    /// certificates sent to zContainer and requests from Zeus, whose
    /// questions show over it.
    func handle(_ route: HomeRoute) {
        switch route {
        case .home, .app, .certificate, .certificateFile, .zeusRequests:
            showHomeScreen()
        }
    }
}
