import Foundation
import CAudioBridge

/// Reason why a natural track transition fell back to sample-accurate gapless playback instead of crossfading.
public enum CrossfadeSkipReason: String, Sendable, Equatable {
    case disabled
    case dsdDoPProtected
    case incompatibleChannels
    case hardwareFormatSwitchRequired
    case cueSeamlessProtected
    case sameAlbumConsecutive
    case trackTooShort
}

/// Objective per-transition diagnostic snapshot emitted off the real-time audio thread
/// whenever a natural track boundary completes, aborts, or falls back to gapless while crossfade is enabled.
public struct CrossfadeTransitionDiagnostics: Codable, Sendable, Equatable {
    public let timestampISO8601: String
    public let outgoingTrackID: String
    public let outgoingTitle: String
    public let incomingTrackID: String
    public let incomingTitle: String
    public let outgoingSampleRate: Int
    public let incomingSampleRate: Int
    public let activeHALSampleRate: Double
    public let activeHALFormat: String
    /// `"crossfade"` | `"gapless"` | `"aborted"`
    public let outcome: String
    public let crossfadeSkipReason: String?
    public let plannedFadeSec: Double
    public let scheduledFadeSec: Double
    public let actualFadeSec: Double
    public let decodedRemainingA: Double
    /// Wall-clock seconds spent asynchronously opening Track B inside `PreopenSlot` (`nil` if never preopened).
    public let preopenReadyTime: Double?
    /// Wall-clock seconds that Track B was ready ahead of crossfade entry (`nil` if not preopened before entry).
    public let preopenLeadTimeSec: Double?
    public let totalFadeFrames: Int
    public let actualFramesMixed: Int
    public let outgoingEarlyEOF: Bool
    public let incomingFIFODepletionCount: Int
    public let ringBufferUnderrunCount: UInt64
    public let outgoingPeak: Double
    public let outgoingRMS: Double
    public let incomingPeak: Double
    public let incomingRMS: Double
    public let mixedPeak: Double
    public let mixedRMS: Double

    public init(
        timestampISO8601: String = ISO8601DateFormatter().string(from: Date()),
        outgoingTrackID: String,
        outgoingTitle: String,
        incomingTrackID: String,
        incomingTitle: String,
        outgoingSampleRate: Int,
        incomingSampleRate: Int,
        activeHALSampleRate: Double,
        activeHALFormat: String,
        outcome: String,
        crossfadeSkipReason: String?,
        plannedFadeSec: Double,
        scheduledFadeSec: Double,
        actualFadeSec: Double,
        decodedRemainingA: Double,
        preopenReadyTime: Double?,
        preopenLeadTimeSec: Double?,
        totalFadeFrames: Int,
        actualFramesMixed: Int,
        outgoingEarlyEOF: Bool,
        incomingFIFODepletionCount: Int,
        ringBufferUnderrunCount: UInt64,
        outgoingPeak: Double,
        outgoingRMS: Double,
        incomingPeak: Double,
        incomingRMS: Double,
        mixedPeak: Double,
        mixedRMS: Double
    ) {
        self.timestampISO8601 = timestampISO8601
        self.outgoingTrackID = outgoingTrackID
        self.outgoingTitle = outgoingTitle
        self.incomingTrackID = incomingTrackID
        self.incomingTitle = incomingTitle
        self.outgoingSampleRate = outgoingSampleRate
        self.incomingSampleRate = incomingSampleRate
        self.activeHALSampleRate = activeHALSampleRate
        self.activeHALFormat = activeHALFormat
        self.outcome = outcome
        self.crossfadeSkipReason = crossfadeSkipReason
        self.plannedFadeSec = plannedFadeSec
        self.scheduledFadeSec = scheduledFadeSec
        self.actualFadeSec = actualFadeSec
        self.decodedRemainingA = decodedRemainingA
        self.preopenReadyTime = preopenReadyTime
        self.preopenLeadTimeSec = preopenLeadTimeSec
        self.totalFadeFrames = totalFadeFrames
        self.actualFramesMixed = actualFramesMixed
        self.outgoingEarlyEOF = outgoingEarlyEOF
        self.incomingFIFODepletionCount = incomingFIFODepletionCount
        self.ringBufferUnderrunCount = ringBufferUnderrunCount
        self.outgoingPeak = outgoingPeak
        self.outgoingRMS = outgoingRMS
        self.incomingPeak = incomingPeak
        self.incomingRMS = incomingRMS
        self.mixedPeak = mixedPeak
        self.mixedRMS = mixedRMS
    }
}

/// Asynchronous background JSONL logger for `CrossfadeTransitionDiagnostics`.
/// Runs strictly on a low-priority serial `.utility` queue — NEVER invoked from CoreAudio RT threads.
public final class CrossfadeDiagnosticsLogger: @unchecked Sendable {
    public static let shared = CrossfadeDiagnosticsLogger()

    private let ioQueue = DispatchQueue(label: "com.tapeamp.crossfade.diagnostics.io", qos: .utility)
    private let maxLogBytes: UInt64 = 512 * 1024

    public static var defaultLogFileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Logs/TapeAmp/crossfade_transitions.jsonl")
    }

    public func appendAsync(_ record: CrossfadeTransitionDiagnostics, to customURL: URL? = nil) {
        let targetURL = customURL ?? Self.defaultLogFileURL
        guard let url = targetURL else { return }
        ioQueue.async { [maxLogBytes] in
            do {
                let dir = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                var line = try encoder.encode(record)
                line.append(0x0A) // '\n'

                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let size = attrs[.size] as? UInt64,
                   size >= maxLogBytes {
                    let rotated = url.deletingPathExtension().appendingPathExtension("prev.jsonl")
                    try? FileManager.default.removeItem(at: rotated)
                    try? FileManager.default.moveItem(at: url, to: rotated)
                }

                if FileManager.default.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    try line.write(to: url, options: .atomic)
                }
            } catch {
                // Diagnostic persistence must never disturb audio playback.
            }
        }
    }
}

/// Running peak & RMS statistics accumulated across mixed transition frames (zero extra allocations).
public struct CrossfadeMixLevelStats: Sendable, Equatable {
    public let outgoingPeak: Double
    public let outgoingRMS: Double
    public let incomingPeak: Double
    public let incomingRMS: Double
    public let mixedPeak: Double
    public let mixedRMS: Double
}

/// Deterministic decision produced by `CrossfadePlanner` for a natural outgoing -> incoming transition.
public enum CrossfadeDecision: Sendable, Equatable {
    case crossfade(durationSeconds: Double)
    case sequentialFade(fadeOutSeconds: Double, fadeInSeconds: Double)
    case gapless(reason: CrossfadeSkipReason)

    public var activeDurationSeconds: Double? {
        switch self {
        case .crossfade(let d): return d
        case .sequentialFade(let outSec, let inSec): return outSec + inSec
        case .gapless: return nil
        }
    }
}

/// Pure, deterministic eligibility & duration planner for automatic natural track transitions
/// (both overlapping Equal-Power Crossfade and non-overlapping Sequential Fade Out / Fade In).
public enum CrossfadePlanner {
    public static let minimumTrackDurationSeconds: Double = 3.0
    public static let minimumEffectiveFadeSeconds: Double = 0.5
    public static let minimumSequentialHalfFadeSeconds: Double = 0.25
    public static let maxTrackFraction: Double = 0.35
    public static let cueBoundaryToleranceFrames: Int64 = 4410

    public static func evaluate(
        config: CrossfadeConfiguration,
        outgoingTrack: PlayableTrackDescriptor,
        incomingTrack: PlayableTrackDescriptor,
        outgoingDuration: Double,
        incomingDuration: Double,
        outgoingUsesDoP: Bool,
        incomingUsesDoP: Bool,
        outgoingChannels: Int,
        incomingChannels: Int,
        requiresHALReconfigureAfterFade: Bool = false
    ) -> CrossfadeDecision {
        guard config.mode == .crossfade else {
            return .gapless(reason: .disabled)
        }

        // Native DSD-over-PCM frames embed 0x05/0xFA markers and cannot be linearly mixed without corruption.
        if outgoingUsesDoP || incomingUsesDoP {
            return .gapless(reason: .dsdDoPProtected)
        }

        // Allow stereo/mono mixing cleanly; fall back to gapless for mismatched multichannel surround layouts.
        if outgoingChannels <= 0 || incomingChannels <= 0
            || (outgoingChannels != incomingChannels && (outgoingChannels > 2 || incomingChannels > 2)) {
            return .gapless(reason: .incompatibleChannels)
        }

        // Prevent mid-intro CoreAudio HAL stop/restart stutter (~200ms) when consecutive tracks require
        // a different hardware sample rate (Auto-SR) or integer bit-depth format after crossfade.
        if requiresHALReconfigureAfterFade {
            return .gapless(reason: .hardwareFormatSwitchRequired)
        }

        // Protect contiguous subtracks inside the same single-file CUE image by default.
        if config.protectCueSheetSeamless && isCueSeamlessBoundary(outgoing: outgoingTrack, incoming: incomingTrack) {
            return .gapless(reason: .cueSeamlessProtected)
        }

        // Optional Apple Music-style album-aware skip for consecutive tracks on the same album.
        if config.skipConsecutiveAlbumTracks && isSameAlbumConsecutive(outgoing: outgoingTrack, incoming: incomingTrack) {
            return .gapless(reason: .sameAlbumConsecutive)
        }

        guard outgoingDuration.isFinite, incomingDuration.isFinite,
              outgoingDuration >= minimumTrackDurationSeconds,
              incomingDuration >= minimumTrackDurationSeconds else {
            return .gapless(reason: .trackTooShort)
        }

        let maxAllowedByLength = min(outgoingDuration, incomingDuration) * maxTrackFraction
        let effectiveDuration = min(config.clampedDuration, maxAllowedByLength)
        guard effectiveDuration >= minimumEffectiveFadeSeconds else {
            return .gapless(reason: .trackTooShort)
        }
        return .crossfade(durationSeconds: effectiveDuration)
    }

    /// Evaluates eligibility and exact fade-out / fade-in half-durations for non-overlapping Sequential Fade.
    /// Because tracks hand off at absolute `0.0` silence, cross-sample-rate and cross-bit-depth HAL switches
    /// succeed cleanly without skipping or stuttering!
    public static func evaluateSequentialFade(
        config: CrossfadeConfiguration,
        outgoingTrack: PlayableTrackDescriptor,
        incomingTrack: PlayableTrackDescriptor,
        outgoingDuration: Double,
        incomingDuration: Double,
        outgoingUsesDoP: Bool,
        incomingUsesDoP: Bool
    ) -> CrossfadeDecision {
        guard config.mode == .fadeOutIn else {
            return .gapless(reason: .disabled)
        }

        if outgoingUsesDoP || incomingUsesDoP {
            return .gapless(reason: .dsdDoPProtected)
        }

        if config.protectCueSheetSeamless && isCueSeamlessBoundary(outgoing: outgoingTrack, incoming: incomingTrack) {
            return .gapless(reason: .cueSeamlessProtected)
        }

        if config.skipConsecutiveAlbumTracks && isSameAlbumConsecutive(outgoing: outgoingTrack, incoming: incomingTrack) {
            return .gapless(reason: .sameAlbumConsecutive)
        }

        guard outgoingDuration.isFinite, incomingDuration.isFinite,
              outgoingDuration >= minimumTrackDurationSeconds,
              incomingDuration >= minimumTrackDurationSeconds else {
            return .gapless(reason: .trackTooShort)
        }

        let halfTarget = config.clampedDuration * 0.5
        let fadeOutSec = min(halfTarget, outgoingDuration * maxTrackFraction)
        let fadeInSec = min(halfTarget, incomingDuration * maxTrackFraction)
        guard fadeOutSec >= minimumSequentialHalfFadeSeconds,
              fadeInSec >= minimumSequentialHalfFadeSeconds else {
            return .gapless(reason: .trackTooShort)
        }
        return .sequentialFade(fadeOutSeconds: fadeOutSec, fadeInSeconds: fadeInSec)
    }

    public static func isCueSeamlessBoundary(
        outgoing: PlayableTrackDescriptor,
        incoming: PlayableTrackDescriptor
    ) -> Bool {
        guard outgoing.cueEndFrame > 0, incoming.cueStartFrame > 0 else { return false }
        let sameBacking: Bool
        if !outgoing.backingSourceKey.isEmpty && !incoming.backingSourceKey.isEmpty {
            sameBacking = (outgoing.backingSourceKey == incoming.backingSourceKey)
        } else if let lpA = outgoing.localFilePath, let lpB = incoming.localFilePath, !lpA.isEmpty {
            sameBacking = (lpA == lpB)
        } else {
            sameBacking = false
        }
        guard sameBacking else { return false }
        return abs(outgoing.cueEndFrame - incoming.cueStartFrame) <= cueBoundaryToleranceFrames
    }

    public static func isSameAlbumConsecutive(
        outgoing: PlayableTrackDescriptor,
        incoming: PlayableTrackDescriptor
    ) -> Bool {
        let normAlbumA = outgoing.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normAlbumB = incoming.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normAlbumA.isEmpty,
              !normAlbumB.isEmpty,
              normAlbumA != "未知专辑",
              normAlbumA != "unknown album" else {
            return false
        }

        let sameAlbum: Bool
        if !outgoing.albumGroupingKey.isEmpty && !incoming.albumGroupingKey.isEmpty {
            sameAlbum = (outgoing.albumGroupingKey == incoming.albumGroupingKey)
        } else {
            let artistA = outgoing.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let artistB = incoming.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            sameAlbum = (normAlbumA == normAlbumB) && (artistA == artistB)
        }
        guard sameAlbum else { return false }

        let discA = max(1, outgoing.discNumber)
        let discB = max(1, incoming.discNumber)
        if discA == discB {
            return outgoing.trackNumber > 0 && incoming.trackNumber == outgoing.trackNumber + 1
        }
        if discB == discA + 1 {
            return incoming.trackNumber == 1
        }
        return false
    }
}

/// Equal-power crossfade gain law and transparent peak soft-limiter for 64-bit audio mixing.
public enum CrossfadeCurve {
    /// Smoothstep equal-power cosine/sine curve: `gOut^2 + gIn^2 == 1.0` across `[0, 1]`,
    /// with zero initial/terminal slope (`s = p^2 * (3 - 2p)`) so outgoing vocals aren't
    /// abruptly pushed down and incoming intros glide in gently without barging in early.
    @inline(__always)
    public static func equalPowerGains(progress: Double) -> (outgoing: Double, incoming: Double) {
        if !progress.isFinite || progress <= 0.0 {
            return (1.0, 0.0)
        }
        if progress >= 1.0 {
            return (0.0, 1.0)
        }
        let s = progress * progress * (3.0 - 2.0 * progress)
        let angle = s * (.pi * 0.5)
        return (cos(angle), sin(angle))
    }

    /// Transparent soft peak limiter: bit-transparent linear pass-through for `|x| <= 0.98`,
    /// smoothly approaching `±0.999` above threshold to prevent hard clipping on loud correlated overlaps.
    @inline(__always)
    public static func softLimit(_ sample: Double) -> Double {
        guard sample.isFinite else { return 0.0 }
        let threshold = 0.98
        let headroom = 0.019
        let mag = abs(sample)
        if mag <= threshold {
            return sample
        }
        let limited = threshold + headroom * tanh((mag - threshold) / headroom)
        return sample >= 0.0 ? limited : -limited
    }
}

/// Raised-cosine gain law for non-overlapping Sequential Fade (`Fade Out / Fade In`).
/// Zero first derivative at both endpoints (`p = 0` and `p = 1`) ensures silky, click-free attenuation and entry.
public enum SequentialFadeCurve {
    /// Raised cosine fade-out: `1.0 -> 0.0` via `0.5 * (1 + cos(pi * p))`.
    @inline(__always)
    public static func fadeOutGain(progress: Double) -> Double {
        if !progress.isFinite || progress <= 0.0 { return 1.0 }
        if progress >= 1.0 { return 0.0 }
        return 0.5 * (1.0 + cos(.pi * progress))
    }

    /// Raised cosine fade-in: `0.0 -> 1.0` via `0.5 * (1 - cos(pi * p))`.
    @inline(__always)
    public static func fadeInGain(progress: Double) -> Double {
        if !progress.isFinite || progress <= 0.0 { return 0.0 }
        if progress >= 1.0 { return 1.0 }
        return 0.5 * (1.0 - cos(.pi * progress))
    }
}

/// Single-stream 64-bit raised-cosine fade processor for Sequential Fade (`Fade Out / Fade In`).
/// Applies zero-clipping attenuation (`0 <= gain <= 1`) and packs directly into the active HAL format
/// with TPDF dither for integer outputs so Pure Direct / Hog / Integer mode continues uninterrupted.
public final class SequentialFadeProcessor {
    public enum Direction: Sendable, Equatable {
        case fadeOut
        case fadeIn
    }

    public let direction: Direction
    public let totalFrames: Int
    public let channels: Int
    public let outputFormat: AudioSampleFormat
    public let ditherMode: DitherMode

    public private(set) var framesProcessed: Int = 0
    private var ditherGenerator = TPDFDitherGenerator()
    private var scratchScaled: [Double] = []

    // Pre-gain source & post-gain output level telemetry
    private var sourcePeakAccum: Double = 0.0
    private var sourceSumSqAccum: Double = 0.0
    private var outputPeakAccum: Double = 0.0
    private var outputSumSqAccum: Double = 0.0
    private var statsSampleCount: Int = 0

    public init(
        direction: Direction,
        totalFrames: Int,
        channels: Int,
        outputFormat: AudioSampleFormat,
        ditherMode: DitherMode = .autoTPDF
    ) {
        self.direction = direction
        self.totalFrames = max(1, totalFrames)
        self.channels = max(1, channels)
        self.outputFormat = (outputFormat == .dop24) ? .f64 : outputFormat
        self.ditherMode = ditherMode
    }

    public var remainingFrames: Int {
        max(0, totalFrames - framesProcessed)
    }

    public var isComplete: Bool {
        framesProcessed >= totalFrames
    }

    public var sourcePeak: Double { sourcePeakAccum }
    public var sourceRMS: Double { statsSampleCount > 0 ? sqrt(sourceSumSqAccum / Double(statsSampleCount)) : 0.0 }
    public var outputPeak: Double { outputPeakAccum }
    public var outputRMS: Double { statsSampleCount > 0 ? sqrt(outputSumSqAccum / Double(statsSampleCount)) : 0.0 }
    public var totalSamplesMeasured: Int { statsSampleCount }
    public var outputSumSq: Double { outputSumSqAccum }

    /// Applies raised-cosine fade to `frameCount` frames.
    /// Any frames beyond `remainingFrames` pass at unity (`1.0`) for `.fadeIn` or silence (`0.0`) for `.fadeOut`.
    public func processChunk(
        data: Data,
        inputFormat: AudioSampleFormat,
        frameCount: Int,
        inputChannels: Int
    ) -> Data {
        guard frameCount > 0, inputChannels > 0 else { return Data() }
        let totalSamples = frameCount * channels
        if scratchScaled.count < totalSamples {
            scratchScaled = [Double](repeating: 0.0, count: totalSamples)
        }

        let invTotal = 1.0 / Double(totalFrames)
        let dir = direction
        var fadedFramesThisCall = 0

        data.withUnsafeBytes { raw in
            for f in 0..<frameCount {
                let globalIdx = framesProcessed + f
                let gain: Double
                let withinFade: Bool
                if globalIdx < totalFrames {
                    let p = Double(globalIdx) * invTotal
                    gain = (dir == .fadeOut)
                        ? SequentialFadeCurve.fadeOutGain(progress: p)
                        : SequentialFadeCurve.fadeInGain(progress: p)
                    withinFade = true
                    fadedFramesThisCall += 1
                } else {
                    gain = (dir == .fadeOut) ? 0.0 : 1.0
                    withinFade = false
                }

                let base = f * channels
                for c in 0..<channels {
                    let srcCh = c < inputChannels ? c : (inputChannels - 1)
                    let rawSample = DoublePCMFIFO.readNormalizedDouble(
                        raw: raw,
                        format: inputFormat,
                        index: f * inputChannels + srcCh
                    )
                    let safeIn = rawSample.isFinite ? max(-1.0, min(1.0, rawSample)) : 0.0
                    let outVal = safeIn * gain
                    scratchScaled[base + c] = outVal
                    if withinFade {
                        let absIn = abs(safeIn)
                        if absIn > sourcePeakAccum { sourcePeakAccum = absIn }
                        sourceSumSqAccum += safeIn * safeIn
                        let absOut = abs(outVal)
                        if absOut > outputPeakAccum { outputPeakAccum = absOut }
                        outputSumSqAccum += outVal * outVal
                    }
                }
            }
        }

        statsSampleCount += fadedFramesThisCall * channels
        framesProcessed = min(totalFrames, framesProcessed + fadedFramesThisCall)
        return packDoubles(scratchScaled, frameCount: frameCount)
    }

    private func packDoubles(_ samples: [Double], frameCount: Int) -> Data {
        let totalSamples = frameCount * channels
        let applyDither = (ditherMode == .autoTPDF)

        switch outputFormat {
        case .s16:
            var out = Data(count: totalSamples * MemoryLayout<Int16>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Int16.self)
                for i in 0..<totalSamples {
                    dst[i] = ditherGenerator.quantizeToInt16(samples[i], applyDither: applyDither)
                }
            }
            return out
        case .s32:
            var out = Data(count: totalSamples * MemoryLayout<Int32>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Int32.self)
                for i in 0..<totalSamples {
                    dst[i] = ditherGenerator.quantizeToInt24InInt32(samples[i], applyDither: applyDither)
                }
            }
            return out
        case .f32:
            var out = Data(count: totalSamples * MemoryLayout<Float>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Float.self)
                for i in 0..<totalSamples {
                    let v = samples[i]
                    dst[i] = Float(v.isFinite ? max(-1.0, min(1.0, v)) : 0.0)
                }
            }
            return out
        case .f64, .dop24:
            var out = Data(count: totalSamples * MemoryLayout<Double>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Double.self)
                for i in 0..<totalSamples {
                    let v = samples[i]
                    dst[i] = v.isFinite ? max(-1.0, min(1.0, v)) : 0.0
                }
            }
            return out
        }
    }
}

/// Double-precision interleaved PCM FIFO used to align arbitrary decoder/resampler chunk sizes
/// 1:1 with outgoing frames during crossfade, ensuring zero dropped or duplicated samples.
public final class DoublePCMFIFO {
    public let channels: Int
    private var storage: [Double] = []
    private var readOffset: Int = 0

    public init(channels: Int) {
        self.channels = max(1, channels)
    }

    public var availableSamples: Int {
        max(0, storage.count - readOffset)
    }

    public var availableFrames: Int {
        availableSamples / channels
    }

    public var isEmpty: Bool {
        availableFrames == 0
    }

    public func append(interleavedDoubles samples: UnsafeBufferPointer<Double>, frameCount: Int) {
        let count = frameCount * channels
        guard count > 0 else { return }
        compactIfNeeded()
        storage.append(contentsOf: samples.prefix(count))
    }

    public func append(
        data: Data,
        format: AudioSampleFormat,
        frameCount: Int,
        inputChannels: Int
    ) {
        guard frameCount > 0, inputChannels > 0 else { return }
        compactIfNeeded()
        let outSamples = frameCount * channels
        let oldCount = storage.count
        storage.reserveCapacity(oldCount + outSamples)
        storage.append(contentsOf: repeatElement(0.0, count: outSamples))

        data.withUnsafeBytes { raw in
            for f in 0..<frameCount {
                let dstBase = oldCount + f * channels
                for c in 0..<channels {
                    let srcCh = c < inputChannels ? c : (inputChannels - 1)
                    let idx = f * inputChannels + srcCh
                    storage[dstBase + c] = Self.readNormalizedDouble(raw: raw, format: format, index: idx)
                }
            }
        }
    }

    /// Pops up to `frameCount` frames into `destination`, returning the number of frames copied.
    @discardableResult
    public func popFrames(_ frameCount: Int, into destination: inout [Double]) -> Int {
        let toPop = min(max(0, frameCount), availableFrames)
        let samplesToPop = toPop * channels
        if destination.count < samplesToPop {
            destination = [Double](repeating: 0.0, count: samplesToPop)
        }
        guard samplesToPop > 0 else { return 0 }
        for i in 0..<samplesToPop {
            destination[i] = storage[readOffset + i]
        }
        readOffset += samplesToPop
        if readOffset >= storage.count {
            storage.removeAll(keepingCapacity: true)
            readOffset = 0
        } else if readOffset > 65536 && readOffset * 2 >= storage.count {
            storage.removeFirst(readOffset)
            readOffset = 0
        }
        return toPop
    }

    public func clear() {
        storage.removeAll(keepingCapacity: true)
        readOffset = 0
    }

    private func compactIfNeeded() {
        if readOffset > 0 && readOffset >= storage.count {
            storage.removeAll(keepingCapacity: true)
            readOffset = 0
        } else if readOffset > 65536 && readOffset * 2 >= storage.count {
            storage.removeFirst(readOffset)
            readOffset = 0
        }
    }

    @inline(__always)
    public static func readNormalizedDouble(
        raw: UnsafeRawBufferPointer,
        format: AudioSampleFormat,
        index: Int
    ) -> Double {
        switch format {
        case .s16:
            let src = raw.bindMemory(to: Int16.self)
            guard index < src.count else { return 0.0 }
            return Double(src[index]) * (1.0 / 32768.0)
        case .s32, .dop24:
            let src = raw.bindMemory(to: Int32.self)
            guard index < src.count else { return 0.0 }
            return Double(src[index]) * (1.0 / 2_147_483_648.0)
        case .f32:
            let src = raw.bindMemory(to: Float.self)
            guard index < src.count else { return 0.0 }
            return Double(src[index])
        case .f64:
            let src = raw.bindMemory(to: Double.self)
            guard index < src.count else { return 0.0 }
            return src[index]
        }
    }
}

/// Lightweight 64-bit `libsoxr` wrapper used only during mismatched-sample-rate crossfade windows
/// so Pure Direct main playback stays untouched while incoming audio aligns cleanly to the active HAL rate.
public final class TemporaryFloat64Resampler {
    private var handle: OpaquePointer?
    public let inRate: Double
    public let outRate: Double
    public let channels: Int
    private var scratchIn: [Double] = []
    private var scratchOut: [Double] = []

    public init?(
        inRate: Double,
        outRate: Double,
        channels: Int,
        quality: SoxrQualityTier,
        minimumPhase: Bool
    ) {
        guard inRate > 0, outRate > 0, channels > 0 else { return nil }
        let q: PDSoxrQuality
        switch quality {
        case .hq: q = PD_SOXR_QUALITY_HQ
        case .vhq: q = PD_SOXR_QUALITY_VHQ
        case .ultra32: q = PD_SOXR_QUALITY_32BIT
        }
        guard let r = pd_soxr_create_ex(inRate, outRate, Int32(channels), q, minimumPhase, true) else {
            return nil
        }
        self.handle = r
        self.inRate = inRate
        self.outRate = outRate
        self.channels = channels
    }

    deinit {
        if let h = handle {
            pd_soxr_destroy(h)
            handle = nil
        }
    }

    public func process(
        data: Data,
        format: AudioSampleFormat,
        frameCount: Int,
        inputChannels: Int,
        into fifo: DoublePCMFIFO
    ) {
        guard let h = handle, frameCount > 0, inputChannels > 0 else { return }
        let inSamples = frameCount * channels
        if scratchIn.count < inSamples {
            scratchIn = [Double](repeating: 0.0, count: inSamples)
        }
        data.withUnsafeBytes { raw in
            for f in 0..<frameCount {
                let dstBase = f * channels
                for c in 0..<channels {
                    let srcCh = c < inputChannels ? c : (inputChannels - 1)
                    scratchIn[dstBase + c] = DoublePCMFIFO.readNormalizedDouble(
                        raw: raw,
                        format: format,
                        index: f * inputChannels + srcCh
                    )
                }
            }
        }

        let ratio = outRate / inRate
        let outCap = Int(ceil(Double(frameCount) * ratio)) + 256
        let outSamplesNeeded = outCap * channels
        if scratchOut.count < outSamplesNeeded {
            scratchOut = [Double](repeating: 0.0, count: outSamplesNeeded)
        }

        var consumed: Int = 0
        let produced = scratchIn.withUnsafeBufferPointer { inPtr in
            scratchOut.withUnsafeMutableBufferPointer { outPtr in
                pd_soxr_process_f64(
                    h,
                    inPtr.baseAddress,
                    frameCount,
                    outPtr.baseAddress!,
                    outCap,
                    &consumed
                )
            }
        }
        if produced > 0 {
            scratchOut.withUnsafeBufferPointer { ptr in
                fifo.append(interleavedDoubles: ptr, frameCount: Int(produced))
            }
        }
    }

    public func flush(into fifo: DoublePCMFIFO) {
        guard let h = handle else { return }
        let outCap = 8192
        let outSamplesNeeded = outCap * channels
        if scratchOut.count < outSamplesNeeded {
            scratchOut = [Double](repeating: 0.0, count: outSamplesNeeded)
        }
        var consumed: Int = 0
        let produced = scratchOut.withUnsafeMutableBufferPointer { outPtr in
            pd_soxr_process_f64(h, nil, 0, outPtr.baseAddress!, outCap, &consumed)
        }
        if produced > 0 {
            scratchOut.withUnsafeBufferPointer { ptr in
                fifo.append(interleavedDoubles: ptr, frameCount: Int(produced))
            }
        }
    }
}

/// 64-bit double-precision equal-power crossfade mixer that packs directly into the active
/// CoreAudio HAL `inputFormat` (with TPDF dither for integer targets) so Pure Direct / Hog /
/// Integer playback transitions smoothly with ZERO IOProc stop or ring-buffer flush.
public final class CrossfadeMixer {
    public let totalFadeFrames: Int
    public let channels: Int
    public let outputFormat: AudioSampleFormat
    public let ditherMode: DitherMode

    public private(set) var framesMixed: Int = 0
    private var ditherGenerator = TPDFDitherGenerator()
    private var scratchA: [Double] = []
    private var scratchMixed: [Double] = []
    private var earlyEOFFastFinishStartGain: Double? = nil
    private var earlyEOFFastFinishTotalFrames: Int = 0
    private var earlyEOFFastFinishElapsedFrames: Int = 0

    // Objective level telemetry across all mixed frames (pre-gain outgoing/incoming vs post-mix output)
    private var outgoingPeakAccum: Double = 0.0
    private var outgoingSumSqAccum: Double = 0.0
    private var incomingPeakAccum: Double = 0.0
    private var incomingSumSqAccum: Double = 0.0
    private var mixedPeakAccum: Double = 0.0
    private var mixedSumSqAccum: Double = 0.0
    private var statsSampleCount: Int = 0

    public var levelStats: CrossfadeMixLevelStats {
        let denom = Double(max(1, statsSampleCount))
        return CrossfadeMixLevelStats(
            outgoingPeak: outgoingPeakAccum,
            outgoingRMS: statsSampleCount > 0 ? sqrt(outgoingSumSqAccum / denom) : 0.0,
            incomingPeak: incomingPeakAccum,
            incomingRMS: statsSampleCount > 0 ? sqrt(incomingSumSqAccum / denom) : 0.0,
            mixedPeak: mixedPeakAccum,
            mixedRMS: statsSampleCount > 0 ? sqrt(mixedSumSqAccum / denom) : 0.0
        )
    }

    /// Smoothly finishes ramping the incoming track from its exact current gain up to 1.0 over at most
    /// `maxRampFrames` when the outgoing track reaches real EOF earlier than its header duration estimate.
    public func notifyOutgoingEarlyEOF(maxRampFrames: Int) {
        guard earlyEOFFastFinishStartGain == nil, !isComplete else { return }
        let cap = max(1, maxRampFrames)
        guard remainingFrames > cap else { return }
        let currentGains = CrossfadeCurve.equalPowerGains(progress: progress)
        earlyEOFFastFinishStartGain = currentGains.incoming
        earlyEOFFastFinishTotalFrames = cap
        earlyEOFFastFinishElapsedFrames = 0
    }

    public init(
        totalFadeFrames: Int,
        channels: Int,
        outputFormat: AudioSampleFormat,
        ditherMode: DitherMode = .autoTPDF
    ) {
        self.totalFadeFrames = max(1, totalFadeFrames)
        self.channels = max(1, channels)
        self.outputFormat = (outputFormat == .dop24) ? .f64 : outputFormat
        self.ditherMode = ditherMode
    }

    public var remainingFrames: Int {
        if earlyEOFFastFinishStartGain != nil {
            return max(0, earlyEOFFastFinishTotalFrames - earlyEOFFastFinishElapsedFrames)
        }
        return max(0, totalFadeFrames - framesMixed)
    }

    public var isComplete: Bool {
        if earlyEOFFastFinishStartGain != nil {
            return earlyEOFFastFinishElapsedFrames >= earlyEOFFastFinishTotalFrames
        }
        return framesMixed >= totalFadeFrames
    }

    public var progress: Double {
        min(1.0, Double(framesMixed) / Double(totalFadeFrames))
    }

    /// Mixes `frameCount` output frames from outgoing PCM bytes + pre-aligned incoming `Double` frames.
    /// Both `outgoing` and `incoming` are expected at the active HAL sample rate.
    /// `applyVolume` and `channelBalance` should be passed as `(1.0, 0.0)` when already applied upstream by DSP.
    public func mixFrames(
        outgoingData: Data,
        outgoingFormat: AudioSampleFormat,
        outgoingFrameCount: Int,
        outgoingChannels: Int,
        incomingDoubles: [Double],
        incomingFrameCount: Int,
        frameCount: Int,
        softwareVolume: Float = 1.0,
        channelBalance: Float = 0.0
    ) -> Data {
        let count = min(max(0, frameCount), remainingFrames)
        guard count > 0 else { return Data() }

        let totalSamples = count * channels
        if scratchA.count < totalSamples {
            scratchA = [Double](repeating: 0.0, count: totalSamples)
        }
        if scratchMixed.count < totalSamples {
            scratchMixed = [Double](repeating: 0.0, count: totalSamples)
        }

        // Convert outgoing chunk into normalized Double (zero-padded if outgoing reached EOF slightly early)
        let validOutFrames = min(count, max(0, outgoingFrameCount))
        if validOutFrames > 0 && outgoingChannels > 0 {
            outgoingData.withUnsafeBytes { raw in
                for f in 0..<validOutFrames {
                    let base = f * channels
                    for c in 0..<channels {
                        let srcCh = c < outgoingChannels ? c : (outgoingChannels - 1)
                        scratchA[base + c] = DoublePCMFIFO.readNormalizedDouble(
                            raw: raw,
                            format: outgoingFormat,
                            index: f * outgoingChannels + srcCh
                        )
                    }
                }
            }
        }
        if validOutFrames < count {
            let start = validOutFrames * channels
            for i in start..<totalSamples {
                scratchA[i] = 0.0
            }
        }

        let validInFrames = min(count, max(0, incomingFrameCount))
        let clampedVol = Double(max(0.0, min(1.0, softwareVolume)))
        let bal = DSPConfiguration.clampBalance(channelBalance)
        let applyBalance = (abs(bal) >= 0.0001 && channels >= 2)
        let leftGain: Double = (applyBalance && bal > 0) ? max(0.0, 1.0 - Double(bal)) : 1.0
        let rightGain: Double = (applyBalance && bal < 0) ? max(0.0, 1.0 + Double(bal)) : 1.0
        let effLeft = leftGain * clampedVol
        let effRight = rightGain * clampedVol

        @inline(__always)
        func channelScale(_ c: Int) -> Double {
            if !applyBalance { return clampedVol }
            if c == 0 { return effLeft }
            if c == 1 { return effRight }
            return clampedVol
        }

        if let startInGain = earlyEOFFastFinishStartGain {
            let invFast = 1.0 / Double(max(1, earlyEOFFastFinishTotalFrames))
            for f in 0..<count {
                let t = min(1.0, Double(earlyEOFFastFinishElapsedFrames + f) * invFast)
                let s = t * t * (3.0 - 2.0 * t)
                let gIn = startInGain + (1.0 - startInGain) * s
                let base = f * channels
                for c in 0..<channels {
                    let b = (f < validInFrames && (base + c) < incomingDoubles.count) ? incomingDoubles[base + c] : 0.0
                    let outVal = CrossfadeCurve.softLimit(b * gIn) * channelScale(c)
                    scratchMixed[base + c] = outVal
                    let absB = abs(b)
                    if absB > incomingPeakAccum { incomingPeakAccum = absB }
                    incomingSumSqAccum += b * b
                    let absM = abs(outVal)
                    if absM > mixedPeakAccum { mixedPeakAccum = absM }
                    mixedSumSqAccum += outVal * outVal
                }
            }
            statsSampleCount += count * channels
            earlyEOFFastFinishElapsedFrames += count
            framesMixed = min(totalFadeFrames, framesMixed + count)
            return packDoubles(scratchMixed, frameCount: count)
        }

        let invTotal = 1.0 / Double(totalFadeFrames)
        for f in 0..<count {
            let p = Double(framesMixed + f) * invTotal
            let (gOut, gIn) = CrossfadeCurve.equalPowerGains(progress: p)
            let base = f * channels
            for c in 0..<channels {
                let a = scratchA[base + c]
                let b = (f < validInFrames && (base + c) < incomingDoubles.count) ? incomingDoubles[base + c] : 0.0
                let mixed = CrossfadeCurve.softLimit(a * gOut + b * gIn) * channelScale(c)
                scratchMixed[base + c] = mixed
                let absA = abs(a)
                if absA > outgoingPeakAccum { outgoingPeakAccum = absA }
                outgoingSumSqAccum += a * a
                let absB = abs(b)
                if absB > incomingPeakAccum { incomingPeakAccum = absB }
                incomingSumSqAccum += b * b
                let absM = abs(mixed)
                if absM > mixedPeakAccum { mixedPeakAccum = absM }
                mixedSumSqAccum += mixed * mixed
            }
        }
        statsSampleCount += count * channels

        framesMixed += count
        return packDoubles(scratchMixed, frameCount: count)
    }

    /// Packs residual pure-incoming `Double` frames (after crossfade completes) directly into `outputFormat`
    /// so zero buffered incoming frames are ever dropped on exit.
    public func packPureIncoming(
        incomingDoubles: [Double],
        frameCount: Int,
        softwareVolume: Float = 1.0,
        channelBalance: Float = 0.0
    ) -> Data {
        guard frameCount > 0 else { return Data() }
        let totalSamples = frameCount * channels
        if scratchMixed.count < totalSamples {
            scratchMixed = [Double](repeating: 0.0, count: totalSamples)
        }
        let clampedVol = Double(max(0.0, min(1.0, softwareVolume)))
        let bal = DSPConfiguration.clampBalance(channelBalance)
        let applyBalance = (abs(bal) >= 0.0001 && channels >= 2)
        let leftGain: Double = (applyBalance && bal > 0) ? max(0.0, 1.0 - Double(bal)) : 1.0
        let rightGain: Double = (applyBalance && bal < 0) ? max(0.0, 1.0 + Double(bal)) : 1.0
        let effLeft = leftGain * clampedVol
        let effRight = rightGain * clampedVol

        @inline(__always)
        func channelScale(_ c: Int) -> Double {
            if !applyBalance { return clampedVol }
            if c == 0 { return effLeft }
            if c == 1 { return effRight }
            return clampedVol
        }

        for f in 0..<frameCount {
            let base = f * channels
            for c in 0..<channels {
                let sample = (base + c) < incomingDoubles.count ? incomingDoubles[base + c] : 0.0
                scratchMixed[base + c] = max(-1.0, min(1.0, sample * channelScale(c)))
            }
        }
        return packDoubles(scratchMixed, frameCount: frameCount)
    }

    private func packDoubles(_ samples: [Double], frameCount: Int) -> Data {
        let totalSamples = frameCount * channels
        let applyDither = (ditherMode == .autoTPDF)

        switch outputFormat {
        case .s16:
            var out = Data(count: totalSamples * MemoryLayout<Int16>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Int16.self)
                for i in 0..<totalSamples {
                    dst[i] = ditherGenerator.quantizeToInt16(samples[i], applyDither: applyDither)
                }
            }
            return out

        case .s32:
            var out = Data(count: totalSamples * MemoryLayout<Int32>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Int32.self)
                for i in 0..<totalSamples {
                    dst[i] = ditherGenerator.quantizeToInt24InInt32(samples[i], applyDither: applyDither)
                }
            }
            return out

        case .f32:
            var out = Data(count: totalSamples * MemoryLayout<Float>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Float.self)
                for i in 0..<totalSamples {
                    dst[i] = Float(max(-1.0, min(1.0, samples[i])))
                }
            }
            return out

        case .f64, .dop24:
            var out = Data(count: totalSamples * MemoryLayout<Double>.size)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.bindMemory(to: Double.self)
                for i in 0..<totalSamples {
                    dst[i] = max(-1.0, min(1.0, samples[i]))
                }
            }
            return out
        }
    }
}
