//
//  NCSourceActionButton.swift
//  LiveContainerSwiftUI
//
//  The action control of a source card, update row and detail header, the
//  way the old LC #46 source page had one shared control:
//  - while this app downloads, a progress ring whose centre pauses/resumes;
//  - downloaded but waiting for the serial install turn, a spinner;
//  - while unpacking/signing, a determinate install ring;
//  - an update available: Update;
//  - installed and current: Open;
//  - otherwise: Get.
//

import SwiftUI

struct NCSourceActionButton: View {
    let bundleID: String
    var state: NCInstallControlState = .idle
    /// The active job's download helper while `state == .downloading`.
    var download: DownloadHelper?
    /// Global install fraction while `state == .installing` (only one app
    /// installs at a time).
    var installProgress: Double = 0
    var hasUpdate: Bool
    var isInstalled: Bool
    let onGet: () -> Void
    let onUpdate: () -> Void
    let onOpen: () -> Void

    var body: some View {
        switch state {
        case .downloading:
            if let download {
                NCSourceProgressRing(download: download, installProgress: 0)
            } else {
                NCSourceWaitingRing()
            }
        case .waiting:
            NCSourceWaitingRing()
        case .installing:
            NCSourceInstallRing(progress: installProgress)
        case .idle:
            if hasUpdate {
                capsule(title: "lc.sources.action.update".loc, prominent: true, action: onUpdate)
            } else if isInstalled {
                capsule(title: "lc.sources.action.open".loc, prominent: false, action: onOpen)
            } else {
                capsule(title: "lc.sources.action.get".loc, prominent: true, action: onGet)
            }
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

/// A queued download waiting for the serial install turn: an indeterminate
/// spinner inside the same 36pt ring footprint as the progress controls.
struct NCSourceWaitingRing: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(AppAccent.color.opacity(0.18), lineWidth: 3)
            ProgressView().controlSize(.mini)
        }
        .frame(width: 36, height: 36)
        .accessibilityLabel("zc.home.installing".loc)
    }
}

/// Determinate unpack/sign/install ring; the install phase can't pause.
struct NCSourceInstallRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppAccent.color.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, min(progress, 1)))
                .stroke(AppAccent.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.2), value: progress)
        }
        .frame(width: 36, height: 36)
        .accessibilityLabel("zc.home.installing".loc)
    }
}

/// The circular download indicator. It observes one job's DownloadHelper
/// directly, so pause state and byte progress redraw while the Sources page
/// stays on screen.
struct NCSourceProgressRing: View {
    @ObservedObject var download: DownloadHelper
    let installProgress: Double

    private var downloading: Bool { download.isDownloading }
    private var progress: Double {
        downloading ? Double(download.downloadProgress) : installProgress
    }

    var body: some View {
        Button {
            // Only a live download pauses; unpacking/signing runs to the end.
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
                Circle()
                    .trim(from: 0, to: max(0.02, min(progress, 1)))
                    .stroke(AppAccent.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.2), value: progress)

                if downloading {
                    Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(AppAccent.color)
                } else {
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
