import Foundation

public enum PEQFilterType: String, Codable, Sendable, CaseIterable {
    case peak = "峰值 (Peak)"
    case lowShelf = "低频搁架 (Low Shelf)"
    case highShelf = "高频搁架 (High Shelf)"
    case lowPass = "低通 (LPF)"
    case highPass = "高通 (HPF)"
}

public struct PEQBand: Identifiable, Codable, Sendable, Equatable {
    public let id: Int
    public var enabled: Bool
    public var type: PEQFilterType
    public var frequency: Double // 20 ... 20000 Hz
    public var gainDB: Double    // -15 ... +15 dB
    public var q: Double         // 0.2 ... 12.0

    public init(id: Int, enabled: Bool = true, type: PEQFilterType = .peak, frequency: Double, gainDB: Double = 0.0, q: Double = 1.41) {
        self.id = id
        self.enabled = enabled
        self.type = type
        self.frequency = frequency
        self.gainDB = gainDB
        self.q = q
    }
}

public struct PEQPreset: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public var preampDB: Double
    public var bands: [PEQBand]

    public init(id: String, name: String, preampDB: Double = 0.0, bands: [PEQBand]) {
        self.id = id
        self.name = name
        self.preampDB = preampDB
        self.bands = bands
    }

    public static let defaultFrequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    public static let flat = PEQPreset(
        id: "flat",
        name: "平直 (Flat)",
        preampDB: 0.0,
        bands: defaultFrequencies.enumerated().map { idx, freq in
            PEQBand(id: idx, enabled: true, type: idx == 0 ? .lowShelf : (idx == 9 ? .highShelf : .peak), frequency: freq, gainDB: 0, q: 1.41)
        }
    )

    public static let harman = PEQPreset(
        id: "harman",
        name: "哈曼目标曲线 (Harman)",
        preampDB: -3.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 2.5, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 2.0, q: 1.0),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 0.5, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: -1.0, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: 0.0, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: 0.5, q: 1.4),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 1.5, q: 1.5),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 2.0, q: 1.8),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: 0.5, q: 1.5),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: -0.5, q: 0.9)
        ]
    )

    public static let warmVocal = PEQPreset(
        id: "warm-vocal",
        name: "人声增强 (Vocal)",
        preampDB: -2.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 1.0, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 1.5, q: 1.1),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 1.2, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: 0.5, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: 0.5, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: 1.8, q: 1.2),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 2.0, q: 1.4),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 0.5, q: 1.5),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: -1.0, q: 1.4),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: -1.5, q: 0.8)
        ]
    )

    public static let bassBoost = PEQPreset(
        id: "bass-boost",
        name: "重低音 (Bass)",
        preampDB: -3.5,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 4.5, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 4.0, q: 1.0),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 2.5, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: 0.5, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: 0.0, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: 0.0, q: 1.4),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 0.5, q: 1.4),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 1.0, q: 1.5),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: 0.5, q: 1.5),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: 0.0, q: 0.9)
        ]
    )

    public static let pop = PEQPreset(
        id: "pop",
        name: "流行 (Pop)",
        preampDB: -2.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 1.5, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 2.0, q: 1.0),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 1.0, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: -0.5, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: -0.5, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: 0.5, q: 1.4),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 1.8, q: 1.5),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 2.2, q: 1.6),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: 1.5, q: 1.5),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: 1.0, q: 0.9)
        ]
    )

    public static let rock = PEQPreset(
        id: "rock",
        name: "摇滚 (Rock)",
        preampDB: -3.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 3.0, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 3.5, q: 1.0),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 1.5, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: -1.0, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: -1.5, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: 0.5, q: 1.4),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 2.5, q: 1.4),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 3.0, q: 1.5),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: 2.0, q: 1.5),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: 1.5, q: 0.9)
        ]
    )

    public static let jazz = PEQPreset(
        id: "jazz",
        name: "爵士 (Jazz)",
        preampDB: -2.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 1.5, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 2.0, q: 1.0),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 1.8, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: 1.0, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: 0.0, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: -0.5, q: 1.4),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 0.5, q: 1.5),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 1.5, q: 1.6),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: 2.0, q: 1.5),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: 1.8, q: 0.9)
        ]
    )

    public static let classical = PEQPreset(
        id: "classical",
        name: "古典 (Classical)",
        preampDB: -2.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 32, gainDB: 2.0, q: 0.8),
            PEQBand(id: 1, type: .peak, frequency: 64, gainDB: 1.5, q: 1.0),
            PEQBand(id: 2, type: .peak, frequency: 125, gainDB: 0.5, q: 1.2),
            PEQBand(id: 3, type: .peak, frequency: 250, gainDB: 0.0, q: 1.4),
            PEQBand(id: 4, type: .peak, frequency: 500, gainDB: -0.5, q: 1.4),
            PEQBand(id: 5, type: .peak, frequency: 1000, gainDB: -0.5, q: 1.4),
            PEQBand(id: 6, type: .peak, frequency: 2000, gainDB: 0.5, q: 1.5),
            PEQBand(id: 7, type: .peak, frequency: 4000, gainDB: 1.5, q: 1.5),
            PEQBand(id: 8, type: .peak, frequency: 8000, gainDB: 2.2, q: 1.5),
            PEQBand(id: 9, type: .highShelf, frequency: 16000, gainDB: 2.5, q: 0.9)
        ]
    )

    public static let builtInPresets: [PEQPreset] = [.flat, .harman, .warmVocal, .bassBoost, .pop, .rock, .jazz, .classical]

    /// Compact Chinese label for bottom dock EQ pill (e.g. "EQ · 哈曼").
    public var shortName: String {
        switch id {
        case "flat": return "平直"
        case "harman": return "哈曼"
        case "warm-vocal": return "人声"
        case "bass-boost": return "低音"
        case "pop": return "流行"
        case "rock": return "摇滚"
        case "jazz": return "爵士"
        case "classical": return "古典"
        default: return "自定义"
        }
    }
}

/// Double-precision Direct Form II Transposed Biquad Parametric EQ with real-time frequency response graph evaluation.
public final class ParametricEQ {
    private struct BiquadCoeffs {
        var b0: Double = 1
        var b1: Double = 0
        var b2: Double = 0
        var a1: Double = 0
        var a2: Double = 0
        var isBypass: Bool = true
    }

    private struct BiquadState {
        var z1: Double = 0
        var z2: Double = 0
    }

    private var sampleRate: Double = 44100
    private var channels: Int = 2
    private var preampLinear: Double = 1.0
    private var effectivePreampLinear: Double = 1.0
    private var preampDB: Double = 0.0
    private var bands: [PEQBand] = PEQPreset.flat.bands
    private var coeffs: [BiquadCoeffs] = []
    private var states: [[BiquadState]] = [] // [band][channel]

    public init(sampleRate: Double = 44100, channels: Int = 2) {
        self.sampleRate = max(8000, sampleRate)
        self.channels = max(1, channels)
        rebuildFilters()
    }

    public func configure(bands: [PEQBand], preampDB: Double, sampleRate: Double, channels: Int) {
        let rateOrChanChanged = (abs(self.sampleRate - max(8000, sampleRate)) > 0.5) || (self.channels != max(1, channels))
        self.bands = bands
        self.preampDB = max(-24.0, min(12.0, preampDB))
        self.preampLinear = pow(10.0, self.preampDB / 20.0)
        // Automatic anti-clipping headroom when user boosts EQ bands heavily (e.g. +12dB at 250Hz)
        let maxBoostDB = bands.filter(\.enabled).map(\.gainDB).max() ?? 0.0
        let autoHeadroomDB = maxBoostDB > 0.5 ? -maxBoostDB * 0.78 : 0.0
        let safePreampDB = min(self.preampDB, autoHeadroomDB)
        self.effectivePreampLinear = pow(10.0, safePreampDB / 20.0)
        self.sampleRate = max(8000, sampleRate)
        self.channels = max(1, channels)
        rebuildFilters()
        if rateOrChanChanged {
            resetState()
        }
    }

    public func resetState() {
        for b in 0..<states.count {
            for c in 0..<states[b].count {
                states[b][c] = BiquadState()
            }
        }
    }

    public var hasActiveAdjustment: Bool {
        if abs(preampDB) > 0.01 { return true }
        return bands.contains { b in
            guard b.enabled else { return false }
            if b.type == .lowPass || b.type == .highPass { return true }
            return abs(b.gainDB) > 0.01
        }
    }

    private func rebuildFilters() {
        coeffs = bands.map { computeCoeffs(for: $0, fs: sampleRate) }
        if states.count != bands.count || (states.first?.count ?? 0) != channels {
            states = Array(repeating: Array(repeating: BiquadState(), count: channels), count: bands.count)
        }
    }

    private func computeCoeffs(for band: PEQBand, fs: Double) -> BiquadCoeffs {
        guard band.enabled else { return BiquadCoeffs() }
        let freq = max(10.0, min(fs * 0.48, band.frequency))
        let q = max(0.1, min(18.0, band.q))
        let gain = max(-24.0, min(24.0, band.gainDB))

        if (band.type == .peak || band.type == .lowShelf || band.type == .highShelf) && abs(gain) < 0.001 {
            return BiquadCoeffs()
        }

        let omega = 2.0 * .pi * freq / fs
        let sinW = sin(omega)
        let cosW = cos(omega)
        let alpha = sinW / (2.0 * q)
        let A = pow(10.0, gain / 40.0)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0

        switch band.type {
        case .peak:
            b0 = 1.0 + alpha * A
            b1 = -2.0 * cosW
            b2 = 1.0 - alpha * A
            a0 = 1.0 + alpha / A
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha / A

        case .lowShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            b0 = A * ((A + 1.0) - (A - 1.0) * cosW + twoSqrtAAlpha)
            b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosW)
            b2 = A * ((A + 1.0) - (A - 1.0) * cosW - twoSqrtAAlpha)
            a0 = (A + 1.0) + (A - 1.0) * cosW + twoSqrtAAlpha
            a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosW)
            a2 = (A + 1.0) + (A - 1.0) * cosW - twoSqrtAAlpha

        case .highShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            b0 = A * ((A + 1.0) + (A - 1.0) * cosW + twoSqrtAAlpha)
            b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosW)
            b2 = A * ((A + 1.0) + (A - 1.0) * cosW - twoSqrtAAlpha)
            a0 = (A + 1.0) - (A - 1.0) * cosW + twoSqrtAAlpha
            a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosW)
            a2 = (A + 1.0) - (A - 1.0) * cosW - twoSqrtAAlpha

        case .lowPass:
            b0 = (1.0 - cosW) / 2.0
            b1 = 1.0 - cosW
            b2 = (1.0 - cosW) / 2.0
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha

        case .highPass:
            b0 = (1.0 + cosW) / 2.0
            b1 = -(1.0 + cosW)
            b2 = (1.0 + cosW) / 2.0
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha
        }

        guard abs(a0) > 1e-12 else { return BiquadCoeffs() }
        return BiquadCoeffs(
            b0: b0 / a0,
            b1: b1 / a0,
            b2: b2 / a0,
            a1: a1 / a0,
            a2: a2 / a0,
            isBypass: false
        )
    }

    /// Processes interleaved float32 PCM frames in-place using double-precision internal accumulators.
    public func processInterleaved(_ samples: inout [Float], frameCount: Int) {
        let ch = channels
        guard frameCount > 0, samples.count >= frameCount * ch else { return }

        for frame in 0..<frameCount {
            let base = frame * ch
            for c in 0..<ch {
                var x = Double(samples[base + c]) * effectivePreampLinear
                for b in 0..<coeffs.count {
                    let cf = coeffs[b]
                    if cf.isBypass { continue }
                    var st = states[b][c]
                    let y = cf.b0 * x + st.z1
                    st.z1 = cf.b1 * x - cf.a1 * y + st.z2
                    st.z2 = cf.b2 * x - cf.a2 * y
                    states[b][c] = st
                    x = y
                }
                // Guard against NaN/Inf + transparent soft-knee limiter above 0.90 to guarantee 0 harsh digital clipping!
                if !x.isFinite {
                    x = 0
                } else if abs(x) > 0.90 {
                    let sign = x >= 0 ? 1.0 : -1.0
                    let excess = abs(x) - 0.90
                    x = sign * (0.90 + 0.095 * tanh(excess / 0.095))
                }
                samples[base + c] = Float(max(-0.999, min(0.999, x)))
            }
        }
    }

    /// Computes total frequency response in dB at any frequency (20Hz-20kHz) for UI EQ curve plotting.
    public func magnitudeDB(atFrequency freq: Double) -> Double {
        let w = 2.0 * .pi * freq / sampleRate
        let cosW = cos(w)
        let cos2W = cos(2.0 * w)
        let sinW = sin(w)
        let sin2W = sin(2.0 * w)

        var totalDB = preampDB
        for cf in coeffs where !cf.isBypass {
            let numRe = cf.b0 + cf.b1 * cosW + cf.b2 * cos2W
            let numIm = -(cf.b1 * sinW + cf.b2 * sin2W)
            let denRe = 1.0 + cf.a1 * cosW + cf.a2 * cos2W
            let denIm = -(cf.a1 * sinW + cf.a2 * sin2W)
            let numMag2 = numRe * numRe + numIm * numIm
            let denMag2 = max(1e-18, denRe * denRe + denIm * denIm)
            totalDB += 10.0 * log10(max(1e-12, numMag2 / denMag2))
        }
        return totalDB
    }
}
