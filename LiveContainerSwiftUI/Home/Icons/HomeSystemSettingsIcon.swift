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
//  The appearance the daemon draws is not taken on trust: after generating,
//  the light and dark results are compared by how dark the artwork actually
//  is, and each is filed under the appearance it really shows. Earlier the
//  generator's requested appearance was ignored (it drew whatever the phone
//  was showing at the time) yet the image was cached under the appearance
//  asked for — so after an automatic switch the desktop kept the old tile,
//  and switching back brought up the other one, inverted. Measuring instead
//  of trusting makes the label right in both cases; a cache written by the
//  old code is discarded with the key bump.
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
    /// Bundles with a generation in flight, so asks from several cells and
    /// appearance changes don't start duplicates.
    @ObservationIgnored private var generating = Set<String>()

    /// The system icon for `bundleID` in the requested appearance, from memory
    /// or the on-disk cache; nil while it is being generated or unavailable.
    func image(bundleID: String, dark: Bool) -> UIImage? {
        let key = Self.cacheKey(bundleID: bundleID, dark: dark)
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

    /// Starts a generation pass for `bundleID` when the appearance asked for
    /// is not in hand. One pass asks IconServices for both appearances and
    /// files each result under the appearance its artwork actually shows; an
    /// appearance the daemon could not draw yet (it can only draw the phone's
    /// current one) is tried again on the next ask — which is what an
    /// appearance switch does through `onChange`.
    func request(bundleID: String, dark: Bool) {
        let key = Self.cacheKey(bundleID: bundleID, dark: dark)
        guard memory[key] == nil, !generating.contains(bundleID) else {
            return
        }
        generating.insert(bundleID)
        let showingDark = Self.screenIsDark()
        Task.detached(priority: .userInitiated) {
            let resolved = Self.generate(bundleID: bundleID, screenIsDark: showingDark)
            await MainActor.run {
                self.generating.remove(bundleID)
                for result in resolved {
                    let variantKey = Self.cacheKey(bundleID: bundleID, dark: result.dark)
                    guard self.memory[variantKey] == nil else { continue }
                    self.memory[variantKey] = result.image
                    Self.persist(result.image, bundleID: bundleID, dark: result.dark)
                }
            }
        }
    }

    /// Draws the icon under each appearance and works out which image is the
    /// light one and which the dark one.
    ///
    /// When IconServices honours the appearance asked for, the two drawings
    /// differ and the brighter one is the light icon. When it ignores it (both
    /// drawings identical), the artwork is whichever appearance the phone was
    /// showing during the pass, so it is filed under that one and the other
    /// stays missing until the next switch asks again.
    nonisolated private static func generate(bundleID: String,
                                             screenIsDark: Bool) -> [(dark: Bool, image: UIImage)] {
        let light = draw(bundleID: bundleID, dark: false)
        let dark = draw(bundleID: bundleID, dark: true)
        switch (light, dark) {
        case let (lightImage?, darkImage?):
            let lightLum = NCImageMeanLuminance(lightImage)
            let darkLum = NCImageMeanLuminance(darkImage)
            if lightLum >= 0, darkLum >= 0, abs(lightLum - darkLum) >= 0.05 {
                return lightLum >= darkLum
                    ? [(dark: false, image: lightImage), (dark: true, image: darkImage)]
                    : [(dark: true, image: lightImage), (dark: false, image: darkImage)]
            }
            // The same artwork twice: it shows the screen's appearance.
            return screenIsDark ? [(dark: true, image: darkImage)] : [(dark: false, image: lightImage)]
        case let (lightImage?, nil):
            return [(dark: NCImageMeanLuminance(lightImage) < 0.3, image: lightImage)]
        case let (nil, darkImage?):
            return [(dark: NCImageMeanLuminance(darkImage) < 0.3, image: darkImage)]
        default:
            return []
        }
    }

    /// One generation, with the trait collection pinned to the appearance so
    /// anything IconServices reads from the current traits sees what is asked.
    nonisolated private static func draw(bundleID: String, dark: Bool) -> UIImage? {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        var image: UIImage?
        traits.performAsCurrent {
            image = UIImage.systemAppIcon(forBundleIdentifier: bundleID, dark: dark)
        }
        return image
    }

    /// Whether the screen is showing dark right now, from the scene's traits
    /// (which also carry the in-app appearance choice). Read on the main
    /// actor before a pass starts.
    private static func screenIsDark() -> Bool {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let style = scene?.traitCollection.userInterfaceStyle
            ?? UITraitCollection.current.userInterfaceStyle
        return style == .dark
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
        // v3: v2 trusted the appearance it asked for while the daemon drew
        // the phone's current one, so a file could be saved under the wrong
        // appearance. The key change discards those files.
        return "SysIcon3-\(safeID)-\(version)-\(dark ? "dark" : "light")"
    }

    nonisolated private static func cacheURL(bundleID: String, dark: Bool) -> URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let safeID = bundleID.replacingOccurrences(of: ".", with: "-")
        return URL.cachesDirectory
            .appending(path: "HomeScreen", directoryHint: .isDirectory)
            .appending(path: "SysIcon3-\(safeID)-\(version)-\(dark ? "dark" : "light").png")
    }
}