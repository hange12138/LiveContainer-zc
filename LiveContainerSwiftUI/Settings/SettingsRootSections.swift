//
//  SettingsRootSections.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The rows Settings opens on. The old Zeus account card and its first-run
/// setup nags are gone: the top is now the plain NContainer brand card, and
/// the functional pages (general, appearance, wallpaper, apps, sources,
/// tweaks, signing and advanced) are filled in from the LiveContainer side.
/// Each row opens a page of its own; Add App is a menu of ways to add an app.
struct SettingsRootSections: View {
    // multiLCStatus == 2 means this process is an LC2/LC3 secondary container.
    // Source catalogs, package downloads and new installs belong to the
    // primary LiveContainer, matching LiveContainer's own gating.
    @ObservedObject private var model = DataManager.shared.model

    private var isSecondaryContainer: Bool { model.multiLCStatus == 2 }

    var body: some View {
        Section {
            SettingsPageLink(page: .zeus) {
                NContainerCard()
            }
        }

        Section {
            SettingsPageLink(page: .general) {
                SettingsRow(page: .general)
            }

            SettingsPageLink(page: .appearance) {
                SettingsRow(page: .appearance)
            }

            SettingsPageLink(page: .wallpaper) {
                SettingsRow(page: .wallpaper)
            }
        }

        Section {
            SettingsPageLink(page: .apps) {
                SettingsRow(page: .apps)
            }

            // Secondary containers cannot claim new installs; adding an app
            // is a primary-container action.
            if !isSecondaryContainer {
                SettingsAddAppRow()
            }
        }

        if !isSecondaryContainer {
            Section {
                SettingsPageLink(page: .sourceManagement) {
                    SettingsRow(page: .sourceManagement)
                }
            }
        }

        Section {
            SettingsPageLink(page: .advanced) {
                SettingsRow(page: .advanced)
            }
        }
    }
}
