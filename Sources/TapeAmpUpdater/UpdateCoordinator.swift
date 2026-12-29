import Foundation

private final class ArchiveDownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var lastProgressEmitTime: CFAbsoluteTime = 0
    private var activeTask: URLSessionDownloadTask?
    private var session: URLSession?
    private var cancelled = false

    init(
        destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        super.init()
    }

    func download(from url: URL, userAgent: String) async throws -> URL {
        guard TrustedUpdateHosts.isTrustedDownloadURL(url) else {
            throw UpdateError.untrustedDownloadURL(url.absoluteString)
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 600
        cfg.waitsForConnectivity = false
        let sess = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            if cancelled {
                lock.unlock()
                sess.invalidateAndCancel()
                cont.resume(throwing: CancellationError())
                return
            }
            self.session = sess
            self.continuation = cont
            let task = sess.downloadTask(with: req)
            self.activeTask = task
            lock.unlock()
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = activeTask
        let sess = session
        lock.unlock()
        task?.cancel()
        sess?.invalidateAndCancel()
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let sess = session
        session = nil
        activeTask = nil
        lock.unlock()
        sess?.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url, TrustedUpdateHosts.isTrustedDownloadURL(target) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let shouldEmit = (now - lastProgressEmitTime) >= 0.09 || totalBytesWritten == totalBytesExpectedToWrite
        if shouldEmit {
            lastProgressEmitTime = now
        }
        lock.unlock()
        if shouldEmit {
            onProgress(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse {
            if let finalURL = http.url, !TrustedUpdateHosts.isTrustedDownloadURL(finalURL) {
                finish(with: .failure(UpdateError.untrustedDownloadURL(finalURL.absoluteString)))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                finish(with: .failure(UpdateError.httpError(statusCode: http.statusCode)))
                return
            }
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            finish(with: .success(destinationURL))
        } catch {
            finish(with: .failure(UpdateError.networkFailure("保存下载文件失败: \(error.localizedDescription)")))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            finish(with: .failure(CancellationError()))
        } else {
            finish(with: .failure(UpdateError.networkFailure(error.localizedDescription)))
        }
    }
}

@MainActor
public final class UpdateCoordinator: ObservableObject {
    @Published public private(set) var state: UpdateState = .idle
    @Published public private(set) var preferences: UpdatePreferences
    @Published public private(set) var availableRelease: UpdateRelease? = nil

    public let currentVersionInfo: AppVersionInfo
    public var onBackgroundUpdateDiscovered: ((UpdateRelease) -> Void)?

    private let preferencesStore: UpdatePreferencesStore
    private let releaseClient: GitHubReleaseClient
    private let stagingService: UpdateStagingService
    private let installer: AppBundleInstaller
    private let requireChecksum: Bool

    private var activeCheckTask: Task<Void, Never>?
    private var activeDownloadTask: Task<Void, Never>?
    private var activeDownloadSession: ArchiveDownloadSession?
    private var scheduleTask: Task<Void, Never>?
    private var lastPromptedVersion: String?

    public init(
        currentVersionInfo: AppVersionInfo = .current,
        preferencesStore: UpdatePreferencesStore = UpdatePreferencesStore(),
        releaseClient: GitHubReleaseClient? = nil,
        stagingService: UpdateStagingService = UpdateStagingService(),
        installer: AppBundleInstaller = AppBundleInstaller(),
        requireChecksum: Bool = true
    ) {
        self.currentVersionInfo = currentVersionInfo
        self.preferencesStore = preferencesStore
        self.preferences = preferencesStore.load()
        self.releaseClient = releaseClient ?? GitHubReleaseClient(
            repository: currentVersionInfo.githubRepository,
            userAgent: "TapeAmp/\(currentVersionInfo.version.normalizedString)"
        )
        self.stagingService = stagingService
        self.installer = installer
        self.requireChecksum = requireChecksum

        // Background cleanup of stale staging folders older than 24h.
        let staging = self.stagingService
        DispatchQueue.global(qos: .utility).async {
            staging.cleanupStaleDirectories()
        }
    }

    deinit {
        scheduleTask?.cancel()
        activeCheckTask?.cancel()
        activeDownloadTask?.cancel()
        activeDownloadSession?.cancel()
    }

    // MARK: - Preferences

    public func setAutomaticChecks(_ enabled: Bool) {
        guard preferences.automaticallyChecksForUpdates != enabled else { return }
        preferences.automaticallyChecksForUpdates = enabled
        preferencesStore.save(preferences)
        if enabled {
            reschedulePeriodicCheck()
        } else {
            scheduleTask?.cancel()
            scheduleTask = nil
        }
    }

    public func setChannel(_ channel: UpdateChannel) {
        guard preferences.channel != channel else { return }
        preferences.channel = channel
        preferencesStore.save(preferences)
    }

    public func skipVersion(_ version: SemanticVersion) {
        preferences.skippedVersion = version.normalizedString
        preferencesStore.save(preferences)
        if availableRelease?.version == version {
            availableRelease = nil
        }
        state = .idle
    }

    public func clearSkippedVersion() {
        preferences.skippedVersion = nil
        preferencesStore.save(preferences)
    }

    // MARK: - Low-Energy Automatic Scheduling (Zero High-Frequency Timers)

    public func startAutomaticChecks(initialDelaySeconds: TimeInterval = 6.0) {
        guard preferences.automaticallyChecksForUpdates else { return }
        scheduleTask?.cancel()
        scheduleTask = Task { [weak self] in
            if initialDelaySeconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(initialDelaySeconds * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            if self.preferences.isCheckDue() {
                await self.performCheck(userInitiated: false)
            }
            self.reschedulePeriodicCheck()
        }
    }

    public func checkIfOverdueOnActivation() {
        guard preferences.automaticallyChecksForUpdates else { return }
        guard preferences.isCheckDue() else { return }
        guard activeCheckTask == nil, activeDownloadTask == nil else { return }
        checkForUpdates(userInitiated: false)
    }

    private func reschedulePeriodicCheck() {
        scheduleTask?.cancel()
        guard preferences.automaticallyChecksForUpdates else {
            scheduleTask = nil
            return
        }
        let nextDate = preferences.nextCheckDate()
        let waitSeconds = max(60, nextDate.timeIntervalSinceNow)
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if self.preferences.isCheckDue() {
                await self.performCheck(userInitiated: false)
            }
            self.reschedulePeriodicCheck()
        }
    }

    // MARK: - Check for Updates

    public func checkForUpdates(userInitiated: Bool) {
        if case .downloading = state { return }
        if case .verifying = state { return }
        if case .extracting = state { return }
        if case .installing = state { return }

        if activeCheckTask != nil { return }
        activeCheckTask = Task { [weak self] in
            await self?.performCheck(userInitiated: userInitiated)
        }
    }

    public func checkForUpdatesAndWait(userInitiated: Bool) async {
        await performCheck(userInitiated: userInitiated)
    }

    private func performCheck(userInitiated: Bool) async {
        defer { activeCheckTask = nil }

        let prevState = state
        if userInitiated || !isHoldingPreparedRelease(prevState) {
            state = .checking(userInitiated: userInitiated)
        }

        do {
            let latest = try await releaseClient.fetchLatestRelease(channel: preferences.channel)
            let now = Date()
            preferences.lastCheckedAt = now
            preferencesStore.save(preferences)

            guard let latest else {
                availableRelease = nil
                if userInitiated {
                    state = .upToDate(checkedAt: now, noReleasesYet: true)
                } else {
                    state = .idle
                }
                return
            }

            guard latest.version > currentVersionInfo.version else {
                availableRelease = nil
                if userInitiated {
                    state = .upToDate(checkedAt: now, noReleasesYet: false)
                } else {
                    state = .idle
                }
                return
            }

            if !userInitiated && preferences.skippedVersion == latest.version.normalizedString {
                availableRelease = nil
                state = .idle
                return
            }

            availableRelease = latest
            if !isHoldingPreparedRelease(prevState, matching: latest.version) {
                state = .available(latest)
            } else {
                state = prevState
            }

            if !userInitiated && lastPromptedVersion != latest.version.normalizedString {
                lastPromptedVersion = latest.version.normalizedString
                onBackgroundUpdateDiscovered?(latest)
            }
        } catch let err as UpdateError {
            if userInitiated {
                state = .failed(
                    message: err.localizedDescription,
                    recoveryURL: currentVersionInfo.releasesPageURL
                )
            } else {
                state = prevState == .checking(userInitiated: false) ? .idle : prevState
            }
        } catch {
            if userInitiated {
                state = .failed(
                    message: error.localizedDescription,
                    recoveryURL: currentVersionInfo.releasesPageURL
                )
            } else {
                state = prevState == .checking(userInitiated: false) ? .idle : prevState
            }
        }
    }

    // MARK: - Download, Verify & Stage

    public func downloadAndPrepareUpdate(_ release: UpdateRelease) {
        guard activeDownloadTask == nil else { return }

        let expectedTotal = max(0, release.archiveAsset.size)
        state = .downloading(release: release, receivedBytes: 0, totalBytes: expectedTotal, progress: 0)

        activeDownloadTask = Task { [weak self] in
            await self?.performDownloadAndStage(release: release)
        }
    }

    public func cancelDownload() {
        activeDownloadSession?.cancel()
        activeDownloadSession = nil
        activeDownloadTask?.cancel()
        activeDownloadTask = nil

        if let release = availableRelease {
            state = .available(release)
        } else {
            state = .idle
        }
    }

    private func performDownloadAndStage(release: UpdateRelease) async {
        var stagingRoot: URL?
        defer {
            activeDownloadSession = nil
            activeDownloadTask = nil
        }

        do {
            if requireChecksum && release.checksumAsset == nil {
                throw UpdateError.missingChecksumAsset(archiveName: release.archiveAsset.name)
            }

            let (rootDir, archiveURL) = try stagingService.makeDownloadDestination(
                version: release.version,
                filename: release.archiveAsset.name
            )
            stagingRoot = rootDir

            let dlSession = ArchiveDownloadSession(destinationURL: archiveURL) { [weak self] received, expected in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let resolvedTotal = expected > 0 ? expected : max(0, release.archiveAsset.size)
                    let progress = resolvedTotal > 0 ? min(1.0, max(0.0, Double(received) / Double(resolvedTotal))) : 0
                    if case .downloading = self.state {
                        self.state = .downloading(
                            release: release,
                            receivedBytes: received,
                            totalBytes: resolvedTotal,
                            progress: progress
                        )
                    }
                }
            }
            activeDownloadSession = dlSession

            _ = try await dlSession.download(
                from: release.archiveAsset.downloadURL,
                userAgent: "TapeAmp/\(currentVersionInfo.version.normalizedString)"
            )
            try Task.checkCancellation()

            state = .verifying(release: release)
            let checksumText: String?
            if let checksumAsset = release.checksumAsset {
                checksumText = try await releaseClient.fetchTextAsset(from: checksumAsset)
            } else {
                checksumText = nil
            }
            try Task.checkCancellation()

            let staging = self.stagingService
            let requireSum = self.requireChecksum
            let expectedVersion = release.version
            let expectedBundleID = self.currentVersionInfo.bundleIdentifier
            let archiveName = release.archiveAsset.name

            let sha256Hex = try await Task.detached(priority: .userInitiated) {
                try staging.verifyArchive(
                    archiveURL: archiveURL,
                    checksumManifestText: checksumText,
                    archiveFilename: archiveName,
                    requireChecksum: requireSum
                )
            }.value
            try Task.checkCancellation()

            state = .extracting(release: release)
            let stagedBundle = try await Task.detached(priority: .userInitiated) {
                try staging.extractAndValidateBundle(
                    archiveURL: archiveURL,
                    stagingRootURL: rootDir,
                    expectedVersion: expectedVersion,
                    expectedBundleIdentifier: expectedBundleID,
                    sha256Hex: sha256Hex,
                    verifyCodeSignature: true
                )
            }.value
            try Task.checkCancellation()

            let capability = AppBundleInstaller.inspectInstallCapability(bundleURL: currentVersionInfo.bundleURL)
            state = .readyToInstall(
                release: release,
                stagedAppURL: stagedBundle.appURL,
                stagingRootURL: stagedBundle.stagingRootURL,
                archiveURL: archiveURL,
                capability: capability
            )
        } catch is CancellationError {
            if let stagingRoot {
                try? FileManager.default.removeItem(at: stagingRoot)
            }
            state = .available(release)
        } catch let err as UpdateError {
            if let stagingRoot {
                try? FileManager.default.removeItem(at: stagingRoot)
            }
            state = .failed(message: err.localizedDescription, recoveryURL: release.htmlURL)
        } catch {
            if let stagingRoot {
                try? FileManager.default.removeItem(at: stagingRoot)
            }
            state = .failed(message: error.localizedDescription, recoveryURL: release.htmlURL)
        }
    }

    // MARK: - Install & Relaunch

    public func installPreparedUpdate(
        beforeTerminate: @escaping () -> Void,
        terminateApp: @escaping () -> Void
    ) {
        guard case let .readyToInstall(release, stagedAppURL, stagingRootURL, archiveURL, capability) = state else {
            return
        }
        guard capability.canInstallInPlace else { return }

        state = .installing(release: release)
        let installerRef = self.installer
        Task { [weak self] in
            let result: Result<InstallLaunchOutcome, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    try installerRef.scheduleSwapAndRelaunch(
                        stagedAppURL: stagedAppURL,
                        stagingRootURL: stagingRootURL,
                        capability: capability
                    )
                }
            }.value

            guard let self else { return }
            switch result {
            case .success(.launched):
                beforeTerminate()
                terminateApp()
            case .success(.cancelledByUser):
                self.state = .readyToInstall(
                    release: release,
                    stagedAppURL: stagedAppURL,
                    stagingRootURL: stagingRootURL,
                    archiveURL: archiveURL,
                    capability: capability
                )
            case .failure(let err as UpdateError):
                self.state = .failed(message: err.localizedDescription, recoveryURL: release.htmlURL)
            case .failure(let err):
                self.state = .failed(message: err.localizedDescription, recoveryURL: release.htmlURL)
            }
        }
    }

    // MARK: - Helpers

    private func isHoldingPreparedRelease(_ s: UpdateState, matching version: SemanticVersion? = nil) -> Bool {
        guard case let .readyToInstall(rel, _, _, _, _) = s else { return false }
        if let version {
            return rel.version == version
        }
        return true
    }
}
