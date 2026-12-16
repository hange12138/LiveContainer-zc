//
//  NCSourceAppDetailView.swift
//  LiveContainerSwiftUI
//
//  An app in a source: icon and latest version at the top, its description,
//  the latest release notes, screenshots and every downloadable version with
//  copy-link and install actions. Installing hands the address to the same
//  Home-screen install pie the source list uses.
//

import SwiftUI
import UIKit

struct NCSourceAppDetailView: View {
    let app: AltStoreSourceApp
    /// Installs a chosen version (an older release row).
    let install: (AltStoreSourceAppVersion) -> Void
    /// Shared action-control state for the header, kept in sync with the
    /// source list: busy ring / update / open / get.
    var isBusy: Bool = false
    var hasUpdate: Bool = false
    var isInstalled: Bool = false
    var onUpdate: () -> Void = {}
    var onOpen: () -> Void = {}

    @Environment(AppLaunchCoordinator.self) private var coordinator
    @State private var updateMonitor = NCSourceUpdateMonitor.shared
    /// Live installed version for this app. The destination view can be kept
    /// alive with the `isInstalled` value it was pushed with, so it re-reads
    /// the app list itself after an install instead of staying on "Get".
    @State private var installedVersion: String?

    @State private var copiedLatest = false
    @State private var copiedVersionID: UUID?
    @State private var notesExpanded = false

    private var bundleID: String { app.bundleIdentifier }

    private var isBusyLive: Bool {
        if coordinator.downloadJob(for: bundleID) != nil { return true }
        return coordinator.isInstalling && coordinator.activeSourceBundleID == bundleID
    }

    private var hasUpdateLive: Bool {
        updateMonitor.updates.contains { $0.id == bundleID }
    }

    private var isInstalledLive: Bool {
        installedVersion != nil || isInstalled
    }

    private func refreshInstalled() {
        installedVersion = DataManager.shared.model.apps
            .first { $0.bundleIdentifier == bundleID }?
            .version
    }

    /// Versions to list. A source with release channels shows its stable track
    /// unless beta updates are on, matching the source model's channels;
    /// sources without channels use the flat version list.
    private var historyVersions: [AltStoreSourceAppVersion] {
        guard !app.releaseChannels.isEmpty else { return app.versions }
        func releases(track: String) -> [AltStoreSourceAppVersion]? {
            app.releaseChannels.first {
                $0.track.lowercased() == track.lowercased()
            }?.releases
        }
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "isBetaUpdatesEnabled") {
            let storedTrack = defaults.string(forKey: "betaUdpatesTrack")
            let track = (storedTrack?.isEmpty == false) ? storedTrack! : "nightly"
            if let beta = releases(track: track), !beta.isEmpty {
                return beta
            }
        }
        if let stable = releases(track: "stable"), !stable.isEmpty {
            return stable
        }
        return app.versions
    }

    private var descriptionText: String? {
        if let description = app.description, !description.isEmpty {
            return description
        }
        return app.latestVersion?.localizedDescription
    }

    var body: some View {
        List {
            headerSection

            if let descriptionText {
                Section {
                    Text(descriptionText)
                        .font(.body)
                } header: {
                    Text("lc.sources.detail.description".loc)
                }
            }

            if let latest = app.latestVersion,
               let notes = latest.localizedDescription, !notes.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(versionTitle(latest))
                                .font(.subheadline).bold()
                            Spacer()
                            if let date = latest.releaseDate {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(notes)
                            .font(.body)
                            .lineLimit(notesExpanded ? nil : 3)
                        HStack {
                            Spacer()
                            Button(notesExpanded
                                   ? "lc.sources.detail.collapse".loc
                                   : "lc.sources.detail.more".loc) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    notesExpanded.toggle()
                                }
                            }
                            .font(.subheadline)
                        }
                    }
                } header: {
                    Text("lc.sources.detail.releaseNotes".loc)
                }
            }

            Section {
                Text(app.bundleIdentifier)
                    .font(.footnote)
                    .textSelection(.enabled)
            } header: {
                Text("lc.sources.detail.bundleId".loc)
            }

            if !app.screenshots.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(app.screenshots, id: \.self) { url in
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().scaledToFill()
                                    default:
                                        Rectangle()
                                            .fill(Color.secondary.opacity(0.15))
                                            .overlay(ProgressView().controlSize(.small))
                                    }
                                }
                                .frame(height: 280)
                                .frame(maxWidth: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("lc.sources.detail.screenshots".loc)
                }
            }

            if !historyVersions.isEmpty {
                Section {
                    ForEach(historyVersions) { version in
                        NavigationLink {
                            NCSourceVersionDetailView(app: app, version: version, install: install)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(versionTitle(version))
                                        .font(.body)
                                        .lineLimit(1)
                                    Text(versionSubtitle(version))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                copyButton(for: version)
                                Button {
                                    install(version)
                                } label: {
                                    Text("lc.common.install".loc)
                                        .font(.subheadline).bold()
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } header: {
                    Text("lc.sources.detail.versions".loc)
                }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        // The Sources root hides the system bar for its custom glass header;
        // the pushed detail page keeps the standard bar and back button.
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            refreshInstalled()
            NCSourceUpdateMonitor.shared.refresh()
        }
        .onReceive(DataManager.shared.model.$apps) { _ in
            refreshInstalled()
        }
        .onChange(of: coordinator.isInstalling) { _, installing in
            guard !installing else { return }
            // The model swap can land just after the busy flag clears.
            refreshInstalled()
            NCSourceUpdateMonitor.shared.refresh()
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                refreshInstalled()
                NCSourceUpdateMonitor.shared.refresh()
            }
        }
    }

    // MARK: Header

    private var headerSection: some View {
        Section {
            HStack(alignment: .center, spacing: 14) {
                NCSourceAppIcon(url: app.iconURL, tint: app.tintColor, size: 64)

                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(2)
                    if let developer = app.developerName, !developer.isEmpty {
                        Text(developer)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let latest = app.latestVersion {
                        Text(versionTitle(latest))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let size = app.latestVersion?.size {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 8) {
                    NCSourceActionButton(
                        bundleID: app.bundleIdentifier,
                        isBusy: isBusyLive,
                        hasUpdate: hasUpdateLive,
                        isInstalled: isInstalledLive,
                        onGet: {
                            if let latest = app.latestVersion ?? app.versions.first {
                                install(latest)
                            }
                        },
                        onUpdate: onUpdate,
                        onOpen: onOpen
                    )

                    if let latest = app.latestVersion ?? app.versions.first {
                        Button {
                            copy(latest.downloadURL.absoluteString)
                            copiedLatest = true
                            resetCopiedLatest()
                        } label: {
                            Image(systemName: copiedLatest ? "checkmark" : "doc.on.doc")
                                .font(.footnote)
                                .frame(width: 30, height: 24)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func copyButton(for version: AltStoreSourceAppVersion) -> some View {
        Button {
            copy(version.downloadURL.absoluteString)
            copiedVersionID = version.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if copiedVersionID == version.id {
                    copiedVersionID = nil
                }
            }
        } label: {
            Image(systemName: copiedVersionID == version.id ? "checkmark" : "doc.on.doc")
                .font(.footnote)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func resetCopiedLatest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedLatest = false
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
    }

    private func versionTitle(_ version: AltStoreSourceAppVersion) -> String {
        if let build = version.buildVersion, !build.isEmpty {
            return "\(version.version) (\(build))"
        }
        return version.version
    }

    private func versionSubtitle(_ version: AltStoreSourceAppVersion) -> String {
        var parts: [String] = []
        if let date = version.releaseDate {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if let size = version.size {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        return parts.joined(separator: " • ")
    }
}

/// A single release's metadata, notes, install and copy-link actions.
private struct NCSourceVersionDetailView: View {
    let app: AltStoreSourceApp
    let version: AltStoreSourceAppVersion
    let install: (AltStoreSourceAppVersion) -> Void

    @State private var copied = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    NCSourceAppIcon(url: app.iconURL, tint: app.tintColor, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.headline)
                        Text(title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                if let date = version.releaseDate {
                    HStack {
                        Text("lc.sources.detail.releaseDate".loc)
                        Spacer()
                        Text(date.formatted(date: .abbreviated, time: .omitted))
                            .foregroundStyle(.secondary)
                    }
                }
                if let size = version.size {
                    HStack {
                        Text("lc.sources.detail.size".loc)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let notes = version.localizedDescription, !notes.isEmpty {
                Section {
                    Text(notes).font(.body)
                } header: {
                    Text("lc.sources.detail.releaseNotes".loc)
                }
            }

            Section {
                Button {
                    install(version)
                } label: {
                    Text("lc.sources.detail.installVersion".loc)
                        .bold()
                        .frame(maxWidth: .infinity)
                }
                Button {
                    UIPasteboard.general.string = version.downloadURL.absoluteString
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "lc.common.copied".loc
                                : "lc.sources.detail.copyDownloadURL".loc,
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        if let build = version.buildVersion, !build.isEmpty {
            return "\(version.version) (\(build))"
        }
        return version.version
    }
}
