//
//  HomeInstallingIcon.swift
//  LiveContainerSwiftUI
//
//  The icon that holds a new app's place while it downloads and installs, as
//  iOS shows one: a dimmed tile with the progress pie, named "Loading…" while
//  the IPA downloads and "Installing…" while it is unpacked and signed.
//
//  While downloading, tapping the pie pauses/resumes (the same DownloadHelper
//  the source page's ring uses), and pressing and holding asks whether to
//  cancel the download and remove the placeholder.
//

import SwiftUI
import UIKit

struct HomeInstallingIcon: View {
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// The download, while there is one.
    @ObservedObject var download: DownloadHelper
    /// Serial-queue jobs that finished downloading but haven't started
    /// signing show an indeterminate wait instead of a frozen install ring.
    var isWaiting: Bool = false
    /// Install fraction for the job currently signing. Defaults to the shared
    /// coordinator progress for the legacy single-install path.
    var installProgressOverride: Double? = nil
    /// Cancel action for this specific job; nil cancels the active download.
    var onCancel: (() -> Void)? = nil

    @Environment(AppLaunchCoordinator.self) private var coordinator

    @State private var askCancel = false

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            RoundedRectangle(cornerRadius: metrics.iconCornerRadius)
                .fill(HomeDesign.iconPlaceholder)
                .frame(width: metrics.iconSize, height: metrics.iconSize)
                .overlay {
                    if isWaiting {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        HomeProgressPie(progress: progress, cornerRadius: metrics.iconCornerRadius)
                    }
                }
                .overlay {
                    if download.isDownloading {
                        Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: metrics.iconSize * 0.2, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(radius: 2)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: metrics.iconCornerRadius))
                .onTapGesture {
                    guard download.isDownloading else { return }
                    if download.isPaused {
                        download.resumeDownload()
                    } else {
                        download.pauseDownload()
                    }
                }
                .onLongPressGesture(minimumDuration: 0.5) {
                    // A download or a queued install can be abandoned; signing
                    // already underway runs to its end.
                    guard download.isDownloading || isWaiting else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    askCancel = true
                }
                .confirmationDialog(
                    "nc.install.cancelTitle".loc,
                    isPresented: $askCancel,
                    titleVisibility: .visible
                ) {
                    Button("nc.install.cancelDownload".loc, role: .destructive) {
                        if let onCancel { onCancel() } else { coordinator.cancelActiveDownload() }
                    }
                    Button("lc.common.cancel".loc, role: .cancel) {}
                }
            HomeIconLabel(title: title)
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }

    private var progress: Double {
        if download.isDownloading {
            return Double(download.downloadProgress)
        }
        if isWaiting {
            return 0
        }
        return installProgressOverride ?? Double(coordinator.installProgress)
    }

    private var title: String {
        if download.isDownloading {
            return download.isPaused ? "nc.downloads.paused".loc : "nc.home.downloading".loc
        }
        return "zc.home.installing".loc
    }
}
