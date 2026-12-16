//
//  HomeSettingsArtwork.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The iOS 27 Settings app icon, bundled as real artwork in light and dark
/// variants. It used to be pulled from the device's icon cache, which could
/// stay stuck on the appearance the app was installed in and switch one step
/// behind the system. Bundled assets are available on the very first frame
/// and switch instantly with the appearance setting.
struct HomeSettingsArtwork: View {
    /// The icon's width and height.
    let size: Double
    /// The icon's corner radius.
    let cornerRadius: Double

    @Environment(\.prefersDarkAppIcons) private var isDark

    var body: some View {
        Image(uiImage: Self.image(isDark: isDark))
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
    }

    /// The bundled iOS 27 Settings tile for the requested appearance.
    static func image(isDark: Bool) -> UIImage {
        let name = isDark ? "SystemSettings27Dark" : "SystemSettings27Light"
        return UIImage(named: name) ?? UIImage()
    }
}
