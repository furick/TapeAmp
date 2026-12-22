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

public enum PEQPresetCategory: String, Codable, Sendable, CaseIterable {
    case reference = "基础参考"
    case genre = "音乐流派"
    case tuning = "听感微调"
    case headphone = "耳机校准"
    case custom = "我的预设"
}

public struct HeadphoneEQProfile: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var brand: String
    public var model: String
    public var aliases: [String]
    public var formFactor: String // e.g. "头戴式" / "入耳式" / "真无线" / "平头塞"
    public var source: String     // e.g. "AutoEQ · oratory1990"
    public var preampDB: Double
    public var bands: [PEQBand]

    public init(
        id: String,
        brand: String,
        model: String,
        aliases: [String] = [],
        formFactor: String = "耳机",
        source: String = "AutoEQ",
        preampDB: Double = 0.0,
        bands: [PEQBand]
    ) {
        self.id = id
        self.brand = brand
        self.model = model
        self.aliases = aliases
        self.formFactor = formFactor
        self.source = source
        self.preampDB = preampDB
        self.bands = bands
    }

    public var displayName: String {
        if model.lowercased().hasPrefix(brand.lowercased()) || brand == "导入预设" || brand.isEmpty {
            return model
        }
        return "\(brand) \(model)"
    }

    public func scaledBands(strength: Double) -> [PEQBand] {
        let s = max(0.0, min(1.0, strength))
        return bands.enumerated().map { idx, b in
            PEQBand(
                id: idx,
                enabled: b.enabled && s > 0.001,
                type: b.type,
                frequency: b.frequency,
                gainDB: b.gainDB * s,
                q: b.q
            )
        }
    }

    public func scaledPreampDB(strength: Double) -> Double {
        let s = max(0.0, min(1.0, strength))
        return preampDB * s
    }
}

public struct PEQPreset: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public var preampDB: Double
    public var bands: [PEQBand]
    public var category: PEQPresetCategory
    public var subtitle: String
    public var source: String?

    public init(
        id: String,
        name: String,
        preampDB: Double = 0.0,
        bands: [PEQBand],
        category: PEQPresetCategory = .custom,
        subtitle: String = "",
        source: String? = nil
    ) {
        self.id = id
        self.name = name
        self.preampDB = preampDB
        self.bands = bands
        self.category = category
        self.subtitle = subtitle
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, preampDB, bands, category, subtitle, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.preampDB = try c.decodeIfPresent(Double.self, forKey: .preampDB) ?? 0.0
        self.bands = try c.decode([PEQBand].self, forKey: .bands)
        self.category = try c.decodeIfPresent(PEQPresetCategory.self, forKey: .category) ?? .custom
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        self.source = try c.decodeIfPresent(String.self, forKey: .source)
    }

    public static let defaultFrequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    private static func make10Band(
        id: String,
        name: String,
        category: PEQPresetCategory,
        subtitle: String,
        preampDB: Double,
        gains: [Double]
    ) -> PEQPreset {
        let qs: [Double] = [0.8, 1.0, 1.2, 1.4, 1.4, 1.4, 1.5, 1.6, 1.5, 0.9]
        let bands = defaultFrequencies.enumerated().map { idx, freq in
            PEQBand(
                id: idx,
                enabled: true,
                type: idx == 0 ? .lowShelf : (idx == 9 ? .highShelf : .peak),
                frequency: freq,
                gainDB: idx < gains.count ? gains[idx] : 0.0,
                q: qs[idx]
            )
        }
        return PEQPreset(id: id, name: name, preampDB: preampDB, bands: bands, category: category, subtitle: subtitle)
    }

    // --- 1. 基础参考 (5) ---
    public static let flat = make10Band(
        id: "flat", name: "平直 (Flat)", category: .reference,
        subtitle: "各频段 0 dB 无修饰", preampDB: 0.0,
        gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    )

    public static let harman = make10Band(
        id: "harman", name: "哈曼参考 (Harman)", category: .reference,
        subtitle: "适度低频与清亮人声，均衡耐听", preampDB: -3.0,
        gains: [2.5, 2.0, 0.5, -1.0, 0.0, 0.5, 1.5, 2.0, 0.5, -0.5]
    )

    public static let studioMonitor = make10Band(
        id: "studio-monitor", name: "监听平衡 (Studio)", category: .reference,
        subtitle: "微收低频隆起，突出细节还原", preampDB: -1.5,
        gains: [0.5, 0.0, -0.8, -0.5, 0.0, 0.2, 0.8, 1.0, 0.8, 0.5]
    )

    public static let lateNightLoudness = make10Band(
        id: "late-night", name: "深夜低音量", category: .reference,
        subtitle: "小音量聆听时补足高低频听感", preampDB: -3.5,
        gains: [3.5, 2.8, 1.2, -0.5, -0.8, -0.5, 0.5, 1.5, 2.2, 2.5]
    )

    public static let smoothFatigueFree = make10Band(
        id: "smooth-easy", name: "柔和耐听", category: .reference,
        subtitle: "适度柔化高频齿音，适合长时间听歌", preampDB: -1.5,
        gains: [1.0, 1.0, 0.8, 0.5, 0.2, 0.0, -0.8, -2.0, -2.5, -2.0]
    )

    // --- 2. 音乐流派 (11) ---
    public static let pop = make10Band(
        id: "pop", name: "流行 (Pop)", category: .genre,
        subtitle: "节奏明快、人声清晰讨喜", preampDB: -2.0,
        gains: [1.5, 2.0, 1.0, -0.5, -0.5, 0.5, 1.8, 2.2, 1.5, 1.0]
    )

    public static let warmVocal = make10Band(
        id: "warm-vocal", name: "华语人声 (Vocal)", category: .genre,
        subtitle: "突出中频口型与情感，减弱高频毛刺", preampDB: -2.0,
        gains: [1.0, 1.5, 1.2, 0.5, 0.5, 1.8, 2.0, 0.5, -1.0, -1.5]
    )

    public static let rock = make10Band(
        id: "rock", name: "摇滚 (Rock)", category: .genre,
        subtitle: "强化底鼓冲击与电吉他失真张力", preampDB: -3.0,
        gains: [3.0, 3.5, 1.5, -1.0, -1.5, 0.5, 2.5, 3.0, 2.0, 1.5]
    )

    public static let metal = make10Band(
        id: "metal", name: "重金属 (Metal)", category: .genre,
        subtitle: "双踩扎实、吉他中高频利落不糊", preampDB: -3.5,
        gains: [3.2, 2.5, 0.5, -2.0, -2.2, 0.5, 2.8, 3.5, 2.5, 1.2]
    )

    public static let edm = make10Band(
        id: "edm", name: "电子舞曲 (EDM)", category: .genre,
        subtitle: "深沉超低频与明亮合成器泛音", preampDB: -4.0,
        gains: [4.5, 3.8, 1.5, -1.0, -1.0, 0.0, 1.5, 2.5, 2.8, 2.0]
    )

    public static let hipHop = make10Band(
        id: "hip-hop", name: "说唱/节奏 (Hip-Hop)", category: .genre,
        subtitle: "808 鼓点弹性足，咬字清晰", preampDB: -4.0,
        gains: [4.8, 4.0, 2.0, -0.5, -1.0, 0.8, 1.8, 1.5, 1.0, 0.5]
    )

    public static let jazz = make10Band(
        id: "jazz", name: "爵士 (Jazz)", category: .genre,
        subtitle: "温润贝斯与细腻铜管擦片空气感", preampDB: -2.0,
        gains: [1.5, 2.0, 1.8, 1.0, 0.0, -0.5, 0.5, 1.5, 2.0, 1.8]
    )

    public static let classical = make10Band(
        id: "classical", name: "古典交响 (Classical)", category: .genre,
        subtitle: "自然声场延展，弦乐顺滑通透", preampDB: -2.5,
        gains: [2.0, 1.5, 0.5, 0.0, -0.5, -0.5, 0.5, 1.5, 2.2, 2.5]
    )

    public static let acousticFolk = make10Band(
        id: "acoustic", name: "民谣/原声 (Acoustic)", category: .genre,
        subtitle: "木吉他拨弦质感与自然人声平衡", preampDB: -2.0,
        gains: [1.0, 1.2, 0.5, -0.8, 0.5, 1.2, 1.8, 1.6, 1.2, 0.8]
    )

    public static let acgVocal = make10Band(
        id: "acg", name: "ACG 女声", category: .genre,
        subtitle: "收紧中低频，女声甜润明亮靠前", preampDB: -2.5,
        gains: [0.5, 0.8, -0.5, -1.2, 0.0, 1.2, 2.6, 2.4, 1.5, 1.2]
    )

    public static let liveStage = make10Band(
        id: "live-stage", name: "Live 现场", category: .genre,
        subtitle: "适度拓宽空间氛围与掌声临场感", preampDB: -2.5,
        gains: [2.0, 2.2, 1.0, -0.8, -0.5, 0.8, 2.0, 2.5, 2.2, 1.8]
    )

    // --- 3. 听感微调 (6) ---
    public static let warmFull = make10Band(
        id: "warm-full", name: "温暖厚实", category: .tuning,
        subtitle: "增加中低频厚度，缓解偏冷偏薄耳机", preampDB: -2.5,
        gains: [2.2, 2.6, 2.2, 1.4, 0.5, 0.0, -0.5, -1.2, -1.5, -1.2]
    )

    public static let crispAiry = make10Band(
        id: "crisp-airy", name: "清澈通透", category: .tuning,
        subtitle: "清理低频发闷，提升高频空气感", preampDB: -2.5,
        gains: [-1.2, -1.5, -1.2, -0.8, 0.0, 0.6, 1.6, 2.2, 2.8, 2.5]
    )

    public static let bassBoost = make10Band(
        id: "bass-boost", name: "低频增强 (Bass)", category: .tuning,
        subtitle: "整体增强低频量感与氛围", preampDB: -4.0,
        gains: [4.5, 4.0, 2.5, 0.5, 0.0, 0.0, 0.5, 1.0, 0.5, 0.0]
    )

    public static let subBass = make10Band(
        id: "sub-bass", name: "超低音下潜", category: .tuning,
        subtitle: "专注极低频下潜，不让中低频发浑", preampDB: -4.0,
        gains: [5.0, 3.2, 0.5, -0.8, 0.0, 0.0, 0.2, 0.5, 0.2, 0.0]
    )

    public static let intimateVocal = make10Band(
        id: "intimate-vocal", name: "人声贴耳", category: .tuning,
        subtitle: "适合播客、清唱与抒情慢歌", preampDB: -2.5,
        gains: [-1.0, -0.8, 0.0, 0.5, 1.4, 2.4, 2.5, 1.2, -0.5, -1.0]
    )

    public static let instrumentDetail = make10Band(
        id: "instrument-detail", name: "乐器分离", category: .tuning,
        subtitle: "收束 250Hz 混浊区，增强层次感", preampDB: -2.0,
        gains: [0.8, 0.5, -0.8, -1.6, -0.5, 0.8, 1.8, 2.2, 2.0, 1.6]
    )

    public static let builtInPresets: [PEQPreset] = [
        // 基础参考
        .flat, .harman, .studioMonitor, .lateNightLoudness, .smoothFatigueFree,
        // 音乐流派
        .pop, .warmVocal, .rock, .metal, .edm, .hipHop, .jazz, .classical, .acousticFolk, .acgVocal, .liveStage,
        // 听感微调
        .warmFull, .crispAiry, .bassBoost, .subBass, .intimateVocal, .instrumentDetail
    ]

    public static func builtInPresets(in category: PEQPresetCategory) -> [PEQPreset] {
        builtInPresets.filter { $0.category == category }
    }

    /// Compact Chinese label for bottom dock EQ pill (e.g. "EQ · 哈曼").
    public var shortName: String {
        switch id {
        case "flat": return "平直"
        case "harman": return "哈曼"
        case "studio-monitor": return "监听"
        case "late-night": return "深夜"
        case "smooth-easy": return "柔和"
        case "pop": return "流行"
        case "warm-vocal": return "人声"
        case "rock": return "摇滚"
        case "metal": return "金属"
        case "edm": return "电子"
        case "hip-hop": return "说唱"
        case "jazz": return "爵士"
        case "classical": return "古典"
        case "acoustic": return "民谣"
        case "acg": return "ACG"
        case "live-stage": return "现场"
        case "warm-full": return "温暖"
        case "crisp-airy": return "通透"
        case "bass-boost": return "低音"
        case "sub-bass": return "超低音"
        case "intimate-vocal": return "贴耳"
        case "instrument-detail": return "分离"
        default:
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return "自定义" }
            return trimmed.count <= 6 ? trimmed : String(trimmed.prefix(6))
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
        let clampedSR = max(8000, sampleRate)
        let clampedCh = max(1, channels)
        let rateOrChanChanged = (abs(self.sampleRate - clampedSR) > 0.5) || (self.channels != clampedCh)
        let bandCountChanged = (self.bands.count != bands.count)
        self.bands = bands
        self.preampDB = max(-24.0, min(12.0, preampDB))
        self.preampLinear = pow(10.0, self.preampDB / 20.0)
        self.sampleRate = clampedSR
        self.channels = clampedCh
        rebuildFilters()
        // Evaluate actual combined frequency response peak across 20Hz..20kHz for exact anti-clipping headroom
        let peakBoostDB = evaluatePeakBoostDBLocked()
        let autoHeadroomDB = peakBoostDB > 0.3 ? -(peakBoostDB + 0.3) : 0.0
        let safePreampDB = min(self.preampDB, autoHeadroomDB)
        self.effectivePreampLinear = pow(10.0, safePreampDB / 20.0)
        if rateOrChanChanged || bandCountChanged {
            resetState()
        }
    }

    /// Cascades Layer 1 (Headphone AutoEQ with 0...1 strength scaling) and Layer 2 (Style / 10-Band EQ)
    /// into a single zero-loss 64-bit Double biquad cascade with unified anti-clipping headroom.
    public func configureComposite(
        headphoneProfile: HeadphoneEQProfile?,
        headphoneEnabled: Bool,
        headphoneStrength: Double,
        stylePreset: PEQPreset,
        styleEnabled: Bool,
        sampleRate: Double,
        channels: Int
    ) {
        var combinedBands: [PEQBand] = []
        var combinedPreamp: Double = 0.0

        if headphoneEnabled, let hp = headphoneProfile {
            let s = max(0.0, min(1.0, headphoneStrength))
            if s > 0.001 {
                combinedBands.append(contentsOf: hp.scaledBands(strength: s))
                combinedPreamp += hp.scaledPreampDB(strength: s)
            }
        }
        if styleEnabled {
            combinedBands.append(contentsOf: stylePreset.bands)
            combinedPreamp += stylePreset.preampDB
        }

        let reindexed = combinedBands.enumerated().map { idx, b in
            PEQBand(id: idx, enabled: b.enabled, type: b.type, frequency: b.frequency, gainDB: b.gainDB, q: b.q)
        }
        configure(bands: reindexed, preampDB: combinedPreamp, sampleRate: sampleRate, channels: channels)
    }

    private func evaluatePeakBoostDBLocked() -> Double {
        var maxGain = 0.0
        let steps = 64
        for i in 0...steps {
            let frac = Double(i) / Double(steps)
            let freq = 20.0 * pow(1000.0, frac)
            guard freq < sampleRate * 0.49 else { break }
            let w = 2.0 * .pi * freq / sampleRate
            let cosW = cos(w)
            let cos2W = cos(2.0 * w)
            let sinW = sin(w)
            let sin2W = sin(2.0 * w)
            var sumDB = 0.0
            for cf in coeffs where !cf.isBypass {
                let numRe = cf.b0 + cf.b1 * cosW + cf.b2 * cos2W
                let numIm = -(cf.b1 * sinW + cf.b2 * sin2W)
                let denRe = 1.0 + cf.a1 * cosW + cf.a2 * cos2W
                let denIm = -(cf.a1 * sinW + cf.a2 * sin2W)
                let numMag2 = numRe * numRe + numIm * numIm
                let denMag2 = max(1e-18, denRe * denRe + denIm * denIm)
                sumDB += 10.0 * log10(max(1e-12, numMag2 / denMag2))
            }
            if sumDB > maxGain { maxGain = sumDB }
        }
        return maxGain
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

    /// Processes interleaved float64 (Double) PCM frames in-place end-to-end with zero Float32 round-trip truncation.
    public func processInterleaved(_ samples: inout [Double], frameCount: Int) {
        let ch = channels
        guard frameCount > 0, samples.count >= frameCount * ch else { return }

        for frame in 0..<frameCount {
            let base = frame * ch
            for c in 0..<ch {
                var x = samples[base + c] * effectivePreampLinear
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
                if !x.isFinite {
                    x = 0
                } else if abs(x) > 0.90 {
                    let sign = x >= 0 ? 1.0 : -1.0
                    let excess = abs(x) - 0.90
                    x = sign * (0.90 + 0.095 * tanh(excess / 0.095))
                }
                samples[base + c] = max(-0.999, min(0.999, x))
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
