import Foundation
import CAudioBridge

public struct DSPConfiguration: Codable, Sendable, Equatable {
    public var isPureDirectBypass: Bool
    public var peqEnabled: Bool
    public var peqPreset: PEQPreset
    public var headphoneEQEnabled: Bool
    public var headphoneProfile: HeadphoneEQProfile?
    public var headphoneStrength: Double {
        didSet {
            let c = Self.clampStrength(headphoneStrength)
            if headphoneStrength != c { headphoneStrength = c }
        }
    }
    public var replayGainMode: ReplayGainMode
    public var replayGainPreampDB: Double
    public var upsampleMode: SoxrUpsampleMode
    public var soxrMinimumPhase: Bool
    public var processingPrecision: DSPProcessingPrecision
    public var resamplerQuality: SoxrQualityTier
    public var ditherMode: DitherMode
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

    public static func clampStrength(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return max(0.0, min(1.0, value))
    }

    public init(
        isPureDirectBypass: Bool = true,
        peqEnabled: Bool = false,
        peqPreset: PEQPreset = .flat,
        headphoneEQEnabled: Bool = false,
        headphoneProfile: HeadphoneEQProfile? = nil,
        headphoneStrength: Double = 1.0,
        replayGainMode: ReplayGainMode = .off,
        replayGainPreampDB: Double = 0.0,
        upsampleMode: SoxrUpsampleMode = .autoOnly,
        soxrMinimumPhase: Bool = false,
        processingPrecision: DSPProcessingPrecision = .float64,
        resamplerQuality: SoxrQualityTier = .vhq,
        ditherMode: DitherMode = .autoTPDF,
        channelBalance: Float = 0.0
    ) {
        self.isPureDirectBypass = isPureDirectBypass
        self.peqEnabled = peqEnabled
        self.peqPreset = peqPreset
        self.headphoneEQEnabled = headphoneEQEnabled
        self.headphoneProfile = headphoneProfile
        self.headphoneStrength = Self.clampStrength(headphoneStrength)
        self.replayGainMode = replayGainMode
        self.replayGainPreampDB = replayGainPreampDB
        self.upsampleMode = upsampleMode
        self.soxrMinimumPhase = soxrMinimumPhase
        self.processingPrecision = processingPrecision
        self.resamplerQuality = resamplerQuality
        self.ditherMode = ditherMode
        self.channelBalance = Self.clampBalance(channelBalance)
    }

    private enum CodingKeys: String, CodingKey {
        case isPureDirectBypass
        case peqEnabled
        case peqPreset
        case headphoneEQEnabled
        case headphoneProfile
        case headphoneStrength
        case replayGainMode
        case replayGainPreampDB
        case upsampleMode
        case soxrMinimumPhase
        case processingPrecision
        case resamplerQuality
        case ditherMode
        case channelBalance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isPureDirectBypass = try c.decodeIfPresent(Bool.self, forKey: .isPureDirectBypass) ?? true
        self.peqEnabled = try c.decodeIfPresent(Bool.self, forKey: .peqEnabled) ?? false
        self.peqPreset = try c.decodeIfPresent(PEQPreset.self, forKey: .peqPreset) ?? .flat
        self.headphoneEQEnabled = try c.decodeIfPresent(Bool.self, forKey: .headphoneEQEnabled) ?? false
        self.headphoneProfile = try c.decodeIfPresent(HeadphoneEQProfile.self, forKey: .headphoneProfile)
        self.headphoneStrength = Self.clampStrength(try c.decodeIfPresent(Double.self, forKey: .headphoneStrength) ?? 1.0)
        self.replayGainMode = try c.decodeIfPresent(ReplayGainMode.self, forKey: .replayGainMode) ?? .off
        self.replayGainPreampDB = try c.decodeIfPresent(Double.self, forKey: .replayGainPreampDB) ?? 0.0
        self.upsampleMode = try c.decodeIfPresent(SoxrUpsampleMode.self, forKey: .upsampleMode) ?? .autoOnly
        self.soxrMinimumPhase = try c.decodeIfPresent(Bool.self, forKey: .soxrMinimumPhase) ?? false
        self.processingPrecision = try c.decodeIfPresent(DSPProcessingPrecision.self, forKey: .processingPrecision) ?? .float64
        self.resamplerQuality = try c.decodeIfPresent(SoxrQualityTier.self, forKey: .resamplerQuality) ?? .vhq
        self.ditherMode = try c.decodeIfPresent(DitherMode.self, forKey: .ditherMode) ?? .autoTPDF
        let rawBalance = try c.decodeIfPresent(Float.self, forKey: .channelBalance) ?? 0.0
        self.channelBalance = Self.clampBalance(rawBalance)
    }
}

/// Fast zero-allocation Triangular PDF (TPDF) dither generator (Wannamaker / Lipshitz-Vanderkooy 1-LSB).
/// Decouples both the first and second moments of quantization error from the input signal, eliminating
/// low-level harmonic distortion when quantizing DSP output down to 16-bit integer PCM.
public struct TPDFDitherGenerator: Sendable {
    private var state: UInt64

    public init(seed: UInt64 = 0x9E37_79B9_7F4A_7C15) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    @inline(__always)
    private mutating func nextUInt64() -> UInt64 {
        var x = state
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        state = x
        return x &* 0x2545_F491_4F6C_DD1D
    }

    @inline(__always)
    private mutating func nextUniform() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    /// Returns a zero-mean triangular-PDF random value in (-1.0, +1.0) (2 LSB peak-to-peak, variance 1/6).
    @inline(__always)
    public mutating func nextTriangular() -> Double {
        nextUniform() - nextUniform()
    }

    @inline(__always)
    public mutating func quantizeToInt16(_ value: Double, applyDither: Bool) -> Int16 {
        let clamped = max(-1.0, min(1.0, value.isFinite ? value : 0.0))
        let dither = applyDither ? nextTriangular() : 0.0
        let scaled = clamped * 32768.0 + dither
        let rounded = Int32(scaled.rounded(.toNearestOrEven))
        return Int16(max(-32768, min(32767, rounded)))
    }

    @inline(__always)
    public mutating func quantizeToInt24InInt32(_ value: Double, applyDither: Bool) -> Int32 {
        let clamped = max(-1.0, min(1.0, value.isFinite ? value : 0.0))
        let dither = applyDither ? nextTriangular() : 0.0
        let scaled = clamped * 8_388_608.0 + dither
        let rounded = Int64(scaled.rounded(.toNearestOrEven))
        let q24 = Int32(max(-8_388_608, min(8_388_607, rounded)))
        return q24 << 8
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
    private var resamplerQuality: SoxrQualityTier = .vhq
    private var resamplerUseFloat64: Bool = true

    private var scratchFloatIn: [Float] = []
    private var scratchFloatOut: [Float] = []
    private var scratchDoubleIn: [Double] = []
    private var scratchDoubleOut: [Double] = []
    private var ditherGenerator = TPDFDitherGenerator()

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
    /// In Pure Direct Bypass mode (matching sample rate, unity software volume, centered balance),
    /// returns the exact input Data untouched with zero floating-point math.
    public func process(
        inputData: Data,
        inputFormat: AudioSampleFormat,
        frameCount: Int,
        channels: Int,
        sourceRate: Int,
        outputRate: Int,
        softwareVolume: Float,
        replayGainLinear: Float,
        preferredOutputFormat: AudioSampleFormat = .f32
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

        let useDoublePath = (snapConfig.processingPrecision == .float64)
        let totalSamples = frameCount * channels

        if useDoublePath {
            // 2A. 64-bit Double End-to-End DSP Path (Zero intermediate Float32 quantization!)
            if scratchDoubleIn.count < totalSamples {
                scratchDoubleIn = [Double](repeating: 0, count: totalSamples)
            }
            inputData.withUnsafeBytes { raw in
                switch inputFormat {
                case .s16:
                    let src = raw.bindMemory(to: Int16.self)
                    let scale = 1.0 / 32768.0
                    for i in 0..<totalSamples { scratchDoubleIn[i] = Double(src[i]) * scale }
                case .s32, .dop24:
                    let src = raw.bindMemory(to: Int32.self)
                    let scale = 1.0 / 2_147_483_648.0
                    for i in 0..<totalSamples { scratchDoubleIn[i] = Double(src[i]) * scale }
                case .f32:
                    let src = raw.bindMemory(to: Float.self)
                    for i in 0..<totalSamples { scratchDoubleIn[i] = Double(src[i]) }
                case .f64:
                    let src = raw.bindMemory(to: Double.self)
                    for i in 0..<totalSamples { scratchDoubleIn[i] = src[i] }
                }
            }

            if !snapConfig.isPureDirectBypass {
                if abs(replayGainLinear - 1.0) > 0.0001 {
                    let rg = Double(replayGainLinear)
                    for i in 0..<totalSamples { scratchDoubleIn[i] *= rg }
                }
                let hasHeadphoneEQ = snapConfig.headphoneEQEnabled && snapConfig.headphoneProfile != nil && snapConfig.headphoneStrength > 0.001
                if snapConfig.peqEnabled || hasHeadphoneEQ {
                    peq.configureComposite(
                        headphoneProfile: snapConfig.headphoneProfile,
                        headphoneEnabled: snapConfig.headphoneEQEnabled,
                        headphoneStrength: snapConfig.headphoneStrength,
                        stylePreset: snapConfig.peqPreset,
                        styleEnabled: snapConfig.peqEnabled,
                        sampleRate: Double(sourceRate),
                        channels: channels
                    )
                    if peq.hasActiveAdjustment {
                        peq.processInterleaved(&scratchDoubleIn, frameCount: frameCount)
                    }
                }
            }

            var outFrameCount = frameCount
            var activeBufferIsOut = false

            if sourceRate != outputRate {
                ensureResampler(
                    inRate: Double(sourceRate),
                    outRate: Double(outputRate),
                    channels: channels,
                    quality: snapConfig.resamplerQuality,
                    minPhase: snapConfig.soxrMinimumPhase,
                    useFloat64: true
                )
                if let r = resampler {
                    let ratio = Double(outputRate) / Double(sourceRate)
                    let outCap = Int(ceil(Double(frameCount) * ratio)) + 128
                    let outSamplesNeeded = outCap * channels
                    if scratchDoubleOut.count < outSamplesNeeded {
                        scratchDoubleOut = [Double](repeating: 0, count: outSamplesNeeded)
                    }
                    var consumed: Int = 0
                    let produced = scratchDoubleIn.withUnsafeBufferPointer { inPtr in
                        scratchDoubleOut.withUnsafeMutableBufferPointer { outPtr in
                            pd_soxr_process_f64(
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
                        activeBufferIsOut = true
                    }
                }
            }

            return emitProcessedDoubleBufferLocked(
                useOutBuffer: activeBufferIsOut,
                frameCount: outFrameCount,
                channels: channels,
                balance: balance,
                balanceCentered: balanceCentered,
                softwareVolume: softwareVolume,
                ditherMode: snapConfig.ditherMode,
                preferredOutputFormat: preferredOutputFormat
            )
        }

        // 2B. 32-bit Float DSP Path (User-selectable compatibility / low-power mode)
        if scratchFloatIn.count < totalSamples {
            scratchFloatIn = [Float](repeating: 0, count: totalSamples)
        }

        inputData.withUnsafeBytes { raw in
            switch inputFormat {
            case .s16:
                let src = raw.bindMemory(to: Int16.self)
                let scale: Float = 1.0 / 32768.0
                for i in 0..<totalSamples { scratchFloatIn[i] = Float(src[i]) * scale }
            case .s32, .dop24:
                let src = raw.bindMemory(to: Int32.self)
                let scale: Float = 1.0 / 2147483648.0
                for i in 0..<totalSamples { scratchFloatIn[i] = Float(src[i]) * scale }
            case .f32:
                let src = raw.bindMemory(to: Float.self)
                for i in 0..<totalSamples { scratchFloatIn[i] = src[i] }
            case .f64:
                let src = raw.bindMemory(to: Double.self)
                for i in 0..<totalSamples { scratchFloatIn[i] = Float(src[i]) }
            }
        }

        if !snapConfig.isPureDirectBypass {
            if abs(replayGainLinear - 1.0) > 0.0001 {
                for i in 0..<totalSamples { scratchFloatIn[i] *= replayGainLinear }
            }
            let hasHeadphoneEQ = snapConfig.headphoneEQEnabled && snapConfig.headphoneProfile != nil && snapConfig.headphoneStrength > 0.001
            if snapConfig.peqEnabled || hasHeadphoneEQ {
                peq.configureComposite(
                    headphoneProfile: snapConfig.headphoneProfile,
                    headphoneEnabled: snapConfig.headphoneEQEnabled,
                    headphoneStrength: snapConfig.headphoneStrength,
                    stylePreset: snapConfig.peqPreset,
                    styleEnabled: snapConfig.peqEnabled,
                    sampleRate: Double(sourceRate),
                    channels: channels
                )
                if peq.hasActiveAdjustment {
                    peq.processInterleaved(&scratchFloatIn, frameCount: frameCount)
                }
            }
        }

        var outFrameCount = frameCount
        var activeFloatBufferIsOut = false

        if sourceRate != outputRate {
            ensureResampler(
                inRate: Double(sourceRate),
                outRate: Double(outputRate),
                channels: channels,
                quality: snapConfig.resamplerQuality,
                minPhase: snapConfig.soxrMinimumPhase,
                useFloat64: false
            )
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

        return emitProcessedFloatBufferLocked(
            useOutBuffer: activeFloatBufferIsOut,
            frameCount: outFrameCount,
            channels: channels,
            balance: balance,
            balanceCentered: balanceCentered,
            softwareVolume: softwareVolume,
            ditherMode: snapConfig.ditherMode,
            preferredOutputFormat: preferredOutputFormat
        )
    }

    /// Flushes remaining buffered tail frames from the active libsoxr resampler (used at EOF / offline benchmarks).
    public func flushResampler(
        channels: Int,
        softwareVolume: Float = 1.0,
        preferredOutputFormat: AudioSampleFormat = .f64
    ) -> ProcessedBlock {
        lock.lock()
        defer { lock.unlock() }
        guard let r = resampler, channels > 0 else {
            return ProcessedBlock(data: Data(), format: preferredOutputFormat, frameCount: 0, wasBitExactBypass: false)
        }
        let snapConfig = _config
        let balance = DSPConfiguration.clampBalance(snapConfig.channelBalance)
        let balanceCentered = abs(balance) < 0.0001
        let outCap = 16384
        let outSamplesNeeded = outCap * channels

        if resamplerUseFloat64 {
            if scratchDoubleOut.count < outSamplesNeeded {
                scratchDoubleOut = [Double](repeating: 0, count: outSamplesNeeded)
            }
            var consumed: Int = 0
            let produced = scratchDoubleOut.withUnsafeMutableBufferPointer { outPtr in
                pd_soxr_process_f64(r, nil, 0, outPtr.baseAddress!, outCap, &consumed)
            }
            let frames = max(0, Int(produced))
            guard frames > 0 else {
                return ProcessedBlock(data: Data(), format: preferredOutputFormat, frameCount: 0, wasBitExactBypass: false)
            }
            return emitProcessedDoubleBufferLocked(
                useOutBuffer: true,
                frameCount: frames,
                channels: channels,
                balance: balance,
                balanceCentered: balanceCentered,
                softwareVolume: softwareVolume,
                ditherMode: snapConfig.ditherMode,
                preferredOutputFormat: preferredOutputFormat
            )
        } else {
            if scratchFloatOut.count < outSamplesNeeded {
                scratchFloatOut = [Float](repeating: 0, count: outSamplesNeeded)
            }
            var consumed: Int = 0
            let produced = scratchFloatOut.withUnsafeMutableBufferPointer { outPtr in
                pd_soxr_process_f32(r, nil, 0, outPtr.baseAddress!, outCap, &consumed)
            }
            let frames = max(0, Int(produced))
            guard frames > 0 else {
                return ProcessedBlock(data: Data(), format: preferredOutputFormat, frameCount: 0, wasBitExactBypass: false)
            }
            return emitProcessedFloatBufferLocked(
                useOutBuffer: true,
                frameCount: frames,
                channels: channels,
                balance: balance,
                balanceCentered: balanceCentered,
                softwareVolume: softwareVolume,
                ditherMode: snapConfig.ditherMode,
                preferredOutputFormat: preferredOutputFormat
            )
        }
    }

    private func emitProcessedDoubleBufferLocked(
        useOutBuffer: Bool,
        frameCount: Int,
        channels: Int,
        balance: Float,
        balanceCentered: Bool,
        softwareVolume: Float,
        ditherMode: DitherMode,
        preferredOutputFormat: AudioSampleFormat
    ) -> ProcessedBlock {
        let outTotalSamples = frameCount * channels
        let vol = Double(max(0.0, min(1.0, softwareVolume)))
        let applyBalance = (!balanceCentered && channels >= 2)
        let leftGain: Double = (applyBalance && balance > 0) ? max(0.0, 1.0 - Double(balance)) : 1.0
        let rightGain: Double = (applyBalance && balance < 0) ? max(0.0, 1.0 + Double(balance)) : 1.0
        let effLeft = leftGain * vol
        let effRight = rightGain * vol
        let applyDither = (ditherMode == .autoTPDF)

        @inline(__always)
        func sampleGain(channel c: Int) -> Double {
            if !applyBalance { return vol }
            if c == 0 { return effLeft }
            if c == 1 { return effRight }
            return vol
        }

        @inline(__always)
        func sanitizeDouble(_ v: Double) -> Double {
            v.isFinite ? max(-1.0, min(1.0, v)) : 0.0
        }

        let targetFmt: AudioSampleFormat = (preferredOutputFormat == .dop24) ? .f64 : preferredOutputFormat

        switch targetFmt {
        case .f64:
            var outData = Data(count: outTotalSamples * MemoryLayout<Double>.size)
            outData.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Double.self)
                if useOutBuffer {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleOut[base + c] * sampleGain(channel: c)
                            dst[base + c] = sanitizeDouble(v)
                        }
                    }
                } else {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleIn[base + c] * sampleGain(channel: c)
                            dst[base + c] = sanitizeDouble(v)
                        }
                    }
                }
            }
            return ProcessedBlock(data: outData, format: .f64, frameCount: frameCount, wasBitExactBypass: false)

        case .s16:
            var outData = Data(count: outTotalSamples * MemoryLayout<Int16>.size)
            outData.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Int16.self)
                if useOutBuffer {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleOut[base + c] * sampleGain(channel: c)
                            dst[base + c] = ditherGenerator.quantizeToInt16(v, applyDither: applyDither)
                        }
                    }
                } else {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleIn[base + c] * sampleGain(channel: c)
                            dst[base + c] = ditherGenerator.quantizeToInt16(v, applyDither: applyDither)
                        }
                    }
                }
            }
            return ProcessedBlock(data: outData, format: .s16, frameCount: frameCount, wasBitExactBypass: false)

        case .s32:
            var outData = Data(count: outTotalSamples * MemoryLayout<Int32>.size)
            outData.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Int32.self)
                if useOutBuffer {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleOut[base + c] * sampleGain(channel: c)
                            dst[base + c] = ditherGenerator.quantizeToInt24InInt32(v, applyDither: applyDither)
                        }
                    }
                } else {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleIn[base + c] * sampleGain(channel: c)
                            dst[base + c] = ditherGenerator.quantizeToInt24InInt32(v, applyDither: applyDither)
                        }
                    }
                }
            }
            return ProcessedBlock(data: outData, format: .s32, frameCount: frameCount, wasBitExactBypass: false)

        case .f32, .dop24:
            var outData = Data(count: outTotalSamples * MemoryLayout<Float>.size)
            outData.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Float.self)
                if useOutBuffer {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleOut[base + c] * sampleGain(channel: c)
                            dst[base + c] = Float(sanitizeDouble(v))
                        }
                    }
                } else {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = scratchDoubleIn[base + c] * sampleGain(channel: c)
                            dst[base + c] = Float(sanitizeDouble(v))
                        }
                    }
                }
            }
            return ProcessedBlock(data: outData, format: .f32, frameCount: frameCount, wasBitExactBypass: false)
        }
    }

    private func emitProcessedFloatBufferLocked(
        useOutBuffer: Bool,
        frameCount: Int,
        channels: Int,
        balance: Float,
        balanceCentered: Bool,
        softwareVolume: Float,
        ditherMode: DitherMode,
        preferredOutputFormat: AudioSampleFormat
    ) -> ProcessedBlock {
        let outTotalSamples = frameCount * channels
        let vol = Double(max(0.0, min(1.0, softwareVolume)))
        let applyBalance = (!balanceCentered && channels >= 2)
        let leftGain: Double = (applyBalance && balance > 0) ? max(0.0, 1.0 - Double(balance)) : 1.0
        let rightGain: Double = (applyBalance && balance < 0) ? max(0.0, 1.0 + Double(balance)) : 1.0
        let effLeft = leftGain * vol
        let effRight = rightGain * vol
        let applyDither = (ditherMode == .autoTPDF)

        @inline(__always)
        func sampleGain(channel c: Int) -> Double {
            if !applyBalance { return vol }
            if c == 0 { return effLeft }
            if c == 1 { return effRight }
            return vol
        }

        if preferredOutputFormat == .s16 {
            var outData = Data(count: outTotalSamples * MemoryLayout<Int16>.size)
            outData.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Int16.self)
                if useOutBuffer {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = Double(scratchFloatOut[base + c]) * sampleGain(channel: c)
                            dst[base + c] = ditherGenerator.quantizeToInt16(v, applyDither: applyDither)
                        }
                    }
                } else {
                    for f in 0..<frameCount {
                        let base = f * channels
                        for c in 0..<channels {
                            let v = Double(scratchFloatIn[base + c]) * sampleGain(channel: c)
                            dst[base + c] = ditherGenerator.quantizeToInt16(v, applyDither: applyDither)
                        }
                    }
                }
            }
            return ProcessedBlock(data: outData, format: .s16, frameCount: frameCount, wasBitExactBypass: false)
        }

        var outData = Data(count: outTotalSamples * MemoryLayout<Float>.size)
        outData.withUnsafeMutableBytes { rawOut in
            let dst = rawOut.bindMemory(to: Float.self)
            if useOutBuffer {
                for f in 0..<frameCount {
                    let base = f * channels
                    for c in 0..<channels {
                        let v = Double(scratchFloatOut[base + c]) * sampleGain(channel: c)
                        dst[base + c] = Float(v.isFinite ? max(-1.0, min(1.0, v)) : 0.0)
                    }
                }
            } else {
                for f in 0..<frameCount {
                    let base = f * channels
                    for c in 0..<channels {
                        let v = Double(scratchFloatIn[base + c]) * sampleGain(channel: c)
                        dst[base + c] = Float(v.isFinite ? max(-1.0, min(1.0, v)) : 0.0)
                    }
                }
            }
        }
        return ProcessedBlock(data: outData, format: .f32, frameCount: frameCount, wasBitExactBypass: false)
    }

    private func ensureResampler(
        inRate: Double,
        outRate: Double,
        channels: Int,
        quality: SoxrQualityTier,
        minPhase: Bool,
        useFloat64: Bool
    ) {
        if resampler != nil,
           abs(resamplerInRate - inRate) < 0.5,
           abs(resamplerOutRate - outRate) < 0.5,
           resamplerChannels == channels,
           resamplerMinPhase == minPhase,
           resamplerQuality == quality,
           resamplerUseFloat64 == useFloat64 {
            return
        }
        destroyResampler()
        let cQuality: PDSoxrQuality
        switch quality {
        case .hq: cQuality = PD_SOXR_QUALITY_HQ
        case .vhq: cQuality = PD_SOXR_QUALITY_VHQ
        case .ultra32: cQuality = PD_SOXR_QUALITY_32BIT
        }
        resampler = pd_soxr_create_ex(inRate, outRate, Int32(channels), cQuality, minPhase, useFloat64)
        resamplerInRate = inRate
        resamplerOutRate = outRate
        resamplerChannels = channels
        resamplerMinPhase = minPhase
        resamplerQuality = quality
        resamplerUseFloat64 = useFloat64
    }
}
