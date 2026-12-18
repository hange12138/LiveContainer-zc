//
//  HomeLayout+Grid.swift
//  LiveContainerSwiftUI
//

import CoreGraphics

extension HomeLayout {
    /// Whether the item is a folder drawn large, which takes four places and
    /// so lays its page out on the widget pages' grid.
    func isLargeFolder(_ item: HomeItem) -> Bool {
        if case .folder(let id) = item {
            return folders[id]?.takesLargeTile ?? false
        }
        return false
    }

    /// The metrics a page lays out with on a screen: the screen's own, or on
    /// an iPad in portrait, iPadOS's four columns for a page with widgets.
    func metrics(forPage page: Int, on metrics: HomeMetrics) -> HomeMetrics {
        guard page >= 0, page < pages.count, pages[page].contains(where: \.isWidget) else {
            return metrics
        }
        return metrics.forWidgetPage
    }

    /// Where a page's items sit on a screen.
    func grid(forPage page: Int, on metrics: HomeMetrics) -> HomePageGrid {
        let pageMetrics = self.metrics(forPage: page, on: metrics)
        let items = page >= 0 && page < pages.count ? pages[page] : []
        let folders = self.folders
        return HomePageGrid(items: items, widgets: widgets, folders: folders, columns: pageMetrics.columns, rows: pageMetrics.rows)
    }

    /// The place on its page of the item at `index`: its top left place for a
    /// widget. One past the page's items, or one that doesn't fit, takes the
    /// place an app added there would.
    func place(ofPage page: Int, index: Int, on metrics: HomeMetrics) -> Int {
        let grid = grid(forPage: page, on: metrics)
        if index >= 0, index < grid.origins.count, let origin = grid.origins[index] {
            return origin
        }
        // Where an app after the page's items would go.
        let items = page >= 0 && page < pages.count ? pages[page] : []
        let pageMetrics = self.metrics(forPage: page, on: metrics)
        let extended = HomePageGrid(items: items + [.app("")], widgets: widgets, folders: folders, columns: pageMetrics.columns, rows: pageMetrics.rows)
        return extended.origins.last.flatMap { $0 } ?? min(index, pageMetrics.iconsPerPage - 1)
    }

    /// The center on screen of the item at `index` on a page: its icon's
    /// center, or a widget's.
    func center(ofPage page: Int, index: Int, on metrics: HomeMetrics) -> CGPoint {
        if let frame = itemFrame(ofPage: page, index: index, on: metrics) {
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        let pageMetrics = self.metrics(forPage: page, on: metrics)
        return pageMetrics.iconCenter(at: place(ofPage: page, index: index, on: metrics))
    }

    /// The frame on screen of the item at `index` on a page when it takes
    /// more than one place — a widget's block, or a large folder's four — or
    /// nil for an icon and for one that doesn't fit.
    func itemFrame(ofPage page: Int, index: Int, on metrics: HomeMetrics) -> CGRect? {
        if let frame = widgetFrame(ofPage: page, index: index, on: metrics) {
            return frame
        }
        guard page >= 0, page < pages.count, index >= 0, index < pages[page].count,
              case .folder(let id) = pages[page][index], folders[id]?.takesLargeTile == true else {
            return nil
        }
        let grid = grid(forPage: page, on: metrics)
        guard index < grid.origins.count, let origin = grid.origins[index] else {
            return nil
        }
        let span = folders[id]?.span ?? (columns: 2, rows: 2)
        return self.metrics(forPage: page, on: metrics).widgetFrame(origin: origin, span: span)
    }

    /// The frame on screen of the widget at `index` on a page, or nil when
    /// the item there isn't a widget or doesn't fit.
    func widgetFrame(ofPage page: Int, index: Int, on metrics: HomeMetrics) -> CGRect? {
        guard page >= 0, page < pages.count, index >= 0, index < pages[page].count,
              case .widget(let id) = pages[page][index], let widget = widgets[id] else {
            return nil
        }
        let grid = grid(forPage: page, on: metrics)
        guard index < grid.origins.count, let origin = grid.origins[index] else {
            return nil
        }
        return self.metrics(forPage: page, on: metrics).widgetFrame(origin: origin, span: widget.size.span)
    }

    // MARK: Free placement

    /// The layout with `item`, and the icons that joined it, put down at the
    /// place on `page` the finger was over, the places between the icons left
    /// empty rather than closed up, so a page keeps the gaps its icons are put
    /// around by hand. An icon already in that place steps aside only when the
    /// icon being dropped is over it, which `near` says: a page keeps its
    /// icons where they are while one is carried past them. Nil when the drop
    /// can't be made out.
    func placing(_ item: HomeItem, with extras: [HomeItem], onPage page: Int, at place: Int,
                 near center: CGPoint? = nil, on metrics: HomeMetrics) -> HomeLayout? {
        let targetPage = max(page, 0)
        // Where the icon came from, while it's still in the layout.
        var cameFrom: Int?
        if case .page(let fromPage, let fromIndex)? = slot(of: item), fromPage == targetPage {
            let grid = self.grid(forPage: fromPage, on: metrics)
            if grid.origins.indices.contains(fromIndex) {
                cameFrom = grid.origins[fromIndex] ?? nil
            }
        }
        var cleared = self
        cleared.remove(item)
        for extra in extras {
            cleared.remove(extra)
        }
        while cleared.pages.count <= targetPage {
            cleared.pages.append([])
        }
        let pageMetrics = cleared.metrics(forPage: targetPage, on: metrics)
        let capacity = max(pageMetrics.iconsPerPage, 1)
        let wanted = min(max(place, 0), capacity - 1)
        let items = cleared.pages[targetPage]
        let grid = cleared.grid(forPage: targetPage, on: metrics)
        var entries: [(item: HomeItem, place: Int)] = []
        for (index, existing) in items.enumerated() where grid.origins.indices.contains(index) {
            guard let origin = grid.origins[index] else {
                continue
            }
            entries.append((existing, origin))
        }
        var taken = Set(entries.map { $0.place })
        var wantedPlace = wanted
        if let occupant = entries.firstIndex(where: { $0.place == wantedPlace }) {
            if entries[occupant].item.isBlank {
                // The place is a gap already: the icon fills it, and no gap
                // needs to open anywhere else.
                entries.remove(at: occupant)
                taken.remove(wantedPlace)
            }
        }
        if let occupant = entries.firstIndex(where: { $0.place == wantedPlace }) {
            let occupantItem = entries[occupant].item
            // An icon is only asked to step aside when the one being dropped is
            // over it. Carried past an icon with a gap between them, the drop
            // takes the free place nearest the finger instead, so nothing
            // moves that wasn't gone over.
            let overIt = center.map { isOver(occupantItem, place: wantedPlace, at: $0, of: cleared, onPage: targetPage, on: metrics) } ?? true
            if overIt {
                // The icon in the way takes the place the dragged one left, or
                // the nearest free one when it came from another page or the
                // dock.
                var aside = cameFrom
                if aside == wantedPlace || aside.map({ taken.contains($0) }) == true {
                    aside = nil
                }
                aside = aside ?? nearestFreePlace(to: wantedPlace, within: capacity, taken: taken)
                if let aside {
                    entries[occupant].place = aside
                    taken.insert(aside)
                }
            } else if let free = nearestFreePlace(to: wantedPlace, within: capacity, taken: taken) {
                wantedPlace = free
                taken.insert(free)
            }
        }
        entries.append((item, wantedPlace))
        entries.sort { $0.place < $1.place }

        var built: [HomeItem] = []
        for entry in entries {
            built = padded(built, to: entry.place, landing: entry.item, onPage: targetPage, of: cleared, on: metrics)
            built.append(entry.item)
        }
        for extra in extras {
            built.append(extra)
        }
        var placed = cleared
        placed.pages[targetPage] = built
        placed.spill(from: targetPage)
        return placed
    }

    /// Whether the icon being dropped, at `center`, is over the icon at
    /// `place`: its own frame, an icon wide, reaching into the places beside
    /// it, so that carrying an icon next to another, or onto a widget or a
    /// large folder, makes that one give way as it does on iOS. A drop that
    /// touches the other icon at all counts, not only one that lands on its
    /// middle.
    private func isOver(_ item: HomeItem, place: Int, at center: CGPoint, of layout: HomeLayout,
                        onPage page: Int, on metrics: HomeMetrics) -> Bool {
        let pageMetrics = layout.metrics(forPage: page, on: metrics)
        let frame: CGRect
        if let index = layout.grid(forPage: page, on: metrics).item(covering: place),
           let itemFrame = layout.itemFrame(ofPage: page, index: index, on: metrics) {
            frame = itemFrame
        } else {
            frame = pageMetrics.iconFrame(around: pageMetrics.iconCenter(at: place))
        }
        let lifted = pageMetrics.iconFrame(around: center)
        // A widget or a large folder gives way a little less eagerly than an
        // icon, so that passing one doesn't shove it around.
        let slack = frame.width > lifted.width * 1.5 ? 0.0 : HomeDesign.grabSlop
        return frame.insetBy(dx: -slack, dy: -slack).intersects(lifted)
    }

    /// The free place nearest `place` on a page of `capacity` places, out of
    /// the places `taken` has, or nil when the page is full.
    private func nearestFreePlace(to place: Int, within capacity: Int, taken: Set<Int>) -> Int? {
        for distance in 1...max(capacity, 1) {
            for candidate in [place - distance, place + distance]
            where candidate >= 0 && candidate < capacity && !taken.contains(candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Rebuilds `page` after a folder's shape changed (grow or shrink) while
    /// keeping every other real item at the place it already showed on screen.
    /// Gaps are re-inserted with blank spacers so shrinking a large folder
    /// back into its icon restores the gaps it had swallowed instead of
    /// pulling a bottom-row icon up into a gap under the folder. Any item
    /// whose old place is now covered by the folder lands at the next free
    /// place, and `respill(keeping:)` sends whatever no longer fits to the
    /// next page, never the folder being resized.
    mutating func reflowKeepingPlaces(keeping kept: HomeItem, from oldGrid: HomePageGrid,
                                      onPage page: Int, on metrics: HomeMetrics) {
        guard page >= 0, page < pages.count else { return }
        let items = pages[page]
        var entries: [(item: HomeItem, place: Int)] = []
        for (index, item) in items.enumerated() where !item.isBlank {
            let origin: Int
            if index < oldGrid.origins.count, let existing = oldGrid.origins[index] {
                origin = existing
            } else {
                // An item the old grid couldn't place stays after those that
                // were placed, never dropped from the page.
                origin = entries.last?.place ?? 0
            }
            entries.append((item, origin))
        }
        entries.sort { $0.place < $1.place }
        var built: [HomeItem] = []
        for entry in entries {
            built = padded(built, to: entry.place, landing: entry.item, onPage: page, of: self, on: metrics)
            built.append(entry.item)
        }
        pages[page] = built
        respill(keeping: kept)
    }

    /// `items` with empty places after them until the icon that comes next
    /// would land at `place` or past it, on the page `layout` lays out.
    private func padded(_ items: [HomeItem], to place: Int, landing item: HomeItem, onPage page: Int,
                        of layout: HomeLayout, on metrics: HomeMetrics) -> [HomeItem] {
        // Each gap added moves the item further along the page, so the fewest
        // gaps that reach `place` is found by halving the room left rather
        // than trying every count: a drag asks for this on every place it
        // crosses, and a page of gaps tried one at a time stalls the finger.
        func landed(after count: Int) -> Int? {
            var probe = items
            probe.append(contentsOf: (0..<count).map { _ in HomeItem.blank(UUID().uuidString) })
            return landing(of: item, after: probe, onPage: page, of: layout, on: metrics)
        }
        let most = HomePageGrid.maximumPlaces
        guard let none = landed(after: 0) else {
            return items
        }
        if none >= place {
            return items
        }
        var low = 0
        var high = most
        while low + 1 < high {
            let middle = (low + high) / 2
            if let reached = landed(after: middle), reached < place {
                low = middle
            } else {
                high = middle
            }
        }
        var padded = items
        padded.append(contentsOf: (0..<high).map { _ in HomeItem.blank(UUID().uuidString) })
        return padded
    }

    /// The place the icon after `items` lands at, which is where the next one
    /// put down would go.
    private func landing(of item: HomeItem?, after items: [HomeItem], onPage page: Int,
                         of layout: HomeLayout, on metrics: HomeMetrics) -> Int? {
        var probe = layout
        let next = item ?? .blank(UUID().uuidString)
        probe.pages[page] = items + [next]
        let grid = probe.grid(forPage: page, on: metrics)
        let index = items.count
        guard grid.origins.indices.contains(index) else {
            return nil
        }
        return grid.origins[index] ?? nil
    }

    // MARK: Install reservations

    /// Gives a queued download the first empty cell on `preferred` page,
    /// scanning the actual screen grid top to bottom and left to right (row
    /// major). A cell counts as empty when nothing is laid out on it, or when
    /// only a manual gap blank sits there; another install reservation is
    /// taken (it belongs to another pie) and skipped. The blank is written
    /// into that exact cell via `placing`, so it can never end up "after the
    /// last app" on a page that still has visible empty cells above it.
    /// A full page falls back to the old append/new-page rule.
    @discardableResult
    mutating func reserveInstallSlot(_ item: HomeItem, preferringPage preferred: Int?,
                                     on metrics: HomeMetrics) -> Bool {
        if let page = preferred, page >= 0, page < pages.count {
            let pageMetrics = self.metrics(forPage: page, on: metrics)
            let capacity = pageMetrics.columns * pageMetrics.rows
            let grid = self.grid(forPage: page, on: metrics)
            let items = pages[page]
            var targetPlace: Int?
            for place in 0..<capacity {
                guard let occupant = grid.item(covering: place) else {
                    targetPlace = place
                    break
                }
                guard occupant < items.count else { continue }
                let occupying = items[occupant]
                if occupying.isBlank && !occupying.isInstallReservation {
                    targetPlace = place
                    break
                }
            }
            if let place = targetPlace,
               let placed = self.placing(item, with: [], onPage: page, at: place,
                                         near: nil, on: metrics),
               placed.slot(of: item) != nil {
                self = placed
                return true
            }
        }
        append(item)
        return true
    }

    /// Drops the empty gap places a page ends with, which hold nothing on
    /// screen, so a page doesn't carry them on to the next launch. Download
    /// reservations are kept: they hold an active install's slot.
    mutating func trimTrailingBlanks() {
        for page in pages.indices {
            while let last = pages[page].last, last.isBlank, !last.isInstallReservation {
                pages[page].removeLast()
            }
        }
    }
}
