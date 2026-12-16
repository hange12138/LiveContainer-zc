//
//  AppLaunchCoordinator+DownloadQueue.swift
//  LiveContainerSwiftUI
//
//  Parallel source downloads with a serial install pump.
//
//  Each enqueued app gets its own DownloadHelper, so several IPAs download at
//  once and the Home Screen draws one pie per job. Downloading never flips the
//  global `isInstalling` flag: delete/remove dialogs, icon menus and prompt
//  presentation behave exactly as when no install is running. Once a download
//  finishes it becomes `.waiting`; a single pump then runs the proven
//  `installIpaFile` critical section one app at a time, setting the same global
//  install state the single-install flow used.
//

import SwiftUI

/// One source app's download → wait → install lifecycle.
@MainActor
@Observable
final class NCDownloadJob: Identifiable {
    enum Phase: Equatable {
        case downloading
        /// IPA is on disk; waiting for the serial install turn.
        case waiting
        /// Unpacking/signing/replacing through `installIpaFile`.
        case installing
        case done
        case failed
        case cancelled
    }

    let id = UUID()
    let bundleID: String
    let name: String?
    let version: String?
    let remoteURL: URL
    let policy: AppInstallPolicy
    /// Whether an app with this bundle id already exists on the Home Screen:
    /// updates draw their pie over the existing icon, new apps take a slot.
    let isUpdate: Bool

    let download = DownloadHelper()
    var phase: Phase = .downloading
    var errorMessage: String?
    /// When its download finished: the pump installs the earliest first, so a
    /// small IPA that lands quickly is not stuck behind a slow one.
    var readyAt: Date?
    /// Enqueue order, to keep still-downloading pies stable.
    let order: Int
    private static var nextOrder = 0

    /// Local IPA while downloading/waiting; removed when the job ends.
    var localIPA: URL?
    let folder: URL

    init(bundleID: String, name: String?, version: String?, remoteURL: URL,
         policy: AppInstallPolicy, isUpdate: Bool) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.remoteURL = remoteURL
        self.policy = policy
        self.isUpdate = isUpdate
        self.order = Self.nextOrder
        Self.nextOrder += 1
        self.folder = FileManager.default.temporaryDirectory
            .appending(path: "Downloads/NCQueue-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Still represented by a Home Screen pie / source button.
    var isActive: Bool {
        switch phase {
        case .downloading, .waiting, .installing: true
        case .done, .failed, .cancelled: false
        }
    }

    func cleanupFiles() {
        let folder = self.folder
        Task.detached(priority: .utility) {
            try? FileManager().removeItem(at: folder)
        }
    }
}

extension AppLaunchCoordinator {
    /// The active job for a bundle id, from any phase.
    func downloadJob(for bundleID: String) -> NCDownloadJob? {
        downloadJobs.first { $0.bundleID == bundleID && $0.isActive }
    }

    /// Jobs that take a Home Screen slot, in a stable enqueue order: each one
    /// keeps the place it was given while downloading, and its icon lands in
    /// that same place when it installs. Which one installs first is decided
    /// separately, by which download finished first.
    func queuedSlotJobs() -> [NCDownloadJob] {
        downloadJobs
            .filter { !$0.isUpdate && $0.isActive }
            .sorted { $0.order < $1.order }
    }

    /// Enqueues a source download. Several may run concurrently; installs are
    /// drained serially. Non-IPA manifests / plist links fall back to the
    /// original single-install entry point.
    @discardableResult
    func enqueueSourceInstall(
        bundleID: String,
        name: String?,
        version: String?,
        address: String,
        policy requestedPolicy: AppInstallPolicy? = nil
    ) async -> Bool {
        // A plist/itms manifest is resolved by the legacy installer; keep that
        // path untouched rather than trying to download its outer URL.
        let lower = address.lowercased()
        guard let url = URL(string: address),
              (url.scheme == "http" || url.scheme == "https"),
              !lower.hasSuffix(".plist") else {
            await install(fromAddress: address, showsDownloadCard: false,
                          policy: requestedPolicy ?? .ask)
            return true
        }

        // One active job per bundle id; repeated taps don't stack downloads.
        if downloadJob(for: bundleID) != nil { return false }

        let installed = DataManager.shared.model.apps
            .contains { $0.bundleIdentifier == bundleID }
        let policy = requestedPolicy
            ?? (installed ? .sourceUpdate(bundleIdentifier: bundleID) : .ask)

        let job = NCDownloadJob(
            bundleID: bundleID,
            name: name,
            version: version,
            remoteURL: url,
            policy: policy,
            isUpdate: installed
        )
        downloadJobs.append(job)
        startDownload(job)
        return true
    }

    private func startDownload(_ job: NCDownloadJob) {
        let fileName: String
        let last = job.remoteURL.lastPathComponent
        if last.lowercased().hasSuffix(".ipa") {
            fileName = last
        } else {
            fileName = "\(job.bundleID).ipa"
        }
        let target = job.folder.appending(path: fileName)
        job.localIPA = target

        Task { @MainActor in
            do {
                try await job.download.download(
                    url: job.remoteURL, to: target, showsCard: false
                )
                if job.download.cancelled || job.phase == .cancelled {
                    finishCancelled(job)
                    return
                }
                job.localIPA = target

                guard job.phase != .cancelled else { finishCancelled(job); return }
                job.readyAt = Date()
                job.phase = .waiting
                pumpInstalls()
            } catch is CancellationError {
                finishCancelled(job)
            } catch {
                if job.download.cancelled {
                    finishCancelled(job)
                } else {
                    failJob(job, error)
                }
            }
        }
    }

    /// Pauses/resumes the job's own download (Home pie tap).
    func togglePause(_ bundleID: String) {
        guard let job = downloadJob(for: bundleID), job.phase == .downloading else { return }
        if job.download.isPaused {
            job.download.resumeDownload()
        } else {
            job.download.pauseDownload()
        }
    }

    /// Cancels a downloading or queued (not yet signing) job.
    func cancelJob(_ bundleID: String) {
        guard let job = downloadJob(for: bundleID) else { return }
        switch job.phase {
        case .downloading:
            job.phase = .cancelled
            job.download.cancel()
            finishCancelled(job)
        case .waiting:
            job.phase = .cancelled
            finishCancelled(job)
        default:
            // Signing/replacement already underway runs to its end, matching
            // the previous single-install behaviour.
            break
        }
    }

    /// Drops queued source downloads/waits for an app that was just installed
    /// from an IPA (or another path). Without this the Home pie was replaced
    /// by the real icon while the Sources card kept showing its old download
    /// ring because the active job still matched the bundle id.
    func cancelJobsReplacedByInstall(bundleID: String, excluding reservedJobID: UUID?) {
        let matches = downloadJobs.filter {
            $0.id != reservedJobID && $0.isActive && $0.bundleID == bundleID
        }
        for job in matches {
            switch job.phase {
            case .downloading:
                job.phase = .cancelled
                job.download.cancel()
                job.cleanupFiles()
            case .waiting:
                job.phase = .cancelled
                job.cleanupFiles()
            default:
                continue
            }
            downloadJobs.removeAll { $0.id == job.id }
        }
    }

    private func finishCancelled(_ job: NCDownloadJob) {
        job.phase = .cancelled
        job.cleanupFiles()
        removeJobAfterDelay(job)
    }

    private func failJob(_ job: NCDownloadJob, _ error: Error) {
        job.phase = .failed
        job.errorMessage = error.localizedDescription
        job.cleanupFiles()
        // Surface through the same message presenter the single-install flow used.
        errorMessage = error.localizedDescription
        removeJobAfterDelay(job, seconds: 3)
    }

    private func removeJobAfterDelay(_ job: NCDownloadJob, seconds: Double = 0.4) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            downloadJobs.removeAll { $0.id == job.id }
        }
    }

    // MARK: - Serial install pump

    private func pumpInstalls() {
        guard installPumpTask == nil else { return }
        installPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.installPumpTask = nil }

            // Install in download-completion order: whichever IPA finishes
            // first signs first, regardless of when it was enqueued. Only one
            // job signs at a time.
            while true {
                let active = self.downloadJobs.filter { $0.isActive }
                guard !active.isEmpty else { break }

                // Earliest finished download wins the next turn.
                let waiting = active.filter { $0.phase == .waiting }
                guard let job = waiting.min(by: {
                    ($0.readyAt ?? .distantFuture) < ($1.readyAt ?? .distantFuture)
                }) else {
                    // Everything left is still downloading (or already
                    // signing): wait for the next completion.
                    try? await Task.sleep(for: .milliseconds(250))
                    continue
                }

                // Share the single install critical section with file imports
                // and other entry points.
                await self.waitForInstallTurn()
                if job.phase == .cancelled {
                    job.cleanupFiles()
                    self.downloadJobs.removeAll { $0.id == job.id }
                    continue
                }
                guard let ipa = job.localIPA else {
                    failJob(job, "lc.appList.urlFileIsNotIpaError".loc)
                    continue
                }

                job.phase = .installing
                self.isInstalling = true
                self.activeSourceBundleID = job.bundleID
                self.installProgress = 0

                do {
                    let outcome = try await self.installIpaFile(ipa, policy: job.policy, reservingJobID: job.id, reservationOrder: job.order)
                    switch outcome {
                    case .cancelled:
                        // The person declined a replace/update prompt (or failed
                        // Face ID): no icon is coming, so do not hold its slot.
                        break
                    case .added(let app), .replaced(let app):
                        // Keep the reservation alive past this job's removal,
                        // until the Home Screen replaces the blank with the
                        // installed icon. Remember the exact home key now: the
                        // source bundle id can differ from the built app's.
                        let bundleID = app.bundleIdentifier ?? job.bundleID
                        self.pendingLanding[job.id] = Landing(
                            bundleID: bundleID,
                            homeKey: app.homeKey,
                            order: job.order
                        )
                        let landingID = job.id
                        Task { [weak self] in
                            try? await Task.sleep(for: .seconds(20))
                            self?.pendingLanding[landingID] = nil
                        }
                        if NCDownloadedPackages.savesPackages {
                            NCDownloadedPackages.save(
                                copyOf: ipa,
                                sourceURL: job.remoteURL,
                                appName: app.displayName ?? job.name,
                                bundleID: bundleID,
                                version: app.version ?? job.version
                            )
                        }
                    }
                    job.phase = .done
                    job.cleanupFiles()
                    self.removeJobAfterDelay(job, seconds: 1.2)
                } catch is CancellationError {
                    job.phase = .cancelled
                    job.cleanupFiles()
                    self.removeJobAfterDelay(job)
                } catch {
                    self.failJob(job, error)
                }

                self.isInstalling = false
                if self.activeSourceBundleID == job.bundleID {
                    self.activeSourceBundleID = nil
                }
                self.installProgress = 0
            }
        }
    }
}
