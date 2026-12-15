//
//  NCInstallProgressRing.swift
//  LiveContainerSwiftUI
//
//  A source page's Get or Update turns into this while the app downloads and
//  installs: the ring fills with the same progress the Home Screen's pie shows,
//  so the page can stay open instead of collapsing to the Home Screen.
//

import SwiftUI

struct NCInstallProgressRing: View {
    /// The download, while there is one.
    @ObservedObject var download: DownloadHelper

    @Environment(AppLaunchCoordinator.self) private var coordinator

    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppAccent.color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(AppAccent.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.25), value: progress)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(download.isDownloading ? "lc.common.loading".loc : "zc.home.installing".loc)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }

    private var progress: Double {
        let value = download.isDownloading ? Double(download.downloadProgress) : Double(coordinator.installProgress)
        return min(max(value, 0), 1)
    }

    private var lineWidth: CGFloat {
        size * 0.12
    }
}
