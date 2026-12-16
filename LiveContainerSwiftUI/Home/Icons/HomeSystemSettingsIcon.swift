//
//  HomeSystemAppIcon.swift
//  LiveContainerSwiftUI
//
//  Real Settings and App Store artwork rendered on the device by IconServices.
//  This follows zContainer's working implementation: generate light then dark
//  sequentially in one background task, directly from the system app bundle,
//  without pinning UIKit's current trait collection. Separate concurrent
//  renders and the bordered/special-0 descriptor path can both return the
//  phone's current appearance for every request, which is how an installation
//  made in Dark Mode ended up with two dark cache files.
//

import SwiftUI
import UIKit

/// IconServices generation is serialized, as in zContainer's single load task.
private let homeSystemIconRenderQueue = DispatchQueue(label: "HomeSystemAppIcons.render")

@MainActor
@Observable
final class HomeSystemAppIcons {
    static let shared = HomeSystemAppIcons()

    static let preferences = "com.apple.Preferences"
    static let appStore = "com.apple.AppStore"

    /// Rendered variants that drive a view update when they arrive.
    private var memory: [String: UIImage] = [:]
    /// Decoded disk images, outside observation so reading one in a view body
    /// does not mutate observed state during the update.
    @ObservationIgnored private let diskImages = NSCache<NSString, UIImage>()
    @ObservationIgnored private var generating = Set<String>()

    /// Exact appearance when available; the other real glyph is only a
    /// temporary first-render stand-in, never a replacement cached as this style.
    func image(bundleID: String, dark: Bool) -> UIImage? {
        cached(bundleID: bundleID, dark: dark)
            ?? cached(bundleID: bundleID, dark: !dark)
    }

    private func cached(bundleID: String, dark: Bool) -> UIImage? {
        let key = Self.cacheKey(bundleID: bundleID, dark: dark)
        if let image = memory[key] { return image }
        if let image = diskImages.object(forKey: key as NSString) { return image }
        if let image = UIImage(contentsOfFile: Self.cacheURL(bundleID: bundleID,
                                                              dark: dark).path(percentEncoded: false)) {
            diskImages.setObject(image, forKey: key as NSString)
            return image
        }
        return nil
    }

    /// Loads light then dark for each app in one task. Existing disk variants
    /// are used instead of being regenerated on every launch.
    func prewarm() {
        var needed: [(bundleID: String, dark: Bool, key: String)] = []
        for bundleID in [Self.preferences, Self.appStore] {
            for dark in [false, true] {
                let key = Self.cacheKey(bundleID: bundleID, dark: dark)
                guard cached(bundleID: bundleID, dark: dark) == nil,
                      !generating.contains(key) else { continue }
                generating.insert(key)
                needed.append((bundleID, dark, key))
            }
        }
        startRender(needed)
    }

    func request(bundleID: String, dark: Bool) {
        let key = Self.cacheKey(bundleID: bundleID, dark: dark)
        guard cached(bundleID: bundleID, dark: dark) == nil,
              !generating.contains(key) else { return }
        generating.insert(key)
        startRender([(bundleID, dark, key)])
    }

    private func startRender(_ requests: [(bundleID: String, dark: Bool, key: String)]) {
        guard !requests.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            for entry in requests {
                var rendered: UIImage?
                // The icon daemon can be unavailable immediately after launch.
                // Retries remain sequential; no failed/placeholder result is saved.
                for _ in 0..<3 {
                    if let image = Self.draw(bundleID: entry.bundleID, dark: entry.dark),
                       image.size.width >= 40 {
                        rendered = image
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(900))
                }
                await MainActor.run {
                    self.generating.remove(entry.key)
                    guard let rendered else { return }
                    self.memory[entry.key] = rendered
                    self.diskImages.setObject(rendered, forKey: entry.key as NSString)
                    Self.persist(rendered, bundleID: entry.bundleID, dark: entry.dark)
                }
            }
        }
    }

    /// No `performAsCurrent`: zContainer asks ISImageDescriptor for the style
    /// directly. Pinning UIKit's current traits is not part of that route.
    nonisolated private static func draw(bundleID: String, dark: Bool) -> UIImage? {
        homeSystemIconRenderQueue.sync {
            UIImage.systemAppIcon(forBundleIdentifier: bundleID, dark: dark)
        }
    }

    nonisolated private static func persist(_ image: UIImage, bundleID: String, dark: Bool) {
        guard let png = image.pngData() else { return }
        let url = cacheURL(bundleID: bundleID, dark: dark)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? png.write(to: url, options: .atomic)
    }

    private static func cacheKey(bundleID: String, dark: Bool) -> String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let safeID = bundleID.replacingOccurrences(of: ".", with: "-")
        // v6 discards v5 files (one style could have been copied into both) made by concurrent/trait-pinned generation.
        return "SysIcon6-\(safeID)-\(version)-\(dark ? "dark" : "light")"
    }

    nonisolated private static func cacheURL(bundleID: String, dark: Bool) -> URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let safeID = bundleID.replacingOccurrences(of: ".", with: "-")
        return URL.cachesDirectory
            .appending(path: "HomeScreen", directoryHint: .isDirectory)
            .appending(path: "SysIcon6-\(safeID)-\(version)-\(dark ? "dark" : "light").png")
    }
}
