//
//  HomeFolderResize.swift
//  LiveContainerSwiftUI
//

import CoreGraphics

/// A folder being resized by its corner handle in edit mode, as the old app
/// resized one and as iOS resizes a widget: its top left corner stays put
/// while the other follows the finger, and the places the tile takes follow
/// the finger's reach. Pulled across it becomes wide, pulled down it becomes
/// tall, pulled both ways it takes the large tile, and let go it settles at
/// the shape the icons made room for. Nothing is saved until it's let go.
struct HomeFolderResize: Equatable {
    let item: HomeItem
    let id: String
    /// The shape it had when its handle was picked up.
    let originalShape: HomeFolderShape
    /// Its top left corner on the page, which stays where it is.
    let origin: CGPoint
    /// The frame it takes on its page at each shape it can take there.
    let frames: [HomeFolderShape: CGRect]
    /// One icon's side: the finger passes most of one to take the place
    /// beside it.
    let iconSize: Double
    /// The shape it takes as the finger has it.
    var shape: HomeFolderShape
    /// Its frame on the page, following the finger.
    var frame: CGRect
    /// Whether it's been let go and is settling into its place.
    var isSettling = false
    /// How far the tile gives past its largest shape, across and down, as a
    /// share of itself: pulled on further, it stretches that way under the
    /// finger, as a widget's does, rather than moving.
    var stretchX: Double = 0
    var stretchY: Double = 0

    /// How much of the place beside it the finger passes before the tile
    /// takes that place, so it doesn't flicker between shapes under one
    /// finger.
    static let reachFraction = 1.35

    init?(item: HomeItem, id: String, folder: HomeFolder, frames: [HomeFolderShape: CGRect],
          iconSize: Double) {
        let shape = folder.resolvedShape
        guard let frame = frames[shape] ?? frames[.icon], frame.width > 0, frame.height > 0 else {
            return nil
        }
        self.item = item
        self.id = id
        originalShape = shape
        origin = frames[.icon]?.origin ?? frame.origin
        self.frames = frames
        self.iconSize = iconSize
        self.shape = shape
        self.frame = frame
    }

    /// Follows the finger: the places the tile takes go with how far the
    /// finger has come across and down from its top left corner, and past the
    /// largest of them the tile stretches the way the finger goes.
    mutating func follow(_ finger: CGPoint) {
        let reach = max(iconSize * Self.reachFraction, 1)
        let columns = finger.x - origin.x > reach ? 2 : 1
        let rows = finger.y - origin.y > reach ? 2 : 1
        let wanted: HomeFolderShape
        switch (columns, rows) {
        case (1, 1):
            wanted = .icon
        case (2, 1):
            wanted = .wide
        case (1, 2):
            wanted = .tall
        default:
            wanted = .large
        }
        // The tile grows out of the corner it was picked up at, one side
        // following the finger and the other only once it has gone far
        // enough: it never jumps between four fixed frames, so growing and
        // shrinking keep its top left where it was instead of walking down
        // or up the page.
        let largest = frames[.large] ?? frame
        let width = min(max(finger.x - origin.x, iconSize), largest.width)
        let height = min(max(finger.y - origin.y, iconSize), largest.height)
        frame = CGRect(origin: origin, size: CGSize(width: width, height: height))
        // A page with no room for a shape keeps the one it has.
        if frames[wanted] != nil {
            shape = wanted
        }
        let large = frames[.large] ?? frame
        let overX = max(finger.x - origin.x - large.width, 0) / max(large.width, 1)
        let overY = max(finger.y - origin.y - large.height, 0) / max(large.height, 1)
        // A gentler give than a widget's: past the formed shape the tile
        // yields at most ~8% on an axis, so its icons don't visibly deform.
        stretchX = min(overX, 0.25) * 0.32
        stretchY = min(overY, 0.25) * 0.32
    }

    /// Settles into the frame the folder takes at the shape it went to.
    mutating func settle(into place: CGRect) {
        stretchX = 0
        stretchY = 0
        frame = place
        isSettling = true
    }
}
