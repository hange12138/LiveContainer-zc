//
//  NCSourceManagementView.swift
//  LiveContainerSwiftUI
//
//  Settings > Source Management. Mirrors LiveContainer's section: the
//  downloads library switch and the keep-downloaded-packages switch that
//  depends on it. Source catalogs themselves are managed from the Sources
//  Home Screen page.
//

import SwiftUI

struct NCSourceManagementView: View {
    // Same keys and defaults as LiveContainer's settings, so the future
    // downloads library and any imported preferences behave identically.
    @AppStorage("LCDownloadsPageEnabled") private var downloadsPageEnabled = true
    @AppStorage("LCSaveDownloadedPackages") private var saveDownloadedPackages = true

    var body: some View {
        List {
            Section {
                Toggle(isOn: $downloadsPageEnabled) {
                    Text("lc.settings.enableDownloadsPage".loc)
                }
                .onChange(of: downloadsPageEnabled) { enabled in
                    // Turning the downloads page off turns package keeping off
                    // with it, exactly as LiveContainer does.
                    if !enabled {
                        saveDownloadedPackages = false
                    }
                }

                Toggle(isOn: $saveDownloadedPackages) {
                    Text("lc.settings.savePackages".loc)
                }
                .disabled(!downloadsPageEnabled)
            } header: {
                Text("lc.settings.sourceManagement".loc)
            } footer: {
                Text("nc.settings.sourceManagementFooter".loc)
            }
        }
        .navigationTitle("lc.settings.sourceManagement".loc)
        .navigationBarTitleDisplayMode(.inline)
    }
}
