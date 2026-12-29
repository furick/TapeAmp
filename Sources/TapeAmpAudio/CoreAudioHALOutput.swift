import Foundation
import CoreAudio
import AudioToolbox
import CAudioBridge

/// Deterministic watchdog for CoreAudio HAL IOProc stalls (e.g. Bluetooth A2DP `HALC_ProxyIOContext`
/// wedged after KVM DisplayPort hotplug or clamshell DarkWake where `kAudioDevicePropertyDeviceIsRunning`
/// still reports `true` even though `ioProcCallback` stopped being invoked).
public struct HALIOProcWatchdog: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case healthy
        case waiting
        case rebuildHardware(attempt: Int, backoffSeconds: Double)
    }

    public let stallThresholdSeconds: Double
    public let backoffSchedule: [Double]
    public private(set) var lastObservedCallbackCount: UInt64 = 0
    public private(set) var lastObservedRingBytes: Int = -1
    public private(set) var stalledSince: Double = 0
    public private(set) var nextAttemptAllowedAt: Double = 0
    public private(set) var consecutiveRecoveryAttempts: Int = 0

    public init(
        stallThresholdSeconds: Double = 0.40,
        backoffSchedule: [Double] = [0.40, 0.65, 1.0, 1.5, 2.0, 2.0]
    ) {
        self.stallThresholdSeconds = max(0.15, stallThresholdSeconds)
        self.backoffSchedule = backoffSchedule.isEmpty ? [0.5, 1.0, 2.0] : backoffSchedule
    }

    public mutating func reset(callbackCount: UInt64 = 0) {
        lastObservedCallbackCount = callbackCount
        lastObservedRingBytes = -1
        stalledSince = 0
        nextAttemptAllowedAt = 0
        consecutiveRecoveryAttempts = 0
    }

    /// Evaluates whether the CoreAudio IOProc is actively draining audio or is wedged.
    /// Returns `.rebuildHardware` whenever ring buffer has buffered data AND `callbackCount`
    /// has failed to advance for `>= stallThresholdSeconds` (respecting retry backoff).
    public mutating func evaluate(
        now: Double,
        ringReadableBytes: Int,
        callbackCount: UInt64
    ) -> Action {
        if callbackCount != lastObservedCallbackCount {
            lastObservedCallbackCount = callbackCount
            lastObservedRingBytes = ringReadableBytes
            stalledSince = 0
            nextAttemptAllowedAt = 0
            consecutiveRecoveryAttempts = 0
            return .healthy
        }

        guard ringReadableBytes > 0 else {
            stalledSince = 0
            lastObservedRingBytes = 0
            return .healthy
        }

        if lastObservedRingBytes != ringReadableBytes {
            // Ring changed because producer wrote more bytes, but IOProc STILL hasn't ticked;
            // keep `stalledSince` armed if already started so continuous producer writes don't mask a dead IOProc!
            lastObservedRingBytes = ringReadableBytes
            if stalledSince == 0 {
                stalledSince = now
                return .waiting
            }
        } else if stalledSince == 0 {
            stalledSince = now
            return .waiting
        }

        guard (now - stalledSince) >= stallThresholdSeconds else {
            return .waiting
        }
        guard now >= nextAttemptAllowedAt else {
            return .waiting
        }

        let idx = min(consecutiveRecoveryAttempts, backoffSchedule.count - 1)
        let backoff = backoffSchedule[idx]
        consecutiveRecoveryAttempts += 1
        stalledSince = now
        nextAttemptAllowedAt = now + backoff
        return .rebuildHardware(attempt: consecutiveRecoveryAttempts, backoffSeconds: backoff)
    }

    /// Marks that a hardware rebuild completed, updating baseline callback count while keeping
    /// the backoff schedule active until `callbackCount` actually advances on the new IOProc.
    public mutating func noteRebuildCompleted(now: Double, callbackCount: UInt64) {
        lastObservedCallbackCount = callbackCount
        stalledSince = now
    }
}

/// Direct CoreAudio HAL real-time output engine supporting:
/// - Exclusive Hog Mode (bypassing macOS CoreAudio Mixer)
/// - Automatic Sample Rate Switching
/// - Physical Integer Mode (16-bit / 24-bit packed / 32-bit signed integer)
/// - Lock-free SPSC ring buffer (ZERO locks, ZERO heap allocations inside CoreAudio IOProc)
public final class CoreAudioHALOutput: @unchecked Sendable {
    public struct ActiveOutputConfig: Sendable {
        public let deviceID: AudioDeviceID
        public let deviceName: String
        public let sampleRate: Double
        public let channels: Int
        public let isHogActive: Bool
        public let isIntegerActive: Bool
        public let physicalBitsPerChannel: Int
        public let physicalBytesPerFrame: Int
        public let physicalIsFloat: Bool
        public let physicalIsNonInterleaved: Bool
        public let physicalIsBigEndian: Bool
        public let physicalIsAlignedHigh: Bool
        public let inputFormat: AudioSampleFormat
    }

    /// Silent virtual HAL sink configuration used exclusively by automated end-to-end verification tests
    /// to capture the exact post-HAL-conversion PCM stream without opening physical audio hardware.
    public struct VirtualCaptureConfig: Sendable {
        /// Fixed output sample rate in Hz, or `0` to match each requested `targetSampleRate` (simulating Auto-SR).
        public let fixedSampleRate: Double
        public let channels: Int
        public let blockFrames: Int
        public let callbackIntervalMicroseconds: UInt32
        /// When `true`, paces callbacks at 1x real-time (`blockFrames / effectiveSampleRate`) instead of `callbackIntervalMicroseconds`.
        public let realTimePacing: Bool
        public let physicalIsFloat: Bool
        public let physicalBitsPerChannel: Int

        public init(
            fixedSampleRate: Double = 0,
            channels: Int = 2,
            blockFrames: Int = 512,
            callbackIntervalMicroseconds: UInt32 = 1000,
            realTimePacing: Bool = false,
            physicalIsFloat: Bool = true,
            physicalBitsPerChannel: Int = 32
        ) {
            self.fixedSampleRate = fixedSampleRate
            self.channels = max(1, channels)
            self.blockFrames = max(64, blockFrames)
            self.callbackIntervalMicroseconds = callbackIntervalMicroseconds
            self.realTimePacing = realTimePacing
            self.physicalIsFloat = physicalIsFloat
            self.physicalBitsPerChannel = physicalBitsPerChannel
        }
    }

    // Shared real-time context passed as raw pointer to C CoreAudio IOProc callback (zero Swift ARC on audio thread)
    private final class RTContext {
        let ringBuffer: OpaquePointer
        var inputFormat: AudioSampleFormat = .f32
        var inputChannels: Int = 2
        var physicalIsFloat: Bool = true
        var physicalIsNonInterleaved: Bool = false
        var physicalBitsPerChannel: Int = 32
        var physicalBytesPerFrame: Int = 8
        var physicalIsBigEndian: Bool = false
        var physicalIsAlignedHigh: Bool = false
        var physicalChannels: Int = 2
        // Pre-allocated scratch staging buffer for converting ring buffer frames inside IOProc (zero malloc in callback)
        var scratchPtr: UnsafeMutablePointer<UInt8>
        let scratchCapacityBytes: Int

        init(ringBytes: Int) {
            self.ringBuffer = pd_ring_create(ringBytes)!
            self.scratchCapacityBytes = 65536 * 16 // Enough for multichannel Float64 CoreAudio buffers (zero malloc in IOProc)
            self.scratchPtr = UnsafeMutablePointer<UInt8>.allocate(capacity: scratchCapacityBytes)
        }

        deinit {
            scratchPtr.deallocate()
            pd_ring_destroy(ringBuffer)
        }
    }

    private let deviceManager: CoreAudioDeviceManager
    private let rtContext: RTContext
    private var activeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private var hogActiveDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var originalPhysicalFormat: (streamID: AudioStreamID, asbd: AudioStreamBasicDescription)?
    private var isRunning: Bool = false
    private let controlLock = NSLock()

    // Test-only silent virtual HAL sink (nil in production -> zero overhead)
    private var virtualCaptureConfig: VirtualCaptureConfig?
    private var virtualOutputSink: (@Sendable ([Float]) -> Void)?
    private let virtualStateLock = NSLock()
    private var virtualStopRequested: Bool = false
    private var virtualPaused: Bool = false
    private var virtualExitSemaphore: DispatchSemaphore?

    public private(set) var activeConfig: ActiveOutputConfig?

    public init(deviceManager: CoreAudioDeviceManager = .shared, ringBufferBytes: Int = 2 * 1024 * 1024) {
        self.deviceManager = deviceManager
        self.rtContext = RTContext(ringBytes: ringBufferBytes)
    }

    deinit {
        stopAndRelease()
    }

    // MARK: - Lock-Free Ring Buffer Interface (Producer Thread)

    public var ringBufferAvailableWrite: Int {
        pd_ring_available_write(rtContext.ringBuffer)
    }

    public var ringBufferAvailableRead: Int {
        pd_ring_available_read(rtContext.ringBuffer)
    }

    /// Monotonic lock-free counter incremented at the entry of every CoreAudio `ioProcCallback` invocation.
    public var ioProcCallbackCount: UInt64 {
        pd_ring_io_callback_count(rtContext.ringBuffer)
    }

    /// Monotonic lock-free counter incremented whenever CoreAudio `ioProcCallback` reads fewer bytes than requested
    /// during armed steady-state playback (excluding startup and post-flush refill windows).
    public var ioProcUnderrunCount: UInt64 {
        pd_ring_io_underrun_count(rtContext.ringBuffer)
    }

    /// Marks an intentional ring-buffer drain (e.g., cross-rate HAL switch or EOF stop)
    /// so draining the final tail frames never produces false-positive underrun counts.
    /// Automatically clears on the next PCM write or ring reset.
    public func beginIntentionalDrain() {
        pd_ring_set_intentional_drain(rtContext.ringBuffer, true)
    }

    /// Arms a lock-free real-time raised-cosine output fade-out ramp directly inside CoreAudio IOProc
    /// for zero-latency manual track skipping (idempotent across rapid multi-clicks).
    @discardableResult
    public func beginManualFadeOut(durationSeconds: Double) -> Bool {
        controlLock.lock()
        defer { controlLock.unlock() }
        guard isRunning, let cfg = activeConfig, cfg.sampleRate > 0, durationSeconds > 0 else {
            return false
        }
        // DSD DoP frames carry 0x05/0xFA markers and must never be linearly attenuated.
        if cfg.inputFormat == .dop24 {
            return false
        }
        let frames = UInt32(max(1, min(Double(UInt32.max - 1), (durationSeconds * cfg.sampleRate).rounded())))
        pd_ring_arm_rt_fadeout(rtContext.ringBuffer, frames)
        return true
    }

    public func clearManualFadeOut() {
        pd_ring_clear_rt_fadeout(rtContext.ringBuffer)
    }

    public var isManualFadeOutActive: Bool {
        pd_ring_is_rt_fadeout_active(rtContext.ringBuffer)
    }

    public var isManualFadeOutComplete: Bool {
        pd_ring_is_rt_fadeout_complete(rtContext.ringBuffer)
    }

    /// Enables silent virtual HAL capture mode (test harness only). Drains the exact lock-free ring buffer
    /// through `pd_ring_read_aligned` and the same sample format adapter + safety sanitizer without opening speakers.
    public func enableVirtualCaptureSink(
        _ config: VirtualCaptureConfig,
        onAudioBlock: @escaping @Sendable ([Float]) -> Void
    ) {
        controlLock.lock()
        stopLocked(releaseHog: true)
        virtualCaptureConfig = config
        virtualOutputSink = onAudioBlock
        controlLock.unlock()
    }

    public func disableVirtualCaptureSink() {
        controlLock.lock()
        stopLocked(releaseHog: true)
        virtualCaptureConfig = nil
        virtualOutputSink = nil
        controlLock.unlock()
    }

    /// Hard hearing-safety sanitizer for all floating-point PCM outputs entering CoreAudio HAL.
    /// Neutralizes NaN / ±Inf to silence (0.0) and clamps finite samples strictly within [-1.0, 1.0].
    @inline(__always)
    public static func sanitizeOutputFloat(_ value: Float) -> Float {
        value.isFinite ? max(-1.0, min(1.0, value)) : 0.0
    }

    @inline(__always)
    public static func sanitizeOutputDouble(_ value: Double) -> Double {
        value.isFinite ? max(-1.0, min(1.0, value)) : 0.0
    }

    /// Writes whole PCM frames into the lock-free ring buffer (strictly aligned to `inputChannels * inputFormat.bytesPerSample`)
    /// so partial frames can never corrupt multi-byte float/integer alignment across buffer wrap or pause interrupts.
    @discardableResult
    public func writePCM(_ data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        let frameStride = max(1, rtContext.inputChannels * rtContext.inputFormat.bytesPerSample)
        return data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return pd_ring_write_aligned(rtContext.ringBuffer, ptr, data.count, frameStride)
        }
    }

    /// Flushes queued ring-buffer audio without ever racing a live CoreAudio IOProc consumer.
    /// Uses a lock-free monotonic drop cursor while IOProc is active, and a hard zero-reset when stopped.
    public func flushRingBuffer() {
        controlLock.lock()
        if isRunning {
            pd_ring_flush_lockfree(rtContext.ringBuffer)
        } else {
            pd_ring_reset(rtContext.ringBuffer)
        }
        controlLock.unlock()
    }

    /// Atomically switches the ring buffer input PCM format (e.g. .s16 <-> .f32 when toggling Pure Direct / EQ mid-track)
    /// while pausing IOProc & resetting the ring buffer so ZERO misaligned bytes or static noise can ever occur!
    public func switchInputFormatSafely(_ newFormat: AudioSampleFormat) {
        controlLock.lock()
        defer { controlLock.unlock() }
        guard rtContext.inputFormat != newFormat else { return }

        let wasRunning = isRunning
        if virtualCaptureConfig != nil {
            virtualStateLock.lock()
            virtualPaused = true
            virtualStateLock.unlock()
            usleep(3_000)
            pd_ring_reset(rtContext.ringBuffer)
            rtContext.inputFormat = newFormat
            if let old = activeConfig {
                activeConfig = ActiveOutputConfig(
                    deviceID: old.deviceID,
                    deviceName: old.deviceName,
                    sampleRate: old.sampleRate,
                    channels: old.channels,
                    isHogActive: old.isHogActive,
                    isIntegerActive: old.isIntegerActive,
                    physicalBitsPerChannel: old.physicalBitsPerChannel,
                    physicalBytesPerFrame: old.physicalBytesPerFrame,
                    physicalIsFloat: old.physicalIsFloat,
                    physicalIsNonInterleaved: old.physicalIsNonInterleaved,
                    physicalIsBigEndian: old.physicalIsBigEndian,
                    physicalIsAlignedHigh: old.physicalIsAlignedHigh,
                    inputFormat: newFormat
                )
            }
            if wasRunning {
                virtualStateLock.lock()
                virtualPaused = false
                virtualStateLock.unlock()
            }
            return
        }

        if wasRunning, let proc = ioProcID, activeDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(activeDeviceID, proc)
            isRunning = false
        }

        pd_ring_reset(rtContext.ringBuffer)
        rtContext.inputFormat = newFormat
        if let old = activeConfig {
            activeConfig = ActiveOutputConfig(
                deviceID: old.deviceID,
                deviceName: old.deviceName,
                sampleRate: old.sampleRate,
                channels: old.channels,
                isHogActive: old.isHogActive,
                isIntegerActive: old.isIntegerActive,
                physicalBitsPerChannel: old.physicalBitsPerChannel,
                physicalBytesPerFrame: old.physicalBytesPerFrame,
                physicalIsFloat: old.physicalIsFloat,
                physicalIsNonInterleaved: old.physicalIsNonInterleaved,
                physicalIsBigEndian: old.physicalIsBigEndian,
                physicalIsAlignedHigh: old.physicalIsAlignedHigh,
                inputFormat: newFormat
            )
        }

        if wasRunning, let proc = ioProcID, activeDeviceID != kAudioObjectUnknown {
            isRunning = (AudioDeviceStart(activeDeviceID, proc) == noErr)
        }
    }

    // MARK: - Device Configuration (Hog / Auto-SR / Integer Mode)

    public func configureAndStart(
        device: AudioOutputDevice,
        profile: DeviceAudioProfile,
        targetSampleRate: Double,
        inputFormat: AudioSampleFormat,
        channels: Int,
        allowIntegerMode: Bool,
        forceFullReset: Bool = false
    ) throws -> ActiveOutputConfig {
        controlLock.lock()
        defer { controlLock.unlock() }

        // Stop previous IOProc if switching devices, format, or forcing a clean hardware rebuild
        stopLocked(releaseHog: forceFullReset || activeDeviceID != device.id)

        // Test-only silent virtual HAL sink path (bypasses physical CoreAudio hardware while keeping
        // the exact lock-free ring buffer, frame alignment, format conversion, and safety sanitizer!)
        if let vCfg = virtualCaptureConfig {
            let effectiveRate = vCfg.fixedSampleRate > 0 ? vCfg.fixedSampleRate : targetSampleRate
            let outChannels = max(1, vCfg.channels)
            let bytesPerSample = max(1, vCfg.physicalBitsPerChannel / 8)

            pd_ring_reset(rtContext.ringBuffer)
            rtContext.inputFormat = inputFormat
            rtContext.inputChannels = max(1, channels)
            rtContext.physicalIsFloat = vCfg.physicalIsFloat
            rtContext.physicalIsNonInterleaved = false
            rtContext.physicalBitsPerChannel = vCfg.physicalBitsPerChannel
            rtContext.physicalBytesPerFrame = outChannels * bytesPerSample
            rtContext.physicalIsBigEndian = false
            rtContext.physicalIsAlignedHigh = false
            rtContext.physicalChannels = outChannels

            activeDeviceID = device.id
            isRunning = true

            let exitSem = DispatchSemaphore(value: 0)
            virtualStateLock.lock()
            virtualStopRequested = false
            virtualPaused = false
            virtualExitSemaphore = exitSem
            virtualStateLock.unlock()

            let sink = virtualOutputSink
            let ctx = rtContext
            let blockFrames = vCfg.blockFrames
            let sleepUs: UInt32 = vCfg.realTimePacing
                ? UInt32(max(100.0, (Double(blockFrames) / max(1.0, effectiveRate)) * 1_000_000.0))
                : vCfg.callbackIntervalMicroseconds
            let consumerThread = Thread { [weak self] in
                defer { exitSem.signal() }
                var localScratch = [UInt8](repeating: 0, count: max(4096, blockFrames * 16 * 8))
                var outFloats = [Float](repeating: 0, count: blockFrames * outChannels)
                while let self {
                    self.virtualStateLock.lock()
                    let shouldStop = self.virtualStopRequested
                    let isPausedNow = self.virtualPaused
                    self.virtualStateLock.unlock()
                    if shouldStop { break }
                    if isPausedNow {
                        usleep(2_000)
                        continue
                    }

                    pd_ring_record_io_callback(ctx.ringBuffer)
                    var rtFadeElapsed: UInt32 = 0
                    var rtFadeTotal: UInt32 = 0
                    pd_ring_get_rt_fadeout(ctx.ringBuffer, &rtFadeElapsed, &rtFadeTotal)
                    let isRTFading = (rtFadeTotal > 0)
                    if isRTFading && rtFadeElapsed >= rtFadeTotal {
                        if sleepUs > 0 { usleep(sleepUs) }
                        continue
                    }

                    let inCh = ctx.inputChannels
                    let inFmt = ctx.inputFormat
                    let inStride = max(1, inCh * inFmt.bytesPerSample)
                    let bytesNeeded = blockFrames * inStride
                    if localScratch.count < bytesNeeded {
                        localScratch = [UInt8](repeating: 0, count: bytesNeeded)
                    }
                    let bytesRead = localScratch.withUnsafeMutableBufferPointer { buf in
                        pd_ring_read_aligned(ctx.ringBuffer, buf.baseAddress!, bytesNeeded, inStride)
                    }
                    if bytesRead == bytesNeeded {
                        if !pd_ring_is_intentional_drain(ctx.ringBuffer) {
                            pd_ring_arm_underrun_tracking(ctx.ringBuffer)
                        }
                    } else if !isRTFading
                        && !pd_ring_is_intentional_drain(ctx.ringBuffer)
                        && pd_ring_is_underrun_tracking_armed(ctx.ringBuffer) {
                        pd_ring_record_io_underrun(ctx.ringBuffer)
                    }
                    let framesRead = bytesRead / inStride
                    if framesRead > 0, let sink {
                        let sampleCount = framesRead * outChannels
                        if outFloats.count < sampleCount {
                            outFloats = [Float](repeating: 0, count: sampleCount)
                        }
                        localScratch.withUnsafeBytes { raw in
                            for f in 0..<framesRead {
                                let frameGain: Double
                                if isRTFading {
                                    let p = min(1.0, Double(rtFadeElapsed &+ UInt32(f)) / Double(rtFadeTotal))
                                    frameGain = 0.5 * (1.0 + cos(.pi * p))
                                } else {
                                    frameGain = 1.0
                                }
                                for c in 0..<outChannels {
                                    let srcCh = c < inCh ? c : (inCh - 1)
                                    let idx = f * inCh + srcCh
                                    let sample: Float
                                    switch inFmt {
                                    case .s16:
                                        let p = raw.bindMemory(to: Int16.self)
                                        sample = Float(Double(p[idx]) * (1.0 / 32768.0) * frameGain)
                                    case .s32, .dop24:
                                        let p = raw.bindMemory(to: Int32.self)
                                        sample = Float(Double(p[idx]) * (1.0 / 2_147_483_648.0) * frameGain)
                                    case .f32:
                                        let p = raw.bindMemory(to: Float.self)
                                        sample = CoreAudioHALOutput.sanitizeOutputFloat(p[idx] * Float(frameGain))
                                    case .f64:
                                        let p = raw.bindMemory(to: Double.self)
                                        sample = Float(CoreAudioHALOutput.sanitizeOutputDouble(p[idx] * frameGain))
                                    }
                                    outFloats[f * outChannels + c] = sample
                                }
                            }
                        }
                        sink(Array(outFloats.prefix(sampleCount)))
                    }
                    if isRTFading {
                        pd_ring_advance_rt_fadeout(ctx.ringBuffer, UInt32(blockFrames))
                    }
                    if sleepUs > 0 {
                        usleep(sleepUs)
                    }
                }
            }
            consumerThread.name = "com.tapeamp.virtual.hal.consumer"
            consumerThread.qualityOfService = .userInteractive
            consumerThread.start()

            let cfg = ActiveOutputConfig(
                deviceID: device.id,
                deviceName: device.name,
                sampleRate: effectiveRate,
                channels: outChannels,
                isHogActive: false,
                isIntegerActive: false,
                physicalBitsPerChannel: vCfg.physicalBitsPerChannel,
                physicalBytesPerFrame: outChannels * bytesPerSample,
                physicalIsFloat: vCfg.physicalIsFloat,
                physicalIsNonInterleaved: false,
                physicalIsBigEndian: false,
                physicalIsAlignedHigh: false,
                inputFormat: inputFormat
            )
            activeConfig = cfg
            return cfg
        }

        let devID = device.id
        var hogAcquired = false

        // 1. Acquire Exclusive Hog Mode if requested and not wireless
        if profile.exclusiveHogMode && !device.transport.isWireless {
            hogAcquired = setHogMode(devID, enable: true)
            if hogAcquired {
                hogActiveDeviceID = devID
            }
        }

        // 2. Switch Hardware Sample Rate if Auto Sample Rate enabled
        if profile.autoSampleRate && !device.transport.isWireless {
            let currentRate = deviceManager.currentNominalSampleRate(devID)
            if abs(currentRate - targetSampleRate) > 1.0 {
                _ = setNominalSampleRate(devID, rate: targetSampleRate)
                // Brief settle wait for USB DAC PLL lock (up to 120ms)
                for _ in 0..<12 {
                    if abs(deviceManager.currentNominalSampleRate(devID) - targetSampleRate) < 1.0 { break }
                    usleep(10_000)
                }
            }
        }

        // 3. Select Integer Mode Physical Format when supported & Bit-Perfect bypass active
        var integerModeActive = false
        if allowIntegerMode && profile.integerMode && hogAcquired && (inputFormat == .s16 || inputFormat == .s32 || inputFormat == .dop24) {
            integerModeActive = tryEnableIntegerPhysicalFormat(
                devID: devID,
                sampleRate: targetSampleRate,
                desiredBits: (inputFormat == .s16) ? 16 : 24,
                channels: channels
            )
        }

        // 4. Read the actual active output ASBD that CoreAudio IOProc will hand us
        let asbd = readStreamVirtualOrPhysicalFormat(devID: devID, preferPhysical: integerModeActive)
        let actualRate = deviceManager.currentNominalSampleRate(devID)

        // CRITICAL HEARING-SAFETY INVARIANT: Always purge the lock-free ring buffer while IOProc is stopped
        // BEFORE updating `inputFormat` / `inputChannels`! Leaving even 4 bytes of a prior `.s16`/`.s32`
        // track in the ring when switching to `.f64` (16 bytes/frame) misaligns every subsequent Double
        // and blasts ±Infinity / ±1e300 full-scale digital noise straight into CoreAudio!
        pd_ring_reset(rtContext.ringBuffer)

        rtContext.inputFormat = inputFormat
        rtContext.inputChannels = max(1, channels)
        rtContext.physicalIsFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        rtContext.physicalIsNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        rtContext.physicalBitsPerChannel = Int(asbd.mBitsPerChannel)
        rtContext.physicalBytesPerFrame = max(1, Int(asbd.mBytesPerFrame))
        rtContext.physicalIsBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
        rtContext.physicalIsAlignedHigh = (asbd.mFormatFlags & kAudioFormatFlagIsAlignedHigh) != 0
        rtContext.physicalChannels = max(1, Int(asbd.mChannelsPerFrame))

        // 5. Register CoreAudio Real-Time IOProc
        let ctxPtr = Unmanaged.passUnretained(rtContext).toOpaque()
        var procID: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcID(devID, Self.ioProcCallback, ctxPtr, &procID)
        guard createStatus == noErr, let validProcID = procID else {
            if hogAcquired { _ = setHogMode(devID, enable: false); hogActiveDeviceID = kAudioObjectUnknown }
            throw NSError(domain: "TapeAmpCoreAudio", code: Int(createStatus), userInfo: [
                NSLocalizedDescriptionKey: "无法启动音频输出设备 \(device.name) (OSStatus \(createStatus))"
            ])
        }

        let startStatus = AudioDeviceStart(devID, validProcID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(devID, validProcID)
            if hogAcquired { _ = setHogMode(devID, enable: false); hogActiveDeviceID = kAudioObjectUnknown }
            throw NSError(domain: "TapeAmpCoreAudio", code: Int(startStatus), userInfo: [
                NSLocalizedDescriptionKey: "音频设备启动失败 \(device.name) (OSStatus \(startStatus))"
            ])
        }

        activeDeviceID = devID
        ioProcID = validProcID
        isRunning = true

        let cfg = ActiveOutputConfig(
            deviceID: devID,
            deviceName: device.name,
            sampleRate: actualRate,
            channels: rtContext.physicalChannels,
            isHogActive: hogAcquired,
            isIntegerActive: integerModeActive && !rtContext.physicalIsFloat,
            physicalBitsPerChannel: rtContext.physicalBitsPerChannel,
            physicalBytesPerFrame: rtContext.physicalBytesPerFrame,
            physicalIsFloat: rtContext.physicalIsFloat,
            physicalIsNonInterleaved: rtContext.physicalIsNonInterleaved,
            physicalIsBigEndian: rtContext.physicalIsBigEndian,
            physicalIsAlignedHigh: rtContext.physicalIsAlignedHigh,
            inputFormat: inputFormat
        )
        activeConfig = cfg
        return cfg
    }

    /// Unconditionally tears down any stale or wedged `AudioDeviceIOProcID` (even if CoreAudio's
    /// `kAudioDevicePropertyDeviceIsRunning` still reports `true`) and creates + starts a fresh IOProc.
    public func recreateAndStart(
        device: AudioOutputDevice,
        profile: DeviceAudioProfile,
        targetSampleRate: Double,
        inputFormat: AudioSampleFormat,
        channels: Int,
        allowIntegerMode: Bool
    ) throws -> ActiveOutputConfig {
        try configureAndStart(
            device: device,
            profile: profile,
            targetSampleRate: targetSampleRate,
            inputFormat: inputFormat,
            channels: channels,
            allowIntegerMode: allowIntegerMode,
            forceFullReset: true
        )
    }

    public var isHardwareRunning: Bool {
        controlLock.lock()
        defer { controlLock.unlock() }
        if virtualCaptureConfig != nil {
            return isRunning && activeDeviceID != kAudioObjectUnknown
        }
        return isRunning && ioProcID != nil && activeDeviceID != kAudioObjectUnknown
    }

    private func isCoreAudioDeviceActuallyRunning(_ devID: AudioDeviceID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunning,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &running) == noErr else {
            return isRunning
        }
        return running != 0
    }

    public func pauseHardware() {
        controlLock.lock()
        defer { controlLock.unlock() }
        if virtualCaptureConfig != nil {
            virtualStateLock.lock()
            virtualPaused = true
            virtualStateLock.unlock()
            isRunning = false
            return
        }
        if isRunning, let proc = ioProcID, activeDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(activeDeviceID, proc)
            isRunning = false
        }
    }

    /// Ensures the active CoreAudio IOProc is genuinely running on hardware.
    /// Restarts a paused or OS-halted IOProc via `AudioDeviceStart`; returns `false` if no valid
    /// IOProc exists or restart failed (signaling the caller to run full `configureAndStart`).
    @discardableResult
    public func ensureHardwareRunning() -> Bool {
        controlLock.lock()
        defer { controlLock.unlock() }
        if virtualCaptureConfig != nil {
            guard activeDeviceID != kAudioObjectUnknown else {
                isRunning = false
                return false
            }
            virtualStateLock.lock()
            virtualPaused = false
            virtualStateLock.unlock()
            isRunning = true
            return true
        }
        guard let proc = ioProcID, activeDeviceID != kAudioObjectUnknown else {
            isRunning = false
            return false
        }
        if isRunning && isCoreAudioDeviceActuallyRunning(activeDeviceID) {
            return true
        }
        let st = AudioDeviceStart(activeDeviceID, proc)
        isRunning = (st == noErr)
        return isRunning
    }

    public func resumeHardware() -> Bool {
        ensureHardwareRunning()
    }

    public func stopAndRelease() {
        controlLock.lock()
        defer { controlLock.unlock() }
        stopLocked(releaseHog: true)
    }

    private func stopLocked(releaseHog: Bool) {
        if virtualCaptureConfig != nil {
            virtualStateLock.lock()
            virtualStopRequested = true
            virtualPaused = false
            let sem = virtualExitSemaphore
            virtualExitSemaphore = nil
            virtualStateLock.unlock()
            _ = sem?.wait(timeout: .now() + 1.0)
            isRunning = false
            if releaseHog {
                activeDeviceID = kAudioObjectUnknown
                activeConfig = nil
            }
            return
        }

        if let proc = ioProcID, activeDeviceID != kAudioObjectUnknown {
            if isRunning {
                AudioDeviceStop(activeDeviceID, proc)
            }
            AudioDeviceDestroyIOProcID(activeDeviceID, proc)
            ioProcID = nil
            isRunning = false
        }

        if let orig = originalPhysicalFormat {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioStreamPropertyPhysicalFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var asbd = orig.asbd
            _ = AudioObjectSetPropertyData(orig.streamID, &addr, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &asbd)
            originalPhysicalFormat = nil
        }

        if releaseHog && hogActiveDeviceID != kAudioObjectUnknown {
            _ = setHogMode(hogActiveDeviceID, enable: false)
            hogActiveDeviceID = kAudioObjectUnknown
        }

        if releaseHog {
            activeDeviceID = kAudioObjectUnknown
            activeConfig = nil
        }
    }

    // MARK: - CoreAudio HAL Property Setters

    private func setHogMode(_ devID: AudioDeviceID, enable: Bool) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(devID, &addr) else { return false }
        var pid: pid_t = enable ? getpid() : -1
        let status = AudioObjectSetPropertyData(devID, &addr, 0, nil, UInt32(MemoryLayout<pid_t>.size), &pid)
        return status == noErr
    }

    private func setNominalSampleRate(_ devID: AudioDeviceID, rate: Double) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var r = Float64(rate)
        return AudioObjectSetPropertyData(devID, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &r) == noErr
    }

    private func tryEnableIntegerPhysicalFormat(devID: AudioDeviceID, sampleRate: Double, desiredBits: Int, channels: Int) -> Bool {
        guard let streamID = deviceManager.outputStreamIDs(devID).first else { return false }
        let available = deviceManager.availablePhysicalFormats(for: streamID)

        // Find best non-mixable signed integer format matching sample rate (prefer >= desiredBits)
        let candidates = available.filter { r in
            let f = r.mFormat
            let rateOK = sampleRate >= r.mSampleRateRange.mMinimum - 1 && sampleRate <= r.mSampleRateRange.mMaximum + 1
            let isInt = f.mFormatID == kAudioFormatLinearPCM &&
                (f.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0 &&
                (f.mFormatFlags & kAudioFormatFlagIsFloat) == 0 &&
                (f.mFormatFlags & kAudioFormatFlagIsNonMixable) != 0 &&
                Int(f.mChannelsPerFrame) >= channels
            return rateOK && isInt
        }

        guard let best = candidates.sorted(by: { a, b in
            let aDiff = Int(a.mFormat.mBitsPerChannel) - desiredBits
            let bDiff = Int(b.mFormat.mBitsPerChannel) - desiredBits
            if (aDiff >= 0) != (bDiff >= 0) { return aDiff >= 0 }
            return abs(aDiff) < abs(bDiff)
        }).first else {
            return false
        }

        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyPhysicalFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        // Save original physical format to restore on stop
        if originalPhysicalFormat == nil {
            var orig = AudioStreamBasicDescription()
            var sz = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            if AudioObjectGetPropertyData(streamID, &addr, 0, nil, &sz, &orig) == noErr {
                originalPhysicalFormat = (streamID, orig)
            }
        }

        var targetASBD = best.mFormat
        targetASBD.mSampleRate = sampleRate
        return AudioObjectSetPropertyData(streamID, &addr, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &targetASBD) == noErr
    }

    private func readStreamVirtualOrPhysicalFormat(devID: AudioDeviceID, preferPhysical: Bool) -> AudioStreamBasicDescription {
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if preferPhysical, let streamID = deviceManager.outputStreamIDs(devID).first {
            var physAddr = AudioObjectPropertyAddress(
                mSelector: kAudioStreamPropertyPhysicalFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(streamID, &physAddr, 0, nil, &size, &asbd) == noErr {
                return asbd
            }
        }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &asbd)
        return asbd
    }

    // MARK: - Real-Time CoreAudio IOProc Callback (0 Locks, 0 Heap Allocations)

    private static let ioProcCallback: AudioDeviceIOProc = { _, _, _, _, outOutputData, _, inClientData in
        guard let clientData = inClientData else { return noErr }
        let ctx = Unmanaged<RTContext>.fromOpaque(clientData).takeUnretainedValue()
        pd_ring_record_io_callback(ctx.ringBuffer)

        let abl = UnsafeMutableAudioBufferListPointer(outOutputData)
        guard !abl.isEmpty else { return noErr }

        // Zero output buffers first for safety
        for i in 0..<abl.count {
            if let ptr = abl[i].mData {
                memset(ptr, 0, Int(abl[i].mDataByteSize))
            }
        }

        let firstBuf = abl[0]
        guard firstBuf.mData != nil, firstBuf.mDataByteSize > 0 else { return noErr }

        let outChannels = ctx.physicalIsNonInterleaved ? abl.count : max(1, Int(firstBuf.mNumberChannels))
        let outBytesPerSample = max(1, ctx.physicalBytesPerFrame / (ctx.physicalIsNonInterleaved ? 1 : outChannels))
        let framesRequested = Int(firstBuf.mDataByteSize) / max(1, ctx.physicalBytesPerFrame)
        guard framesRequested > 0 else { return noErr }

        let inChannels = ctx.inputChannels
        let inBytesPerSample = ctx.inputFormat.bytesPerSample
        let inFrameStride = inChannels * inBytesPerSample
        let bytesNeeded = framesRequested * inFrameStride
        guard bytesNeeded <= ctx.scratchCapacityBytes else { return noErr }

        // Check lock-free RT manual-skip fade-out ramp (relaxed load: 0 overhead during normal playback)
        var rtFadeElapsed: UInt32 = 0
        var rtFadeTotal: UInt32 = 0
        pd_ring_get_rt_fadeout(ctx.ringBuffer, &rtFadeElapsed, &rtFadeTotal)
        let isRTFading = (rtFadeTotal > 0)
        if isRTFading && rtFadeElapsed >= rtFadeTotal {
            // Output buffer is already zeroed above; hold silence until incoming track flushes & starts.
            return noErr
        }

        // Atomically acknowledge any pending lock-free flush AND read strictly whole frames (`k * inFrameStride`)
        // so `read_pos` never drifts out of frame alignment and never underflows against `write_pos`.
        let bytesRead = pd_ring_read_aligned(ctx.ringBuffer, ctx.scratchPtr, bytesNeeded, inFrameStride)
        if bytesRead == bytesNeeded {
            if !pd_ring_is_intentional_drain(ctx.ringBuffer) {
                pd_ring_arm_underrun_tracking(ctx.ringBuffer)
            }
        } else if !isRTFading
            && !pd_ring_is_intentional_drain(ctx.ringBuffer)
            && pd_ring_is_underrun_tracking_armed(ctx.ringBuffer) {
            pd_ring_record_io_underrun(ctx.ringBuffer)
        }
        let framesRead = bytesRead / inFrameStride
        guard framesRead > 0 else {
            if isRTFading {
                pd_ring_advance_rt_fadeout(ctx.ringBuffer, UInt32(framesRequested))
            }
            return noErr
        }

        // Fast path: Direct bit-exact integer copy when input & output formats match exactly (and no RT fade active)!
        if !isRTFading && !ctx.physicalIsNonInterleaved && !ctx.physicalIsFloat && !ctx.physicalIsBigEndian && inChannels == outChannels {
            if ctx.inputFormat == .s16 && ctx.physicalBitsPerChannel == 16 && outBytesPerSample == 2 {
                memcpy(firstBuf.mData!, ctx.scratchPtr, framesRead * inFrameStride)
                return noErr
            }
            if (ctx.inputFormat == .s32 || ctx.inputFormat == .dop24) && ctx.physicalBitsPerChannel == 32 && outBytesPerSample == 4 {
                memcpy(firstBuf.mData!, ctx.scratchPtr, framesRead * inFrameStride)
                return noErr
            }
            if (ctx.inputFormat == .s32 || ctx.inputFormat == .dop24) && ctx.physicalBitsPerChannel == 24 && outBytesPerSample == 3 {
                // Bit-exact 24-bit packed output (top 24 bits of Int32 -> 3 little-endian bytes, 0 float math!)
                let src = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Int32.self, capacity: framesRead * inChannels)
                let dst = firstBuf.mData!.assumingMemoryBound(to: UInt8.self)
                let total = framesRead * inChannels
                for i in 0..<total {
                    let v = UInt32(bitPattern: src[i])
                    dst[i * 3] = UInt8((v >> 8) & 0xFF)
                    dst[i * 3 + 1] = UInt8((v >> 16) & 0xFF)
                    dst[i * 3 + 2] = UInt8((v >> 24) & 0xFF)
                }
                return noErr
            }
        }

        // Fast path: Interleaved Float32 -> Interleaved Float32 (with unconditional hearing-safety NaN/Inf/[-1, 1] clamp!)
        if !isRTFading && !ctx.physicalIsNonInterleaved && ctx.physicalIsFloat && ctx.inputFormat == .f32 && inChannels == outChannels {
            let src = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Float.self, capacity: framesRead * inChannels)
            let dst = firstBuf.mData!.assumingMemoryBound(to: Float.self)
            let total = framesRead * inChannels
            for i in 0..<total {
                dst[i] = CoreAudioHALOutput.sanitizeOutputFloat(src[i])
            }
            return noErr
        }

        // General zero-allocation format adapter (handles float32 output, non-interleaved streams, 16->24/32 bit promotion, & RT manual fadeout)
        for f in 0..<framesRead {
            let frameGain: Double
            if isRTFading {
                let p = min(1.0, Double(rtFadeElapsed &+ UInt32(f)) / Double(rtFadeTotal))
                frameGain = 0.5 * (1.0 + cos(.pi * p))
            } else {
                frameGain = 1.0
            }

            for c in 0..<outChannels {
                let srcCh = c < inChannels ? c : (inChannels - 1)
                let idx = f * inChannels + srcCh

                if ctx.physicalIsFloat {
                    let sample: Float
                    switch ctx.inputFormat {
                    case .s16:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Int16.self, capacity: framesRead * inChannels)
                        sample = Float(Double(p[idx]) * (1.0 / 32768.0) * frameGain)
                    case .s32, .dop24:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Int32.self, capacity: framesRead * inChannels)
                        sample = Float(Double(p[idx]) * (1.0 / 2147483648.0) * frameGain)
                    case .f32:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Float.self, capacity: framesRead * inChannels)
                        sample = CoreAudioHALOutput.sanitizeOutputFloat(p[idx] * Float(frameGain))
                    case .f64:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Double.self, capacity: framesRead * inChannels)
                        sample = Float(CoreAudioHALOutput.sanitizeOutputDouble(p[idx] * frameGain))
                    }

                    if ctx.physicalIsNonInterleaved {
                        let dst = abl[c].mData!.assumingMemoryBound(to: Float.self)
                        dst[f] = sample
                    } else {
                        let dst = firstBuf.mData!.assumingMemoryBound(to: Float.self)
                        dst[f * outChannels + c] = sample
                    }
                } else {
                    // Integer physical destination (bit-exact integer widening/shifting when not RT-fading!)
                    let val32: Int32
                    switch ctx.inputFormat {
                    case .s16:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Int16.self, capacity: framesRead * inChannels)
                        let raw32 = Int32(p[idx]) << 16
                        val32 = isRTFading ? Int32((Double(raw32) * frameGain).rounded(.toNearestOrEven)) : raw32
                    case .s32, .dop24:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Int32.self, capacity: framesRead * inChannels)
                        val32 = isRTFading ? Int32((Double(p[idx]) * frameGain).rounded(.toNearestOrEven)) : p[idx]
                    case .f32:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Float.self, capacity: framesRead * inChannels)
                        let safe = CoreAudioHALOutput.sanitizeOutputFloat(p[idx] * Float(frameGain))
                        let clamped = max(-1.0, min(0.9999999, safe))
                        val32 = Int32(clamped * 2147483647.0)
                    case .f64:
                        let p = UnsafeRawPointer(ctx.scratchPtr).bindMemory(to: Double.self, capacity: framesRead * inChannels)
                        let safe = CoreAudioHALOutput.sanitizeOutputDouble(p[idx] * frameGain)
                        let clamped = max(-1.0, min(0.9999999995, safe))
                        val32 = Int32((clamped * 2_147_483_647.0).rounded(.toNearestOrEven))
                    }

                    let targetPtr: UnsafeMutableRawPointer = ctx.physicalIsNonInterleaved ? abl[c].mData! : firstBuf.mData!
                    let elemIndex = ctx.physicalIsNonInterleaved ? f : (f * outChannels + c)

                    if outBytesPerSample == 4 {
                        let shift = ctx.physicalIsAlignedHigh ? 0 : (32 - ctx.physicalBitsPerChannel)
                        let outVal = val32 >> shift
                        let dst = targetPtr.assumingMemoryBound(to: Int32.self)
                        dst[elemIndex] = ctx.physicalIsBigEndian ? outVal.bigEndian : outVal
                    } else if outBytesPerSample == 3 {
                        let u = UInt32(bitPattern: val32)
                        let dst = targetPtr.assumingMemoryBound(to: UInt8.self)
                        let off = elemIndex * 3
                        if ctx.physicalIsBigEndian {
                            dst[off] = UInt8((u >> 24) & 0xFF)
                            dst[off + 1] = UInt8((u >> 16) & 0xFF)
                            dst[off + 2] = UInt8((u >> 8) & 0xFF)
                        } else {
                            dst[off] = UInt8((u >> 8) & 0xFF)
                            dst[off + 1] = UInt8((u >> 16) & 0xFF)
                            dst[off + 2] = UInt8((u >> 24) & 0xFF)
                        }
                    } else if outBytesPerSample == 2 {
                        let s16 = Int16(truncatingIfNeeded: val32 >> 16)
                        let dst = targetPtr.assumingMemoryBound(to: Int16.self)
                        dst[elemIndex] = ctx.physicalIsBigEndian ? s16.bigEndian : s16
                    }
                }
            }
        }

        if isRTFading {
            pd_ring_advance_rt_fadeout(ctx.ringBuffer, UInt32(framesRequested))
        }

        return noErr
    }

    /// Pure offline frame-packer mirroring the exact bit-exact integer packing paths inside `ioProcCallback`
    /// (used by automated tests & sandbox benchmarks without touching any CoreAudio hardware).
    public static func packInterleavedInteger(
        inputData: Data,
        inputFormat: AudioSampleFormat,
        frameCount: Int,
        channels: Int,
        physicalBitsPerChannel: Int,
        physicalBytesPerSample: Int
    ) -> Data {
        guard frameCount > 0, channels > 0 else { return Data() }
        let total = frameCount * channels
        var out = Data(count: total * physicalBytesPerSample)

        inputData.withUnsafeBytes { rawIn in
            out.withUnsafeMutableBytes { rawOut in
                if inputFormat == .s16 && physicalBitsPerChannel == 16 && physicalBytesPerSample == 2 {
                    memcpy(rawOut.baseAddress!, rawIn.baseAddress!, total * 2)
                    return
                }
                if (inputFormat == .s32 || inputFormat == .dop24) && physicalBitsPerChannel == 32 && physicalBytesPerSample == 4 {
                    memcpy(rawOut.baseAddress!, rawIn.baseAddress!, total * 4)
                    return
                }
                if (inputFormat == .s32 || inputFormat == .dop24) && physicalBitsPerChannel == 24 && physicalBytesPerSample == 3 {
                    let src = rawIn.bindMemory(to: Int32.self)
                    let dst = rawOut.bindMemory(to: UInt8.self)
                    for i in 0..<total {
                        let v = UInt32(bitPattern: src[i])
                        dst[i * 3] = UInt8((v >> 8) & 0xFF)
                        dst[i * 3 + 1] = UInt8((v >> 16) & 0xFF)
                        dst[i * 3 + 2] = UInt8((v >> 24) & 0xFF)
                    }
                    return
                }

                for i in 0..<total {
                    let val32: Int32
                    switch inputFormat {
                    case .s16:
                        val32 = Int32(rawIn.bindMemory(to: Int16.self)[i]) << 16
                    case .s32, .dop24:
                        val32 = rawIn.bindMemory(to: Int32.self)[i]
                    case .f32:
                        let c = max(-1.0, min(0.9999999, rawIn.bindMemory(to: Float.self)[i]))
                        val32 = Int32(c * 2_147_483_647.0)
                    case .f64:
                        let c = max(-1.0, min(0.9999999995, rawIn.bindMemory(to: Double.self)[i]))
                        val32 = Int32((c * 2_147_483_647.0).rounded(.toNearestOrEven))
                    }

                    if physicalBytesPerSample == 4 {
                        rawOut.bindMemory(to: Int32.self)[i] = val32
                    } else if physicalBytesPerSample == 3 {
                        let u = UInt32(bitPattern: val32)
                        let dst = rawOut.bindMemory(to: UInt8.self)
                        dst[i * 3] = UInt8((u >> 8) & 0xFF)
                        dst[i * 3 + 1] = UInt8((u >> 16) & 0xFF)
                        dst[i * 3 + 2] = UInt8((u >> 24) & 0xFF)
                    } else if physicalBytesPerSample == 2 {
                        rawOut.bindMemory(to: Int16.self)[i] = Int16(truncatingIfNeeded: val32 >> 16)
                    }
                }
            }
        }
        return out
    }
}
