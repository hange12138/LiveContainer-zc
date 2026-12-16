//
//  HomeSystemAppIcon.swift
//  LiveContainerSwiftUI
//
//  The device's own Home Screen artwork for built-in entries — Settings
//  (com.apple.Preferences) and the App Store-style Sources entry
//  (com.apple.AppStore) — rendered by IconServices through
//  `UIImage.systemAppIcon(forBundleIdentifier:darkStyle:)`.
//
//  Each requested appearance is cached under its own key. IconServices'
//  `ISIconDescriptor.appearance` is the supported way to ask for a variant
//  (the same path guest-app dark icons use), so we trust the requested style
//  rather than re-classifying the result by luminance: on the iOS 27 glass
//  tiles the light and dark artwork are close in brightness and measuring
//  them could file a correct dark render under the light key.
//
//  While a variant is rendering, `image` temporarily serves the other
//  appearance's real glyph instead of dropping to the drawn placeholder, so
//  switching appearance never flashes a different-looking icon. A failed
//  render is retried a few times (the icon daemon can be unavailable in the
//  first seconds after launch) and is never persisted as a missing result.
//

import SwiftUI
import UIKit

@MainActor
@Observable
final class HomeSystemAppIcons {
    static let shared = HomeSystemAppIcons()

    static let preferences = "com.apple.Preferences"
    static let appStore = "com.apple.AppStore"

    /// Rendered variants that drive a view update when they arrive.
    private var memory: [String: UIImage] = [:]
    /// Decoded disk images, kept outside observation so a body lookup can
    /// populate this cache without mutating observed state during update.
    @ObservationIgnored private let diskImages = NSCache<NSString, UIImage>()
    /// Cache keys with a render currently running.
    @ObservationIgnored private var generating = Set<String>()

    /// Glyph for `bundleID` in the requested appearance. When that exact
    /// variant is not ready yet, the other appearance's cached glyph is
    /// returned as a same-shape stand-in; nil only before either exists.
    func image(bundleID: String, dark: Bool) -> UIImage? {
        if let exact = cached(bundleID: bundleID, dark: dark) {
            return exact
        }
        return cached(bundleID: bundleID, dark: !dark)
    }

    private func cached(bundleID: String, dark: Bool) -> UIImage? {
        let key = Self.cacheKey(bundleID: bundleID, dark: dark)
        if let memory = memory[key] {
            return memory
        }
        if let disk = diskImages.object(forKey: key as NSString) {
            return disk
        }
        let url = Self.cacheURL(bundleID: bundleID, dark: dark)
        if let disk = UIImage(contentsOfFile: url.path(percentEncoded: false)) {
            diskImages.setObject(disk, forKey: key as NSString)
            return disk
        }
        return nil
    }

    /// Renders both appearances of both built-in icons up front so the cells
    /// usually have exact artwork by the time they appear.
    func prewarm() {
        for bundleID in [Self.preferences, Self.appStore] {
            request(bundleID: bundleID, dark: false)
            request(bundleID: bundleID, dark: true)
        }
    }

    /// Starts a render for `bundleID`/`dark` if it is not cached or running.
    func request(bundleID: String, dark: Bool) {
        let key = Self.cacheKey(bundleID: bundleID, dark: dark)
        guard memory[key] == nil, !generating.contains(key) else {
            return
        }
        generating.insert(key)

        Task.detached(priority: .userInitiated) {
            var rendered: UIImage?
            // Retry: early after launch the icon daemon/XPC can answer with a
            // placeholder or fail its content check.
            for attempt in 0..<3 {
                if let image = Self.draw(bundleID: bundleID, dark: dark),
                   image.size.width >= 40 {
                    rendered = image
                    break
                }
                try? await Task.sleep(for: .milliseconds(900))
            }

            await MainActor.run {
                self.generating.remove(key)
                guard let rendered else { return }
                self.memory[key] = rendered
                self.diskImages.setObject(rendered, forKey: key as NSString)
                Self.persist(rendered, bundleID: bundleID, dark: dark)
            }
        }
    }

    /// One render with the trait collection pinned to the requested style so
    /// both IconServices and any trait-based fallback resolve that appearance.
    nonisolated private static func draw(bundleID: String, dark: Bool) -> UIImage? {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        var image: UIImage?
        traits.performAsCurrent {
            image = UIImage.systemAppIcon(forBundleIdentifier: bundleID, dark: dark)
        }
        return image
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
        // v4: per-requested-appearance keys. v3 filed by measured luminance
        // and could collapse the close-valued iOS 27 tiles onto one style.
        return "SysIcon4-\(safeID)-\(version)-\(dark ? "dark" : "light")"
    }

    nonisolated private static func cacheURL(bundleID: String, dark: Bool) -> URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let safeID = bundleID.replacingOccurrences(of: ".", with: "-")
        return URL.cachesDirectory
            .appending(path: "HomeScreen", directoryHint: .isDirectory)
            .appending(path: "SysIcon4-\(safeID)-\(version)-\(dark ? "dark" : "light").png")
    }
}
