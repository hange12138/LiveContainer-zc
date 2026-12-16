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

            // Drain in enqueue order. The Home Screen assigns placeholder
            // slots by this order, so a later job that finished downloading
            // first must not install (and claim the next real slot) early.
            while let job = self.downloadJobs.first(where: { $0.isActive }) {
                if job.phase == .downloading || job.phase == .installing {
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
                    let outcome = try await self.installIpaFile(ipa, policy: job.policy)
                    if case .cancelled = outcome {
                        // User declined a replace/update prompt; don't keep the IPA.
                    } else if NCDownloadedPackages.savesPackages {
                        let app = outcome.app
                        NCDownloadedPackages.save(
                            copyOf: ipa,
                            sourceURL: job.remoteURL,
                            appName: app?.displayName ?? job.name,
                            bundleID: app?.bundleIdentifier ?? job.bundleID,
                            version: app?.version ?? job.version
                        )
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
