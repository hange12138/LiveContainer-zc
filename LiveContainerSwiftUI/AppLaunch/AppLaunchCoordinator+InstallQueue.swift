//
//  AppLaunchCoordinator+InstallQueue.swift
//  LiveContainerSwiftUI
//
//  Several source apps can download at once (each job owns its own
//  DownloadHelper and temporary folder). The unpack / sign / replace phase is
//  a single critical section, so finished downloads wait as `.readyToInstall`
//  and one pump drains them serially through the same `installLocalIpa` path
//  Files and share-sheet installs use. While a job installs it drives the
//  global `isInstalling` / `installProgress` / `activeSourceBundleID`, so the
//  Home-screen install pie and replace prompts behave exactly like a single
//  install.
//

import Foundation

/// Where one queued source install currently is.
enum NCInstallPhase: Equatable {
    /// IPA is downloading; `job.download` carries byte progress and pause.
    case downloading
    /// Download finished; waiting for the serial install turn.
    case waiting
    /// Unpacking / signing / replacing right now; uses `installProgress`.
    case installing
    /// Installed (or the person kept the old app), or the download failed.
    case settled
    /// Cancelled while downloading or waiting.
    case cancelled
}

/// One app in the parallel-download / serial-install queue.
@MainActor
@Observable
final class NCInstallJob: Identifiable {
    let id = UUID()
    let bundleID: String
    let name: String?
    let version: String?
    let iconURL: URL?
    let sourceURL: URL
    let policy: AppInstallPolicy

    let download = DownloadHelper()
    var phase: NCInstallPhase = .downloading
    /// Local IPA once downloaded; removed with the job's folder afterwards.
    var ipaURL: URL?
    /// Per-job download folder (`Install-<uuid>`), cleaned on settle.
    var downloadFolder: URL?
    /// Error shown for a failed download (install errors use the coordinator).
    var message: String?

    init(bundleID: String, name: String?, version: String?, iconURL: URL?,
         sourceURL: URL, policy: AppInstallPolicy) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.iconURL = iconURL
        self.sourceURL = sourceURL
        self.policy = policy
    }

    /// Whether a source row should show a progress control for this job.
    var isActive: Bool {
        switch phase {
        case .downloading, .waiting, .installing: true
        case .settled, .cancelled: false
        }
    }
}

/// What a source action button draws for a bundle id.
enum NCInstallControlState: Equatable {
    case idle
    case downloading
    case waiting
    case installing
}

@MainActor
extension AppLaunchCoordinator {
    /// The active job for a source row, if one is running or queued.
    func activeInstallJob(for bundleID: String) -> NCInstallJob? {
        installJobs.last { $0.bundleID == bundleID && $0.isActive }
    }

    /// Button state for a source row. Install progress itself is global while
    /// the serial pump runs, because only one job installs at a time.
    func installControlState(for bundleID: String) -> NCInstallControlState {
        guard let job = activeInstallJob(for: bundleID) else { return .idle }
        switch job.phase {
        case .downloading: return .downloading
        case .waiting: return .waiting
        case .installing: return .installing
        case .settled, .cancelled: return .idle
        }
    }

    /// Queues a source IPA for parallel download and serial install. Plist /
    /// itms-services links and the secondary container keep using the legacy
    /// single-install path, which knows how to resolve manifests and report
    /// the "manage in primary" restriction.
    func enqueueSourceInstall(
        bundleID: String,
        name: String? = nil,
        version: String? = nil,
        iconURL: URL? = nil,
        address: String,
        policy: AppInstallPolicy = .ask
    ) {
        if sharedModel.multiLCStatus == 2 {
            errorMessage = "lc.appList.manageInPrimaryTip".loc
            return
        }

        guard let url = URL(string: address),
              ["http", "https"].contains(url.scheme?.lowercased()) else {
            // Manifest / custom schemes: fall back to the legacy flow.
            Task { await install(fromAddress: address, showsDownloadCard: false, policy: policy) }
            return
        }

        // A live job for the same app already owns its row; don't start a
        // second download / replace for it. Finished jobs are removed shortly
        // after settling, so a deliberate retry is allowed.
        if installJobs.contains(where: { $0.bundleID == bundleID && $0.isActive }) {
            return
        }

        let job = NCInstallJob(
            bundleID: bundleID,
            name: name,
            version: version,
            iconURL: iconURL,
            sourceURL: url,
            policy: policy
        )
        installJobs.append(job)

        Task { [weak self] in
            await self?.downloadJob(job)
        }
        ensureInstallPump()
    }

    /// Downloads one job to its own folder. Many of these run concurrently;
    /// each DownloadHelper owns an independent background URLSession.
    private func downloadJob(_ job: NCInstallJob) async {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory
            .appending(path: "Install-\(UUID().uuidString)", directoryHint: .isDirectory)
        job.downloadFolder = folder

        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appending(path: "App.ipa", directoryHint: .notDirectory)
            try await job.download.download(url: job.sourceURL, to: destination, showsCard: false)

            if job.download.cancelled || Task.isCancelled {
                cleanupJobFiles(job)
                job.phase = .cancelled
                scheduleJobRemoval(job)
                return
            }

            job.ipaURL = destination
            job.phase = .waiting
            ensureInstallPump()
        } catch {
            cleanupJobFiles(job)
            job.message = error.localizedDescription
            errorMessage = error.localizedDescription
            job.phase = .settled
            scheduleJobRemoval(job)
        }
    }

    /// Starts the single drain task when downloaded jobs may be waiting.
    func ensureInstallPump() {
        guard installPumpTask == nil else { return }
        installPumpTask = Task { [weak self] in
            guard let self else { return }
            await self.drainInstallQueue()
            self.installPumpTask = nil
            // A job could have become ready in the gap between the last check
            // and clearing the handle.
            if self.installJobs.contains(where: { $0.phase == .waiting }) {
                self.ensureInstallPump()
            }
        }
    }

    /// Installs ready jobs one at a time, waiting for installs started
    /// outside the queue (Files, links, onboarding) as well.
    private func drainInstallQueue() async {
        while let index = installJobs.firstIndex(where: { $0.phase == .waiting }) {
            let job = installJobs[index]

            await waitForInstallTurn()
            // It may have been cancelled while waiting for the turn.
            guard job.phase == .waiting, let ipaURL = job.ipaURL else {
                if job.phase == .waiting { job.phase = .cancelled }
                cleanupJobFiles(job)
                scheduleJobRemoval(job)
                continue
            }

            isInstalling = true
            activeSourceBundleID = job.bundleID
            installProgress = 0
            job.phase = .installing

            let outcome = await installLocalIpa(ipaURL, policy: job.policy)

            if NCDownloadedPackages.savesPackages, let app = outcome.app {
                NCDownloadedPackages.save(
                    copyOf: ipaURL,
                    sourceURL: job.sourceURL,
                    appName: app.displayName,
                    bundleID: app.bundleIdentifier,
                    version: app.version
                )
            }

            cleanupJobFiles(job)
            job.phase = .settled
            if outcome.app == nil, errorMessage != nil {
                job.message = errorMessage
            }
            scheduleJobRemoval(job)

            isInstalling = false
            activeSourceBundleID = nil
            installProgress = 0
        }
    }

    /// Cancels a downloading or waiting job. Installing jobs run to the end,
    /// matching the previous single-install behaviour.
    func cancelQueuedJob(_ bundleID: String) {
        guard let job = activeInstallJob(for: bundleID) else { return }
        switch job.phase {
        case .downloading:
            job.download.cancel()
            cleanupJobFiles(job)
            job.phase = .cancelled
            scheduleJobRemoval(job)
        case .waiting:
            cleanupJobFiles(job)
            job.phase = .cancelled
            scheduleJobRemoval(job)
        case .installing, .settled, .cancelled:
            break
        }
    }

    private func cleanupJobFiles(_ job: NCInstallJob) {
        guard let folder = job.downloadFolder else { return }
        try? FileManager.default.removeItem(at: folder)
        job.downloadFolder = nil
        job.ipaURL = nil
    }

    /// Drops a finished row after a short beat so the button can switch to
    /// Open without the job disappearing mid-state-change.
    private func scheduleJobRemoval(_ job: NCInstallJob) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.installJobs.removeAll { $0.id == job.id }
        }
    }
}
