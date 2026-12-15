//
//  NCSourceUpdateMonitor.swift
//  LiveContainerSwiftUI
//
//  Matches the apps in every added source against the installed copies and
//  reports the ones whose source version is newer. The Home Screen Sources
//  icon shows this count as its badge, and the Sources page lists the same
//  items with a one-tap Update.
//

import Combine
import Foundation
import Observation
import SwiftUI

/// One installed app a source has a newer version of.
struct NCSourceUpdate: Identifiable, Hashable {
    /// The app's bundle identifier; one update per bundle id across sources.
    let id: String
    let app: AltStoreSourceApp
    /// Address of the source that offers the latest version.
    let sourceAddress: String
    let installedVersion: String
    let latestVersion: String

    var downloadURL: URL? {
        (app.latestVersion ?? app.versions.first)?.downloadURL
    }
}

@MainActor
@Observable
final class NCSourceUpdateMonitor {
    static let shared = NCSourceUpdateMonitor()

    /// Updatable apps, in source order. Recomputed by ``refresh()``.
    private(set) var updates: [NCSourceUpdate] = []

    /// The latest version the user has already seen for each bundle id.
    /// Persisted so opening Sources clears the Home badge until a genuinely
    /// newer version appears (or an update is installed and leaves the list).
    private var seenVersions: [String: String] {
        didSet {
            UserDefaults.standard.set(seenVersions, forKey: Self.seenKey)
        }
    }

    private static let seenKey = "NCSourceSeenUpdateVersions"

    /// The number shown on the Sources icon: updates whose latest version has
    /// not been viewed yet.
    var badgeCount: Int {
        updates.reduce(into: 0) { count, update in
            if seenVersions[update.id] != update.latestVersion { count += 1 }
        }
    }

    private var cancellables = Set<AnyCancellable>()

    private init() {
        seenVersions = UserDefaults.standard.dictionary(forKey: Self.seenKey) as? [String: String] ?? [:]
        // The installed list loads asynchronously after launch and changes on
        // every replace/removal; recompute whenever it does, so the badge is
        // right without waiting for a Sources-page visit.
        DataManager.shared.model.$apps
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            .store(in: &cancellables)
    }

    /// Recomputes the match between the shared source catalogue and the
    /// installed apps. Called when sources finish loading, when the Home
    /// Screen appears and after an install/replace changes the app list.
    func refresh() {
        let installed = DataManager.shared.model.apps
        var byBundleID: [String: LCAppModel] = [:]
        for model in installed where byBundleID[model.bundleIdentifier] == nil {
            byBundleID[model.bundleIdentifier] = model
        }

        var result: [NCSourceUpdate] = []
        var seen = Set<String>()

        for entry in NCSourceStore.shared.entries where entry.isEnabled {
            guard let source = entry.source else { continue }
            for app in source.apps {
                let bundleID = app.bundleIdentifier
                guard seen.insert(bundleID).inserted else { continue }
                guard let latest = app.latestVersion ?? app.versions.first else { continue }
                guard let installedApp = byBundleID[bundleID] else { continue }

                let current = installedApp.version
                // An unreadable version ("?") is not a real installed version
                // to compare; don't claim an update over it.
                guard current.contains(where: \.isNumber) else { continue }
                guard lcIsVersion(latest.version, newerThan: current) else { continue }

                result.append(NCSourceUpdate(
                    id: bundleID,
                    app: app,
                    sourceAddress: entry.address,
                    installedVersion: current,
                    latestVersion: latest.version
                ))
            }
        }

        updates = result
    }

    /// Marks every currently listed update as viewed, clearing the badge.
    /// Called when the Sources page appears; a later version change makes the
    /// count rise again.
    func markAllSeen() {
        var seen = seenVersions
        for update in updates {
            seen[update.id] = update.latestVersion
        }
        guard seen != seenVersions else { return }
        seenVersions = seen
    }
}
