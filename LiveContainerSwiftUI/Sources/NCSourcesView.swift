//
//  NCSourcesView.swift
//  LiveContainerSwiftUI
//
//  The Sources storefront: an Updates segment, source chips, and rich app
//  cards. Installing always collapses to the Home Screen and hands the package
//  to AppLaunchCoordinator, so the Home install pie carries download/sign/install
//  instead of an in-page download card. Data and source management live in
//  NCSourceStore; this view is presentation only.
//

import SwiftUI

struct NCSourcesView: View {
    @Environment(AppLaunchCoordinator.self) private var coordinator

    @State private var store = NCSourceStore.shared
    @State private var updates = NCSourceUpdateMonitor.shared

    private enum Segment: Hashable { case apps, updates }
    @State private var segment: Segment = .apps

    /// nil = every source; otherwise the selected entry's address.
    @State private var selectedSource: String?
    @State private var query = ""

    @State private var isRefreshing = false
    @State private var showManage = false
    @State private var showDownloads = false
    // The Downloads page exists while Settings > Source Management has it on.
    @AppStorage("LCDownloadsPageEnabled") private var downloadsPageEnabled = true

    /// Bundle ids currently downloading/installing, so the card button spins.
    /// bundle id -> installed version, recomputed on appear / after install.
    @State private var installedVersions: [String: String] = [:]

    @State private var detailApp: AltStoreSourceApp?

    var body: some View {
        NavigationStack {
            Group {
                if segment == .updates {
                    if updates.updates.isEmpty {
                        updatesEmpty
                    } else {
                        updatesList
                    }
                } else {
                    appsStorefront
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            // A single pinned glass header: title and action buttons share a
            // row (the system large title dropped to its own line and the
            // leading toolbar title could be covered on iPad window scenes),
            // and content scrolls under the material like Settings.
            .safeAreaInset(edge: .top, spacing: 0) {
                topBar
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                refreshInstalled()
                NCSourceUpdateMonitor.shared.refresh()
                NCSourceUpdateMonitor.shared.markAllSeen()
            }
            .onChange(of: updates.updates) { _, _ in
                // Updates that arrive while the page is open have been seen.
                NCSourceUpdateMonitor.shared.markAllSeen()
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
            .sheet(isPresented: $showDownloads) {
                NCDownloadsView()
            }
        }
    }

    // MARK: - Pinned glass header

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("nc.sources.title".loc)
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                headerButton("arrow.clockwise",
                            disabled: store.entries.isEmpty || isRefreshing,
                            label: "lc.sources.refreshAll".loc) {
                    refresh()
                } content: {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }

                if downloadsPageEnabled {
                    headerButton("arrow.down.circle",
                                label: "nc.downloads.title".loc) {
                        showDownloads = true
                    }
                }

                headerButton("slider.horizontal.3",
                            label: "nc.sources.manage".loc) {
                    showManage = true
                }
            }

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("nc.sources.search".loc, text: $query)
                    .font(.subheadline)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(Color(uiColor: .tertiarySystemFill),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            segmentPicker
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
        }
    }

    private func headerButton<Label: View>(
        _ icon: String,
        disabled: Bool = false,
        label: String,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Label
    ) -> some View {
        Button(action: action) {
            content()
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.08),
                            in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(label)
    }

    private func headerButton(_ icon: String,
                              disabled: Bool = false,
                              label: String,
                              action: @escaping () -> Void) -> some View {
        headerButton(icon, disabled: disabled, label: label, action: action) {
            Image(systemName: icon)
        }
    }

    // MARK: - Segments / chips

    private var segmentPicker: some View {
        Picker("nc.sources.title".loc, selection: $segment) {
            Text("nc.sources.segment.apps".loc).tag(Segment.apps)
            Text(updates.updates.isEmpty
                 ? "nc.sources.segment.updates".loc
                 : "nc.sources.segment.updates".loc + " \(updates.updates.count)").tag(Segment.updates)
        }
        .pickerStyle(.segmented)
    }

    private var chipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "nc.sources.all".loc, iconURL: nil, tint: nil,
                     selected: selectedSource == nil) {
                    selectedSource = nil
                }
                ForEach(store.entries.filter(\.isEnabled)) { entry in
                    chip(title: entry.name,
                         iconURL: entry.source?.iconURL,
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

    private func chip(title: String, iconURL: URL?, tint: Color?, selected: Bool, action: @escaping () -> Void) -> some View {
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
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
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

    private var appsStorefront: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.entries.isEmpty {
                    emptyState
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
                let apps = (entry.source?.apps ?? []).filter { app in
                    guard !q.isEmpty else { return true }
                    return app.name.lowercased().contains(q)
                        || (app.developerName?.lowercased().contains(q) ?? false)
                        || (app.subtitle?.lowercased().contains(q) ?? false)
                        || app.bundleIdentifier.lowercased().contains(q)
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

    // MARK: - Updates

    private var updatesList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(updates.updates) { item in
                    updateCard(item)
                }
            }
            .padding(.vertical, 14)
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
        .padding(.vertical, 70)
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

