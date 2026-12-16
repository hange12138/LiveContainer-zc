//
//  NCSourceActionButton.swift
//  LiveContainerSwiftUI
//
//  The action control of a source card, update row and detail header, the
//  way the old LC #46 source page had one shared control:
//  - while this app downloads/waits/installs, a progress ring; its centre
//    pauses and resumes the download (install/signing has no pause);
//  - an update available: Update;
//  - installed and current: Open;
//  - otherwise: Get.
//
//  Parallel downloads are tracked per bundle id by the coordinator queue;
//  the legacy single-install `isBusy` path remains for file/plist installs.
//

import SwiftUI

struct NCSourceActionButton: View {
    let bundleID: String
    var isBusy: Bool
    var hasUpdate: Bool
    var isInstalled: Bool
    let onGet: () -> Void
    let onUpdate: () -> Void
    let onOpen: () -> Void

    @Environment(AppLaunchCoordinator.self) private var coordinator

    private var job: NCDownloadJob? {
        coordinator.downloadJob(for: bundleID)
    }

    var body: some View {
        if let job {
            NCSourceProgressRing(
                download: job.download,
                installProgress: job.phase == .installing ? Double(coordinator.installProgress) : 0,
                isWaiting: job.phase == .waiting
            )
        } else if isBusy {
            NCSourceProgressRing(download: coordinator.downloadHelper,
                                 installProgress: Double(coordinator.installProgress))
        } else if hasUpdate {
            capsule(title: "lc.sources.action.update".loc, prominent: true, action: onUpdate)
        } else if isInstalled {
            capsule(title: "lc.sources.action.open".loc, prominent: false, action: onOpen)
        } else {
            capsule(title: "lc.sources.action.get".loc, prominent: true, action: onGet)
        }
    }

    private func capsule(title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(height: 38)
                .background(
                    Capsule().fill(
                        prominent ? AppAccent.color : AppAccent.color.opacity(0.15)
                    )
                )
                .foregroundStyle(prominent ? Color.white : AppAccent.color)
        }
        .buttonStyle(.plain)
    }
}

/// The circular download/install indicator. It observes the DownloadHelper
/// directly (the coordinator holds it outside observation), so pause state
/// and byte progress redraw while the Sources page stays on screen.
struct NCSourceProgressRing: View {
    @ObservedObject var download: DownloadHelper
    let installProgress: Double
    /// Finished downloading but queued behind another install: indeterminate.
    var isWaiting: Bool = false

    private var downloading: Bool { download.isDownloading }
    private var progress: Double {
        if downloading { return Double(download.downloadProgress) }
        if isWaiting { return 0 }
        return installProgress
    }

    var body: some View {
        Button {
            // Only a live download pauses; waiting/signing runs to the end.
            guard downloading else { return }
            if download.isPaused {
                download.resumeDownload()
            } else {
                download.pauseDownload()
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(AppAccent.color.opacity(0.18), lineWidth: 3)
                if isWaiting {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle()
                        .trim(from: 0, to: max(0.02, min(progress, 1)))
                        .stroke(AppAccent.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.2), value: progress)
                }

                if downloading {
                    Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(AppAccent.color)
                } else if !isWaiting {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(width: 36, height: 36)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!downloading)
        .accessibilityLabel(downloading
                             ? (download.isPaused ? "nc.downloads.resume".loc : "nc.downloads.pause".loc)
                             : "zc.home.installing".loc)
    }
}
