//
//  NCDownloadsView.swift
//  LiveContainerSwiftUI
//
//  The Downloads page behind the Sources page's toolbar: every IPA zContainer
//  kept after installing it, newest first, each one installable again and
//  deletable. It only exists while Settings > Source Management has the
//  downloads page on.
//

import SwiftUI

struct NCDownloadsView: View {
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    @State private var packages: [NCDownloadedPackage] = []
    @State private var installingID: String?
    @State private var sourceStore = NCSourceStore.shared

    var body: some View {
        NavigationStack {
            Group {
                if packages.isEmpty {
                    ContentUnavailableView {
                        Label("nc.downloads.empty".loc, systemImage: "tray")
                    } description: {
                        Text("nc.downloads.emptyDesc".loc)
                    }
                } else {
                    List {
                        ForEach(packages) { package in
                            row(package)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    // Text-only action: an icon+Label is laid
                                    // out vertically by iOS 27 and can sit
                                    // outside the red button.
                                    Button(role: .destructive) {
                                        delete(package)
                                    } label: {
                                        Text("lc.common.delete".loc)
                                    }
                                }
                        }
                    }
                }
            }
            .navigationTitle("nc.downloads.title".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("lc.common.done".loc) { dismiss() }
                }
            }
            .task { reload() }
        }
    }

    private func row(_ package: NCDownloadedPackage) -> some View {
        HStack(spacing: 12) {
            NCSourceAppIcon(url: sourceIconURL(for: package), size: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(package.appName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let version = package.version, !version.isEmpty {
                        Text(version)
                    }
                    Text(package.sizeText)
                    Text(package.savedAt, format: .dateTime.month().day().hour().minute())
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if installingID == package.id {
                NCInstallProgressRing(download: coordinator.downloadHelper)
                    .frame(minWidth: 56)
            } else {
                Button {
                    install(package)
                } label: {
                    Text("nc.downloads.install".loc)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    /// Delete one saved package with the native swipe row-removal animation.
    private func delete(_ package: NCDownloadedPackage) {
        NCDownloadedPackages.delete(package)
        withAnimation(.default) {
            packages.removeAll { $0.id == package.id }
        }
    }

    private func install(_ package: NCDownloadedPackage) {
        guard installingID == nil else { return }
        installingID = package.id
        Task {
            _ = await coordinator.installLocalIpa(package.fileURL)
            installingID = nil
            reload()
        }
    }

    private func reload() {
        packages = NCDownloadedPackages.load()
    }

    /// The source catalogue icon for a saved package, matched by bundle id;
    /// nil lets the icon view draw its generic package placeholder.
    private func sourceIconURL(for package: NCDownloadedPackage) -> URL? {
        guard let bundleID = package.bundleID else { return nil }
        return sourceStore.allApps.first { $0.app.bundleIdentifier == bundleID }?.app.iconURL
    }
}
