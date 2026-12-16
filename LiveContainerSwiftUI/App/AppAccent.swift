//
//  AppAccent.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// NContainer's accent color: NContainer blue, for
/// buttons, links, switches, checks, selections and progress everywhere, in
/// place of iOS's blue. The asset catalog's AccentColor is the same pink.
enum AppAccent {
    // NContainer blue, the same family as the N mark on the Settings card.
    static let uiColor = UIColor(red: 0x4D / 255, green: 0x71 / 255, blue: 0xF2 / 255, alpha: 1)
    static let color = Color(uiColor: uiColor)

    /// Tints every window zContainer opens, before the first one is made, so
    /// UIKit's alerts and menus, and the screens SwiftUI presents over its
    /// own, such as Settings, are pink too.
    @MainActor
    static func tintWindows() {
        UIWindow.appearance().tintColor = uiColor
        // Switches keep iOS's native green instead of inheriting the brand
        // tint; this also reaches SwiftUI's bridged Toggle switches.
        UISwitch.appearance().onTintColor = UIColor.systemGreen
    }
}
