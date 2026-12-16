//
//  NCSourcesView.swift
//  LiveContainerSwiftUI
//
//  The Sources storefront as the old LC #46 page has it: three segments —
//  software, updates and downloads — with the picker as each one's first row
//  so the large title folds into the system bar on scroll. Software keeps the
//  source chips, the rich app cards and a sort menu in the toolbar. Installing always collapses to the Home Screen and hands the package
//  to AppLaunchCoordinator, so the Home install pie carries download/sign/install
//  instead of an in-page download card. Data and source management live in
//  NCSourceStore; this view is presentation only.
//

import SwiftUI

struct NCSourcesView: View {
    @Environment(AppLaunchCoordinator.self) private var coordinator

    @State private var store = NCSourceStore.shared
    @State private var updates = NCSourceUpdateMonitor.shared

    /// 0 software, 1 updates, 2 downloads — the three segments of the old
    /// LC #46 sources page, each one carrying the picker as its first row.
    @State private var segment = 0

    /// nil = every source; otherwise the selected entry's address.
    @State private var selectedSource: String?
    @State private var query = ""

    @State private var isRefreshing = false
    @State private var showManage = false
    // The Downloads segment exists while Settings > Source Management has it on.
    @AppStorage("LCDownloadsPageEnabled") private var downloadsPageEnabled = true
    /// Saved packages, for the downloads segment's count in the picker.
    @State private var downloadCount = 0

    /// The software segment's ordering, as the old page's sort menu had it.
    @AppStorage("LCSourceAppSortAll") private var sortRaw = LCSourceAppSort.sourceOrder.rawValue

    /// Bundle ids currently downloading/installing, so the card button spins.
    /// bundle id -> installed version, recomputed on appear / after install.
    @State private var installedVersions: [String: String] = [:]

    @State private var detailApp: AltStoreSourceApp?

    var body: some View {
        NavigationStack {            // As in the old LC #46 page: each segment's scroll view is the
            // navigation view's direct content, with the picker as its first
            // row. Scrolling up slides the picker under the bar and folds the
            // large title into the middle of it, so the bar keeps iOS 26/27
            // system glass instead of sitting below a custom header.
            Group {
                if segment == 2 && downloadsPageEnabled {
                    downloadsSegment
                } else if segment == 1 {
                    updatesSegment
                } else {
                    appsSegment
                }
            }
            // Grouped canvas behind every segment, so white cards and chips
            // keep their contrast instead of merging into a flat white page.
            .background(Color(uiColor: .systemGroupedBackground))
            // Green switches in Manage Sources and other source sheets.
            .nativeGreenSwitches()
            .navigationTitle("nc.sources.title".loc)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isRefreshing {
                        ProgressView()
                    } else {
                        Button {
                            refresh()
                        } label: {
                            Label("lc.sources.refreshAll".loc, systemImage: "arrow.clockwise")
                        }
                        .tint(Color.primary)
                        .disabled(store.entries.isEmpty)
                    }
                }
                // The sort menu keeps the trailing slot beside the add button,
                // and only the software segment has anything to sort.
                ToolbarItem(placement: .topBarTrailing) {
                    if segment == 0 && !enabledEntries.isEmpty {
                        sortMenuButton
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showManage = true
                    } label: {
                        Label("lc.sources.addSource".loc, systemImage: "plus")
                    }
                    .tint(Color.primary)
                }
            }
            .onAppear {
                refreshInstalled()
                reloadDownloadCount()
                NCSourceUpdateMonitor.shared.refresh()
                NCSourceUpdateMonitor.shared.markAllSeen()
            }
            // The page stays alive while installing collapses to the Home
            // Screen, so coming back doesn't run onAppear again. Follow the
            // loaded app list and the install finishing instead of waiting
            // for a trip through the Updates segment to recompute "Open".
            .onReceive(DataManager.shared.model.$apps) { _ in
                refreshInstalled()
            }
            .onChange(of: coordinator.isInstalling) { _, installing in
                if !installing {
                    Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        refreshInstalled()
                    }
                }
            }
            .onChange(of: updates.updates) { _, _ in
                // Updates that arrive while the page is open have been seen.
                NCSourceUpdateMonitor.shared.markAllSeen()
            }
            .onChange(of: downloadsPageEnabled) { _, on in
                // The downloads segment can vanish under the selection; fall
                // back to the software segment, whose empty state offers the
                // way into Manage Sources.
                if !on, segment == 2 { segment = 0 }
            }
            .onChange(of: segment) { _, _ in
                if segment == 2 { reloadDownloadCount() }
            }
            .navigationDestination(isPresented: Binding(
                get: { detailApp != nil },
                set: { if !$0 { detailApp = nil } }
            )) {
                if let detailApp {
                    let bundleID = detailApp.bundleIdentifier
                    NCSourceAppDetailView(
                        app: detailApp,
                        install: { version in install(detailApp, version: version) },
                        isBusy: isInstalling(bundleID),
                        hasUpdate: updates.updates.contains { $0.id == bundleID },
                        isInstalled: installedVersions[bundleID] != nil,
                        onUpdate: {
                            if let item = updates.updates.first(where: { $0.id == bundleID }) {
                                updateApp(item)
                            }
                        },
                        onOpen: { openApp(bundleID) }
                    )
                }
            }
            .sheet(isPresented: $showManage) {
                NCSourceManageView()
            }
        }
    }

    // MARK: - Segments / chips

    private var enabledEntries: [NCSourceStore.Entry] {
        store.entries.filter(\.isEnabled)
    }

    /// The picker every segment carries as its first row.
    private var segmentPicker: some View {
        Picker("lc.sources.segment".loc, selection: $segment) {
            Text("lc.sources.segment.software".loc).tag(0)
            Text("lc.sources.segment.updatesWithCount".localizeWithFormat(updates.updates.count)).tag(1)
            if downloadsPageEnabled {
                Text("lc.sources.segment.downloadsWithCount".localizeWithFormat(downloadCount)).tag(2)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: - Sort

    private var sortMode: LCSourceAppSort {
        LCSourceAppSort(rawValue: sortRaw) ?? .sourceOrder
    }

    /// The App page's sort menu: a Menu holding a Picker of icon-labelled
    /// rows, so the selection takes the system checkmark.
    private var sortMenuButton: some View {
        Menu {
            Picker("nc.sources.sort".loc, selection: Binding(
                get: { sortMode },
                set: { sortRaw = $0.rawValue }
            )) {
                ForEach(LCSourceAppSort.allCases, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
        } label: {
            Label("nc.sources.sort".loc, systemImage: "line.3.horizontal.decrease.circle")
        }
        .tint(Color.primary)
    }

    private var chipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "nc.sources.all".loc,
                     count: enabledEntries.reduce(0) { $0 + ($1.source?.apps.count ?? 0) },
                     iconURL: nil, systemImage: "square.grid.2x2", tint: nil,
                     selected: selectedSource == nil) {
                    selectedSource = nil
                }
                ForEach(enabledEntries) { entry in
                    chip(title: entry.name,
                         count: entry.source?.apps.count,
                         iconURL: entry.source?.iconURL, systemImage: nil,
                         tint: entry.source?.tintColor,
                         selected: selectedSource == entry.address) {
                        selectedSource = entry.address
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
    }

    private func chip(title: String, count: Int?, iconURL: URL?, systemImage: String? = nil, tint: Color?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let iconURL {
                    AsyncImage(url: iconURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            (tint ?? Color.secondary.opacity(0.3))
                        }
                    }
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                if let count {
                    Text("(\(count))")
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .opacity(selected ? 0.85 : 0.55)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(selected
                               ? Color.accentColor
                               : Color(uiColor: .secondarySystemGroupedBackground))
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Apps

    private var appsSegment: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                segmentPicker
                if store.entries.isEmpty {
                    emptyState
                } else if enabledEntries.isEmpty {
                    disabledState
                } else {
                    chipsBar
                    if visibleGroups.allSatisfy({ $0.apps.isEmpty }) {
                        noResults
                    }
                    ForEach(visibleGroups, id: \.entry.address) { group in
                        ForEach(group.apps) { app in
                            appCard(app, sourceName: group.entry.name)
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        // The drawer search bar on the scroll view itself, as the old page
        // has it: only this segment searches, and the bar hides on scroll
        // so the large title folds into the bar.
        .searchable(text: $query, prompt: Text("nc.sources.search".loc))
    }

    /// Every source present but switched off in Manage Sources.
    private var disabledState: some View {
        VStack(spacing: 12) {
            Image(systemName: "switch.2")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("lc.sources.allDisabled".loc)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 30)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.full")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("lc.sources.empty".loc)
                .font(.headline)
            Text("nc.sources.addFirst".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showManage = true
            } label: {
                Label("lc.sources.addSource".loc, systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 30)
    }

    private var noResults: some View {
        Text("lc.sources.section.noApps".loc)
            .foregroundStyle(.secondary)
            .padding(.top, 40)
    }

    private struct AppGroup {
        let entry: NCSourceStore.Entry
        let apps: [AltStoreSourceApp]
    }

    private var visibleGroups: [AppGroup] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.entries
            .filter(\.isEnabled)
            .filter { selectedSource == nil || $0.address == selectedSource }
            .map { entry in
                var apps = (entry.source?.apps ?? []).filter { app in
                    guard !q.isEmpty else { return true }
                    return app.name.lowercased().contains(q)
                        || (app.developerName?.lowercased().contains(q) ?? false)
                        || (app.subtitle?.lowercased().contains(q) ?? false)
                        || app.bundleIdentifier.lowercased().contains(q)
                }
                if sortMode == .recentlyUpdated {
                    apps.sort {
                        ($0.latestVersion?.releaseDate ?? .distantPast)
                            > ($1.latestVersion?.releaseDate ?? .distantPast)
                    }
                }
                return AppGroup(entry: entry, apps: apps)
            }
    }

    private func appCard(_ app: AltStoreSourceApp, sourceName: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 13) {
                NCSourceAppIcon(url: app.iconURL, tint: app.tintColor, size: 60)

                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(app.developerName?.isEmpty == false ? app.developerName! : sourceName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let subtitle = app.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)
                cardAction(for: app)
            }

            if !app.screenshots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(app.screenshots.prefix(6).enumerated()), id: \.offset) { _, url in
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    Rectangle().fill(Color.secondary.opacity(0.15))
                                }
                            }
                            .frame(width: 92, height: 164)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }

            if let description = app.description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { detailApp = app }
    }

    @ViewBuilder
    private func cardAction(for app: AltStoreSourceApp) -> some View {
        let bundleID = app.bundleIdentifier
        // Fixed-width trailing slot: swapping the capsule for the 36pt ring
        // never shifts the row's text or the control's trailing edge.
        NCSourceActionButton(
            bundleID: bundleID,
            isBusy: isInstalling(bundleID),
            hasUpdate: updates.updates.contains { $0.id == bundleID },
            isInstalled: installedVersions[bundleID] != nil,
            onGet: { install(app) },
            onUpdate: {
                if let item = updates.updates.first(where: { $0.id == bundleID }) {
                    updateApp(item)
                }
            },
            onOpen: { openApp(bundleID) }
        )
        .frame(width: 80, alignment: .trailing)
    }

    // MARK: - Downloads

    /// The saved packages as the third segment, the same place the old page
    /// keeps them: its own list carrying the picker as the first row.
    private var downloadsSegment: some View {
        NCDownloadsSegment(picker: AnyView(segmentPicker)) { count in
            downloadCount = count
        }
    }

    // MARK: - Updates

    private var updatesSegment: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                segmentPicker
                if updates.updates.isEmpty {
                    updatesEmpty
                } else {
                    ForEach(updates.updates) { item in
                        updateCard(item)
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func updateCard(_ item: NCSourceUpdate) -> some View {
        HStack(spacing: 13) {
            NCSourceAppIcon(url: item.app.iconURL, tint: item.app.tintColor, size: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.app.name).font(.headline).lineLimit(1)
                HStack(spacing: 5) {
                    Text(item.installedVersion)
                    Image(systemName: "arrow.right")
                    Text(item.latestVersion)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            NCSourceActionButton(
                bundleID: item.id,
                isBusy: isInstalling(item.id),
                hasUpdate: true,
                isInstalled: true,
                onGet: {},
                onUpdate: { updateApp(item) },
                onOpen: { openApp(item.id) }
            )
            .frame(width: 80, alignment: .trailing)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal)
        .contentShape(Rectangle())
        .onTapGesture { detailApp = item.app }
    }

    private var updatesEmpty: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("nc.sources.updates.empty".loc)
                .font(.headline)
            Text("nc.sources.updates.emptyDesc".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 30)
    }

    private func openApp(_ bundleID: String) {
        Task { await coordinator.openInstalledApp(bundleIdentifier: bundleID) }
    }

    // MARK: - Actions

    private func refreshInstalled() {
        var versions: [String: String] = [:]
        for app in DataManager.shared.model.apps {
            versions[app.bundleIdentifier] = app.version
        }
        installedVersions = versions
    }

    private func reloadDownloadCount() {
        downloadCount = NCDownloadedPackages.load().count
    }

    /// Whether the row for `bundleID` is the one currently installing. The
    /// active id lives on the global coordinator, not in page state, so
    /// leaving for the Home Screen and coming back keeps the ring.
    private func isInstalling(_ bundleID: String) -> Bool {
        coordinator.isInstalling && coordinator.activeSourceBundleID == bundleID
    }

    private func runSourceInstall(bundleID: String, _ work: @escaping () async -> Void) {
        // Set synchronously so a quick second tap can't start a parallel
        // install before the coordinator flips its own busy flag, and don't
        // overwrite the row already running.
        guard coordinator.activeSourceBundleID == nil, !coordinator.isInstalling else { return }
        coordinator.activeSourceBundleID = bundleID
        // Stay here: the row's ring follows the download and install, the same
        // progress the Home Screen's pie shows when you go back.
        Task {
            await work()
            if coordinator.activeSourceBundleID == bundleID {
                coordinator.activeSourceBundleID = nil
            }
            refreshInstalled()
            NCSourceUpdateMonitor.shared.refresh()
        }
    }

    private func install(_ app: AltStoreSourceApp, version requested: AltStoreSourceAppVersion? = nil) {
        guard let version = requested ?? app.latestVersion ?? app.versions.first else { return }
        let address = version.downloadURL.absoluteString
        runSourceInstall(bundleID: app.bundleIdentifier) {
            await coordinator.install(fromAddress: address, showsDownloadCard: false)
        }
    }

    private func updateApp(_ item: NCSourceUpdate) {
        guard let address = item.downloadURL?.absoluteString else { return }
        runSourceInstall(bundleID: item.id) {
            await coordinator.install(
                fromAddress: address,
                showsDownloadCard: false,
                policy: .sourceUpdate(bundleIdentifier: item.id)
            )
        }
    }

    private func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            await store.refreshAll()
            isRefreshing = false
            refreshInstalled()
            NCSourceUpdateMonitor.shared.refresh()
        }
    }
}

/// An app's icon in a source row: the rounded square an icon would use, with
/// the source's tint behind it while it loads.
struct NCSourceAppIcon: View {
    let url: URL?
    var tint: Color?
    var size: CGFloat = 44

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            case .failure:
                placeholder
            default:
                placeholder
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * HomeDesign.iconCornerFraction, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * HomeDesign.iconCornerFraction, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private var placeholder: some View {
        (tint ?? Color.secondary.opacity(0.25))
            .overlay(
                Image(systemName: "square.stack.3d.up")
                    .foregroundStyle(.white.opacity(0.85))
            )
    }
}

