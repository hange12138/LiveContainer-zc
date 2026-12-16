//
//  HomeSystemAppIcon.swift
//  LiveContainerSwiftUI
//
//  The device's own Home Screen artwork for built-in entries — Settings
//  (com.apple.Preferences) and the App Store-style Sources entry
//  (com.apple.AppStore) — drawn by IconServices through
//  `UIImage.systemAppIconForBundleIdentifier`. That route asks the system
//  daemon for the current iOS artwork at runtime, so the icons match the
//  device exactly and the bundle carries no Apple artwork.
//
//  Each appearance is cached in Caches per iOS build. Until a usable image is
//  ready, or where IconServices cannot resolve the system app, the artwork
//  views fall back to their own SwiftUI drawing.
//

import SwiftUI
import UIKit

@MainActor
@Observable
final class HomeSystemAppIcons {
    static let shared = HomeSystemAppIcons()

    static let preferences = "com.apple.Preferences"
    static let appStore = "com.apple.AppStore"

    private var memory: [String: UIImage] = [:]
    @ObservationIgnored private var requested = Set<String>()

    /// The system icon for `bundleID` in the requested appearance, from memory
    /// or the on-disk cache; nil while it is being generated or unavailable.
    func image(bundleID: String, dark: Bool) -> UIImage? {
        let key = cacheKey(bundleID: bundleID, dark: dark)
        if let cached = memory[key] {
            return cached
        }
        let url = Self.cacheURL(bundleID: bundleID, dark: dark)
        if let disk = UIImage(contentsOfFile: url.path(percentEncoded: false)) {
            memory[key] = disk
            return disk
        }
        return nil
    }

    /// Starts generating both appearances of both built-in icons up front, so
    /// they are cached before the Home Screen cells ask for them instead of
    /// each icon generating on appear and popping in late.
    func prewarm() {
        for bundleID in [Self.preferences, Self.appStore] {
            request(bundleID: bundleID, dark: false)
            if #available(iOS 18.0, *) {
                request(bundleID: bundleID, dark: true)
            }
        }
    }

    /// Starts generating the icon once for this appearance. The result lands
    /// in `memory` and the observing artwork views refresh.
    func request(bundleID: String, dark: Bool) {
        let key = cacheKey(bundleID: bundleID, dark: dark)
        guard !requested.contains(key), memory[key] == nil else {
            return
        }
        requested.insert(key)
        Task.detached(priority: .userInitiated) {
            var result = Self.generate(bundleID: bundleID, dark: dark)
            if result == nil, dark {
                // Before iOS 18 there is no dark variant; the light tile is
                // the correct fallback rather than a drawn placeholder.
                result = Self.generate(bundleID: bundleID, dark: false)
            }
            guard let result else { return }
            Self.persist(result, bundleID: bundleID, dark: dark)
            await MainActor.run {
                self.memory[key] = result
            }
        }
    }

    nonisolated private static func generate(bundleID: String, dark: Bool) -> UIImage? {
        UIImage.systemAppIcon(forBundleIdentifier: bundleID, dark: dark)
    }

    nonisolated private static func persist(_ image: UIImage, bundleID: String, dark: Bool) {
        guard let png = image.pngData() else { return }
        let url = Self.cacheURL(bundleID: bundleID, dark: dark)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? png.write(to: url, options: .atomic)
    }

    private func cacheKey(bundleID: String, dark: Bool) -> String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let safeID = bundleID.replacingOccurrences(of: ".", with: "-")
        // v2: the earlier generator used different options and could cache an
        // old/monochrome variant; the key change discards those files.
        return "SysIcon2-\(safeID)-\(version)-\(dark ? "dark" : "light")"
    }

    nonisolated private static func cacheURL(bundleID: String, dark: Bool) -> URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let safeID = bundleID.replacingOccurrences(of: ".", with: "-")
        return URL.cachesDirectory
            .appending(path: "HomeScreen", directoryHint: .isDirectory)
            .appending(path: "SysIcon2-\(safeID)-\(version)-\(dark ? "dark" : "light").png")
    }
}
