import Foundation
import CAudioBridge

public struct DSPConfiguration: Codable, Sendable, Equatable {
    public var isPureDirectBypass: Bool
    public var peqEnabled: Bool
    public var peqPreset: PEQPreset
    public var replayGainMode: ReplayGainMode
    public var replayGainPreampDB: Double
    public var upsampleMode: SoxrUpsampleMode
    public var soxrMinimumPhase: Bool
    public var channelBalance: Float {
        didSet {
            let clamped = Self.clampBalance(channelBalance)
            if channelBalance != clamped {
                channelBalance = clamped
            }
        }
    }

    public static func clampBalance(_ value: Float) -> Float {
        guard value.isFinite else { return 0.0 }
        return max(-1.0, min(1.0, value))
    }

    public init(
        isPureDirectBypass: Bool = true,
        peqEnabled: Bool = false,
        peqPreset: PEQPreset = .flat,
        replayGainMode: ReplayGainMode = .off,
        replayGainPreampDB: Double = 0.0,
        upsampleMode: SoxrUpsampleMode = .autoOnly,
        soxrMinimumPhase: Bool = false,
        channelBalance: Float = 0.0
    ) {
        self.isPureDirectBypass = isPureDirectBypass
        self.peqEnabled = peqEnabled
        self.peqPreset = peqPreset
        self.replayGainMode = replayGainMode
        self.replayGainPreampDB = replayGainPreampDB
        self.upsampleMode = upsampleMode
        self.soxrMinimumPhase = soxrMinimumPhase
        self.channelBalance = Self.clampBalance(channelBalance)
    }

    private enum CodingKeys: String, CodingKey {
        case isPureDirectBypass
        case peqEnabled
        case peqPreset
        case replayGainMode
        case replayGainPreampDB
        case upsampleMode
        case soxrMinimumPhase
        case channelBalance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isPureDirectBypass = try c.decodeIfPresent(Bool.self, forKey: .isPureDirectBypass) ?? true
        self.peqEnabled = try c.decodeIfPresent(Bool.self, forKey: .peqEnabled) ?? false
        self.peqPreset = try c.decodeIfPresent(PEQPreset.self, forKey: .peqPreset) ?? .flat
        self.replayGainMode = try c.decodeIfPresent(ReplayGainMode.self, forKey: .replayGainMode) ?? .off
        self.replayGainPreampDB = try c.decodeIfPresent(Double.self, forKey: .replayGainPreampDB) ?? 0.0
        self.upsampleMode = try c.decodeIfPresent(SoxrUpsampleMode.self, forKey: .upsampleMode) ?? .autoOnly
        self.soxrMinimumPhase = try c.decodeIfPresent(Bool.self, forKey: .soxrMinimumPhase) ?? false
        let rawBalance = try c.decodeIfPresent(Float.self, forKey: .channelBalance) ?? 0.0
        self.channelBalance = Self.clampBalance(rawBalance)
    }
}

/// Processes PCM audio buffers with a strict True-Bypass fast path for 100% Bit-Perfect playback.
/// When True-Bypass is engaged and sample rate + volume require no modification, input bytes are
/// returned completely untouched (verified by SHA-256 bit-identity tests).
public final class DSPPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private var _config: DSPConfiguration
    public var config: DSPConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return _config
    }
    private let peq = ParametricEQ()
    private var resampler: OpaquePointer?
    private var resamplerInRate: Double = 0
    private var resamplerOutRate: Double = 0
    private var resamplerChannels: Int = 0
    private var resamplerMinPhase: Bool = false

    private var scratchFloatIn: [Float] = []
    private var scratchFloatOut: [Float] = []

    public init(config: DSPConfiguration = DSPConfiguration()) {
        self._config = config
    }

    deinit {
        destroyResampler()
    }

    public func updateConfig(_ newConfig: DSPConfiguration) {
        lock.lock()
        let bypassedChanged = (_config.isPureDirectBypass != newConfig.isPureDirectBypass)
        var sanitized = newConfig
        sanitized.channelBalance = DSPConfiguration.clampBalance(newConfig.channelBalance)
        _config = sanitized
        if bypassedChanged {
            peq.resetState()
        }
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        peq.resetState()
        if let r = resampler {
            pd_soxr_reset(r)
        }
        lock.unlock()
    }

    private func destroyResampler() {
        if let r = resampler {
            pd_soxr_destroy(r)
            resampler = nil
        }
    }

    /// Computes the target output sample rate given source format, hardware capabilities, and DSP configuration.
    public func targetSampleRate(
        sourceRate: Int,
        deviceSupportedRates: [Double],
        autoSampleRate: Bool,
        currentDeviceRate: Double,
        isDoP: Bool
    ) -> Int {
        if isDoP {
            // DoP MUST NOT be resampled or touched — requires exact 176.4k / 352.8k
            return sourceRate
        }

        let sortedRates = deviceSupportedRates.isEmpty ? [currentDeviceRate] : deviceSupportedRates.sorted()
        let maxRate = Int(sortedRates.last ?? currentDeviceRate)

        if !config.isPureDirectBypass {
            switch config.upsampleMode {
            case .autoOnly:
                break
            case .twoX:
                let desired = sourceRate * 2
                if let match = closestRate(desired, in: sortedRates) { return match }
            case .fourX:
                let desired = sourceRate * 4
                if let match = closestRate(desired, in: sortedRates) { return match }
            case .maxDAC:
                if maxRate > sourceRate { return maxRate }
            }
        }

        if autoSampleRate {
            if sortedRates.contains(where: { abs($0 - Double(sourceRate)) < 1.0 }) {
                return sourceRate
            }
            // Pick closest integer multiple if available (e.g. 44.1 -> 88.2 -> 176.4)
            for mult in [2, 4] {
                let candidate = Double(sourceRate * mult)
                if sortedRates.contains(where: { abs($0 - candidate) < 1.0 }) {
                    return Int(candidate)
                }
            }
            return closestRate(sourceRate, in: sortedRates) ?? Int(currentDeviceRate)
        } else {
            return Int(currentDeviceRate)
        }
    }

    private func closestRate(_ desired: Int, in rates: [Double]) -> Int? {
        guard !rates.isEmpty else { return nil }
        return rates.min(by: { abs($0 - Double(desired)) < abs($1 - Double(desired)) }).map { Int($0) }
    }

    /// Returns true if no sample modification is required and samples pass straight through untouched.
    public func isBitExactPassThrough(
        sourceFormat: AudioSampleFormat,
        sourceRate: Int,
        outputRate: Int,
        softwareVolume: Float,
        replayGainLinear: Float
    ) -> Bool {
        if sourceFormat == .dop24 { return true }
        let snapConfig = self.config
        guard snapConfig.isPureDirectBypass else { return false }
        guard sourceRate == outputRate else { return false }
        guard abs(softwareVolume - 1.0) < 0.0001 else { return false }
        guard abs(replayGainLinear - 1.0) < 0.0001 else { return false }
        guard abs(snapConfig.channelBalance) < 0.0001 else { return false }
        return true
    }

    public func computeReplayGainLinear(trackDB: Double?, albumDB: Double?, peak: Double?) -> Float {
        guard !config.isPureDirectBypass, config.replayGainMode != .off else { return 1.0 }
        let selectedDB: Double?
        switch config.replayGainMode {
        case .off: selectedDB = nil
        case .track: selectedDB = trackDB ?? albumDB
        case .album: selectedDB = albumDB ?? trackDB
        }
        guard let db = selectedDB else { return 1.0 }
        var linear = pow(10.0, (db + config.replayGainPreampDB) / 20.0)
        // Peak clipping guard
        if let pk = peak, pk > 0, linear * pk > 0.99 {
            linear = 0.99 / pk
        }
        return Float(max(0.01, min(4.0, linear)))
    }

    public struct ProcessedBlock {
        public let data: Data
        public let format: AudioSampleFormat
        public let frameCount: Int
        public let wasBitExactBypass: Bool
    }

    /// Processes a chunk of decoded PCM frames.
    /// In Pure Direct Bypass mode (matching sample rate, unity software volume), returns the exact input Data untouched.
    public func process(
        inputData: Data,
        inputFormat: AudioSampleFormat,
        frameCount: Int,
        channels: Int,
        sourceRate: Int,
        outputRate: Int,
        softwareVolume: Float,
        replayGainLinear: Float
    ) -> ProcessedBlock {
        guard frameCount > 0, channels > 0 else {
            return ProcessedBlock(data: Data(), format: inputFormat, frameCount: 0, wasBitExactBypass: true)
        }

        let snapConfig = self.config
        let balance = DSPConfiguration.clampBalance(snapConfig.channelBalance)
        let balanceCentered = abs(balance) < 0.0001

        // 1. BIT-PERFECT TRUE BYPASS FAST PATH (ZERO FLOATING-POINT MATH)
        if snapConfig.isPureDirectBypass
            && (inputFormat == .dop24
                || (sourceRate == outputRate
                    && abs(softwareVolume - 1.0) < 0.0001
                    && abs(replayGainLinear - 1.0) < 0.0001
                    && balanceCentered)) {
            return ProcessedBlock(
                data: inputData,
                format: inputFormat,
                frameCount: frameCount,
                wasBitExactBypass: true
            )
        }

        lock.lock()
        defer { lock.unlock() }

        // 2. Convert input PCM -> Float32 interleaved for DSP / Resampling / Software Volume
        let totalSamples = frameCount * channels
        if scratchFloatIn.count < totalSamples {
            scratchFloatIn = [Float](repeating: 0, count: totalSamples)
        }

        inputData.withUnsafeBytes { raw in
            switch inputFormat {
            case .s16:
                let src = raw.bindMemory(to: Int16.self)
                let scale: Float = 1.0 / 32768.0
                for i in 0..<totalSamples {
                    scratchFloatIn[i] = Float(src[i]) * scale
                }
            case .s32, .dop24:
                let src = raw.bindMemory(to: Int32.self)
                let scale: Float = 1.0 / 2147483648.0
                for i in 0..<totalSamples {
                    scratchFloatIn[i] = Float(src[i]) * scale
                }
            case .f32:
                let src = raw.bindMemory(to: Float.self)
                for i in 0..<totalSamples {
                    scratchFloatIn[i] = src[i]
                }
            }
        }

        // 3. Apply ReplayGain + Parametric EQ if DSP not bypassed
        if !snapConfig.isPureDirectBypass {
            if abs(replayGainLinear - 1.0) > 0.0001 {
                for i in 0..<totalSamples {
                    scratchFloatIn[i] *= replayGainLinear
                }
            }
            if snapConfig.peqEnabled {
                peq.configure(
                    bands: snapConfig.peqPreset.bands,
                    preampDB: snapConfig.peqPreset.preampDB,
                    sampleRate: Double(sourceRate),
                    channels: channels
                )
                if peq.hasActiveAdjustment {
                    peq.processInterleaved(&scratchFloatIn, frameCount: frameCount)
                }
            }
        }

        // 4. libsoxr VHQ Resampling if outputRate != sourceRate
        var outFrameCount = frameCount
        var activeFloatBufferIsOut = false

        if sourceRate != outputRate {
            ensureResampler(inRate: Double(sourceRate), outRate: Double(outputRate), channels: channels)
            if let r = resampler {
                let ratio = Double(outputRate) / Double(sourceRate)
                let outCap = Int(ceil(Double(frameCount) * ratio)) + 128
                let outSamplesNeeded = outCap * channels
                if scratchFloatOut.count < outSamplesNeeded {
                    scratchFloatOut = [Float](repeating: 0, count: outSamplesNeeded)
                }
                var consumed: Int = 0
                let produced = scratchFloatIn.withUnsafeBufferPointer { inPtr in
                    scratchFloatOut.withUnsafeMutableBufferPointer { outPtr in
                        pd_soxr_process_f32(
                            r,
                            inPtr.baseAddress,
                            frameCount,
                            outPtr.baseAddress!,
                            outCap,
                            &consumed
                        )
                    }
                }
                if produced >= 0 {
                    outFrameCount = Int(produced)
                    activeFloatBufferIsOut = true
                }
            }
        }

        // 5. Apply Single-Side Stereo Channel Balance Attenuation (never boosts > 1.0, zero clipping) + Software Volume and emit F32 bytes
        let outTotalSamples = outFrameCount * channels
        let vol = Double(max(0.0, min(1.0, softwareVolume)))
        let applyBalance = (!balanceCentered && channels >= 2)
        // balance < 0: attenuate Right by (1 + balance), keep Left at 1.0
        // balance > 0: attenuate Left by (1 - balance), keep Right at 1.0
        let leftGain: Double = (applyBalance && balance > 0) ? max(0.0, 1.0 - Double(balance)) : 1.0
        let rightGain: Double = (applyBalance && balance < 0) ? max(0.0, 1.0 + Double(balance)) : 1.0
        let effLeft = leftGain * vol
        let effRight = rightGain * vol
        var outData = Data(count: outTotalSamples * MemoryLayout<Float>.size)

        outData.withUnsafeMutableBytes { rawOut in
            let dst = rawOut.bindMemory(to: Float.self)
            if applyBalance && channels == 2 {
                if activeFloatBufferIsOut {
                    for f in 0..<outFrameCount {
                        let base = f * 2
                        let l = Double(scratchFloatOut[base]) * effLeft
                        let r = Double(scratchFloatOut[base + 1]) * effRight
                        dst[base] = Float(max(-1.0, min(1.0, l)))
                        dst[base + 1] = Float(max(-1.0, min(1.0, r)))
                    }
                } else {
                    for f in 0..<outFrameCount {
                        let base = f * 2
                        let l = Double(scratchFloatIn[base]) * effLeft
                        let r = Double(scratchFloatIn[base + 1]) * effRight
                        dst[base] = Float(max(-1.0, min(1.0, l)))
                        dst[base + 1] = Float(max(-1.0, min(1.0, r)))
                    }
                }
            } else if applyBalance {
                if activeFloatBufferIsOut {
                    for f in 0..<outFrameCount {
                        let base = f * channels
                        dst[base] = Float(max(-1.0, min(1.0, Double(scratchFloatOut[base]) * effLeft)))
                        dst[base + 1] = Float(max(-1.0, min(1.0, Double(scratchFloatOut[base + 1]) * effRight)))
                        for c in 2..<channels {
                            dst[base + c] = Float(max(-1.0, min(1.0, Double(scratchFloatOut[base + c]) * vol)))
                        }
                    }
                } else {
                    for f in 0..<outFrameCount {
                        let base = f * channels
                        dst[base] = Float(max(-1.0, min(1.0, Double(scratchFloatIn[base]) * effLeft)))
                        dst[base + 1] = Float(max(-1.0, min(1.0, Double(scratchFloatIn[base + 1]) * effRight)))
                        for c in 2..<channels {
                            dst[base + c] = Float(max(-1.0, min(1.0, Double(scratchFloatIn[base + c]) * vol)))
                        }
                    }
                }
            } else if activeFloatBufferIsOut {
                for i in 0..<outTotalSamples {
                    let v = Double(scratchFloatOut[i]) * vol
                    dst[i] = Float(max(-1.0, min(1.0, v)))
                }
            } else {
                for i in 0..<outTotalSamples {
                    let v = Double(scratchFloatIn[i]) * vol
                    dst[i] = Float(max(-1.0, min(1.0, v)))
                }
            }
        }

        return ProcessedBlock(
            data: outData,
            format: .f32,
            frameCount: outFrameCount,
            wasBitExactBypass: false
        )
    }

    private func ensureResampler(inRate: Double, outRate: Double, channels: Int) {
        if resampler != nil,
           abs(resamplerInRate - inRate) < 0.5,
           abs(resamplerOutRate - outRate) < 0.5,
           resamplerChannels == channels,
           resamplerMinPhase == config.soxrMinimumPhase {
            return
        }
        destroyResampler()
        resampler = pd_soxr_create(inRate, outRate, Int32(channels), config.soxrMinimumPhase)
        resamplerInRate = inRate
        resamplerOutRate = outRate
        resamplerChannels = channels
        resamplerMinPhase = config.soxrMinimumPhase
    }
}
