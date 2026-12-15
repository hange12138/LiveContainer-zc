//
//  NCSourceStore.swift
//  LiveContainerSwiftUI
//

import Foundation
import Observation
import SwiftUI

/// The sources the person added, kept in the app group so that the page and
/// the Home Screen icon open the same catalogue. Only what a source needs to
/// be shown is stored: the address, the last decoded copy and, when fetching
/// it failed, why. The LiveContainer side's download store and its install
/// state machine are not part of this — installing from a source hands the
/// package address to AppLaunchCoordinator, the same path a typed link takes.
@MainActor
@Observable
final class NCSourceStore {
    /// The single catalogue the Sources page and the Home Screen badge read,
    /// so adding/refreshing in one place updates the other.
    static let shared = NCSourceStore()

    /// One source, by the address it was added with.
    struct Entry: Identifiable {
        let address: String
        var source: AltStoreSource?
        var error: String?
        var isLoading = false
        /// Whether the source participates in the catalogue and updates.
        /// Disabled sources stay in Manage but are skipped elsewhere.
        var isEnabled = true
        /// When the copy held was fetched, for the page's "updated" line.
        var fetchedAt: Date?

        var id: String { address }

        var url: URL? { URL(string: address) }
        var name: String { source?.name ?? address }
    }

    private(set) var entries: [Entry] = []
    /// Bumped whenever a source finishes loading, so a page can re-sort.
    private(set) var revision = 0

    private static let addressesKey = "NCSourceAddresses"
    /// Addresses switched off in Manage Sources.
    private static let disabledKey = "NCSourceDisabledAddresses"
    private static func cacheKey(_ address: String) -> String { "NCSourceCache-\(address)" }

    private var defaults: UserDefaults { LCUtils.appGroupUserDefault }

    init() {
        loadStored()
    }

    // MARK: Stored

    /// Reads the addresses kept and the copy of each source held, so the page
    /// shows the catalogue at once and refreshes in the background.
    private func loadStored() {
        let addresses = defaults.stringArray(forKey: Self.addressesKey) ?? []
        let disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        entries = addresses.map { address in
            var entry = Entry(address: address)
            entry.isEnabled = !disabled.contains(address)
            if let data = defaults.data(forKey: Self.cacheKey(address)),
               let url = URL(string: address),
               let source = try? AltStoreSourceLoader.decode(from: data, baseURL: url) {
                entry.source = source
                entry.fetchedAt = defaults.object(forKey: Self.cacheKey(address) + "-at") as? Date
            }
            return entry
        }
    }

    private func storeAddresses() {
        defaults.set(entries.map(\.address), forKey: Self.addressesKey)
    }

    // MARK: Editing

    /// Adds a source by address and fetches it. Throws what went wrong so the
    /// add sheet can say so and stay open.
    func add(address rawAddress: String) async throws {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // A source address typed without a scheme is taken as https, the way
        // a browser would.
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized), url.host != nil else {
            throw NSError(domain: "NCSource", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "lc.sources.error.invalidAddress".loc])
        }
        guard !entries.contains(where: { $0.address == normalized }) else {
            throw NSError(domain: "NCSource", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "lc.sources.error.alreadyAdded".loc])
        }

        let entry = Entry(address: normalized, isLoading: true)
        entries.append(entry)
        storeAddresses()

        do {
            let (source, data) = try await AltStoreSourceLoader.load(from: url)
            update(normalized) { entry in
                entry.source = source
                entry.error = nil
                entry.isLoading = false
                entry.fetchedAt = Date()
            }
            defaults.set(data, forKey: Self.cacheKey(normalized))
            defaults.set(Date(), forKey: Self.cacheKey(normalized) + "-at")
            revision += 1
            NCSourceUpdateMonitor.shared.refresh()
        } catch {
            update(normalized) { entry in
                entry.error = error.localizedDescription
                entry.isLoading = false
            }
            // The address stays, so the person can retry or remove it; a
            // source that never loaded is just an error row.
            revision += 1
            throw error
        }
    }

    func setEnabled(_ enabled: Bool, for address: String) {
        update(address) { $0.isEnabled = enabled }
        var disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        if enabled { disabled.remove(address) } else { disabled.insert(address) }
        defaults.set(Array(disabled), forKey: Self.disabledKey)
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.address == entry.address }
        var disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        disabled.remove(entry.address)
        defaults.set(Array(disabled), forKey: Self.disabledKey)
        defaults.removeObject(forKey: Self.cacheKey(entry.address))
        defaults.removeObject(forKey: Self.cacheKey(entry.address) + "-at")
        storeAddresses()
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
    }

    /// Fetches every source again, one after another. Failures leave the copy
    /// held in place and only set the error, so the catalogue stays readable
    /// when a source is down.
    func refreshAll() async {
        for entry in entries where entry.isEnabled {
            guard let url = entry.url else { continue }
            update(entry.address) { $0.isLoading = true }
            do {
                let (source, data) = try await AltStoreSourceLoader.load(from: url)
                update(entry.address) { entry in
                    entry.source = source
                    entry.error = nil
                    entry.isLoading = false
                    entry.fetchedAt = Date()
                }
                defaults.set(data, forKey: Self.cacheKey(entry.address))
                defaults.set(Date(), forKey: Self.cacheKey(entry.address) + "-at")
            } catch {
                update(entry.address) { entry in
                    entry.error = error.localizedDescription
                    entry.isLoading = false
                }
            }
        }
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
    }

    /// Every app of every source, the catalogue the page lists.
    var allApps: [(source: Entry, app: AltStoreSourceApp)] {
        entries.filter(\.isEnabled).flatMap { entry in
            (entry.source?.apps ?? []).map { (entry, $0) }
        }
    }

    private func update(_ address: String, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.address == address }) else { return }
        change(&entries[index])
    }
}
