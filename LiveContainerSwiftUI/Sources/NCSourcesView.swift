//
//  NCSourcesView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The Sources page: the sources added, each source's catalogue under it, and
/// a Get button per app that hands the package address to
/// AppLaunchCoordinator — the same install path a typed link takes, so signing,
/// the install queue and NContainer's own limits all apply.
struct NCSourcesView: View {
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(HomeScreenModel.self) private var homeModel
    @State private var store = NCSourceStore.shared
    @State private var updates = NCSourceUpdateMonitor.shared
    @State private var isAdding = false
    @State private var isRefreshing = false
    @State private var removing: NCSourceStore.Entry?
    /// The app whose install was asked for, so its button can say so.
    @State private var installingAppID: UUID?
    /// Bundle ids currently being updated, so their row shows progress.
    @State private var updatingIDs = Set<String>()
    /// The app whose detail page is pushed.
    @State private var detailApp: AltStoreSourceApp?

    var body: some View {
        NavigationStack {
        List {
            if !updates.updates.isEmpty {
                updatesSection
            }

            if store.entries.isEmpty {
                emptySection
            }

            ForEach(store.entries) { entry in
                section(for: entry)
            }
        }
        .listSectionSpacing(.compact)
        .onAppear { NCSourceUpdateMonitor.shared.refresh() }
        .navigationDestination(isPresented: Binding(
            get: { detailApp != nil },
            set: { if !$0 { detailApp = nil } }
        )) {
            if let detailApp {
                NCSourceAppDetailView(app: detailApp) { version in
                    install(detailApp, version: version)
                }
            }
        }
        .navigationTitle("nc.sources.title".loc)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isAdding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("lc.sources.addSource".loc)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    refresh()
                } label: {
                    if isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(store.entries.isEmpty || isRefreshing)
                .accessibilityLabel("lc.sources.refreshAll".loc)
            }
        }
        .sheet(isPresented: $isAdding) {
            NCAddSourceSheet(store: store)
        }
        .confirmationDialog(
            removing.map { "lc.sources.removeConfirmation.message %@".localizeWithFormat($0.name) }
                ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            if let removing {
                Button("lc.sources.removeSource".loc, role: .destructive) {
                    store.remove(removing)
                    self.removing = nil
                }
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                removing = nil
            }
        }
        }
    }

    // MARK: Rows

    private var emptySection: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "tray.full")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("lc.sources.empty".loc)
                    .foregroundStyle(.secondary)
                Text("nc.sources.hint".loc)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .listRowBackground(Color.clear)
    }

    // MARK: Updates

    /// Installed apps a source has a newer version of. Update replaces the
    /// same copy in place with no question; the download and install progress
    /// is the Home Screen fan, because the page collapses home first.
    private var updatesSection: some View {
        Section {
            ForEach(updates.updates) { item in
                HStack(spacing: 12) {
                    NCSourceAppIcon(url: item.app.iconURL, tint: item.app.tintColor)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.app.name).lineLimit(1)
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

                    Button {
                        update(item)
                    } label: {
                        if updatingIDs.contains(item.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("lc.sources.action.update".loc)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!updatingIDs.isEmpty)
                }
                .padding(.vertical, 2)
            }
        } header: {
            HStack {
                Text("lc.sources.segment.updates".loc)
                Spacer()
                Text("\(updates.updates.count)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
    }

    private func section(for entry: NCSourceStore.Entry) -> some View {
        Section {
            if entry.source == nil, entry.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("nc.sources.loading".loc)
                        .foregroundStyle(.secondary)
                }
            } else if let error = entry.error, entry.source == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.footnote)
                    Button("nc.sources.retry".loc) {
                        refresh()
                    }
                    .font(.footnote)
                }
            } else if let source = entry.source {
                if source.apps.isEmpty {
                    Text("lc.sources.section.noApps".loc)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(source.apps) { app in
                        appRow(app)
                    }
                }
            }
        } header: {
            HStack {
                Text(entry.name)
                Spacer()
                if let count = entry.source?.apps.count {
                    Text("lc.sources.manage.appCount %lld".localizeWithFormat(Int64(count)))
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let error = entry.error, entry.source != nil {
                    Text("lc.sources.section.errorStale".loc)
                        .foregroundStyle(.orange)
                }
                if let subtitle = entry.source?.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                }
                Text(entry.address)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let fetchedAt = entry.fetchedAt {
                    Text("nc.sources.updated".localizeWithFormat(
                        fetchedAt.formatted(.dateTime.day().month().hour().minute())))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Button("lc.sources.removeSource".loc, role: .destructive) {
                    removing = entry
                }
                .font(.footnote)
            }
        }
    }

    private func appRow(_ app: AltStoreSourceApp) -> some View {
        HStack(spacing: 12) {
            NCSourceAppIcon(url: app.iconURL, tint: app.tintColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let developer = app.developerName, !developer.isEmpty {
                        Text(developer)
                    }
                    if let version = app.latestVersion?.version ?? app.versions.first?.version {
                        Text("nc.sources.version".localizeWithFormat(version))
                    }
                    if app.isBeta {
                        Text("lc.sources.badge.beta".loc)
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                install(app)
            } label: {
                if installingAppID == app.id {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("nc.sources.install".loc)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(installingAppID != nil)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            detailApp = app
        }
    }

    // MARK: Actions

    private func install(_ app: AltStoreSourceApp, version requested: AltStoreSourceAppVersion? = nil) {
        guard let version = requested ?? app.latestVersion ?? app.versions.first else { return }
        let address = version.downloadURL.absoluteString
        installingAppID = app.id
        // Collapse the source page back to the Home Screen first: the Home
        // install pie then carries the whole download + install, the same
        // way an IPA install does, instead of a second download card here.
        homeModel.goHome()
        Task {
            await coordinator.install(fromAddress: address, showsDownloadCard: false)
            installingAppID = nil
        }
    }

    /// Starts an in-place update: collapse to the Home Screen so its install
    /// fan carries the download and signing, then replace the matching copy
    /// without an install-type prompt. The icon stays in its slot and shows
    /// the new version once signing finishes.
    private func update(_ item: NCSourceUpdate) {
        guard let address = item.downloadURL?.absoluteString else { return }
        updatingIDs.insert(item.id)
        homeModel.goHome()
        Task {
            await coordinator.install(
                fromAddress: address,
                showsDownloadCard: false,
                policy: .sourceUpdate(bundleIdentifier: item.id)
            )
            updatingIDs.remove(item.id)
            NCSourceUpdateMonitor.shared.refresh()
        }
    }

    private func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            await store.refreshAll()
            isRefreshing = false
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

/// The add sheet: an address, and what went wrong when it didn't load. It
/// stays open on failure so the address can be fixed instead of retyped.
struct NCAddSourceSheet: View {
    let store: NCSourceStore

    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var error: String?
    @State private var isAdding = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("https://example.com/source.json", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($isFocused)
                        .onSubmit(add)
                } header: {
                    Text("nc.sources.addressTitle".loc)
                } footer: {
                    if let error {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("lc.sources.addSource".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.cancel".loc) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        add()
                    } label: {
                        if isAdding {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("nc.sources.add".loc)
                        }
                    }
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAdding)
                }
            }
            .onAppear { isFocused = true }
        }
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        error = nil
        Task {
            do {
                try await store.add(address: address)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            isAdding = false
        }
    }
}
