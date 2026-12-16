//
//  NCDownloadsView.swift
//  LiveContainerSwiftUI
//
//  The Downloads segment: every IPA zContainer kept after installing it,
//  newest first, each one installable again and deletable. It is the third
//  segment of the Sources page, carrying that page's picker as its first row
//  (as the old LC #46 page has it), and it only exists while Settings >
//  Source Management has the downloads page on.
//

import SwiftUI

struct NCDownloadsSegment: View {
    @Environment(AppLaunchCoordinator.self) private var coordinator

    /// The Sources page's segment picker, drawn as this list's first row.
    let picker: AnyView
    /// Told the new package count after every load and deletion, for the
    /// picker's own count.
    var onCountChange: (Int) -> Void = { _ in }

    @State private var packages: [NCDownloadedPackage] = []
    @State private var installingID: String?
    @State private var sourceStore = NCSourceStore.shared
    @State private var showDeleteAllConfirm = false

    var body: some View {
        List {
            picker
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if packages.isEmpty {
                ContentUnavailableView {
                    Label("nc.downloads.empty".loc, systemImage: "tray")
                } description: {
                    Text("nc.downloads.emptyDesc".loc)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                if packages.count > 1 {
                    Button {
                        showDeleteAllConfirm = true
                    } label: {
                        Text("nc.downloads.deleteAll".loc)
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .modifier(SourceGlassCapsuleButton())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                ForEach(packages) { package in
                    row(package)
                        // Card spacing/insets like the software segment, with
                        // the plain list's own row background and separators
                        // removed so each package is a separate rounded card.
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                // The system red Delete action: icon over its title, with the
                // row then collapsing in the native list animation, exactly as
                // the Tweaks module list deletes.
                .onDelete(perform: deletePackages)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .task { reload() }
        .alert("nc.downloads.deleteAll".loc, isPresented: $showDeleteAllConfirm) {
            Button("lc.common.cancel".loc, role: .cancel) { }
            Button("nc.downloads.deleteAll".loc, role: .destructive, action: deleteAll)
        } message: {
            Text("nc.downloads.deleteAllMessage".loc)
        }
    }

    /// Removes every saved package, sparing one that is installing right now
    /// so its file does not vanish under the active install.
    private func deleteAll() {
        let spared = installingID
        let removed = packages.filter { $0.id != spared }
        for package in removed {
            NCDownloadedPackages.delete(package)
        }
        withAnimation(.default) {
            packages.removeAll { $0.id != spared }
        }
        onCountChange(packages.count)
    }

    private func row(_ package: NCDownloadedPackage) -> some View {
        HStack(spacing: 13) {
            NCSourceAppIcon(url: sourceIconURL(for: package), size: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(package.appName)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if let version = package.version, !version.isEmpty {
                        Text(version)
                    }
                    Text(package.sizeText)
                    Text(package.savedAt, format: .dateTime.month().day().hour().minute())
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if installingID == package.id {
                NCInstallProgressRing(download: coordinator.downloadHelper)
                    .frame(width: 36, height: 36)
                    .frame(width: 80, alignment: .trailing)
            } else {
                Button {
                    install(package)
                } label: {
                    Text("nc.downloads.install".loc)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .frame(height: 38)
                        .background(Capsule().fill(AppAccent.color))
                        .foregroundStyle(Color.white)
                }
                .buttonStyle(.plain)
                .frame(width: 80, alignment: .trailing)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func deletePackages(at offsets: IndexSet) {
        for index in offsets {
            NCDownloadedPackages.delete(packages[index])
        }
        withAnimation(.default) {
            packages.remove(atOffsets: offsets)
        }
        onCountChange(packages.count)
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
        onCountChange(packages.count)
    }

    /// The source catalogue icon for a saved package, matched by bundle id;
    /// nil lets the icon view draw its generic package placeholder.
    private func sourceIconURL(for package: NCDownloadedPackage) -> URL? {
        guard let bundleID = package.bundleID else { return nil }
        return sourceStore.allApps.first { $0.app.bundleIdentifier == bundleID }?.app.iconURL
    }
}


/// Full-width capsule used by the Updates and Downloads pages for their
/// one-tap bulk action: Liquid Glass on iOS 26+, a filled capsule before.
struct SourceGlassCapsuleButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
            content
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .foregroundStyle(Color.white)
                .background(Capsule().fill(AppAccent.color))
        }
    }
}
