import Foundation
import CoreAudio
import CAudioBridge
import TapeAmpSources

/// Deterministic gapless queue handoff coordinator shared between `TapeAmpStore` and automated tests.
/// Eliminates Shuffle + Gapless desync by locking `plannedNextTrackID` at pre-queue time and
/// resolving the exact index from the audio engine's actually-started `playingTrackId`.
public struct GaplessQueueHandoff: Sendable, Equatable {
    public enum RepeatPolicy: Sendable, Equatable {
        case off
        case all
        case one
    }

    public var plannedNextTrackID: String?

    public init(plannedNextTrackID: String? = nil) {
        self.plannedNextTrackID = plannedNextTrackID
    }

    /// Computes and locks the next track ID to pre-queue into `TapeAmpAudioEngine`.
    public mutating func planNextTrackID(
        queueIDs: [String],
        currentIndex: Int,
        currentTrackID: String?,
        repeatPolicy: RepeatPolicy,
        isShuffled: Bool
    ) -> String? {
        guard !queueIDs.isEmpty else {
            plannedNextTrackID = nil
            return nil
        }
        if repeatPolicy == .one, let cur = currentTrackID {
            plannedNextTrackID = cur
            return cur
        }
        if isShuffled {
            let candidate: String?
            if queueIDs.count > 1, let cur = currentTrackID {
                let pool = queueIDs.filter { $0 != cur }
                candidate = pool.randomElement() ?? queueIDs.randomElement()
            } else {
                candidate = queueIDs.randomElement()
            }
            plannedNextTrackID = candidate
            return candidate
        }
        let nextIdx = currentIndex + 1
        if nextIdx < queueIDs.count {
            let id = queueIDs[nextIdx]
            plannedNextTrackID = id
            return id
        } else if repeatPolicy == .all {
            let id = queueIDs[0]
            plannedNextTrackID = id
            return id
        }
        plannedNextTrackID = nil
        return nil
    }

    /// Resolves the exact queue index after the audio engine gaplessly transitioned to `playingTrackId`.
    /// Never rolls a second random index!
    public mutating func resolveAdvancedIndex(
        queueIDs: [String],
        currentIndex: Int,
        repeatPolicy: RepeatPolicy,
        playingTrackId: String?
    ) -> Int? {
        defer { plannedNextTrackID = nil }
        guard !queueIDs.isEmpty else { return nil }
        if let exactID = playingTrackId ?? plannedNextTrackID,
           let matchedIdx = queueIDs.firstIndex(of: exactID) {
            return matchedIdx
        }
        if repeatPolicy == .one, currentIndex >= 0, currentIndex < queueIDs.count {
            return currentIndex
        }
        return (max(0, currentIndex) + 1) % queueIDs.count
    }
}

/// High-level audiophile audio engine coordinating:
/// - Local & Remote (`RemoteAVIOBridge`) FFmpeg PCM decoding + Native DSD (DSF/DFF + DoP/FIR)
/// - Default Bounded Streaming Pipeline (~6MB RAM) + Optional Opt-In Full-Track Memory Preload
/// - Sample-Accurate Gapless Next-Track Pre-Opening
/// - 1-Click Pure Direct True Bypass DSP (PEQ / ReplayGain / libsoxr VHQ)
/// - CoreAudio HAL Direct Output (Hog / Integer / Auto-SR / Hybrid Device Profiles / Anti-Blast Auto-Pause)
/// - Read-Only Accelerating vDSP VU & Spectrum Metering
public final class TapeAmpAudioEngine: @unchecked Sendable {
    public struct StatusUpdate: Sendable {
        public let state: PlaybackState
        public let currentTime: Double
        public let duration: Double
        public let streamFormat: AudioStreamFormat?
        public let signalPath: SignalPathSnapshot
        public let trackId: String?
        public let statusNotice: String?
        public let generation: UInt64

        public init(
            state: PlaybackState,
            currentTime: Double,
            duration: Double,
            streamFormat: AudioStreamFormat?,
            signalPath: SignalPathSnapshot,
            trackId: String?,
            statusNotice: String?,
            generation: UInt64 = 0
        ) {
            self.state = state
            self.currentTime = currentTime
            self.duration = duration
            self.streamFormat = streamFormat
            self.signalPath = signalPath
            self.trackId = trackId
            self.statusNotice = statusNotice
            self.generation = generation
        }
    }

    public let deviceManager: CoreAudioDeviceManager
    public let meterEngine: AudioMeterEngine
    public let dspPipeline: DSPPipeline
    private let halOutput: CoreAudioHALOutput

    private let stateLock = NSLock()
    private var _state: PlaybackState = .stopped
    private var _volume: Float = 1.0
    private var _selectedDeviceUID: String?
    private var _activeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var _fullMemoryPreloadEnabled: Bool = false // Default OFF to uphold ~20-35MB background RAM target!

    // Dedicated playback/decode worker (halLoopLock serializes HAL/DSP ownership across track switches)
    private let halLoopLock = NSLock()
    private var workerThread: Thread?
    private var playbackGeneration: UInt64 = 0
    private var seekTargetSeconds: Double?
    private var deviceSwitchRequested: Bool = false
    private var hardwareRecoveryRequested: Bool = false
    private var needsRebuildOnResume: Bool = false
    private var stopRequested: Bool = false
    private var pausedFlag: Bool = false
    private var currentTrack: PlayableTrackDescriptor?
    private var nextGaplessTrack: PlayableTrackDescriptor?

    // Callbacks
    public var onStatusUpdate: (@Sendable (StatusUpdate) -> Void)?
    public var onTrackFinished: (@Sendable (String, Bool, String?) -> Void)? // (finishedTrackId, gaplessContinued, nextTrackId)
    public var onUnreachableRemoteTrack: (@Sendable (String, String) -> Void)? // (trackId, reason)
    public var onError: (@Sendable (String) -> Void)?

    // Test-only silent virtual HAL device override (nil in production)
    private var virtualCaptureDevice: AudioOutputDevice?
    private var virtualCaptureProfile: DeviceAudioProfile?
    private var virtualFixedSampleRate: Double = 0

    public init(
        deviceManager: CoreAudioDeviceManager = .shared,
        meterEngine: AudioMeterEngine = AudioMeterEngine(),
        dspConfig: DSPConfiguration = DSPConfiguration()
    ) {
        self.deviceManager = deviceManager
        self.meterEngine = meterEngine
        self.dspPipeline = DSPPipeline(config: dspConfig)
        self.halOutput = CoreAudioHALOutput(deviceManager: deviceManager, ringBufferBytes: 2 * 1024 * 1024)

        self.deviceManager.onActiveDeviceUnplugged = { [weak self] reason in
            guard let self else { return }
            self.pause()
            self.emitNotice(reason)
        }

        self.deviceManager.onActiveDeviceReset = { [weak self] _ in
            self?.requestHardwareRecovery(reason: "音频设备重置")
        }

        self.deviceManager.onAudioServiceRestarted = { [weak self] in
            self?.requestHardwareRecovery(reason: "系统音频服务重启")
        }
    }

    deinit {
        stop()
    }

    // MARK: - Settings & Device Selection

    public var fullMemoryPreloadEnabled: Bool {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _fullMemoryPreloadEnabled }
        set { stateLock.lock(); _fullMemoryPreloadEnabled = newValue; stateLock.unlock() }
    }

    private func fastOutputDeviceID() -> AudioDeviceID {
        stateLock.lock()
        let desiredUID = _selectedDeviceUID
        stateLock.unlock()
        if let uid = desiredUID, let mappedID = deviceManager.deviceID(forUID: uid) {
            return mappedID
        }
        let defID = deviceManager.defaultOutputDeviceID()
        if defID != kAudioObjectUnknown {
            return defID
        }
        return resolveOutputDevice()?.id ?? kAudioObjectUnknown
    }

    public func syncVolumeFromHardware() -> Float {
        let devID = fastOutputDeviceID()
        if devID != kAudioObjectUnknown, let hw = deviceManager.getHardwareVolume(devID) {
            stateLock.lock()
            _volume = hw
            stateLock.unlock()
            return hw
        }
        return volume
    }

    public func unmutedHardwareVolume() -> Float? {
        let devID = fastOutputDeviceID()
        guard devID != kAudioObjectUnknown else { return nil }
        return deviceManager.getUnmutedHardwareVolume(devID)
    }

    /// Toggles CoreAudio hardware mute directly without erasing `VirtualMainVolume`
    /// so macOS Control Center and keyboard F10 restore the exact pre-mute level.
    @discardableResult
    public func setHardwareMuted(_ muted: Bool) -> Bool {
        let devID = fastOutputDeviceID()
        guard devID != kAudioObjectUnknown, !deviceManager.isFixedVolumeBypass(for: devID) else {
            return false
        }
        return deviceManager.setHardwareMute(devID, muted: muted)
    }

    /// Mirrors an external hardware/system volume update into internal engine state without writing back to CoreAudio.
    public func applySyncedHardwareVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        stateLock.lock()
        _volume = clamped
        stateLock.unlock()
    }

    public var volume: Float {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _volume }
        set {
            let clamped = max(0.0, min(1.0, newValue))
            stateLock.lock()
            _volume = clamped
            stateLock.unlock()
            let devID = fastOutputDeviceID()
            if devID != kAudioObjectUnknown && !deviceManager.isFixedVolumeBypass(for: devID) {
                _ = deviceManager.setHardwareVolume(devID, scalar: clamped)
            }
        }
    }

    public var state: PlaybackState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _state
    }

    /// Current user output device preference (`nil` means Follow macOS System Default).
    public var selectedDeviceUID: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _selectedDeviceUID
    }

    /// Selects a concrete output device UID, or `nil` to follow the macOS system default output.
    /// Hands off active playback (playing OR paused) in-place at the exact current timestamp without restarting from 00:00.
    public func selectOutputDevice(uid: String?) {
        let cleanUID = (uid?.isEmpty == true) ? nil : uid
        stateLock.lock()
        _selectedDeviceUID = cleanUID
        let curActiveID = _activeDeviceID
        let curState = _state
        let hasActiveTrack = (currentTrack != nil) && (curState == .playing || curState == .paused || curState == .buffering)
        stateLock.unlock()

        guard hasActiveTrack else { return }
        if curState == .buffering || resolveOutputDevice()?.id != curActiveID {
            stateLock.lock()
            deviceSwitchRequested = true
            stateLock.unlock()
        }
    }

    /// Invoked when macOS changes its Default Output Device (e.g. AirPods connect / Control Center switch).
    /// Seamlessly hands off playback to the new system default ONLY when `_selectedDeviceUID == nil` (Follow System).
    public func handleSystemDefaultOutputChanged() {
        stateLock.lock()
        let followingSystem = (_selectedDeviceUID == nil)
        let curActiveID = _activeDeviceID
        let curState = _state
        let hasActiveTrack = (currentTrack != nil) && (curState == .playing || curState == .paused || curState == .buffering)
        stateLock.unlock()

        guard followingSystem, hasActiveTrack else { return }
        if curState == .buffering || resolveOutputDevice()?.id != curActiveID {
            stateLock.lock()
            deviceSwitchRequested = true
            stateLock.unlock()
        }
    }

    /// Requests a full CoreAudio HAL IOProc teardown & rebuild at the exact current playback position
    /// (used on macOS wake, display/KVM wake, `coreaudiod` restart, or Bluetooth device ID reset).
    public func requestHardwareRecovery(reason: String? = nil) {
        _ = reason
        stateLock.lock()
        let curState = _state
        let hasActiveTrack = (currentTrack != nil) && (curState == .playing || curState == .paused || curState == .buffering)
        if hasActiveTrack {
            if curState == .paused {
                needsRebuildOnResume = true
            } else {
                hardwareRecoveryRequested = true
            }
        }
        stateLock.unlock()
    }

    public func updateDSPConfig(_ config: DSPConfiguration) {
        dspPipeline.updateConfig(config)
    }

    public func setNextGaplessTrack(_ track: PlayableTrackDescriptor?) {
        stateLock.lock()
        nextGaplessTrack = track
        stateLock.unlock()
    }

    public var queuedGaplessTrackID: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return nextGaplessTrack?.id
    }

    /// Enables silent virtual HAL capture for automated end-to-end Gapless verification (zero physical audio output).
    public func enableVirtualCaptureForTesting(
        _ config: CoreAudioHALOutput.VirtualCaptureConfig,
        supportedSampleRates: [Double] = [44100, 48000, 88200, 96000],
        autoSampleRate: Bool = true,
        onHALFloatBlock: @escaping @Sendable ([Float]) -> Void
    ) {
        let virtualUID = "com.tapeamp.virtual.capture.hal"
        let virtualDevice = AudioOutputDevice(
            id: 0x7FFF_FFFE,
            uid: virtualUID,
            name: "TapeAmp Virtual Capture HAL",
            transport: .builtIn,
            supportedSampleRates: supportedSampleRates,
            supportsIntegerMode: false,
            supportsHardwareVolume: true,
            isDefault: true
        )
        let virtualProfile = DeviceAudioProfile(
            deviceUID: virtualUID,
            exclusiveHogMode: false,
            integerMode: false,
            autoSampleRate: autoSampleRate,
            enableDoP: false,
            fixedVolumeBypass: true
        )
        stateLock.lock()
        virtualCaptureDevice = virtualDevice
        virtualCaptureProfile = virtualProfile
        virtualFixedSampleRate = config.fixedSampleRate
        stateLock.unlock()
        halOutput.enableVirtualCaptureSink(config, onAudioBlock: onHALFloatBlock)
    }

    public func disableVirtualCaptureForTesting() {
        stop()
        halOutput.disableVirtualCaptureSink()
        stateLock.lock()
        virtualCaptureDevice = nil
        virtualCaptureProfile = nil
        virtualFixedSampleRate = 0
        stateLock.unlock()
    }

    public var ioProcUnderrunCount: UInt64 {
        halOutput.ioProcUnderrunCount
    }

    public func resolveOutputDevice() -> AudioOutputDevice? {
        stateLock.lock()
        let vDev = virtualCaptureDevice
        let desiredUID = _selectedDeviceUID
        stateLock.unlock()
        if let vDev { return vDev }
        let devices = deviceManager.listOutputDevices()
        if let uid = desiredUID, let match = devices.first(where: { $0.uid == uid }) {
            return match
        }
        return devices.first(where: { $0.isDefault }) ?? devices.first
    }

    private func resolveProfile(for device: AudioOutputDevice) -> DeviceAudioProfile {
        stateLock.lock()
        let vProf = virtualCaptureProfile
        stateLock.unlock()
        if let vProf, vProf.deviceUID == device.uid {
            return vProf
        }
        return deviceManager.profile(for: device)
    }

    private func currentNominalSampleRate(for device: AudioOutputDevice) -> Double {
        stateLock.lock()
        let isVirtual = (virtualCaptureDevice?.id == device.id)
        let fixedRate = virtualFixedSampleRate
        stateLock.unlock()
        if isVirtual {
            return fixedRate > 0 ? fixedRate : (device.supportedSampleRates.first ?? 48000.0)
        }
        return deviceManager.currentNominalSampleRate(device.id)
    }

    // MARK: - Playback Transport

    public func play(track: PlayableTrackDescriptor, startAtSeconds: Double = 0) {
        stateLock.lock()
        playbackGeneration &+= 1
        let gen = playbackGeneration
        stopRequested = false
        pausedFlag = false
        deviceSwitchRequested = false
        hardwareRecoveryRequested = false
        needsRebuildOnResume = false
        seekTargetSeconds = startAtSeconds > 0 ? startAtSeconds : nil
        currentTrack = track
        _state = .buffering
        stateLock.unlock()

        halOutput.flushRingBuffer()
        meterEngine.reset()

        emitStatus(state: .buffering, currentTime: startAtSeconds, duration: 0, format: nil, signalPath: .idle, trackId: track.id, notice: nil, generation: gen)

        let thread = Thread { [weak self] in
            self?.runDecodeLoop(initialTrack: track, generation: gen)
        }
        thread.name = "com.tapeamp.audio.decode"
        thread.qualityOfService = .userInitiated
        workerThread = thread
        thread.start()
    }

    public func pause() {
        stateLock.lock()
        guard _state == .playing || _state == .buffering else {
            stateLock.unlock()
            return
        }
        pausedFlag = true
        _state = .paused
        let trackId = currentTrack?.id
        let gen = playbackGeneration
        stateLock.unlock()

        halOutput.pauseHardware()
        meterEngine.reset()
        emitStatusUpdateOnlyState(.paused, trackId: trackId, generation: gen)
    }

    public func resume() {
        stateLock.lock()
        guard _state == .paused else {
            stateLock.unlock()
            return
        }
        pausedFlag = false
        let shouldRebuild = needsRebuildOnResume
        needsRebuildOnResume = false
        if shouldRebuild {
            hardwareRecoveryRequested = true
        }
        _state = .playing
        let trackId = currentTrack?.id
        let gen = playbackGeneration
        stateLock.unlock()

        if !shouldRebuild {
            if !halOutput.resumeHardware() {
                stateLock.lock()
                hardwareRecoveryRequested = true
                stateLock.unlock()
            }
        }
        emitStatusUpdateOnlyState(.playing, trackId: trackId, generation: gen)
    }

    public func togglePlayPause() {
        switch state {
        case .playing, .buffering: pause()
        case .paused: resume()
        case .stopped: break
        }
    }

    public func seek(to seconds: Double) {
        stateLock.lock()
        seekTargetSeconds = max(0, seconds)
        stateLock.unlock()
        halOutput.flushRingBuffer()
    }

    public func stop() {
        stateLock.lock()
        playbackGeneration &+= 1
        let gen = playbackGeneration
        stopRequested = true
        pausedFlag = false
        deviceSwitchRequested = false
        hardwareRecoveryRequested = false
        needsRebuildOnResume = false
        _activeDeviceID = kAudioObjectUnknown
        _state = .stopped
        currentTrack = nil
        nextGaplessTrack = nil
        stateLock.unlock()

        halOutput.stopAndRelease()
        halOutput.flushRingBuffer()
        meterEngine.reset()
        emitStatus(state: .stopped, currentTime: 0, duration: 0, format: nil, signalPath: .idle, trackId: nil, notice: nil, generation: gen)
    }

    // MARK: - Decode & Feeder Loop (Dedicated High-Priority Thread)

    private final class OpenedStream {
        let track: PlayableTrackDescriptor
        let format: AudioStreamFormat
        var ffmpegDecoder: OpaquePointer?
        var avioBridge: RemoteAVIOBridge?
        var avioOpaque: Unmanaged<RemoteAVIOBridge>?
        var dsdDecoder: DSDDecoder?
        var useDoP: Bool = false
        // Optional full-track memory preload storage (only allocated when user explicitly enables it)
        var preloadedPCM: Data?
        var preloadCursorBytes: Int = 0

        init(track: PlayableTrackDescriptor, format: AudioStreamFormat) {
            self.track = track
            self.format = format
        }

        deinit {
            close()
        }

        func close() {
            avioBridge?.cancel()
            if let dec = ffmpegDecoder {
                pd_decoder_close(dec)
                ffmpegDecoder = nil
            }
            if let opaque = avioOpaque {
                opaque.release()
                avioOpaque = nil
            }
            avioBridge = nil
            dsdDecoder = nil
            preloadedPCM = nil
        }
    }

    /// Lock-guarded async pre-open slot so slow NAS/cloud next-track opens never stall active Gapless playback.
    private final class PreopenSlot: @unchecked Sendable {
        private let lock = NSLock()
        private var targetTrackID: String?
        private var inFlight: Bool = false
        private var openedStream: OpenedStream?
        private var cancelled: Bool = false

        func beginIfNeeded(
            track: PlayableTrackDescriptor,
            openWork: @escaping @Sendable () -> OpenedStream?
        ) {
            lock.lock()
            if cancelled {
                lock.unlock()
                return
            }
            if targetTrackID == track.id && (inFlight || openedStream?.track.id == track.id) {
                lock.unlock()
                return
            }
            let stale = openedStream
            openedStream = nil
            targetTrackID = track.id
            inFlight = true
            lock.unlock()
            stale?.close()

            let expectedID = track.id
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = openWork()
                guard let self else {
                    result?.close()
                    return
                }
                self.lock.lock()
                if self.cancelled || self.targetTrackID != expectedID {
                    self.lock.unlock()
                    result?.close()
                    return
                }
                let old = self.openedStream
                self.openedStream = result
                self.inFlight = false
                self.lock.unlock()
                old?.close()
            }
        }

        func invalidateIfTargetDiffers(from trackID: String?) {
            lock.lock()
            guard targetTrackID != trackID else {
                lock.unlock()
                return
            }
            let stale = openedStream
            openedStream = nil
            targetTrackID = nil
            inFlight = false
            lock.unlock()
            stale?.close()
        }

        func takeIfMatching(_ trackID: String) -> OpenedStream? {
            lock.lock()
            guard let s = openedStream, s.track.id == trackID else {
                lock.unlock()
                return nil
            }
            openedStream = nil
            targetTrackID = nil
            inFlight = false
            lock.unlock()
            return s
        }

        func cancelAndClose() {
            lock.lock()
            cancelled = true
            let stale = openedStream
            openedStream = nil
            targetTrackID = nil
            inFlight = false
            lock.unlock()
            stale?.close()
        }
    }

    private func isCancelled(_ generation: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopRequested || playbackGeneration != generation
    }

    private func runDecodeLoop(initialTrack: PlayableTrackDescriptor, generation: UInt64) {
        // Open the initial track off the HAL lock so slow remote/NAS opens never stall or race active audio.
        guard let initialDevice = resolveOutputDevice() else {
            if !isCancelled(generation) {
                onError?("未找到可用的 macOS 音频输出设备")
            }
            return
        }
        let initialProfile = resolveProfile(for: initialDevice)
        var preopenedInitial: OpenedStream?
        do {
            preopenedInitial = try openStreamSync(track: initialTrack, device: initialDevice, profile: initialProfile)
        } catch {
            if !isCancelled(generation) {
                if case AudioSourceError.unreachableOffline(let reason) = error {
                    onUnreachableRemoteTrack?(initialTrack.id, reason)
                } else if initialTrack.localFilePath == nil {
                    onUnreachableRemoteTrack?(initialTrack.id, "\(initialTrack.sourceOriginLabel) 连接超时或离线")
                } else {
                    onError?("无法打开音频《\(initialTrack.title)》: \(error.localizedDescription)")
                }
            }
            return
        }

        if isCancelled(generation) {
            preopenedInitial?.close()
            return
        }

        // Serialize HAL + DSP ownership across overlapping playback generations so the prior worker exits cleanly first.
        halLoopLock.lock()
        defer {
            if isCancelled(generation) {
                // Only stop hardware if no newer playback generation took over
                stateLock.lock()
                let isLatest = (playbackGeneration == generation)
                stateLock.unlock()
                if isLatest {
                    halOutput.stopAndRelease()
                }
            }
            halLoopLock.unlock()
        }

        if isCancelled(generation) {
            preopenedInitial?.close()
            return
        }

        var activeTrack = initialTrack
        let preopenSlot = PreopenSlot()
        var previousStreamInputChannels: Int = 0
        var isFirstTrackInGeneration = true
        defer { preopenSlot.cancelAndClose() }

        while !isCancelled(generation) {
            guard var device = resolveOutputDevice() else {
                preopenedInitial?.close()
                preopenSlot.cancelAndClose()
                onError?("未找到可用的 macOS 音频输出设备")
                return
            }
            var profile = resolveProfile(for: device)
            stateLock.lock()
            let isVirtualDev = (virtualCaptureDevice?.id == device.id)
            stateLock.unlock()
            if !isVirtualDev {
                deviceManager.startMonitoring(activeDeviceID: device.id)
            }

            // Open stream (or adopt pre-opened initial / async gapless stream!)
            let stream: OpenedStream
            if let initial = preopenedInitial {
                stream = initial
                preopenedInitial = nil
            } else if let pre = preopenSlot.takeIfMatching(activeTrack.id) {
                stream = pre
            } else {
                preopenSlot.invalidateIfTargetDiffers(from: nil)
                do {
                    stream = try openStreamSync(track: activeTrack, device: device, profile: profile)
                } catch {
                    if !isCancelled(generation) {
                        if case AudioSourceError.unreachableOffline(let reason) = error {
                            onUnreachableRemoteTrack?(activeTrack.id, reason)
                        } else if activeTrack.localFilePath == nil {
                            onUnreachableRemoteTrack?(activeTrack.id, "\(activeTrack.sourceOriginLabel) 连接超时或离线")
                        } else {
                            onError?("无法打开音频《\(activeTrack.title)》: \(error.localizedDescription)")
                        }
                    }
                    return
                }
            }

            if isCancelled(generation) {
                stream.close()
                return
            }

            // Explicit user track switch: flush any residual PCM & DSP filter state from the previous track
            let isContinuingInGeneration = !isFirstTrackInGeneration
            if isFirstTrackInGeneration {
                isFirstTrackInGeneration = false
                halOutput.flushRingBuffer()
                dspPipeline.reset()
            }

            // Determine target sample rate & software vs hardware volume
            let sourceRate = stream.format.sampleRate
            let currentDevRate = currentNominalSampleRate(for: device)
            let targetRate = dspPipeline.targetSampleRate(
                sourceRate: sourceRate,
                deviceSupportedRates: device.supportedSampleRates,
                autoSampleRate: profile.autoSampleRate,
                currentDeviceRate: currentDevRate,
                isDoP: stream.useDoP
            )

            stateLock.lock()
            let userVol = _volume
            let wantPreload = _fullMemoryPreloadEnabled
            let wantPausedNow = pausedFlag
            stateLock.unlock()

            var useHardwareOrFixedVol = profile.fixedVolumeBypass || device.supportsHardwareVolume
            let softwareVol: Float = useHardwareOrFixedVol ? 1.0 : userVol
            // NEVER overwrite the user's macOS hardware volume on track change!
            // Hardware volume is adjusted ONLY when the user explicitly drags TapeAmp's volume control or uses macOS volume keys.

            let rgLinear = dspPipeline.computeReplayGainLinear(
                trackDB: activeTrack.replayGainTrackDB,
                albumDB: activeTrack.replayGainAlbumDB,
                peak: activeTrack.replayGainPeak
            )

            let bitExactPath = dspPipeline.isBitExactPassThrough(
                sourceFormat: stream.format.sampleFormat,
                sourceRate: sourceRate,
                outputRate: targetRate,
                softwareVolume: softwareVol,
                replayGainLinear: rgLinear
            )

            let dspInitialCfg = dspPipeline.config
            let initialNonBypassFormat: AudioSampleFormat = (dspInitialCfg.processingPrecision == .float64) ? .f64 : .f32
            let outputSampleFormat: AudioSampleFormat = bitExactPath ? stream.format.sampleFormat : initialNonBypassFormat

            // Configure & start CoreAudio HAL (reuse active IOProc for gapless ONLY after verifying hardware is genuinely running!)
            var activeHAL: CoreAudioHALOutput.ActiveOutputConfig
            let inputChannelsMatch = (previousStreamInputChannels == 0 || previousStreamInputChannels == stream.format.channels)
            if let existing = halOutput.activeConfig,
               existing.deviceID == device.id,
               abs(existing.sampleRate - Double(targetRate)) < 1.0,
               existing.inputFormat == outputSampleFormat,
               existing.channels >= stream.format.channels,
               inputChannelsMatch,
               (wantPausedNow || halOutput.ensureHardwareRunning()) {
                activeHAL = existing
                if wantPausedNow {
                    halOutput.pauseHardware()
                }
            } else {
                // When continuing from a previous track into a different native sample rate or format/channel count
                // (e.g., 44.1kHz .s16 -> 192kHz->96kHz .f64), drain the short ~0.25s tail cleanly before `configureAndStart`
                // resets the ring buffer and switches CoreAudio HAL format (preventing clipped endings and cross-format blast!).
                if isContinuingInGeneration && !wantPausedNow && halOutput.isHardwareRunning {
                    stateLock.lock()
                    let pendingJump = (seekTargetSeconds != nil) || deviceSwitchRequested || hardwareRecoveryRequested
                    stateLock.unlock()
                    if !pendingJump {
                        halOutput.beginIntentionalDrain()
                        let drainStart = CFAbsoluteTimeGetCurrent()
                        while halOutput.ringBufferAvailableRead > 0
                            && !isCancelled(generation)
                            && (CFAbsoluteTimeGetCurrent() - drainStart) < 0.6 {
                            stateLock.lock()
                            let abortDrain = pausedFlag || (seekTargetSeconds != nil) || deviceSwitchRequested || hardwareRecoveryRequested
                            stateLock.unlock()
                            if abortDrain { break }
                            usleep(5_000)
                        }
                    }
                }
                dspPipeline.reset()
                do {
                    activeHAL = try halOutput.configureAndStart(
                        device: device,
                        profile: profile,
                        targetSampleRate: Double(targetRate),
                        inputFormat: outputSampleFormat,
                        channels: stream.format.channels,
                        allowIntegerMode: bitExactPath
                    )
                    if wantPausedNow {
                        halOutput.pauseHardware()
                    }
                } catch {
                    stream.close()
                    onError?(error.localizedDescription)
                    return
                }
            }
            previousStreamInputChannels = stream.format.channels

            // Optional opt-in Full-Track Memory Preload (only if user explicitly toggled ON and track <= 250MB PCM)
            if wantPreload && !stream.format.isDSD, let dec = stream.ffmpegDecoder {
                let estBytes = Int64(stream.format.durationSeconds * Double(sourceRate))
                    * Int64(stream.format.channels * stream.format.sampleFormat.bytesPerSample)
                if estBytes > 0 && estBytes <= 250 * 1024 * 1024 {
                    stream.preloadedPCM = preloadEntirePCM(decoder: dec, format: stream.format, generation: generation)
                }
            }

            var signalPath = buildSignalPath(
                track: activeTrack,
                format: stream.format,
                hal: activeHAL,
                device: device,
                profile: profile,
                bitExactPath: bitExactPath,
                useDoP: stream.useDoP,
                isFullPreload: stream.preloadedPCM != nil,
                softwareVol: softwareVol
            )
            var lastSignalPathDSPConfig = dspPipeline.config

            stateLock.lock()
            _activeDeviceID = activeHAL.deviceID
            _state = pausedFlag ? .paused : .playing
            let effectiveState = _state
            let initialEmitTime = seekTargetSeconds ?? 0
            stateLock.unlock()

            emitStatus(
                state: effectiveState,
                currentTime: initialEmitTime,
                duration: stream.format.durationSeconds,
                format: stream.format,
                signalPath: signalPath,
                trackId: activeTrack.id,
                notice: nil,
                generation: generation
            )

            // Decode loop (strictly bounded chunk size + lean ~0.25s ring fill so live EQ & seek respond instantly!)
            let chunkFrames = 2048
            let frameStride = stream.format.channels * stream.format.sampleFormat.bytesPerSample
            var decodeBuf = Data(count: chunkFrames * frameStride)
            var lastUIEmit: CFAbsoluteTime = 0
            var ioWatchdog = HALIOProcWatchdog(stallThresholdSeconds: 0.40)
            ioWatchdog.reset(callbackCount: halOutput.ioProcCallbackCount)
            var eof = false
            var remotePrefetchedTrackID: String? = nil
            var currentHALFormat = activeHAL.inputFormat

            func rebuildOrSwitchOutputHardware(
                targetDevice newDevice: AudioOutputDevice,
                forceRecreate: Bool,
                isPausedNow: Bool,
                pendingSeekSec: Double?,
                liveVol: Float
            ) -> Bool {
                let resumeSec = pendingSeekSec ?? currentElapsedSeconds(
                    stream: stream,
                    activeRate: activeHAL.sampleRate,
                    halBytesPerSample: currentHALFormat.bytesPerSample
                )
                let newProfile = deviceManager.profile(for: newDevice)
                if let dsd = stream.dsdDecoder {
                    let dopRate = dsd.header.dopPCMRate
                    let newCanDoP = newProfile.enableDoP
                        && newProfile.exclusiveHogMode
                        && dspPipeline.config.isPureDirectBypass
                        && !newDevice.transport.isWireless
                        && newDevice.supportedSampleRates.contains(where: { abs($0 - Double(dopRate)) < 1.0 })
                    if newCanDoP != stream.useDoP {
                        let trackToResume = activeTrack
                        stream.close()
                        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                            self?.play(track: trackToResume, startAtSeconds: resumeSec)
                            if isPausedNow { self?.pause() }
                        }
                        return true
                    }
                }
                let newRate = dspPipeline.targetSampleRate(
                    sourceRate: sourceRate,
                    deviceSupportedRates: newDevice.supportedSampleRates,
                    autoSampleRate: newProfile.autoSampleRate,
                    currentDeviceRate: deviceManager.currentNominalSampleRate(newDevice.id),
                    isDoP: stream.useDoP
                )
                let newUseHWOrFixed = newProfile.fixedVolumeBypass || newDevice.supportsHardwareVolume
                let newSwVol: Float = newUseHWOrFixed ? 1.0 : liveVol
                let newRG = dspPipeline.computeReplayGainLinear(
                    trackDB: activeTrack.replayGainTrackDB,
                    albumDB: activeTrack.replayGainAlbumDB,
                    peak: activeTrack.replayGainPeak
                )
                let newBitExact = dspPipeline.isBitExactPassThrough(
                    sourceFormat: stream.format.sampleFormat,
                    sourceRate: sourceRate,
                    outputRate: newRate,
                    softwareVolume: newSwVol,
                    replayGainLinear: newRG
                )
                let liveDSPCfg = dspPipeline.config
                let newNonBypassFmt: AudioSampleFormat = (liveDSPCfg.processingPrecision == .float64) ? .f64 : .f32
                let newTargetFmt: AudioSampleFormat = newBitExact ? stream.format.sampleFormat : newNonBypassFmt

                halOutput.flushRingBuffer()
                if pendingSeekSec == nil {
                    performSeek(stream: stream, seconds: resumeSec)
                }
                dspPipeline.reset()

                let updatedHAL: CoreAudioHALOutput.ActiveOutputConfig
                if forceRecreate {
                    // Bluetooth A2DP may need ~0.5-2.0s to re-establish after KVM switch or DarkWake.
                    let retryDelaysMs: [UInt32] = [0, 350, 600, 1000, 1500]
                    var rebuilt: CoreAudioHALOutput.ActiveOutputConfig?
                    var lastErr: Error?
                    for delayMs in retryDelaysMs {
                        if delayMs > 0 {
                            var waited: UInt32 = 0
                            while waited < delayMs {
                                if isCancelled(generation) { return true }
                                stateLock.lock()
                                let pausedDuringRetry = pausedFlag
                                stateLock.unlock()
                                if pausedDuringRetry { return false }
                                usleep(50_000)
                                waited += 50
                            }
                        }
                        if isCancelled(generation) { return true }
                        let candidateDevice = resolveOutputDevice() ?? newDevice
                        let candidateProfile = deviceManager.profile(for: candidateDevice)
                        let candidateRate = dspPipeline.targetSampleRate(
                            sourceRate: sourceRate,
                            deviceSupportedRates: candidateDevice.supportedSampleRates,
                            autoSampleRate: candidateProfile.autoSampleRate,
                            currentDeviceRate: deviceManager.currentNominalSampleRate(candidateDevice.id),
                            isDoP: stream.useDoP
                        )
                        do {
                            let cfg = try halOutput.recreateAndStart(
                                device: candidateDevice,
                                profile: candidateProfile,
                                targetSampleRate: Double(candidateRate),
                                inputFormat: newTargetFmt,
                                channels: stream.format.channels,
                                allowIntegerMode: newBitExact
                            )
                            device = candidateDevice
                            profile = candidateProfile
                            useHardwareOrFixedVol = candidateProfile.fixedVolumeBypass || candidateDevice.supportsHardwareVolume
                            rebuilt = cfg
                            break
                        } catch {
                            lastErr = error
                        }
                    }
                    guard let ok = rebuilt else {
                        if let lastErr {
                            onError?("音频输出恢复失败: \(lastErr.localizedDescription)")
                        }
                        return false
                    }
                    updatedHAL = ok
                } else {
                    do {
                        updatedHAL = try halOutput.configureAndStart(
                            device: newDevice,
                            profile: newProfile,
                            targetSampleRate: Double(newRate),
                            inputFormat: newTargetFmt,
                            channels: stream.format.channels,
                            allowIntegerMode: newBitExact
                        )
                        device = newDevice
                        profile = newProfile
                        useHardwareOrFixedVol = newUseHWOrFixed
                    } catch {
                        if let restored = try? halOutput.recreateAndStart(
                            device: device,
                            profile: profile,
                            targetSampleRate: activeHAL.sampleRate,
                            inputFormat: currentHALFormat,
                            channels: stream.format.channels,
                            allowIntegerMode: activeHAL.isIntegerActive
                        ) {
                            activeHAL = restored
                            currentHALFormat = restored.inputFormat
                            if isPausedNow { halOutput.pauseHardware() }
                        } else {
                            stateLock.lock()
                            pausedFlag = true
                            _state = .paused
                            stateLock.unlock()
                        }
                        onError?("切换输出设备失败: \(error.localizedDescription)")
                        return false
                    }
                }

                activeHAL = updatedHAL
                currentHALFormat = updatedHAL.inputFormat
                stateLock.lock()
                _activeDeviceID = updatedHAL.deviceID
                stateLock.unlock()
                deviceManager.startMonitoring(activeDeviceID: updatedHAL.deviceID)
                if isPausedNow {
                    halOutput.pauseHardware()
                }
                ioWatchdog.noteRebuildCompleted(now: CFAbsoluteTimeGetCurrent(), callbackCount: halOutput.ioProcCallbackCount)
                signalPath = buildSignalPath(
                    track: activeTrack,
                    format: stream.format,
                    hal: updatedHAL,
                    device: device,
                    profile: profile,
                    bitExactPath: newBitExact,
                    useDoP: stream.useDoP,
                    isFullPreload: stream.preloadedPCM != nil,
                    softwareVol: useHardwareOrFixedVol ? 1.0 : liveVol
                )
                emitStatus(
                    state: isPausedNow ? .paused : .playing,
                    currentTime: resumeSec,
                    duration: stream.format.durationSeconds,
                    format: stream.format,
                    signalPath: signalPath,
                    trackId: activeTrack.id,
                    notice: nil,
                    generation: generation
                )
                return false
            }

            while !eof && !isCancelled(generation) {
                // Handle pause, seek, seamless in-place output device handoff & KVM/wake HAL recovery
                stateLock.lock()
                let isPaused = pausedFlag
                let pendingSeek = seekTargetSeconds
                if pendingSeek != nil { seekTargetSeconds = nil }
                let wantDeviceSwitch = deviceSwitchRequested
                if wantDeviceSwitch { deviceSwitchRequested = false }
                let wantRecovery = hardwareRecoveryRequested
                if wantRecovery { hardwareRecoveryRequested = false }
                let liveVol = _volume
                stateLock.unlock()

                if wantRecovery {
                    let target = resolveOutputDevice() ?? device
                    let reopened = rebuildOrSwitchOutputHardware(
                        targetDevice: target,
                        forceRecreate: true,
                        isPausedNow: isPaused,
                        pendingSeekSec: pendingSeek,
                        liveVol: liveVol
                    )
                    if reopened { return }
                } else if wantDeviceSwitch, let newDevice = resolveOutputDevice(), newDevice.id != device.id {
                    let reopened = rebuildOrSwitchOutputHardware(
                        targetDevice: newDevice,
                        forceRecreate: false,
                        isPausedNow: isPaused,
                        pendingSeekSec: pendingSeek,
                        liveVol: liveVol
                    )
                    if reopened { return }
                }

                if let targetSec = pendingSeek {
                    performSeek(stream: stream, seconds: targetSec)
                    halOutput.flushRingBuffer()
                    dspPipeline.reset()
                    ioWatchdog.reset(callbackCount: halOutput.ioProcCallbackCount)
                    emitStatus(
                        state: isPaused ? .paused : .playing,
                        currentTime: targetSec,
                        duration: stream.format.durationSeconds,
                        format: stream.format,
                        signalPath: signalPath,
                        trackId: activeTrack.id,
                        notice: nil,
                        generation: generation
                    )
                }

                if isPaused {
                    ioWatchdog.reset(callbackCount: halOutput.ioProcCallbackCount)
                    usleep(20_000)
                    continue
                }

                // Keep ring buffer comfortably lean (~0.25s, strictly capped <= 1 MB for high-rate Float64 streams!)
                let liveBytesPerSec = max(1, Int(activeHAL.sampleRate)) * stream.format.channels * currentHALFormat.bytesPerSample
                let targetLeadBytes = min(1_048_576, max(49152, liveBytesPerSec / 4))
                let availRead = halOutput.ringBufferAvailableRead
                let watchdogNow = CFAbsoluteTimeGetCurrent()
                let watchdogAction = ioWatchdog.evaluate(
                    now: watchdogNow,
                    ringReadableBytes: availRead,
                    callbackCount: halOutput.ioProcCallbackCount
                )
                if case .rebuildHardware = watchdogAction {
                    // Self-healing IOProc stall watchdog: CoreAudio HAL stopped invoking `ioProcCallback`
                    // (e.g. Bluetooth `HALC_ProxyIOContext` wedged after KVM DisplayPort hotplug or DarkWake
                    // even while `kAudioDevicePropertyDeviceIsRunning` still lies and returns `true`).
                    // Tear down the stale AudioDeviceIOProcID and rebuild cleanly at the exact timestamp!
                    let target = resolveOutputDevice() ?? device
                    let reopened = rebuildOrSwitchOutputHardware(
                        targetDevice: target,
                        forceRecreate: true,
                        isPausedNow: false,
                        pendingSeekSec: nil,
                        liveVol: liveVol
                    )
                    if reopened { return }
                    continue
                }

                if availRead >= targetLeadBytes || halOutput.ringBufferAvailableWrite < max(65536, chunkFrames * 8) {
                    usleep(8_000)
                    continue
                }

                // Read next decoded PCM / DoP chunk
                let framesRead: Int
                let chunkData: Data
                let chunkFormat: AudioSampleFormat

                if let preloaded = stream.preloadedPCM {
                    let remain = preloaded.count - stream.preloadCursorBytes
                    if remain <= 0 {
                        framesRead = 0
                        chunkData = Data()
                        chunkFormat = stream.format.sampleFormat
                    } else {
                        let bytesToTake = min(remain, chunkFrames * frameStride)
                        let aligned = (bytesToTake / frameStride) * frameStride
                        chunkData = preloaded.subdata(in: stream.preloadCursorBytes..<(stream.preloadCursorBytes + aligned))
                        stream.preloadCursorBytes += aligned
                        framesRead = aligned / frameStride
                        chunkFormat = stream.format.sampleFormat
                    }
                } else if let dsd = stream.dsdDecoder {
                    let sem = DispatchSemaphore(value: 0)
                    var dsdData = Data()
                    var dsdFrames = 0
                    Task.detached(priority: .userInitiated) {
                        if stream.useDoP {
                            if let dop = try? await dsd.readNextDoPFrames(), !dop.isEmpty {
                                dsdFrames = dop.count / stream.format.channels
                                dsdData = dop.withUnsafeBufferPointer { Data(buffer: $0) }
                            }
                        } else {
                            if let pcm = try? await dsd.readNextPCMFloatFrames(), !pcm.isEmpty {
                                dsdFrames = pcm.count / stream.format.channels
                                dsdData = pcm.withUnsafeBufferPointer { Data(buffer: $0) }
                            }
                        }
                        sem.signal()
                    }
                    sem.wait()
                    framesRead = dsdFrames
                    chunkData = dsdData
                    chunkFormat = stream.format.sampleFormat
                } else if let dec = stream.ffmpegDecoder {
                    let n = decodeBuf.withUnsafeMutableBytes { raw -> Int32 in
                        guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                        return pd_decoder_read_frames(dec, ptr, Int32(chunkFrames))
                    }
                    if n <= 0 {
                        framesRead = 0
                        chunkData = Data()
                        chunkFormat = stream.format.sampleFormat
                    } else {
                        framesRead = Int(n)
                        chunkData = decodeBuf.prefix(framesRead * frameStride)
                        chunkFormat = stream.format.sampleFormat
                    }
                } else {
                    framesRead = 0
                    chunkData = Data()
                    chunkFormat = stream.format.sampleFormat
                }

                if framesRead <= 0 {
                    eof = true
                    break
                }

                let liveSwVol: Float = useHardwareOrFixedVol ? 1.0 : liveVol
                let liveRG = dspPipeline.computeReplayGainLinear(
                    trackDB: activeTrack.replayGainTrackDB,
                    albumDB: activeTrack.replayGainAlbumDB,
                    peak: activeTrack.replayGainPeak
                )
                let liveDSPConfig = dspPipeline.config
                let preferredNonBypassFormat: AudioSampleFormat
                if !activeHAL.physicalIsFloat && activeHAL.physicalBitsPerChannel == 16 {
                    preferredNonBypassFormat = .s16
                } else if liveDSPConfig.processingPrecision == .float64 {
                    preferredNonBypassFormat = .f64
                } else {
                    preferredNonBypassFormat = .f32
                }
                let processed = dspPipeline.process(
                    inputData: chunkData,
                    inputFormat: chunkFormat,
                    frameCount: framesRead,
                    channels: stream.format.channels,
                    sourceRate: sourceRate,
                    outputRate: Int(activeHAL.sampleRate),
                    softwareVolume: liveSwVol,
                    replayGainLinear: liveRG,
                    preferredOutputFormat: preferredNonBypassFormat
                )

                // CRITICAL: If toggling Pure Direct <-> EQ or Precision switched output format (.s16 <-> .f64/.f32),
                // atomically flush & switch CoreAudio HAL inputFormat so ZERO byte-misalignment clipping can ever occur!
                if processed.format != currentHALFormat {
                    halOutput.switchInputFormatSafely(processed.format)
                    currentHALFormat = processed.format
                }

                // Refresh live HAL sample rate & signalPath whenever DSP config changes mid-track
                var skipWriteAfterLiveRateSwitch = false
                if liveDSPConfig != lastSignalPathDSPConfig {
                    lastSignalPathDSPConfig = liveDSPConfig
                    let desiredLiveRate = dspPipeline.targetSampleRate(
                        sourceRate: sourceRate,
                        deviceSupportedRates: device.supportedSampleRates,
                        autoSampleRate: profile.autoSampleRate,
                        currentDeviceRate: currentNominalSampleRate(for: device),
                        isDoP: stream.useDoP
                    )
                    let liveBitExact = dspPipeline.isBitExactPassThrough(
                        sourceFormat: stream.format.sampleFormat,
                        sourceRate: sourceRate,
                        outputRate: desiredLiveRate,
                        softwareVolume: liveSwVol,
                        replayGainLinear: liveRG
                    )
                    if abs(Double(desiredLiveRate) - activeHAL.sampleRate) >= 1.0 {
                        let targetFmt: AudioSampleFormat = liveBitExact ? stream.format.sampleFormat : preferredNonBypassFormat
                        halOutput.flushRingBuffer()
                        dspPipeline.reset()
                        if let updatedHAL = try? halOutput.configureAndStart(
                            device: device,
                            profile: profile,
                            targetSampleRate: Double(desiredLiveRate),
                            inputFormat: targetFmt,
                            channels: stream.format.channels,
                            allowIntegerMode: liveBitExact
                        ) {
                            activeHAL = updatedHAL
                            currentHALFormat = updatedHAL.inputFormat
                            skipWriteAfterLiveRateSwitch = true
                        }
                    }
                    signalPath = buildSignalPath(
                        track: activeTrack,
                        format: stream.format,
                        hal: halOutput.activeConfig ?? activeHAL,
                        device: device,
                        profile: profile,
                        bitExactPath: liveBitExact,
                        useDoP: stream.useDoP,
                        isFullPreload: stream.preloadedPCM != nil,
                        softwareVol: liveSwVol
                    )
                }

                // Never write a chunk rendered for the old sample rate/format into a freshly reconfigured HAL ring buffer!
                if skipWriteAfterLiveRateSwitch {
                    continue
                }

                // Read-only tap for VU / FFT meters (zero mutation of output buffer!)
                if meterEngine.isEnabled && processed.frameCount > 0 {
                    meterEngine.ingestReadOnly(
                        data: processed.data,
                        format: processed.format,
                        frameCount: processed.frameCount,
                        channels: stream.format.channels
                    )
                }

                // Write whole aligned frames into lock-free CoreAudio ring buffer
                let alignStride = max(1, stream.format.channels * currentHALFormat.bytesPerSample)
                let alignedTotal = (processed.data.count / alignStride) * alignStride
                var offset = 0
                while offset < alignedTotal && !isCancelled(generation) {
                    stateLock.lock()
                    let interruptWrite = pausedFlag || hardwareRecoveryRequested || deviceSwitchRequested || (seekTargetSeconds != nil)
                    stateLock.unlock()
                    if interruptWrite { break }
                    let slice = (offset == 0 && alignedTotal == processed.data.count)
                        ? processed.data
                        : processed.data.subdata(in: offset..<alignedTotal)
                    let written = halOutput.writePCM(slice)
                    offset += written
                    if offset < alignedTotal {
                        let wNow = CFAbsoluteTimeGetCurrent()
                        if case .rebuildHardware = ioWatchdog.evaluate(
                            now: wNow,
                            ringReadableBytes: halOutput.ringBufferAvailableRead,
                            callbackCount: halOutput.ioProcCallbackCount
                        ) {
                            stateLock.lock()
                            hardwareRecoveryRequested = true
                            stateLock.unlock()
                            break
                        }
                        usleep(5_000)
                    }
                }

                // Compute elapsed time & emit throttled UI progress (~10Hz)
                let elapsed = currentElapsedSeconds(
                    stream: stream,
                    activeRate: activeHAL.sampleRate,
                    halBytesPerSample: currentHALFormat.bytesPerSample
                )
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastUIEmit >= 0.1 {
                    lastUIEmit = now
                    emitStatus(
                        state: .playing,
                        currentTime: elapsed,
                        duration: stream.format.durationSeconds,
                        format: stream.format,
                        signalPath: signalPath,
                        trackId: activeTrack.id,
                        notice: nil,
                        generation: generation
                    )
                }

                // Hybrid Queue Pre-Warm & Async Non-Blocking Gapless Lookahead (works cleanly for short & NAS tracks!)
                let remainingSec = stream.format.durationSeconds - elapsed
                stateLock.lock()
                let upcomingForLookahead = nextGaplessTrack
                stateLock.unlock()

                if let upcoming = upcomingForLookahead {
                    let shouldPrefetchRemote = (remotePrefetchedTrackID != upcoming.id)
                        && stream.format.durationSeconds > 3.0
                        && (remainingSec <= 15.0 || (elapsed / max(1.0, stream.format.durationSeconds)) >= 0.65)
                    if shouldPrefetchRemote {
                        remotePrefetchedTrackID = upcoming.id
                        if upcoming.localFilePath == nil, let factory = upcoming.remoteByteSourceFactory {
                            Task.detached(priority: .utility) {
                                if let src = try? await factory() {
                                    _ = await RemoteStreamCache.shared.prefetchPrefix(source: src, bytes: 1_572_864)
                                }
                            }
                        }
                    }

                    let shouldPreopen = stream.format.durationSeconds > 3.0
                        && (remainingSec <= 10.0 || (elapsed / max(1.0, stream.format.durationSeconds)) >= 0.50)
                    if shouldPreopen {
                        let devSnap = device
                        let profSnap = profile
                        preopenSlot.beginIfNeeded(track: upcoming) { [weak self] in
                            guard let self else { return nil }
                            return try? self.openStreamSync(track: upcoming, device: devSnap, profile: profSnap)
                        }
                    }
                } else {
                    preopenSlot.invalidateIfTargetDiffers(from: nil)
                }
            }

            let finishedTrackId = activeTrack.id
            stream.close()

            if isCancelled(generation) {
                preopenSlot.cancelAndClose()
                return
            }

            // Check if a gapless next track is queued
            stateLock.lock()
            let nextTrack = nextGaplessTrack
            nextGaplessTrack = nil
            if let nextTrack {
                currentTrack = nextTrack
            }
            stateLock.unlock()

            if let nextTrack {
                onTrackFinished?(finishedTrackId, true, nextTrack.id)
                activeTrack = nextTrack
                continue
            } else {
                // Drain remaining ring buffer cleanly before marking stopped
                halOutput.beginIntentionalDrain()
                while halOutput.ringBufferAvailableRead > 0 && !isCancelled(generation) {
                    usleep(15_000)
                }
                if !isCancelled(generation) {
                    halOutput.stopAndRelease()
                    stateLock.lock()
                    _state = .stopped
                    stateLock.unlock()
                    meterEngine.reset()
                    emitStatus(state: .stopped, currentTime: 0, duration: stream.format.durationSeconds, format: stream.format, signalPath: .idle, trackId: finishedTrackId, notice: nil, generation: generation)
                    onTrackFinished?(finishedTrackId, false, nil)
                }
                return
            }
        }
    }

    // MARK: - Stream Opening Helpers

    private func openStreamSync(
        track: PlayableTrackDescriptor,
        device: AudioOutputDevice,
        profile: DeviceAudioProfile
    ) throws -> OpenedStream {
        // 1. Handle Native DSD (.dsf / .dff)
        if track.isDSDFile {
            let byteSource = try resolveByteSourceSync(for: track)
            let sem = DispatchSemaphore(value: 0)
            var dsdResult: Result<DSDDecoder, Error>?
            Task.detached {
                do {
                    let dec = try await DSDDecoder(byteSource: byteSource)
                    dsdResult = .success(dec)
                } catch {
                    dsdResult = .failure(error)
                }
                sem.signal()
            }
            sem.wait()
            let dsd = try dsdResult!.get()

            let dopRate = dsd.header.dopPCMRate
            let canDoP = profile.enableDoP
                && profile.exclusiveHogMode
                && dspPipeline.config.isPureDirectBypass
                && !device.transport.isWireless
                && device.supportedSampleRates.contains(where: { abs($0 - Double(dopRate)) < 1.0 })

            let pcmOutRate = canDoP ? dopRate : max(44100, dsd.header.dsdSampleRate / 32)
            let streamFmt = AudioStreamFormat(
                sampleRate: pcmOutRate,
                channels: dsd.header.channels,
                bitsPerSample: canDoP ? 24 : 32,
                sampleFormat: canDoP ? .dop24 : .f32,
                codecName: dsd.header.container.rawValue.uppercased(),
                durationSeconds: dsd.header.durationSeconds,
                bitrate: Int64(dsd.header.dsdSampleRate * dsd.header.channels),
                isDSD: true,
                dsdMultiplier: dsd.header.dsdMultiplier
            )
            let opened = OpenedStream(track: track, format: streamFmt)
            opened.dsdDecoder = dsd
            opened.useDoP = canDoP
            return opened
        }

        // 2. FFmpeg PCM decoder (Local File or Remote AudioByteSource via Custom AVIOContext)
        var info = PDStreamInfo()
        var errBuf = [CChar](repeating: 0, count: 256)
        let dec: OpaquePointer?
        var avioBridge: RemoteAVIOBridge?
        var avioOpaque: Unmanaged<RemoteAVIOBridge>?

        if let localPath = track.localFilePath {
            dec = pd_decoder_open_file(localPath, &info, &errBuf, errBuf.count)
        } else {
            let byteSource = try resolveByteSourceSync(for: track)
            let bridge = RemoteAVIOBridge(source: byteSource)
            let retained = Unmanaged.passRetained(bridge)
            avioBridge = bridge
            avioOpaque = retained
            dec = pd_decoder_open_custom(
                retained.toOpaque(),
                RemoteAVIOBridge.readCallback,
                RemoteAVIOBridge.seekCallback,
                track.filenameHint,
                &info,
                &errBuf,
                errBuf.count
            )
            if dec == nil {
                retained.release()
                avioOpaque = nil
            }
        }

        guard let validDec = dec else {
            let errMsg = String(cString: errBuf)
            throw AudioSourceError.ioFailed(errMsg.isEmpty ? "FFmpeg 解码器打开失败" : errMsg)
        }

        if track.cueStartFrame > 0 || track.cueEndFrame > 0 {
            pd_decoder_set_frame_window(validDec, track.cueStartFrame, track.cueEndFrame)
        }

        let effectiveDuration: Double
        if track.cueEndFrame > track.cueStartFrame && info.sample_rate > 0 {
            effectiveDuration = Double(track.cueEndFrame - track.cueStartFrame) / Double(info.sample_rate)
        } else if track.cueStartFrame > 0 && info.sample_rate > 0 {
            effectiveDuration = max(0, info.duration_seconds - Double(track.cueStartFrame) / Double(info.sample_rate))
        } else {
            effectiveDuration = info.duration_seconds
        }

        let sampleFmt: AudioSampleFormat
        switch info.sample_format {
        case PD_SAMPLE_S16: sampleFmt = .s16
        case PD_SAMPLE_S32: sampleFmt = .s32
        default: sampleFmt = .f32
        }

        let codecStr = withUnsafePointer(to: info.codec_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
        }

        let streamFmt = AudioStreamFormat(
            sampleRate: Int(info.sample_rate),
            channels: Int(info.channels),
            bitsPerSample: Int(info.bits_per_sample),
            sampleFormat: sampleFmt,
            codecName: codecStr.isEmpty ? "PCM" : codecStr,
            durationSeconds: effectiveDuration,
            bitrate: info.bitrate,
            isDSD: false,
            dsdMultiplier: 0
        )

        let opened = OpenedStream(track: track, format: streamFmt)
        opened.ffmpegDecoder = validDec
        opened.avioBridge = avioBridge
        opened.avioOpaque = avioOpaque
        return opened
    }

    private func resolveByteSourceSync(for track: PlayableTrackDescriptor) throws -> AudioByteSource {
        if let localPath = track.localFilePath {
            return try LocalFileByteSource(path: localPath)
        }
        guard let factory = track.remoteByteSourceFactory else {
            throw AudioSourceError.notFound("缺少音频源")
        }
        let sem = DispatchSemaphore(value: 0)
        var result: Result<AudioByteSource, Error>?
        Task.detached {
            do {
                let src = try await factory()
                result = .success(src)
            } catch {
                result = .failure(error)
            }
            sem.signal()
        }
        // Offline NAS hosts fast-fail in <= 1.5s via TCP reachability pre-check inside NetFSMountSource;
        // allow up to 6.0s here so cold SMB/NFS first-time mounts (~1.5-3.0s) are not falsely declared offline!
        let waitRes = sem.wait(timeout: .now() + 6.0)
        if waitRes == .timedOut {
            throw AudioSourceError.unreachableOffline("\(track.sourceOriginLabel) 当前离线，已自动跳过")
        }
        guard let finalRes = result else {
            throw AudioSourceError.unreachableOffline("\(track.sourceOriginLabel) 无法连接")
        }
        return try finalRes.get()
    }

    private func preloadEntirePCM(decoder: OpaquePointer, format: AudioStreamFormat, generation: UInt64) -> Data? {
        let chunkFrames = 8192
        let stride = format.channels * format.sampleFormat.bytesPerSample
        var temp = Data(count: chunkFrames * stride)
        var full = Data()
        while !isCancelled(generation) {
            let n = temp.withUnsafeMutableBytes { raw -> Int32 in
                guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return pd_decoder_read_frames(decoder, ptr, Int32(chunkFrames))
            }
            if n <= 0 { break }
            full.append(temp.prefix(Int(n) * stride))
        }
        return full.isEmpty ? nil : full
    }

    private func performSeek(stream: OpenedStream, seconds: Double) {
        if let preloaded = stream.preloadedPCM {
            let frameStride = stream.format.channels * stream.format.sampleFormat.bytesPerSample
            let targetFrame = Int(seconds * Double(stream.format.sampleRate))
            let bytePos = max(0, min(preloaded.count, targetFrame * frameStride))
            stream.preloadCursorBytes = (bytePos / frameStride) * frameStride
        } else if let dsd = stream.dsdDecoder {
            dsd.seek(toSeconds: seconds)
        } else if let dec = stream.ffmpegDecoder {
            let targetFrame = Int64(seconds * Double(stream.format.sampleRate))
            _ = pd_decoder_seek_frame(dec, targetFrame)
        }
    }

    private func currentElapsedSeconds(stream: OpenedStream, activeRate: Double, halBytesPerSample: Int) -> Double {
        let bufferedSeconds = Double(halOutput.ringBufferAvailableRead)
            / Double(max(1, Int(activeRate) * stream.format.channels * max(1, halBytesPerSample)))
        let rawSeconds: Double
        if stream.preloadedPCM != nil {
            let stride = max(1, stream.format.channels * stream.format.sampleFormat.bytesPerSample)
            rawSeconds = Double(stream.preloadCursorBytes / stride) / Double(max(1, stream.format.sampleRate))
        } else if let dsd = stream.dsdDecoder {
            rawSeconds = dsd.currentSeconds
        } else if let dec = stream.ffmpegDecoder {
            rawSeconds = Double(pd_decoder_current_frame(dec)) / Double(max(1, stream.format.sampleRate))
        } else {
            rawSeconds = 0
        }
        return max(0, min(stream.format.durationSeconds, rawSeconds - bufferedSeconds))
    }

    private func buildSignalPath(
        track: PlayableTrackDescriptor,
        format: AudioStreamFormat,
        hal: CoreAudioHALOutput.ActiveOutputConfig,
        device: AudioOutputDevice,
        profile: DeviceAudioProfile,
        bitExactPath: Bool,
        useDoP: Bool,
        isFullPreload: Bool,
        softwareVol: Float
    ) -> SignalPathSnapshot {
        let rateMatched = abs(Double(format.sampleRate) - hal.sampleRate) < 1.0
        let isTrueBitPerfect = bitExactPath && rateMatched && !device.transport.isWireless && (hal.isHogActive || !profile.exclusiveHogMode)

        let purity: SignalPathPurity
        if isTrueBitPerfect && (hal.isHogActive || hal.isIntegerActive || useDoP) {
            purity = .bitPerfect
        } else if rateMatched && bitExactPath && !device.transport.isWireless {
            purity = .highQuality
        } else {
            purity = .resampled
        }

        var steps: [SignalPathStep] = [
            SignalPathStep(
                id: "source",
                title: "音源输入 · \(track.sourceOriginLabel)",
                detail: format.displayBadge,
                purity: .bitPerfect
            ),
            SignalPathStep(
                id: "buffer",
                title: isFullPreload ? "整轨内存预加载" : "流式缓冲",
                detail: isFullPreload ? "音频已预加载至内存" : "环形缓冲 + 曲间无缝预读",
                purity: .bitPerfect
            )
        ]

        if useDoP {
            steps.append(SignalPathStep(
                id: "dop",
                title: "DoP 原生 DSD 装帧",
                detail: "0x05/0xFA 标记直通 @ \(Int(hal.sampleRate / 1000))kHz / 24-bit",
                purity: .bitPerfect
            ))
        } else if bitExactPath {
            steps.append(SignalPathStep(
                id: "dsp",
                title: "直通模式 (Bypass)",
                detail: "原始 PCM 数据直接输出",
                purity: .bitPerfect
            ))
        } else {
            var dspParts: [String] = []
            let cfg = dspPipeline.config
            dspParts.append(cfg.processingPrecision.shortTag)
            if !cfg.isPureDirectBypass && cfg.headphoneEQEnabled, let hp = cfg.headphoneProfile, cfg.headphoneStrength > 0.001 {
                let pct = Int((cfg.headphoneStrength * 100.0).rounded())
                dspParts.append("耳机校准 \(hp.displayName) (\(pct)%)")
            }
            if !cfg.isPureDirectBypass && cfg.peqEnabled { dspParts.append("10段 EQ") }
            if !cfg.isPureDirectBypass && cfg.replayGainMode != .off { dspParts.append("ReplayGain") }
            if abs(cfg.channelBalance) >= 0.0001 {
                let pct = Int((abs(cfg.channelBalance) * 100.0).rounded())
                let side = cfg.channelBalance < 0 ? "L" : "R"
                dspParts.append("声道平衡 \(side)\(pct)%")
            }
            if !rateMatched {
                let phase = cfg.soxrMinimumPhase ? "最小相位" : "线性相位"
                dspParts.append("libsoxr \(cfg.resamplerQuality.shortTag) (\(phase)) -> \(Int(hal.sampleRate))Hz")
            }
            if abs(softwareVol - 1.0) > 0.001 { dspParts.append("软件音量 \(Int(softwareVol * 100))%") }
            if !hal.physicalIsFloat && hal.physicalBitsPerChannel == 16 && cfg.ditherMode == .autoTPDF {
                dspParts.append("TPDF 抖动")
            }
            steps.append(SignalPathStep(
                id: "dsp",
                title: "DSP / 重采样处理",
                detail: dspParts.joined(separator: " · "),
                purity: .resampled
            ))
        }

        let outModeDetail: String
        if device.transport.isWireless {
            outModeDetail = "\(device.transport.rawValue) · 系统平滑回退模式"
        } else {
            var flags: [String] = []
            if hal.isHogActive { flags.append("Hog 独占") }
            if hal.isIntegerActive { flags.append("Integer 整数模式") }
            flags.append("\(hal.physicalBitsPerChannel)-bit / \(String(format: "%.1f", hal.sampleRate / 1000.0))kHz")
            outModeDetail = flags.joined(separator: " · ")
        }

        steps.append(SignalPathStep(
            id: "output",
            title: "CoreAudio HAL · \(device.name)",
            detail: outModeDetail,
            purity: purity
        ))

        return SignalPathSnapshot(
            purity: purity,
            deviceName: device.name,
            deviceTransport: device.transport,
            sourceRate: format.sampleRate,
            outputRate: Int(hal.sampleRate),
            sourceBits: format.bitsPerSample,
            isHogActive: hal.isHogActive,
            isIntegerActive: hal.isIntegerActive,
            isDoPActive: useDoP,
            isDSPActive: !bitExactPath,
            isFullMemoryPreload: isFullPreload,
            steps: steps
        )
    }

    private func emitStatus(
        state: PlaybackState,
        currentTime: Double,
        duration: Double,
        format: AudioStreamFormat?,
        signalPath: SignalPathSnapshot,
        trackId: String?,
        notice: String?,
        generation: UInt64 = 0
    ) {
        if generation > 0 {
            stateLock.lock()
            let currentGen = playbackGeneration
            stateLock.unlock()
            if generation != currentGen { return }
        }
        onStatusUpdate?(StatusUpdate(
            state: state,
            currentTime: currentTime,
            duration: duration,
            streamFormat: format,
            signalPath: signalPath,
            trackId: trackId,
            statusNotice: notice,
            generation: generation
        ))
    }

    private func emitStatusUpdateOnlyState(_ state: PlaybackState, trackId: String?, generation: UInt64 = 0) {
        onStatusUpdate?(StatusUpdate(
            state: state,
            currentTime: -1,
            duration: -1,
            streamFormat: nil,
            signalPath: .idle,
            trackId: trackId,
            statusNotice: nil,
            generation: generation
        ))
    }

    private func emitNotice(_ notice: String) {
        stateLock.lock()
        let st = _state
        let tid = currentTrack?.id
        let gen = playbackGeneration
        stateLock.unlock()
        onStatusUpdate?(StatusUpdate(
            state: st,
            currentTime: -1,
            duration: -1,
            streamFormat: nil,
            signalPath: .idle,
            trackId: tid,
            statusNotice: notice,
            generation: gen
        ))
    }
}
