//
//  HomeFolderContent.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// An open folder, as iOS has it: the Home Screen blurred and darkened
/// behind it, the folder's name in large type, and its icons on a frosted
/// panel in the middle of the screen. It zooms out of the folder's icon when
/// it appears and back into it when it closes: the glass grows from the
/// icon's frame and corners to the panel's, each icon from its small place
/// on the folder's icon to its place on the panel, and the rest fades. A tap
/// beside the panel closes it.
///
/// HomeFolderZoom draws the icons while the folder zooms; the panel's own
/// icons, with their buttons and gestures, show once it is out. While an
/// icon dragged out of the folder is still moving, the panel stays, hidden,
/// since that icon's drag lives in it.
struct HomeFolderContent: View {
    /// The folder's id.
    let id: String
    /// The folder, as it shows now.
    let folder: HomeFolder
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// The namespace Settings and app settings zoom out of icons in.
    let zoomNamespace: Namespace.ID

    @Environment(HomeScreenModel.self) private var model
    /// Whether the folder has zoomed out of its icon since it appeared.
    @State private var isOut = false

    var body: some View {
        let folderMetrics = HomeFolderMetrics(metrics)
        let panel = folderMetrics.panel
        let isShown = isOut && model.isFolderShown
        let showsPanel = model.isFolderSettled && model.isFolderShown
        // Back in its icon for an icon dragged out of it, the folder draws
        // nothing while it holds that drag.
        let isLetOut = model.isFolderLetOut && !model.isFolderShown
        // The folder's icon on screen, where it zooms out of and back into.
        let icon = model.iconFrame(of: .folder(id)) ?? metrics.iconFrame(around: CGPoint(x: panel.midX, y: panel.midY))
        let page = model.folderPage ?? 0
        let pageItems = Array(folder.items.dropFirst(page * HomeFolder.iconsPerPage).prefix(HomeFolder.iconsPerPage))

        ZStack(alignment: .topLeading) {
            // The blurred picture of the desktop taken as the folder opened
            // covers the desktop here, above it, so the desktop never has to
            // fade or switch layers and nothing flashes as the folder closes.
            if let backdrop = HomeWallpaperLayer.shared.folderBackdropImage {
                Image(uiImage: backdrop)
                    .resizable()
                    .scaledToFill()
                    .frame(width: metrics.size.width, height: metrics.size.height)
                    .clipped()
                    .overlay(Color.black.opacity(HomeDesign.folderDim))
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // Clear area that takes a tap to close.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: model.closeFolder)
                .opacity(isShown ? 1 : 0)
                .accessibilityLabel("zc.home.closeFolder".loc)
                .accessibilityAddTraits(.isButton)

            HomeFolderTitle(id: id, name: folder.name, folderMetrics: folderMetrics, screenWidth: metrics.size.width)
                .opacity(isShown ? 1 : 0)

            // The glass, from the icon's frame and corners to the panel's, the
            // same frosted glass as the folder's icon, so it grows out of it.
            let glass = isShown ? panel : icon
            // Match the exact resting corner of the folder's tile (icon,
            // 2x1, 1x2 or 2x2) so opening and especially shrinking back
            // never jumps to a different radius on the final frame.
            let tileRadius = HomeFolderCorner.radius(
                size: icon.size,
                progress: model.isLargeFolder(.folder(id)) ? 1 : 0
            )
            Color.clear
                .frame(width: glass.width, height: glass.height)
                .homeFolderGlass(cornerRadius: isShown ? folderMetrics.cornerRadius : tileRadius)
                // The Liquid Glass effect view doesn't clip itself while its
                // frame animates, so its square corners stick out for a frame
                // as the panel shrinks back into the icon. Clip to the same
                // rounded shape the glass is given.
                .clipShape(.rect(cornerRadius: isShown ? folderMetrics.cornerRadius : tileRadius, style: .continuous))
                .position(x: glass.midX, y: glass.midY)
                .opacity(isLetOut ? 0 : 1)
                .allowsHitTesting(false)

            HomeFolderPanel(id: id, folder: folder, metrics: metrics, folderMetrics: folderMetrics, zoomNamespace: zoomNamespace)
                .position(x: panel.midX, y: panel.midY)
                .opacity(showsPanel ? 1 : 0)
                .animation(nil, value: showsPanel)
                // Not while it zooms, but always while an icon from it is dragged.
                .allowsHitTesting(showsPanel || model.drag != nil)

            HomeFolderZoom(
                items: pageItems,
                iconFrame: icon,
                isOut: isShown,
                metrics: metrics,
                folderMetrics: folderMetrics,
                // A folder drawn large starts its icons from its quadrants and
                // cluster, and a wide or tall one from its three places, so
                // they go back where they came from.
                shape: model.layout.folders[id]?.resolvedShape ?? .icon,
                style: model.layout.folders[id]?.layoutStyle ?? .four,
                // Only the first page's icons come from the tile's places;
                // another page closes into the middle of the panel as before.
                totalCount: page == 0 ? folder.items.count : nil
            )
                .opacity(showsPanel || isLetOut ? 0 : 1)
                .animation(nil, value: showsPanel)
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
        // While it shows, VoiceOver stays in the folder, as it stays in search.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isShown ? .isModal : [])
        .onAppear(perform: zoomOut)
    }

    private func zoomOut() {
        withAnimation(HomeDesign.folderZoom) {
            isOut = true
        } completion: {
            model.folderDidSettle()
        }
    }
}
