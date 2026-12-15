//
//  NCDownloadedPackages.swift
//  LiveContainerSwiftUI
//
//  The packages zContainer keeps after installing them, LiveContainer's saved
//  downloads: each IPA a source downloads (or you install from a link) is
//  copied into Documents/SavedPackages, where the Files app can show it and
//  the Downloads page can install it again. Each copy is named after the app
//  and version, with a small .json beside it saying which app it is, so the
//  page still reads well after a relaunch.
//

import Foundation

struct NCDownloadedPackage: Identifiable, Equatable {
    /// The IPA's file name, which names it uniquely in the folder.
    var id: String
    var fileName: String
    var appName: String
    var bundleID: String?
    var version: String?
    var size: Int64
    var savedAt: Date

    var fileURL: URL {
        NCDownloadedPackages.folderURL.appendingPathComponent(fileName)
    }

    /// The size as the page shows it, in KB or MB.
    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

enum NCDownloadedPackages {
    /// Where the copies live, in the app's Documents so the Files app shows
    /// them (the Info.plist already opens those in place).
    static var folderURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("SavedPackages", isDirectory: true)
    }

    /// Whether a finished install should keep its IPA. Both switches default
    /// to on, as their Settings rows show, so a choice never stored counts as
    /// on — reading them with `bool(forKey:)` would count a fresh install as
    /// off, which is why nothing was ever saved before.
    static var savesPackages: Bool {
        let defaults = UserDefaults.standard
        let pageEnabled = defaults.object(forKey: "LCDownloadsPageEnabled") as? Bool ?? true
        let savePackages = defaults.object(forKey: "LCSaveDownloadedPackages") as? Bool ?? true
        return pageEnabled && savePackages
    }

    /// Copies `ipaURL` into the folder, named after the app and version, and
    /// returns the copy, or nil if it couldn't be copied.
    @discardableResult
    static func save(
        copyOf ipaURL: URL,
        sourceURL: URL?,
        appName: String?,
        bundleID: String?,
        version: String?
    ) -> NCDownloadedPackage? {
        let fileManager = FileManager.default
        let folder = folderURL
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        func clean(_ text: String) -> String {
            text.components(separatedBy: forbidden).joined(separator: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var stem = clean(appName ?? sourceURL?.deletingPathExtension().lastPathComponent ?? "")
        if stem.isEmpty || stem == "." {
            stem = "App"
        }
        if let version, !version.isEmpty, !stem.contains(version) {
            stem += "-\(clean(version))"
        }
        // The timestamp keeps a second copy of the same version from
        // overwriting the first.
        let stamp = Int(Date().timeIntervalSince1970)
        let fileName = "\(stem)-\(stamp).ipa"
        let destination = folder.appendingPathComponent(fileName)

        do {
            try fileManager.copyItem(at: ipaURL, to: destination)
        } catch {
            return nil
        }

        let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let savedAt = Date()
        let record = NCDownloadedPackage(
            id: fileName,
            fileName: fileName,
            appName: stem,
            bundleID: bundleID,
            version: version,
            size: size,
            savedAt: savedAt
        )
        writeSidecar(for: record, sourceURL: sourceURL)
        return record
    }

    /// Deletes a kept copy and its sidecar.
    static func delete(_ package: NCDownloadedPackage) {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: package.fileURL)
        try? fileManager.removeItem(at: sidecarURL(for: package.fileName))
    }

    /// Every copy in the folder, newest first.
    static func load() -> [NCDownloadedPackage] {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        guard let names = try? fileManager.contentsOfDirectory(atPath: folderURL.path) else {
            return []
        }
        var packages: [NCDownloadedPackage] = []
        for name in names where name.lowercased().hasSuffix(".ipa") {
            let url = folderURL.appendingPathComponent(name)
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            let savedAt = (attributes?[.creationDate] as? Date)
                ?? (attributes?[.modificationDate] as? Date)
                ?? Date()
            var record = NCDownloadedPackage(
                id: name,
                fileName: name,
                appName: url.deletingPathExtension().lastPathComponent,
                bundleID: nil,
                version: nil,
                size: size,
                savedAt: savedAt
            )
            if let saved = readSidecar(for: name) {
                record.appName = saved.appName
                record.bundleID = saved.bundleID
                record.version = saved.version
            }
            packages.append(record)
        }
        return packages.sorted { $0.savedAt > $1.savedAt }
    }

    // MARK: - Sidecars

    private struct Sidecar: Codable {
        var appName: String
        var bundleID: String?
        var version: String?
        var sourceURL: String?
    }

    private static func sidecarURL(for fileName: String) -> URL {
        folderURL.appendingPathComponent((fileName as NSString).deletingPathExtension + ".json")
    }

    private static func writeSidecar(for package: NCDownloadedPackage, sourceURL: URL?) {
        let sidecar = Sidecar(
            appName: package.appName,
            bundleID: package.bundleID,
            version: package.version,
            sourceURL: sourceURL?.absoluteString
        )
        guard let data = try? JSONEncoder().encode(sidecar) else {
            return
        }
        try? data.write(to: sidecarURL(for: package.fileName), options: [.atomic])
    }

    private static func readSidecar(for fileName: String) -> Sidecar? {
        guard let data = try? Data(contentsOf: sidecarURL(for: fileName)) else {
            return nil
        }
        return try? JSONDecoder().decode(Sidecar.self, from: data)
    }
}
