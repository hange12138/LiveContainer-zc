//
//  HomeWallpaperLayer.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import CoreImage

/// The Home Screen's wallpaper and its backdrop effects, in a view of their
/// own at the bottom of the window, under everything the app draws.
///
/// A screen opened over the Home Screen zooms out of its icon with the
/// system's zoom, and that zoom scales the Home Screen's own view. Keeping
/// the wallpaper, its Dark Mode dimming and an open folder's blurred backdrop
/// here means none of them is scaled by the icon zoom: they get their own
/// slight zoom with the transition instead, all together, as the wallpaper
/// does on iOS.
@MainActor
final class HomeWallpaperLayer {
    static let shared = HomeWallpaperLayer()

    private let container = UIView()
    /// Holds everything drawn for the wallpaper.
    private let flipHost = UIView()
    private let imageView = UIImageView()
    private let dimmingView = UIView()
    private let folderBlurView = UIImageView()
    private let folderDimmingView = UIView()
    private weak var window: UIWindow?
    private var image: UIImage?
    private var isDimmed = false
    private var isFolderBackdropShown = false
    /// 0 is at rest, 1 is the slight enlargement while a screen is open over
    /// the Home Screen.
    private var screenZoom: CGFloat = 0
    private let blurContext = CIContext()

    private init() {
        container.clipsToBounds = true
        container.backgroundColor = .black
        container.alpha = 0
        container.isUserInteractionEnabled = false
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.accessibilityElementsHidden = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .black
        imageView.isUserInteractionEnabled = false
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        dimmingView.isUserInteractionEnabled = false
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        folderBlurView.contentMode = .scaleAspectFill
        folderBlurView.clipsToBounds = true
        folderBlurView.alpha = 0
        folderBlurView.isUserInteractionEnabled = false
        folderBlurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        folderDimmingView.backgroundColor = .black
        folderDimmingView.alpha = 0
        folderDimmingView.isUserInteractionEnabled = false
        folderDimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        flipHost.backgroundColor = .clear
        flipHost.isUserInteractionEnabled = false
        flipHost.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(flipHost)
        flipHost.addSubview(imageView)
        flipHost.addSubview(dimmingView)
        flipHost.addSubview(folderBlurView)
        flipHost.addSubview(folderDimmingView)
    }

    /// Puts the wallpaper at the bottom of `window`, under its root view.
    @discardableResult
    func show(on window: UIWindow, image: UIImage?) -> Bool {
        let isNewWindow = container.superview !== window || self.window !== window
        if isNewWindow {
            // Stop any animation left from a previous screen before laying
            // the layer out again.
            container.layer.removeAllAnimations()
            container.transform = .identity
            container.frame = window.bounds
            window.insertSubview(container, at: 0)
            self.window = window
            layoutContents()
        } else if container.bounds.size != window.bounds.size, screenZoom == 0 {
            container.frame = window.bounds
            layoutContents()
        }
        self.image = image
        if imageView.image !== image {
            imageView.image = image
        }
        imageView.alpha = 1
        // Alphas are only forced here when the layer first arrives; later
        // updates animate them through setDimmed / setFolderBackdrop.
        if isNewWindow || container.alpha == 0 {
            container.alpha = 1
            dimmingView.alpha = isDimmed ? HomeDesign.wallpaperDimming : 0
            folderBlurView.alpha = isFolderBackdropShown ? 1 : 0
            folderDimmingView.alpha = isFolderBackdropShown ? HomeDesign.folderDim : 0
        }
        // Never write the transform on ordinary SwiftUI updates: doing so
        // would replace the in-flight animation and make the wallpaper snap.
        // It is only seeded here when the layer first arrives.
        if isNewWindow {
            applyScreenZoom()
        }
        return true
    }

    /// Whether the wallpaper fills `window` now, which it only does once the
    /// window has space to lay it out in.
    func isUp(in window: UIWindow) -> Bool {
        guard container.superview === window, container.bounds.width > 0 else {
            return false
        }
        return imageView.image != nil || image == nil
    }

    /// Dark Mode's dimming over a photo wallpaper. It lives here rather than
    /// over the Home Screen, so it scales with the wallpaper during the icon
    /// zoom instead of with the Home Screen view.
    func setDimmed(_ dimmed: Bool, animated: Bool) {
        isDimmed = dimmed
        let alpha: CGFloat = dimmed ? HomeDesign.wallpaperDimming : 0
        guard abs(dimmingView.alpha - alpha) > 0.001 || !animated else { return }
        guard animated else {
            dimmingView.alpha = alpha
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.dimmingView.alpha = alpha
        }
    }

    /// Takes a picture of the Home Screen as the folder opens, blurs it for
    /// the folder's backdrop. It is kept here, under the app's own view, so
    /// opening Settings from inside the folder scales it with the wallpaper
    /// rather than with the Settings icon. The blur is lighter than the old
    /// double material + blur, like iOS 27's open folder.
    func prepareFolderBackdrop(excluding excluded: CGRect? = nil) {
        guard let window, window.bounds.width > 0, window.bounds.height > 0 else { return }
        let bounds = window.bounds
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let wallpaper = imageView.image
        let snapshot = renderer.image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
            // 打开文件夹时桌面上的那个文件夹图标/名字不应该出现在模糊背景里，
            // 否则大文件夹、2x1、1x2 的模糊快照里还会看到一个桌面文件夹。
            if let excluded, let wallpaper, let cg = UIGraphicsGetCurrentContext() {
                let clipped = excluded.intersection(bounds)
                guard !clipped.isNull, !clipped.isEmpty else { return }
                cg.saveGState()
                cg.clip(to: clipped)
                let imageSize = wallpaper.size
                guard imageSize.width > 0, imageSize.height > 0 else {
                    cg.restoreGState()
                    return
                }
                let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
                let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
                let origin = CGPoint(x: (bounds.width - drawSize.width) / 2,
                                     y: (bounds.height - drawSize.height) / 2)
                wallpaper.draw(in: CGRect(origin: origin, size: drawSize))
                if isDimmed {
                    UIColor.black.withAlphaComponent(HomeDesign.wallpaperDimming).setFill()
                    cg.fill(clipped)
                }
                cg.restoreGState()
            }
        }
        guard let picture = snapshot.cgImage else { return }
        let input = CIImage(cgImage: picture)
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: HomeDesign.folderBackdropBlurRadius)
            .cropped(to: input.extent)
        guard let output = blurContext.createCGImage(blurred, from: blurred.extent) else { return }
        folderBlurView.image = UIImage(cgImage: output)
    }

    /// The blurred picture of the Home Screen taken as the folder opens,
    /// drawn by the folder over the desktop while it is open.
    var folderBackdropImage: UIImage? { folderBlurView.image }

    func setFolderBackdrop(shown: Bool, animated: Bool) {
        guard isFolderBackdropShown != shown else { return }
        isFolderBackdropShown = shown
        if shown, folderBlurView.image == nil {
            prepareFolderBackdrop()
        }
        let blurAlpha: CGFloat = shown ? 1 : 0
        let dimAlpha: CGFloat = shown ? HomeDesign.folderDim : 0
        guard animated else {
            folderBlurView.alpha = blurAlpha
            folderDimmingView.alpha = dimAlpha
            return
        }
        let duration: TimeInterval = shown ? 0.36 : 0.30
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 0.9,
                       initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.folderBlurView.alpha = blurAlpha
            self.folderDimmingView.alpha = dimAlpha
        }
    }

    /// Follows the screen's zoom transition, or a trailing-edge swipe that is
    /// pulling a screen back into its icon.
    func setScreenZoom(progress: CGFloat, animated: Bool, duration: TimeInterval = 0.42) {
        let clamped = min(max(progress, 0), 1)
        guard abs(clamped - screenZoom) > 0.0005 || !animated else { return }
        screenZoom = clamped
        guard animated else {
            applyScreenZoom()
            return
        }
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 0.92,
                       initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.applyScreenZoom()
        }
    }

    private func applyScreenZoom() {
        let scale = 1 + HomeDesign.wallpaperScreenZoom * screenZoom
        container.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    private func layoutContents() {
        let bounds = container.bounds
        flipHost.frame = bounds
        imageView.frame = bounds
        dimmingView.frame = bounds
        folderBlurView.frame = bounds
        folderDimmingView.frame = bounds
    }

    /// Takes the wallpaper out of the window, for when the Home Screen is gone.
    func hide() {
        container.removeFromSuperview()
        container.alpha = 0
        imageView.image = nil
        folderBlurView.image = nil
        folderBlurView.alpha = 0
        folderDimmingView.alpha = 0
        dimmingView.alpha = 0
        window = nil
        image = nil
        isFolderBackdropShown = false
        screenZoom = 0
        container.transform = .identity
        flipHost.transform = .identity
    }
}

/// Wires the wallpaper's view to the window the Home Screen is in. The Home
/// Screen draws only what goes over the wallpaper (see HomeWallpaperOverlay),
/// so nothing it draws is scaled with the zoom when a screen opens.
struct HomeWallpaperLayerHost: UIViewRepresentable {
    /// The photo to show. Read in the view's body, from the store, so a photo
    /// picked or loaded after the Home Screen opened still comes through:
    /// what a representable reads in `updateUIView` doesn't draw it again.
    let image: UIImage?
    /// Whether Dark Mode dims the wallpaper.
    let dimmed: Bool
    /// Whether a folder is open over the Home Screen.
    let folderShown: Bool
    /// Says whether the wallpaper is up in the window, which the Home Screen
    /// draws in full itself until it is, so the wallpaper is never missing.
    var isUp: (Bool) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let image = image
        let dimmed = dimmed
        let folderShown = folderShown
        // The window is only known once the view is in it, which is after the
        // pass that made it.
        Task { @MainActor in
            guard let window = view.window else {
                isUp(false)
                return
            }
            // The window's own view is transparent where the Home Screen
            // shows, so what's under it is seen.
            window.rootViewController?.view.backgroundColor = .clear
            HomeWallpaperLayer.shared.show(on: window, image: image)
            HomeWallpaperLayer.shared.setDimmed(dimmed, animated: true)
            HomeWallpaperLayer.shared.setFolderBackdrop(shown: folderShown, animated: true)
            isUp(HomeWallpaperLayer.shared.isUp(in: window))
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: ()) {
        Task { @MainActor in
            HomeWallpaperLayer.shared.hide()
        }
    }
}
