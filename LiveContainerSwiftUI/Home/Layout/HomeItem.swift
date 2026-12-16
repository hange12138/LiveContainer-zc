//
//  HomeItem.swift
//  LiveContainerSwiftUI
//

import Foundation

/// One thing on the Home Screen: an app inside zContainer, zContainer's own
/// Settings, a folder of them, or a widget. The layout saves each item as its
/// `id`.
enum HomeItem: Hashable, Identifiable, Sendable {
    /// An installed app, by its key: its bundle ID and the folder it is
    /// installed in, as `bundleId:relativeBundlePath`. The key stays the same
    /// when the app is replaced by a new version or moved between private and
    /// shared storage, so the icon keeps its place.
    case app(String)

    /// zContainer's Settings. It can be moved but not removed.
    case settings

    /// NContainer's Sources: the catalogues apps are installed from. Like
    /// Settings it can be moved but not removed.
    case sources

    /// A folder, by the id of its entry in the layout's `folders`.
    case folder(String)

    /// A widget, or a stack of them, by the id of its entry in the layout's
    /// `widgets`. It goes on the pages only, never in the dock or a folder.
    case widget(String)

    /// An empty place on a page, which holds the icons around it where they
    /// were put: a page keeps its gaps, as iOS's does.
    case blank(String)

    /// Prefix of a blank that holds a downloading/just-installed app's slot.
    static let installReservationPrefix = "installing:"

    /// The text the layout is saved as: `settings`, or `app:` and the app's key.
    var id: String {
        switch self {
        case .app(let key):
            "app:\(key)"
        case .settings:
            "settings"
        case .sources:
            "sources"
        case .folder(let id):
            "folder:\(id)"
        case .widget(let id):
            "widget:\(id)"
        case .blank(let id):
            "blank:\(id)"
        }
    }

    /// Whether this is a widget, which stays on the pages.
    var isWidget: Bool {
        if case .widget = self {
            true
        } else {
            false
        }
    }

    /// Whether this is an empty place, which holds a page's gaps.
    var isBlank: Bool {
        if case .blank = self {
            true
        } else {
            false
        }
    }

    /// Whether this blank holds a download's place until its icon lands.
    var isInstallReservation: Bool {
        guard case .blank(let id) = self else { return false }
        return id.hasPrefix(Self.installReservationPrefix)
    }

    /// Whether this is a folder, which can't go into another folder.
    var isFolder: Bool {
        if case .folder = self {
            true
        } else {
            false
        }
    }

    /// Reads an item from the text `id` makes. Returns nil for text that
    /// names no app, Settings, folder or widget.
    init?(id: String) {
        if id == "settings" {
            self = .settings
        } else if id == "sources" {
            self = .sources
        } else if id.hasPrefix("app:"), id.count > 4 {
            self = .app(String(id.dropFirst(4)))
        } else if id.hasPrefix("folder:"), id.count > 7 {
            self = .folder(String(id.dropFirst(7)))
        } else if id.hasPrefix("widget:"), id.count > 7 {
            self = .widget(String(id.dropFirst(7)))
        } else if id.hasPrefix("blank:"), id.count > 6 {
            self = .blank(String(id.dropFirst(6)))
        } else {
            return nil
        }
    }
}

extension HomeItem: Codable {
    /// Reads an item saved as its `id`.
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let id = try container.decode(String.self)
        guard let item = HomeItem(id: id) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(id) is not a Home Screen item")
        }
        self = item
    }

    /// Saves the item as its `id`, which keeps the saved layout short and readable.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(id)
    }
}
