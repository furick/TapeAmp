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
    private var _crossfadeConfig: CrossfadeConfiguration = CrossfadeConfiguration()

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
    /// Fired strictly off the real-time audio thread whenever a natural track transition completes/aborts/skips crossfade.
    public var onTransitionDiagnostics: (@Sendable (CrossfadeTransitionDiagnostics) -> Void)?
    /// When `true` (default) and Crossfade is enabled, persists each natural transition diagnostic record asynchronously
    /// as JSONL under `~/Library/Logs/TapeAmp/crossfade_transitions.jsonl` (never on CoreAudio RT threads).
    public var persistTransitionDiagnosticsToLog: Bool = true

    private var _recentTransitionDiagnostics: [CrossfadeTransitionDiagnostics] = []
    public var recentTransitionDiagnostics: [CrossfadeTransitionDiagnostics] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _recentTransitionDiagnostics
    }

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

    public var crossfadeConfig: CrossfadeConfiguration {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _crossfadeConfig
    }

    public func updateCrossfadeConfig(_ config: CrossfadeConfiguration) {
        stateLock.lock()
        _crossfadeConfig = config
        stateLock.unlock()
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

    /// Enables silent virtual HAL capture for automated end-to-end audio verification (zero physical audio output).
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

    private func recordTransitionDiagnostics(_ diag: CrossfadeTransitionDiagnostics, persistIfEnabled: Bool) {
        stateLock.lock()
        _recentTransitionDiagnostics.append(diag)
        if _recentTransitionDiagnostics.count > 20 {
            _recentTransitionDiagnostics.removeFirst(_recentTransitionDiagnostics.count - 20)
        }
        let shouldPersist = persistIfEnabled && persistTransitionDiagnosticsToLog
        stateLock.unlock()

        onTransitionDiagnostics?(diag)
        if shouldPersist {
            CrossfadeDiagnosticsLogger.shared.appendAsync(diag)
        }
    }

    // MARK: - Playback Transport

    public func play(track: PlayableTrackDescriptor, startAtSeconds: Double = 0) {
        stateLock.lock()
        let wasActivelyPlaying = (_state == .playing)
        let activeTransitionMode = _crossfadeConfig.mode
        let shouldManualFadeOut = wasActivelyPlaying
            && activeTransitionMode == .fadeOutIn
            && halOutput.isHardwareRunning
        let alreadyFadingOut = halOutput.isManualFadeOutActive
        let manualFadeInSec: Double = (activeTransitionMode == .fadeOutIn && (shouldManualFadeOut || alreadyFadingOut))
            ? CrossfadeConfiguration.manualSkipFadeInSeconds
            : 0.0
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

        if shouldManualFadeOut {
            // 0ms-latency raised-cosine fade-out inside CoreAudio IOProc while the new track opens in parallel!
            _ = halOutput.beginManualFadeOut(durationSeconds: CrossfadeConfiguration.manualSkipFadeOutSeconds)
        } else if !alreadyFadingOut {
            halOutput.clearManualFadeOut()
            halOutput.flushRingBuffer()
        }
        meterEngine.reset()

        emitStatus(state: .buffering, currentTime: startAtSeconds, duration: 0, format: nil, signalPath: .idle, trackId: track.id, notice: nil, generation: gen)

        let thread = Thread { [weak self] in
            self?.runDecodeLoop(initialTrack: track, generation: gen, manualFadeInSeconds: manualFadeInSec)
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

        halOutput.clearManualFadeOut()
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

        halOutput.clearManualFadeOut()
        halOutput.stopAndRelease()
        halOutput.flushRingBuffer()
        meterEngine.reset()
        emitStatus(state: .stopped, currentTime: 0, duration: 0, format: nil, signalPath: .idle, trackId: nil, notice: nil, generation: gen)
    }

    // MARK: - Decode & Feeder Loop (Dedicated High-Priority Thread)

    private final class OpenedStream: @unchecked Sendable {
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

    /// Lock-guarded async pre-open slot so slow NAS/cloud next-track opens never stall active audio decoding.
    private final class PreopenSlot: @unchecked Sendable {
        private let lock = NSLock()
        private var targetTrackID: String?
        private var inFlight: Bool = false
        private var openedStream: OpenedStream?
        private var cancelled: Bool = false
        private var beginTimestamp: Double = 0
        private var readyTimestamp: Double?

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
            beginTimestamp = CFAbsoluteTimeGetCurrent()
            readyTimestamp = nil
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
                self.readyTimestamp = (result != nil) ? CFAbsoluteTimeGetCurrent() : nil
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
            beginTimestamp = 0
            readyTimestamp = nil
            lock.unlock()
            stale?.close()
        }

        func peekReadyMetadata(matching trackID: String) -> (format: AudioStreamFormat, useDoP: Bool)? {
            lock.lock()
            defer { lock.unlock() }
            guard let s = openedStream, s.track.id == trackID else { return nil }
            return (s.format, s.useDoP)
        }

        func currentTiming(matching trackID: String) -> (wasStarted: Bool, openDurationSec: Double?, readyTimestamp: Double?) {
            lock.lock()
            defer { lock.unlock() }
            guard targetTrackID == trackID else { return (false, nil, nil) }
            let openDur = readyTimestamp.map { max(0.0, $0 - beginTimestamp) }
            return (true, openDur, readyTimestamp)
        }

        func takeIfMatching(_ trackID: String) -> OpenedStream? {
            takeWithTimingIfMatching(trackID)?.stream
        }

        func takeWithTimingIfMatching(_ trackID: String) -> (stream: OpenedStream, openDurationSec: Double?, readyTimestamp: Double?)? {
            lock.lock()
            guard let s = openedStream, s.track.id == trackID else {
                lock.unlock()
                return nil
            }
            let openDur = readyTimestamp.map { max(0.0, $0 - beginTimestamp) }
            let rTs = readyTimestamp
            openedStream = nil
            targetTrackID = nil
            inFlight = false
            beginTimestamp = 0
            readyTimestamp = nil
            lock.unlock()
            return (s, openDur, rTs)
        }

        func cancelAndClose() {
            lock.lock()
            cancelled = true
            let stale = openedStream
            openedStream = nil
            targetTrackID = nil
            inFlight = false
            beginTimestamp = 0
            readyTimestamp = nil
            lock.unlock()
            stale?.close()
        }
    }

    /// Ephemeral local-window state alive strictly during an active automatic crossfade overlap.
    private final class ActiveCrossfadeSession {
        let outgoingTrack: PlayableTrackDescriptor
        let outgoingSampleRate: Int
        let incomingStream: OpenedStream
        let plannedFadeSeconds: Double
        let scheduledFadeSeconds: Double
        let decodedRemainingAAtStart: Double
        let preopenReadyTime: Double?
        let preopenLeadTimeSec: Double?
        let ringUnderrunAtStart: UInt64
        let mixer: CrossfadeMixer
        let incomingFIFO: DoublePCMFIFO
        let secondaryDSP: DSPPipeline
        var incomingDecodeBuf: Data
        var incomingPopBuf: [Double] = []
        var outgoingEOF: Bool = false
        var incomingEOF: Bool = false
        var flushedSecondaryResampler: Bool = false
        var incomingFIFODepletionCount: Int = 0
        let outputChannels: Int

        init(
            outgoingTrack: PlayableTrackDescriptor,
            outgoingSampleRate: Int,
            incomingStream: OpenedStream,
            plannedFadeSeconds: Double,
            scheduledFadeSeconds: Double,
            decodedRemainingAAtStart: Double,
            preopenReadyTime: Double?,
            preopenLeadTimeSec: Double?,
            ringUnderrunAtStart: UInt64,
            totalFadeFrames: Int,
            outputChannels: Int,
            outputFormat: AudioSampleFormat,
            dspConfig: DSPConfiguration
        ) {
            self.outgoingTrack = outgoingTrack
            self.outgoingSampleRate = outgoingSampleRate
            self.incomingStream = incomingStream
            self.plannedFadeSeconds = plannedFadeSeconds
            self.scheduledFadeSeconds = scheduledFadeSeconds
            self.decodedRemainingAAtStart = decodedRemainingAAtStart
            self.preopenReadyTime = preopenReadyTime
            self.preopenLeadTimeSec = preopenLeadTimeSec
            self.ringUnderrunAtStart = ringUnderrunAtStart
            self.outputChannels = max(1, outputChannels)
            self.mixer = CrossfadeMixer(
                totalFadeFrames: totalFadeFrames,
                channels: self.outputChannels,
                outputFormat: outputFormat,
                ditherMode: dspConfig.ditherMode
            )
            self.incomingFIFO = DoublePCMFIFO(channels: self.outputChannels)
            self.secondaryDSP = DSPPipeline(config: dspConfig)
            let inStride = max(1, incomingStream.format.channels * incomingStream.format.sampleFormat.bytesPerSample)
            self.incomingDecodeBuf = Data(count: 2048 * inStride)
        }
    }

    private struct SequentialFadeOutSummary {
        let outgoingTrack: PlayableTrackDescriptor
        let outgoingSampleRate: Int
        let incomingTrack: PlayableTrackDescriptor
        let incomingSampleRate: Int
        let plannedFadeOutSec: Double
        let plannedFadeInSec: Double
        let scheduledFadeOutSec: Double
        let decodedRemainingAAtStart: Double
        let preopenReadyTime: Double?
        let preopenLeadTimeSec: Double?
        let ringUnderrunAtStart: UInt64
        let fadeOutTotalFrames: Int
        let fadeOutProcessedFrames: Int
        let outgoingEarlyEOF: Bool
        let outgoingPeak: Double
        let outgoingRMS: Double
        let fadeOutOutputPeak: Double
        let fadeOutOutputSumSq: Double
        let fadeOutOutputSamples: Int
        let fadeOutActualSec: Double
    }

    private final class ActiveSequentialFadeOutSession {
        let outgoingTrack: PlayableTrackDescriptor
        let outgoingSampleRate: Int
        let incomingTrack: PlayableTrackDescriptor
        let incomingSampleRate: Int
        let plannedFadeOutSec: Double
        let plannedFadeInSec: Double
        let scheduledFadeOutSec: Double
        let decodedRemainingAAtStart: Double
        let preopenReadyTime: Double?
        let preopenLeadTimeSec: Double?
        let ringUnderrunAtStart: UInt64
        let processor: SequentialFadeProcessor
        var outgoingEarlyEOF: Bool = false

        init(
            outgoingTrack: PlayableTrackDescriptor,
            outgoingSampleRate: Int,
            incomingTrack: PlayableTrackDescriptor,
            incomingSampleRate: Int,
            plannedFadeOutSec: Double,
            plannedFadeInSec: Double,
            scheduledFadeOutSec: Double,
            decodedRemainingAAtStart: Double,
            preopenReadyTime: Double?,
            preopenLeadTimeSec: Double?,
            ringUnderrunAtStart: UInt64,
            processor: SequentialFadeProcessor
        ) {
            self.outgoingTrack = outgoingTrack
            self.outgoingSampleRate = outgoingSampleRate
            self.incomingTrack = incomingTrack
            self.incomingSampleRate = incomingSampleRate
            self.plannedFadeOutSec = plannedFadeOutSec
            self.plannedFadeInSec = plannedFadeInSec
            self.scheduledFadeOutSec = scheduledFadeOutSec
            self.decodedRemainingAAtStart = decodedRemainingAAtStart
            self.preopenReadyTime = preopenReadyTime
            self.preopenLeadTimeSec = preopenLeadTimeSec
            self.ringUnderrunAtStart = ringUnderrunAtStart
            self.processor = processor
        }
    }

    private struct PendingSequentialFadeIn {
        let fadeInSeconds: Double
        let naturalSummary: SequentialFadeOutSummary?
    }

    private final class ActiveSequentialFadeInSession {
        let fadeInSeconds: Double
        let processor: SequentialFadeProcessor
        let naturalSummary: SequentialFadeOutSummary?

        init(fadeInSeconds: Double, processor: SequentialFadeProcessor, naturalSummary: SequentialFadeOutSummary?) {
            self.fadeInSeconds = fadeInSeconds
            self.processor = processor
            self.naturalSummary = naturalSummary
        }
    }

    private func isCancelled(_ generation: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopRequested || playbackGeneration != generation
    }

    private func runDecodeLoop(
        initialTrack: PlayableTrackDescriptor,
        generation: UInt64,
        manualFadeInSeconds: Double = 0.0
    ) {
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
        var adoptedActiveStream: OpenedStream? = nil
        var pendingSequentialFadeIn: PendingSequentialFadeIn? = manualFadeInSeconds > 0
            ? PendingSequentialFadeIn(fadeInSeconds: manualFadeInSeconds, naturalSummary: nil)
            : nil
        var previousStreamInputChannels: Int = 0
        var isFirstTrackInGeneration = true
        defer {
            preopenSlot.cancelAndClose()
            adoptedActiveStream?.close()
        }

        while !isCancelled(generation) {
            guard var device = resolveOutputDevice() else {
                preopenedInitial?.close()
                preopenSlot.cancelAndClose()
                adoptedActiveStream?.close()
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

            // Open stream (or adopt pre-opened initial / gapless / crossfade-promoted stream!)
            let stream: OpenedStream
            var wasAdoptedFromCrossfade = false
            if let adopted = adoptedActiveStream {
                stream = adopted
                adoptedActiveStream = nil
                wasAdoptedFromCrossfade = true
            } else if let initial = preopenedInitial {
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

            // Explicit user track switch: if a manual-skip RT fade-out ramp is active, wait cleanly for it
            // to reach 0.0 silence (<= ~280ms, overlapped with stream opening above!) before flushing & starting.
            let isContinuingInGeneration = !isFirstTrackInGeneration
            if isFirstTrackInGeneration {
                isFirstTrackInGeneration = false
                if halOutput.isManualFadeOutActive {
                    let waitStart = CFAbsoluteTimeGetCurrent()
                    while !halOutput.isManualFadeOutComplete
                        && !isCancelled(generation)
                        && (CFAbsoluteTimeGetCurrent() - waitStart) < 0.45 {
                        usleep(4_000)
                    }
                    halOutput.clearManualFadeOut()
                }
                if isCancelled(generation) {
                    stream.close()
                    return
                }
                halOutput.flushRingBuffer()
                dspPipeline.reset()
            } else if wasAdoptedFromCrossfade {
                // Cleanly reset outgoing filter state so Track B enters fresh Pure Direct / DSP state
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

            // Configure & start CoreAudio HAL (reuse active IOProc for gapless/crossfade ONLY after verifying hardware is genuinely running!)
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
                // When continuing from a previous track (gapless or crossfade) into a different native sample rate
                // or bit-depth/format/channel count (e.g., 44.1kHz .s16 -> 192kHz->96kHz .f64), let the short ~0.25s
                // tail of the outgoing track finish draining cleanly before `configureAndStart` resets the ring buffer
                // and switches CoreAudio HAL format (eliminating both clipped endings and cross-format blast!).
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

            // Optional opt-in Full-Track Memory Preload (only if user explicitly toggled ON, not mid-stream from crossfade, and track <= 250MB PCM)
            if wantPreload && !wasAdoptedFromCrossfade && !stream.format.isDSD, let dec = stream.ffmpegDecoder {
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
            let initialEmitTime: Double
            if let explicitSeek = seekTargetSeconds {
                initialEmitTime = explicitSeek
            } else if wasAdoptedFromCrossfade {
                initialEmitTime = currentElapsedSeconds(
                    stream: stream,
                    activeRate: activeHAL.sampleRate,
                    halBytesPerSample: activeHAL.inputFormat.bytesPerSample
                )
            } else {
                initialEmitTime = 0
            }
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
            var completedViaCrossfade = false
            var activeCrossfade: ActiveCrossfadeSession? = nil
            var activeSequentialFadeOut: ActiveSequentialFadeOutSession? = nil
            var activeSequentialFadeIn: ActiveSequentialFadeInSession? = nil
            var remotePrefetchedTrackID: String? = nil
            var currentHALFormat = activeHAL.inputFormat
            if let pendingIn = pendingSequentialFadeIn {
                pendingSequentialFadeIn = nil
                if !stream.useDoP && pendingIn.fadeInSeconds > 0.01 {
                    let fadeInFrames = max(1, Int((pendingIn.fadeInSeconds * activeHAL.sampleRate).rounded()))
                    let proc = SequentialFadeProcessor(
                        direction: .fadeIn,
                        totalFrames: fadeInFrames,
                        channels: stream.format.channels,
                        outputFormat: currentHALFormat,
                        ditherMode: dspPipeline.config.ditherMode
                    )
                    activeSequentialFadeIn = ActiveSequentialFadeInSession(
                        fadeInSeconds: pendingIn.fadeInSeconds,
                        processor: proc,
                        naturalSummary: pendingIn.naturalSummary
                    )
                }
            }
            var skipDiagTrackID: String? = nil
            var skipDiagReason: String? = nil
            var skipDiagRemainingA: Double = 0
            var skipDiagIncomingRate: Int = 0
            var skipDiagUnderrunAtMark: UInt64? = nil
            var tailWindowUnderrunMark: UInt64? = nil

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
                let liveCrossfadeCfg = _crossfadeConfig
                stateLock.unlock()

                // If a manual seek, device switch, or hardware recovery happens mid-crossfade,
                // immediately abort the fading-out track and promote the incoming track cleanly.
                if let cf = activeCrossfade, (pendingSeek != nil || wantRecovery || wantDeviceSwitch) {
                    let abortStats = cf.mixer.levelStats
                    let abortDiag = CrossfadeTransitionDiagnostics(
                        outgoingTrackID: cf.outgoingTrack.id,
                        outgoingTitle: cf.outgoingTrack.title,
                        incomingTrackID: cf.incomingStream.track.id,
                        incomingTitle: cf.incomingStream.track.title,
                        outgoingSampleRate: cf.outgoingSampleRate,
                        incomingSampleRate: cf.incomingStream.format.sampleRate,
                        activeHALSampleRate: activeHAL.sampleRate,
                        activeHALFormat: "\(currentHALFormat)",
                        outcome: "aborted",
                        crossfadeSkipReason: "interruptedBySeekOrDeviceChange",
                        plannedFadeSec: cf.plannedFadeSeconds,
                        scheduledFadeSec: cf.scheduledFadeSeconds,
                        actualFadeSec: Double(cf.mixer.framesMixed) / max(1.0, activeHAL.sampleRate),
                        decodedRemainingA: cf.decodedRemainingAAtStart,
                        preopenReadyTime: cf.preopenReadyTime,
                        preopenLeadTimeSec: cf.preopenLeadTimeSec,
                        totalFadeFrames: cf.mixer.totalFadeFrames,
                        actualFramesMixed: cf.mixer.framesMixed,
                        outgoingEarlyEOF: cf.outgoingEOF,
                        incomingFIFODepletionCount: cf.incomingFIFODepletionCount,
                        ringBufferUnderrunCount: halOutput.ioProcUnderrunCount &- cf.ringUnderrunAtStart,
                        outgoingPeak: abortStats.outgoingPeak,
                        outgoingRMS: abortStats.outgoingRMS,
                        incomingPeak: abortStats.incomingPeak,
                        incomingRMS: abortStats.incomingRMS,
                        mixedPeak: abortStats.mixedPeak,
                        mixedRMS: abortStats.mixedRMS
                    )
                    recordTransitionDiagnostics(abortDiag, persistIfEnabled: liveCrossfadeCfg.enabled)
                    cf.incomingFIFO.clear()
                    adoptedActiveStream = cf.incomingStream
                    activeTrack = cf.incomingStream.track
                    activeCrossfade = nil
                    completedViaCrossfade = true
                    stateLock.lock()
                    if let targetSec = pendingSeek {
                        seekTargetSeconds = targetSec
                    }
                    if wantDeviceSwitch { deviceSwitchRequested = true }
                    if wantRecovery { hardwareRecoveryRequested = true }
                    stateLock.unlock()
                    if pendingSeek != nil {
                        halOutput.flushRingBuffer()
                    }
                    break
                }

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
                    activeSequentialFadeIn = nil
                    activeSequentialFadeOut = nil
                    tailWindowUnderrunMark = nil
                    skipDiagTrackID = nil
                    skipDiagReason = nil
                    skipDiagUnderrunAtMark = nil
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
                    if let cf = activeCrossfade {
                        cf.incomingFIFO.clear()
                        adoptedActiveStream = cf.incomingStream
                        activeTrack = cf.incomingStream.track
                        activeCrossfade = nil
                        completedViaCrossfade = true
                        stateLock.lock()
                        hardwareRecoveryRequested = true
                        stateLock.unlock()
                        break
                    }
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

                // Helper to write whole aligned frames into lock-free ring buffer with stall watchdog.
                func writeToRingBuffer(_ bytes: Data) {
                    let alignStride = max(1, stream.format.channels * currentHALFormat.bytesPerSample)
                    let alignedTotal = (bytes.count / alignStride) * alignStride
                    guard alignedTotal > 0 else { return }
                    var offset = 0
                    while offset < alignedTotal && !isCancelled(generation) {
                        stateLock.lock()
                        let interruptWrite = pausedFlag || hardwareRecoveryRequested || deviceSwitchRequested || (seekTargetSeconds != nil)
                        stateLock.unlock()
                        if interruptWrite { break }
                        let slice = (offset == 0 && alignedTotal == bytes.count)
                            ? bytes
                            : bytes.subdata(in: offset..<alignedTotal)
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
                }

                // Check if it's time to enter automatic local-window crossfade (zero HAL stop, zero click!)
                if activeCrossfade == nil && liveCrossfadeCfg.mode == .crossfade && !stream.useDoP {
                    let decodedRemainingA = max(0, stream.format.durationSeconds - rawDecodedSeconds(stream: stream))
                    if decodedRemainingA <= liveCrossfadeCfg.clampedDuration
                        && decodedRemainingA >= CrossfadePlanner.minimumEffectiveFadeSeconds {
                        stateLock.lock()
                        let upcoming = nextGaplessTrack
                        stateLock.unlock()
                        if let upcoming,
                           let preMeta = preopenSlot.peekReadyMetadata(matching: upcoming.id) {
                            let incomingTargetRate = dspPipeline.targetSampleRate(
                                sourceRate: preMeta.format.sampleRate,
                                deviceSupportedRates: device.supportedSampleRates,
                                autoSampleRate: profile.autoSampleRate,
                                currentDeviceRate: currentNominalSampleRate(for: device),
                                isDoP: preMeta.useDoP
                            )
                            let incomingSwVol: Float = useHardwareOrFixedVol ? 1.0 : liveVol
                            let incomingRG = dspPipeline.computeReplayGainLinear(
                                trackDB: upcoming.replayGainTrackDB,
                                albumDB: upcoming.replayGainAlbumDB,
                                peak: upcoming.replayGainPeak
                            )
                            let incomingBitExact = dspPipeline.isBitExactPassThrough(
                                sourceFormat: preMeta.format.sampleFormat,
                                sourceRate: preMeta.format.sampleRate,
                                outputRate: incomingTargetRate,
                                softwareVolume: incomingSwVol,
                                replayGainLinear: incomingRG
                            )
                            let liveDSPCfgForPlan = dspPipeline.config
                            let incomingNonBypassFmt: AudioSampleFormat = (!activeHAL.physicalIsFloat && activeHAL.physicalBitsPerChannel == 16)
                                ? .s16
                                : (liveDSPCfgForPlan.processingPrecision == .float64 ? .f64 : .f32)
                            let incomingOutputFmt: AudioSampleFormat = incomingBitExact ? preMeta.format.sampleFormat : incomingNonBypassFmt
                            let requiresHALSwitch = abs(Double(incomingTargetRate) - activeHAL.sampleRate) >= 1.0
                                || incomingOutputFmt != currentHALFormat
                                || preMeta.format.channels != stream.format.channels

                            let decision = CrossfadePlanner.evaluate(
                                config: liveCrossfadeCfg,
                                outgoingTrack: activeTrack,
                                incomingTrack: upcoming,
                                outgoingDuration: stream.format.durationSeconds,
                                incomingDuration: preMeta.format.durationSeconds,
                                outgoingUsesDoP: stream.useDoP,
                                incomingUsesDoP: preMeta.useDoP,
                                outgoingChannels: stream.format.channels,
                                incomingChannels: preMeta.format.channels,
                                requiresHALReconfigureAfterFade: requiresHALSwitch
                            )
                            if case .gapless(let skipReason) = decision {
                                if skipDiagTrackID != upcoming.id {
                                    skipDiagTrackID = upcoming.id
                                    skipDiagReason = skipReason.rawValue
                                    skipDiagRemainingA = decodedRemainingA
                                    skipDiagIncomingRate = preMeta.format.sampleRate
                                    skipDiagUnderrunAtMark = halOutput.ioProcUnderrunCount
                                }
                            }
                            if let plannedFade = decision.activeDurationSeconds,
                               decodedRemainingA <= plannedFade,
                               let taken = preopenSlot.takeWithTimingIfMatching(upcoming.id) {
                                let incomingStream = taken.stream
                                let entryTime = CFAbsoluteTimeGetCurrent()
                                let leadTime = taken.readyTimestamp.map { max(0.0, entryTime - $0) }
                                let actualFadeSec = min(plannedFade, decodedRemainingA)
                                let totalFadeFrames = max(1, Int((actualFadeSec * activeHAL.sampleRate).rounded()))
                                let session = ActiveCrossfadeSession(
                                    outgoingTrack: activeTrack,
                                    outgoingSampleRate: stream.format.sampleRate,
                                    incomingStream: incomingStream,
                                    plannedFadeSeconds: plannedFade,
                                    scheduledFadeSeconds: actualFadeSec,
                                    decodedRemainingAAtStart: decodedRemainingA,
                                    preopenReadyTime: taken.openDurationSec,
                                    preopenLeadTimeSec: leadTime,
                                    ringUnderrunAtStart: halOutput.ioProcUnderrunCount,
                                    totalFadeFrames: totalFadeFrames,
                                    outputChannels: stream.format.channels,
                                    outputFormat: currentHALFormat,
                                    dspConfig: dspPipeline.config
                                )
                                activeCrossfade = session

                                // Switch UI to incoming track right at crossfade start (Apple Music / Spotify feel!)
                                let finishedTrackId = activeTrack.id
                                stateLock.lock()
                                currentTrack = incomingStream.track
                                nextGaplessTrack = nil
                                stateLock.unlock()
                                onTrackFinished?(finishedTrackId, true, incomingStream.track.id)

                                let cfSignalPath = buildSignalPath(
                                    track: incomingStream.track,
                                    format: incomingStream.format,
                                    hal: halOutput.activeConfig ?? activeHAL,
                                    device: device,
                                    profile: profile,
                                    bitExactPath: false,
                                    useDoP: false,
                                    isFullPreload: false,
                                    softwareVol: useHardwareOrFixedVol ? 1.0 : liveVol,
                                    activeCrossfadeDuration: actualFadeSec
                                )
                                signalPath = cfSignalPath
                                lastUIEmit = CFAbsoluteTimeGetCurrent()
                                emitStatus(
                                    state: .playing,
                                    currentTime: 0,
                                    duration: incomingStream.format.durationSeconds,
                                    format: incomingStream.format,
                                    signalPath: cfSignalPath,
                                    trackId: incomingStream.track.id,
                                    notice: nil,
                                    generation: generation
                                )
                            }
                        }
                    }
                }

                // ACTIVE CROSSFADE BRANCH: Local-window 64-bit Equal-Power mixing directly into `currentHALFormat`
                if let cf = activeCrossfade {
                    let liveSwVol: Float = useHardwareOrFixedVol ? 1.0 : liveVol
                    let liveDSPConfig = dspPipeline.config
                    if cf.secondaryDSP.config != liveDSPConfig {
                        cf.secondaryDSP.updateConfig(liveDSPConfig)
                    }

                    // 1. Read & process outgoing Track A chunk (zero-padded if VBR Track A reaches EOF early)
                    let maxFramesNeeded = min(chunkFrames, cf.mixer.remainingFrames)
                    var outData = Data()
                    var outFmt = stream.format.sampleFormat
                    var outFrames = 0
                    let outChannels = stream.format.channels
                    var framesToMix = maxFramesNeeded

                    if !cf.outgoingEOF {
                        let readA = readNextChunk(from: stream, maxFrames: maxFramesNeeded, scratchBuf: &decodeBuf)
                        if readA.frameCount <= 0 {
                            cf.outgoingEOF = true
                            cf.mixer.notifyOutgoingEarlyEOF(maxRampFrames: max(1, Int(activeHAL.sampleRate * 0.35)))
                            framesToMix = min(chunkFrames, cf.mixer.remainingFrames)
                        } else {
                            let rgA = dspPipeline.computeReplayGainLinear(
                                trackDB: activeTrack.replayGainTrackDB,
                                albumDB: activeTrack.replayGainAlbumDB,
                                peak: activeTrack.replayGainPeak
                            )
                            let procA = dspPipeline.process(
                                inputData: readA.data,
                                inputFormat: readA.format,
                                frameCount: readA.frameCount,
                                channels: stream.format.channels,
                                sourceRate: sourceRate,
                                outputRate: Int(activeHAL.sampleRate),
                                softwareVolume: liveSwVol,
                                replayGainLinear: rgA,
                                preferredOutputFormat: .f64
                            )
                            outData = procA.data
                            outFmt = procA.format
                            outFrames = procA.frameCount
                            framesToMix = min(cf.mixer.remainingFrames, max(1, procA.frameCount))
                        }
                    }

                    // 2. Feed incoming Track B FIFO until >= framesToMix frames at `activeHAL.sampleRate`
                    let rgB = cf.secondaryDSP.computeReplayGainLinear(
                        trackDB: cf.incomingStream.track.replayGainTrackDB,
                        albumDB: cf.incomingStream.track.replayGainAlbumDB,
                        peak: cf.incomingStream.track.replayGainPeak
                    )
                    var feederSafetyIterations = 0
                    while cf.incomingFIFO.availableFrames < framesToMix && !cf.incomingEOF && feederSafetyIterations < 16 {
                        feederSafetyIterations += 1
                        let readB = readNextChunk(
                            from: cf.incomingStream,
                            maxFrames: chunkFrames,
                            scratchBuf: &cf.incomingDecodeBuf
                        )
                        if readB.frameCount <= 0 {
                            cf.incomingEOF = true
                            if !cf.flushedSecondaryResampler {
                                cf.flushedSecondaryResampler = true
                                let tailB = cf.secondaryDSP.flushResampler(
                                    channels: cf.incomingStream.format.channels,
                                    softwareVolume: liveSwVol,
                                    preferredOutputFormat: .f64
                                )
                                if tailB.frameCount > 0 {
                                    cf.incomingFIFO.append(
                                        data: tailB.data,
                                        format: tailB.format,
                                        frameCount: tailB.frameCount,
                                        inputChannels: cf.incomingStream.format.channels
                                    )
                                }
                            }
                            break
                        }
                        let procB = cf.secondaryDSP.process(
                            inputData: readB.data,
                            inputFormat: readB.format,
                            frameCount: readB.frameCount,
                            channels: cf.incomingStream.format.channels,
                            sourceRate: cf.incomingStream.format.sampleRate,
                            outputRate: Int(activeHAL.sampleRate),
                            softwareVolume: liveSwVol,
                            replayGainLinear: rgB,
                            preferredOutputFormat: .f64
                        )
                        if procB.frameCount > 0 {
                            cf.incomingFIFO.append(
                                data: procB.data,
                                format: procB.format,
                                frameCount: procB.frameCount,
                                inputChannels: cf.incomingStream.format.channels
                            )
                        }
                    }

                    let poppedB = cf.incomingFIFO.popFrames(framesToMix, into: &cf.incomingPopBuf)
                    if poppedB < framesToMix {
                        cf.incomingFIFODepletionCount += 1
                    }
                    let mixedBytes = cf.mixer.mixFrames(
                        outgoingData: outData,
                        outgoingFormat: outFmt,
                        outgoingFrameCount: outFrames,
                        outgoingChannels: outChannels,
                        incomingDoubles: cf.incomingPopBuf,
                        incomingFrameCount: poppedB,
                        frameCount: framesToMix,
                        softwareVolume: 1.0,
                        channelBalance: 0.0
                    )

                    if meterEngine.isEnabled && !mixedBytes.isEmpty {
                        meterEngine.ingestReadOnly(
                            data: mixedBytes,
                            format: cf.mixer.outputFormat,
                            frameCount: framesToMix,
                            channels: cf.outputChannels
                        )
                    }

                    writeToRingBuffer(mixedBytes)

                    // Emit smooth 10Hz progress for incoming Track B (0:00 -> fadeDuration)
                    let now = CFAbsoluteTimeGetCurrent()
                    if now - lastUIEmit >= 0.1 {
                        lastUIEmit = now
                        let fifoLagSec = Double(cf.incomingFIFO.availableFrames) / max(1.0, activeHAL.sampleRate)
                        let elapsedB = max(
                            0,
                            currentElapsedSeconds(
                                stream: cf.incomingStream,
                                activeRate: activeHAL.sampleRate,
                                halBytesPerSample: currentHALFormat.bytesPerSample,
                                halChannels: cf.outputChannels
                            ) - fifoLagSec
                        )
                        emitStatus(
                            state: .playing,
                            currentTime: elapsedB,
                            duration: cf.incomingStream.format.durationSeconds,
                            format: cf.incomingStream.format,
                            signalPath: signalPath,
                            trackId: cf.incomingStream.track.id,
                            notice: nil,
                            generation: generation
                        )
                    }

                    // Complete crossfade cleanly & promote Track B into primary Bit-Perfect / DSP playback!
                    if cf.mixer.isComplete || (cf.outgoingEOF && cf.incomingEOF) {
                        let doneStats = cf.mixer.levelStats
                        let doneDiag = CrossfadeTransitionDiagnostics(
                            outgoingTrackID: cf.outgoingTrack.id,
                            outgoingTitle: cf.outgoingTrack.title,
                            incomingTrackID: cf.incomingStream.track.id,
                            incomingTitle: cf.incomingStream.track.title,
                            outgoingSampleRate: cf.outgoingSampleRate,
                            incomingSampleRate: cf.incomingStream.format.sampleRate,
                            activeHALSampleRate: activeHAL.sampleRate,
                            activeHALFormat: "\(currentHALFormat)",
                            outcome: "crossfade",
                            crossfadeSkipReason: nil,
                            plannedFadeSec: cf.plannedFadeSeconds,
                            scheduledFadeSec: cf.scheduledFadeSeconds,
                            actualFadeSec: Double(cf.mixer.framesMixed) / max(1.0, activeHAL.sampleRate),
                            decodedRemainingA: cf.decodedRemainingAAtStart,
                            preopenReadyTime: cf.preopenReadyTime,
                            preopenLeadTimeSec: cf.preopenLeadTimeSec,
                            totalFadeFrames: cf.mixer.totalFadeFrames,
                            actualFramesMixed: cf.mixer.framesMixed,
                            outgoingEarlyEOF: cf.outgoingEOF,
                            incomingFIFODepletionCount: cf.incomingFIFODepletionCount,
                            ringBufferUnderrunCount: halOutput.ioProcUnderrunCount &- cf.ringUnderrunAtStart,
                            outgoingPeak: doneStats.outgoingPeak,
                            outgoingRMS: doneStats.outgoingRMS,
                            incomingPeak: doneStats.incomingPeak,
                            incomingRMS: doneStats.incomingRMS,
                            mixedPeak: doneStats.mixedPeak,
                            mixedRMS: doneStats.mixedRMS
                        )
                        recordTransitionDiagnostics(doneDiag, persistIfEnabled: liveCrossfadeCfg.enabled)
                        while !cf.incomingFIFO.isEmpty && !isCancelled(generation) {
                            let rem = min(chunkFrames, cf.incomingFIFO.availableFrames)
                            let got = cf.incomingFIFO.popFrames(rem, into: &cf.incomingPopBuf)
                            if got <= 0 { break }
                            let pureBytes = cf.mixer.packPureIncoming(
                                incomingDoubles: cf.incomingPopBuf,
                                frameCount: got,
                                softwareVolume: 1.0,
                                channelBalance: 0.0
                            )
                            if meterEngine.isEnabled && !pureBytes.isEmpty {
                                meterEngine.ingestReadOnly(
                                    data: pureBytes,
                                    format: cf.mixer.outputFormat,
                                    frameCount: got,
                                    channels: cf.outputChannels
                                )
                            }
                            writeToRingBuffer(pureBytes)
                        }
                        adoptedActiveStream = cf.incomingStream
                        activeTrack = cf.incomingStream.track
                        activeCrossfade = nil
                        completedViaCrossfade = true
                        break
                    }
                    continue
                }

                // Check if it's time to enter non-overlapping Sequential Fade Out (`mode == .fadeOutIn`)
                if activeCrossfade == nil && activeSequentialFadeOut == nil && liveCrossfadeCfg.mode == .fadeOutIn && !stream.useDoP {
                    let decodedRemainingA = max(0, stream.format.durationSeconds - rawDecodedSeconds(stream: stream))
                    let maxOutWindow = liveCrossfadeCfg.clampedDuration * 0.5
                    if decodedRemainingA <= maxOutWindow
                        && decodedRemainingA >= CrossfadePlanner.minimumSequentialHalfFadeSeconds {
                        stateLock.lock()
                        let upcoming = nextGaplessTrack
                        stateLock.unlock()
                        if let upcoming,
                           let preMeta = preopenSlot.peekReadyMetadata(matching: upcoming.id) {
                            let decision = CrossfadePlanner.evaluateSequentialFade(
                                config: liveCrossfadeCfg,
                                outgoingTrack: activeTrack,
                                incomingTrack: upcoming,
                                outgoingDuration: stream.format.durationSeconds,
                                incomingDuration: preMeta.format.durationSeconds,
                                outgoingUsesDoP: stream.useDoP,
                                incomingUsesDoP: preMeta.useDoP
                            )
                            switch decision {
                            case .gapless(let skipReason):
                                if skipDiagTrackID != upcoming.id {
                                    skipDiagTrackID = upcoming.id
                                    skipDiagReason = skipReason.rawValue
                                    skipDiagRemainingA = decodedRemainingA
                                    skipDiagIncomingRate = preMeta.format.sampleRate
                                    skipDiagUnderrunAtMark = halOutput.ioProcUnderrunCount
                                }
                            case .sequentialFade(let plannedOutSec, let plannedInSec):
                                if decodedRemainingA <= plannedOutSec {
                                    let actualOutSec = min(plannedOutSec, decodedRemainingA)
                                    let totalOutFrames = max(1, Int((actualOutSec * activeHAL.sampleRate).rounded()))
                                    let timing = preopenSlot.currentTiming(matching: upcoming.id)
                                    let entryTime = CFAbsoluteTimeGetCurrent()
                                    let leadTime = timing.readyTimestamp.map { max(0.0, entryTime - $0) }
                                    let proc = SequentialFadeProcessor(
                                        direction: .fadeOut,
                                        totalFrames: totalOutFrames,
                                        channels: stream.format.channels,
                                        outputFormat: currentHALFormat,
                                        ditherMode: dspPipeline.config.ditherMode
                                    )
                                    activeSequentialFadeOut = ActiveSequentialFadeOutSession(
                                        outgoingTrack: activeTrack,
                                        outgoingSampleRate: stream.format.sampleRate,
                                        incomingTrack: upcoming,
                                        incomingSampleRate: preMeta.format.sampleRate,
                                        plannedFadeOutSec: plannedOutSec,
                                        plannedFadeInSec: plannedInSec,
                                        scheduledFadeOutSec: actualOutSec,
                                        decodedRemainingAAtStart: decodedRemainingA,
                                        preopenReadyTime: timing.openDurationSec,
                                        preopenLeadTimeSec: leadTime,
                                        ringUnderrunAtStart: halOutput.ioProcUnderrunCount,
                                        processor: proc
                                    )
                                }
                            case .crossfade:
                                break
                            }
                        }
                    }
                }

                // Read next decoded PCM / DoP chunk (normal Bit-Perfect / DSP / Sequential Fade single-stream path)
                let maxFramesThisRead: Int
                if let seqOut = activeSequentialFadeOut {
                    let rateRatio = Double(max(1, sourceRate)) / max(1.0, activeHAL.sampleRate)
                    let estInFrames = max(1, Int(ceil(Double(seqOut.processor.remainingFrames) * rateRatio)))
                    maxFramesThisRead = min(chunkFrames, estInFrames)
                } else {
                    maxFramesThisRead = chunkFrames
                }
                let readResult = readNextChunk(from: stream, maxFrames: maxFramesThisRead, scratchBuf: &decodeBuf)
                let framesRead = readResult.frameCount
                let chunkData = readResult.data
                let chunkFormat = readResult.format

                if framesRead <= 0 {
                    if let seqOut = activeSequentialFadeOut, !seqOut.processor.isComplete {
                        seqOut.outgoingEarlyEOF = true
                    }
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
                        currentDeviceRate: deviceManager.currentNominalSampleRate(device.id),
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

                // Apply single-stream Sequential Fade Out / Fade In when active (zero overlap, 100% HAL-format native!)
                var outputBytesForHAL = processed.data
                var outputFormatForHAL = processed.format
                var finishTrackAfterFadeOut = false

                if let seqIn = activeSequentialFadeIn, processed.frameCount > 0 {
                    if seqIn.processor.outputFormat != currentHALFormat {
                        // Recreate processor if user toggled EQ/Pure Direct mid fade-in
                        let remaining = max(1, seqIn.processor.remainingFrames)
                        let rebuilt = SequentialFadeProcessor(
                            direction: .fadeIn,
                            totalFrames: remaining,
                            channels: stream.format.channels,
                            outputFormat: currentHALFormat,
                            ditherMode: dspPipeline.config.ditherMode
                        )
                        activeSequentialFadeIn = ActiveSequentialFadeInSession(
                            fadeInSeconds: seqIn.fadeInSeconds,
                            processor: rebuilt,
                            naturalSummary: seqIn.naturalSummary
                        )
                    }
                    if let curSeqIn = activeSequentialFadeIn {
                        outputBytesForHAL = curSeqIn.processor.processChunk(
                            data: processed.data,
                            inputFormat: processed.format,
                            frameCount: processed.frameCount,
                            inputChannels: stream.format.channels
                        )
                        outputFormatForHAL = curSeqIn.processor.outputFormat
                        if curSeqIn.processor.isComplete {
                            if let summary = curSeqIn.naturalSummary {
                                let inActualSec = Double(curSeqIn.processor.framesProcessed) / max(1.0, activeHAL.sampleRate)
                                let totalOutSamples = summary.fadeOutOutputSamples + curSeqIn.processor.totalSamplesMeasured
                                let combinedMixedSumSq = summary.fadeOutOutputSumSq + curSeqIn.processor.outputSumSq
                                let combinedMixedRMS = totalOutSamples > 0 ? sqrt(combinedMixedSumSq / Double(totalOutSamples)) : 0.0
                                let combinedMixedPeak = max(summary.fadeOutOutputPeak, curSeqIn.processor.outputPeak)
                                let seqDiag = CrossfadeTransitionDiagnostics(
                                    outgoingTrackID: summary.outgoingTrack.id,
                                    outgoingTitle: summary.outgoingTrack.title,
                                    incomingTrackID: summary.incomingTrack.id,
                                    incomingTitle: summary.incomingTrack.title,
                                    outgoingSampleRate: summary.outgoingSampleRate,
                                    incomingSampleRate: summary.incomingSampleRate,
                                    activeHALSampleRate: activeHAL.sampleRate,
                                    activeHALFormat: "\(currentHALFormat)",
                                    outcome: "fadeOutIn",
                                    crossfadeSkipReason: nil,
                                    plannedFadeSec: summary.plannedFadeOutSec + summary.plannedFadeInSec,
                                    scheduledFadeSec: summary.scheduledFadeOutSec + curSeqIn.fadeInSeconds,
                                    actualFadeSec: summary.fadeOutActualSec + inActualSec,
                                    decodedRemainingA: summary.decodedRemainingAAtStart,
                                    preopenReadyTime: summary.preopenReadyTime,
                                    preopenLeadTimeSec: summary.preopenLeadTimeSec,
                                    totalFadeFrames: summary.fadeOutTotalFrames + curSeqIn.processor.totalFrames,
                                    actualFramesMixed: summary.fadeOutProcessedFrames + curSeqIn.processor.framesProcessed,
                                    outgoingEarlyEOF: summary.outgoingEarlyEOF,
                                    incomingFIFODepletionCount: 0,
                                    ringBufferUnderrunCount: halOutput.ioProcUnderrunCount &- summary.ringUnderrunAtStart,
                                    outgoingPeak: summary.outgoingPeak,
                                    outgoingRMS: summary.outgoingRMS,
                                    incomingPeak: curSeqIn.processor.sourcePeak,
                                    incomingRMS: curSeqIn.processor.sourceRMS,
                                    mixedPeak: combinedMixedPeak,
                                    mixedRMS: combinedMixedRMS
                                )
                                recordTransitionDiagnostics(seqDiag, persistIfEnabled: liveCrossfadeCfg.enabled)
                            }
                            activeSequentialFadeIn = nil
                        }
                    }
                } else if let seqOut = activeSequentialFadeOut, processed.frameCount > 0 {
                    let framesToFade = min(processed.frameCount, seqOut.processor.remainingFrames)
                    if framesToFade > 0 {
                        outputBytesForHAL = seqOut.processor.processChunk(
                            data: processed.data,
                            inputFormat: processed.format,
                            frameCount: framesToFade,
                            inputChannels: stream.format.channels
                        )
                        outputFormatForHAL = seqOut.processor.outputFormat
                    } else {
                        outputBytesForHAL = Data()
                    }
                    if seqOut.processor.isComplete {
                        finishTrackAfterFadeOut = true
                    }
                }

                // Read-only tap for VU / FFT meters (zero mutation of output buffer!)
                if meterEngine.isEnabled && !outputBytesForHAL.isEmpty {
                    let meterFrames = outputBytesForHAL.count / max(1, stream.format.channels * outputFormatForHAL.bytesPerSample)
                    if meterFrames > 0 {
                        meterEngine.ingestReadOnly(
                            data: outputBytesForHAL,
                            format: outputFormatForHAL,
                            frameCount: meterFrames,
                            channels: stream.format.channels
                        )
                    }
                }

                // Write processed bytes into lock-free CoreAudio ring buffer
                if !outputBytesForHAL.isEmpty {
                    writeToRingBuffer(outputBytesForHAL)
                }

                if finishTrackAfterFadeOut {
                    eof = true
                    break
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

                // Hybrid Queue Pre-Warm & Async Non-Blocking Lookahead (dynamically scaled for up to 12s transitions!)
                let remainingSec = stream.format.durationSeconds - elapsed
                let configuredFadeLead = liveCrossfadeCfg.enabled ? liveCrossfadeCfg.clampedDuration : 0.0
                if tailWindowUnderrunMark == nil && remainingSec <= max(4.0, configuredFadeLead) {
                    tailWindowUnderrunMark = halOutput.ioProcUnderrunCount
                }
                let prefetchLeadSec = max(15.0, configuredFadeLead + 8.0)
                let preopenLeadSec = max(10.0, configuredFadeLead + 4.0)

                stateLock.lock()
                let upcomingForLookahead = nextGaplessTrack
                stateLock.unlock()

                if let upcoming = upcomingForLookahead {
                    let shouldPrefetchRemote = (remotePrefetchedTrackID != upcoming.id)
                        && stream.format.durationSeconds > 3.0
                        && (remainingSec <= prefetchLeadSec || (elapsed / max(1.0, stream.format.durationSeconds)) >= 0.65)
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
                        && (remainingSec <= preopenLeadSec || (elapsed / max(1.0, stream.format.durationSeconds)) >= 0.50)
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

            // Ensure any in-progress crossfade incoming stream is closed on cancellation
            if let danglingCF = activeCrossfade {
                danglingCF.incomingStream.close()
                activeCrossfade = nil
            }

            let finishedTrackId = activeTrack.id
            stream.close()

            if isCancelled(generation) {
                adoptedActiveStream?.close()
                adoptedActiveStream = nil
                preopenSlot.cancelAndClose()
                return
            }

            if completedViaCrossfade {
                // `onTrackFinished` was already fired at crossfade start and `adoptedActiveStream` holds Track B.
                continue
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
                stateLock.lock()
                let cfCfgAtEOF = _crossfadeConfig
                stateLock.unlock()

                // If Sequential Fade Out executed cleanly for this exact nextTrack, hand off fade-in + diagnostics to Track B!
                if let seqOut = activeSequentialFadeOut, seqOut.incomingTrack.id == nextTrack.id {
                    let summary = SequentialFadeOutSummary(
                        outgoingTrack: seqOut.outgoingTrack,
                        outgoingSampleRate: seqOut.outgoingSampleRate,
                        incomingTrack: seqOut.incomingTrack,
                        incomingSampleRate: seqOut.incomingSampleRate,
                        plannedFadeOutSec: seqOut.plannedFadeOutSec,
                        plannedFadeInSec: seqOut.plannedFadeInSec,
                        scheduledFadeOutSec: seqOut.scheduledFadeOutSec,
                        decodedRemainingAAtStart: seqOut.decodedRemainingAAtStart,
                        preopenReadyTime: seqOut.preopenReadyTime,
                        preopenLeadTimeSec: seqOut.preopenLeadTimeSec,
                        ringUnderrunAtStart: seqOut.ringUnderrunAtStart,
                        fadeOutTotalFrames: seqOut.processor.totalFrames,
                        fadeOutProcessedFrames: seqOut.processor.framesProcessed,
                        outgoingEarlyEOF: seqOut.outgoingEarlyEOF,
                        outgoingPeak: seqOut.processor.sourcePeak,
                        outgoingRMS: seqOut.processor.sourceRMS,
                        fadeOutOutputPeak: seqOut.processor.outputPeak,
                        fadeOutOutputSumSq: seqOut.processor.outputSumSq,
                        fadeOutOutputSamples: seqOut.processor.totalSamplesMeasured,
                        fadeOutActualSec: Double(seqOut.processor.framesProcessed) / max(1.0, activeHAL.sampleRate)
                    )
                    pendingSequentialFadeIn = PendingSequentialFadeIn(
                        fadeInSeconds: seqOut.plannedFadeInSec,
                        naturalSummary: summary
                    )
                } else if cfCfgAtEOF.enabled {
                    let timing = preopenSlot.currentTiming(matching: nextTrack.id)
                    let reason: String
                    if stream.useDoP {
                        reason = CrossfadeSkipReason.dsdDoPProtected.rawValue
                    } else if skipDiagTrackID == nextTrack.id, let recorded = skipDiagReason {
                        reason = recorded
                    } else if preopenSlot.peekReadyMetadata(matching: nextTrack.id) == nil {
                        reason = "preopenNotReady"
                    } else if stream.format.durationSeconds < CrossfadePlanner.minimumTrackDurationSeconds {
                        reason = CrossfadeSkipReason.trackTooShort.rawValue
                    } else {
                        reason = "gaplessFallback"
                    }
                    let underrunBase = (skipDiagTrackID == nextTrack.id ? skipDiagUnderrunAtMark : nil)
                        ?? tailWindowUnderrunMark
                        ?? halOutput.ioProcUnderrunCount
                    let gaplessDiag = CrossfadeTransitionDiagnostics(
                        outgoingTrackID: activeTrack.id,
                        outgoingTitle: activeTrack.title,
                        incomingTrackID: nextTrack.id,
                        incomingTitle: nextTrack.title,
                        outgoingSampleRate: stream.format.sampleRate,
                        incomingSampleRate: skipDiagTrackID == nextTrack.id ? skipDiagIncomingRate : 0,
                        activeHALSampleRate: activeHAL.sampleRate,
                        activeHALFormat: "\(currentHALFormat)",
                        outcome: "gapless",
                        crossfadeSkipReason: reason,
                        plannedFadeSec: cfCfgAtEOF.clampedDuration,
                        scheduledFadeSec: 0.0,
                        actualFadeSec: 0.0,
                        decodedRemainingA: skipDiagTrackID == nextTrack.id
                            ? skipDiagRemainingA
                            : max(0.0, stream.format.durationSeconds - rawDecodedSeconds(stream: stream)),
                        preopenReadyTime: timing.openDurationSec,
                        preopenLeadTimeSec: timing.readyTimestamp.map { max(0.0, CFAbsoluteTimeGetCurrent() - $0) },
                        totalFadeFrames: 0,
                        actualFramesMixed: 0,
                        outgoingEarlyEOF: false,
                        incomingFIFODepletionCount: 0,
                        ringBufferUnderrunCount: halOutput.ioProcUnderrunCount &- underrunBase,
                        outgoingPeak: 0.0,
                        outgoingRMS: 0.0,
                        incomingPeak: 0.0,
                        incomingRMS: 0.0,
                        mixedPeak: 0.0,
                        mixedRMS: 0.0
                    )
                    recordTransitionDiagnostics(gaplessDiag, persistIfEnabled: true)
                }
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

    private func readNextChunk(
        from stream: OpenedStream,
        maxFrames: Int,
        scratchBuf: inout Data
    ) -> (data: Data, format: AudioSampleFormat, frameCount: Int) {
        let frameStride = max(1, stream.format.channels * stream.format.sampleFormat.bytesPerSample)
        let neededBytes = max(1, maxFrames) * frameStride
        if scratchBuf.count < neededBytes {
            scratchBuf = Data(count: neededBytes)
        }

        if let preloaded = stream.preloadedPCM {
            let remain = preloaded.count - stream.preloadCursorBytes
            if remain <= 0 {
                return (Data(), stream.format.sampleFormat, 0)
            }
            let bytesToTake = min(remain, neededBytes)
            let aligned = (bytesToTake / frameStride) * frameStride
            let chunk = preloaded.subdata(in: stream.preloadCursorBytes..<(stream.preloadCursorBytes + aligned))
            stream.preloadCursorBytes += aligned
            return (chunk, stream.format.sampleFormat, aligned / frameStride)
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
            return (dsdData, stream.format.sampleFormat, dsdFrames)
        } else if let dec = stream.ffmpegDecoder {
            let n = scratchBuf.withUnsafeMutableBytes { raw -> Int32 in
                guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return pd_decoder_read_frames(dec, ptr, Int32(maxFrames))
            }
            if n <= 0 {
                return (Data(), stream.format.sampleFormat, 0)
            }
            let frames = Int(n)
            return (scratchBuf.prefix(frames * frameStride), stream.format.sampleFormat, frames)
        }
        return (Data(), stream.format.sampleFormat, 0)
    }

    private func rawDecodedSeconds(stream: OpenedStream) -> Double {
        if stream.preloadedPCM != nil {
            let stride = max(1, stream.format.channels * stream.format.sampleFormat.bytesPerSample)
            return Double(stream.preloadCursorBytes / stride) / Double(max(1, stream.format.sampleRate))
        } else if let dsd = stream.dsdDecoder {
            return dsd.currentSeconds
        } else if let dec = stream.ffmpegDecoder {
            return Double(pd_decoder_current_frame(dec)) / Double(max(1, stream.format.sampleRate))
        }
        return 0
    }

    private func currentElapsedSeconds(
        stream: OpenedStream,
        activeRate: Double,
        halBytesPerSample: Int,
        halChannels: Int? = nil
    ) -> Double {
        let ch = max(1, halChannels ?? stream.format.channels)
        let bufferedSeconds = Double(halOutput.ringBufferAvailableRead)
            / Double(max(1, Int(activeRate) * ch * max(1, halBytesPerSample)))
        let rawSeconds = rawDecodedSeconds(stream: stream)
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
        softwareVol: Float,
        activeCrossfadeDuration: Double? = nil
    ) -> SignalPathSnapshot {
        let rateMatched = abs(Double(format.sampleRate) - hal.sampleRate) < 1.0
        let isCrossfading = (activeCrossfadeDuration != nil)
        let isTrueBitPerfect = !isCrossfading && bitExactPath && rateMatched && !device.transport.isWireless && (hal.isHogActive || !profile.exclusiveHogMode)

        let purity: SignalPathPurity
        if isCrossfading {
            purity = .resampled
        } else if isTrueBitPerfect && (hal.isHogActive || hal.isIntegerActive || useDoP) {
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

        if let fadeSec = activeCrossfadeDuration {
            let suffix = dspPipeline.config.isPureDirectBypass ? "（结束后恢复直通）" : "（含当前 DSP）"
            steps.append(SignalPathStep(
                id: "crossfade",
                title: "曲间交叉淡化",
                detail: String(format: "64-bit 等功率混音 · %.1fs%@", fadeSec, suffix),
                purity: .resampled
            ))
        } else if useDoP {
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
