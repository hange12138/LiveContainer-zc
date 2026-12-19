//
//  HomeScreenModel+Reset.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > General > Reset > Reset Home Screen Layout.
extension HomeScreenModel {
    /// Lays the Home Screen out again the way a first launch with no saved
    /// order does: Settings alone in the dock, and the apps on the pages in
    /// the order they were added. The first page shows when it's done.
    func resetLayout() {
        if isEditing {
            endEditing()
        }
        var fresh = HomeLayout.firstLaunch(apps: sharedModel.apps, customOrder: [])
        // Reconcile puts the system icons back — Settings and Sources — in
        // the dock, the way a first launch does; firstLaunch alone only lays
        // out the apps, which made Sources vanish on reset.
        var seen = Set<String>()
        let keys = sharedModel.apps.compactMap { app -> String? in
            guard let key = app.homeKey, seen.insert(key).inserted else { return nil }
            return key
        }
        fresh.reconcile(withAppKeys: keys)
        // The folders go, so an open one's state goes too, as Settings may
        // have been opened from one.
        openFolderID = nil
        isFolderShown = false
        isFolderSettled = false
        isFolderLetOut = false
        isEditingFolderName = false
        folderPage = 0
        layout = fresh
        page = 0
        HomeLayoutStorage.save(fresh)
    }
}
