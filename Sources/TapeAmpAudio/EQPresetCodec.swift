import Foundation

// ============================================================================
// Auto-Detecting EQ Preset Codec (Zero Format Selection Needed!)
// Automatically identifies and parses:
//   1. TapeAmp compact share code (`tapeamp-eq://v1/<base64url>`)
//   2. Poweramp Parametric EQ JSON (`.json`, single object or array)
//   3. AutoEQ / Equalizer APO / Squiglink text (`.txt` or dirty comment paste)
// Exports both compact TapeAmp share codes and standard Equalizer APO `.txt`.
// ============================================================================

public enum DetectedEQFormat: String, Sendable, Equatable {
    case tapeAmpShareCode = "TapeAmp 分享码"
    case powerampJSON = "Poweramp (.json)"
    case autoEQText = "AutoEQ / Equalizer APO (.txt)"
}

public struct ParsedEQImport: Sendable, Equatable {
    public let format: DetectedEQFormat
    public let name: String
    public let brand: String?
    public let preampDB: Double
    public let bands: [PEQBand]
    public let sourceNote: String

    public init(
        format: DetectedEQFormat,
        name: String,
        brand: String? = nil,
        preampDB: Double,
        bands: [PEQBand],
        sourceNote: String
    ) {
        self.format = format
        self.name = name
        self.brand = brand
        self.preampDB = preampDB
        self.bands = bands
        self.sourceNote = sourceNote
    }

    public func asStylePreset(customName: String? = nil) -> PEQPreset {
        let finalName = (customName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? name
        return PEQPreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: finalName,
            preampDB: preampDB,
            bands: bands,
            category: .custom,
            subtitle: "\(bands.count) 段参数均衡 · \(sourceNote)",
            source: sourceNote
        )
    }

    public func asHeadphoneProfile(customName: String? = nil, brandOverride: String? = nil) -> HeadphoneEQProfile {
        let finalModel = (customName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? name
        let finalBrand = (brandOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? brand ?? "导入预设"
        return HeadphoneEQProfile(
            id: "hp-import-\(UUID().uuidString.prefix(8))",
            brand: finalBrand,
            model: finalModel,
            aliases: [],
            formFactor: "自定义",
            source: sourceNote,
            preampDB: preampDB,
            bands: bands
        )
    }
}

public enum EQImportError: LocalizedError, Equatable {
    case emptyInput
    case unrecognizedFormat
    case noValidBands

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "未检测到可导入的内容"
        case .unrecognizedFormat:
            return "未能识别为 AutoEQ / Equalizer APO (.txt)、Poweramp (.json) 或 TapeAmp 分享码"
        case .noValidBands:
            return "未在内容中找到有效的均衡器频点参数"
        }
    }
}

public enum EQPresetCodec {
    private static let sharePrefix = "tapeamp-eq://v1/"

    private struct SharePayload: Codable {
        let n: String           // name
        let b: String?          // optional brand
        let p: Double           // preampDB
        let f: [[Double]]       // each: [typeCode, freqHz, gainDB, q, enabled(0/1)]
        let s: String?          // optional source note
    }

    private static func typeCode(for type: PEQFilterType) -> Double {
        switch type {
        case .peak: return 0
        case .lowShelf: return 1
        case .highShelf: return 2
        case .lowPass: return 3
        case .highPass: return 4
        }
    }

    private static func filterType(fromCode code: Int) -> PEQFilterType {
        switch code {
        case 1: return .lowShelf
        case 2: return .highShelf
        case 3: return .lowPass
        case 4: return .highPass
        default: return .peak
        }
    }

    // MARK: - 1. Auto-Detect & Parse (Zero Format Selection Required)

    public static func detectAndParse(_ rawInput: String, fallbackName: String? = nil) -> Result<ParsedEQImport, EQImportError> {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyInput) }

        // Priority 1: TapeAmp compact share code (`tapeamp-eq://v1/...`, even if embedded inside chat text!)
        if let shareResult = tryParseShareCode(from: trimmed) {
            return shareResult
        }

        // Priority 2: Poweramp / TapeAmp JSON
        if let jsonResult = tryParsePowerampJSON(from: trimmed, fallbackName: fallbackName) {
            return jsonResult
        }

        // Priority 3: AutoEQ / Equalizer APO / Squiglink text (tolerates surrounding Coolapk / Bilibili chat text!)
        if let apoResult = tryParseAutoEQText(from: trimmed, fallbackName: fallbackName) {
            return apoResult
        }

        return .failure(.unrecognizedFormat)
    }

    // MARK: - 2. Export Formats

    public static func encodeShareCode(
        name: String,
        preampDB: Double,
        bands: [PEQBand],
        brand: String? = nil,
        source: String? = nil
    ) -> String {
        let compactFilters: [[Double]] = bands.map { b in
            [
                typeCode(for: b.type),
                (b.frequency * 10.0).rounded() / 10.0,
                (b.gainDB * 100.0).rounded() / 100.0,
                (b.q * 1000.0).rounded() / 1000.0,
                b.enabled ? 1.0 : 0.0
            ]
        }
        let payload = SharePayload(
            n: name.isEmpty ? "TapeAmp 预设" : name,
            b: brand,
            p: (preampDB * 100.0).rounded() / 100.0,
            f: compactFilters,
            s: source
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload) else { return "" }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(sharePrefix)\(b64)"
    }

    public static func exportEqualizerAPOText(name: String, preampDB: Double, bands: [PEQBand]) -> String {
        var lines: [String] = []
        if !name.isEmpty {
            lines.append("# \(name) (Exported from TapeAmp)")
        }
        lines.append(String(format: "Preamp: %.1f dB", preampDB))
        for (idx, b) in bands.enumerated() {
            let state = b.enabled ? "ON" : "OFF"
            let code: String
            switch b.type {
            case .peak: code = "PK"
            case .lowShelf: code = "LSC"
            case .highShelf: code = "HSC"
            case .lowPass: code = "LPQ"
            case .highPass: code = "HPQ"
            }
            let freqStr = abs(b.frequency.rounded() - b.frequency) < 0.05
                ? String(format: "%.0f", b.frequency)
                : String(format: "%.1f", b.frequency)
            lines.append(String(format: "Filter %d: %@ %@ Fc %@ Hz Gain %.1f dB Q %.2f", idx + 1, state, code, freqStr, b.gainDB, b.q))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 3. Private Format Parsers

    private static func tryParseShareCode(from text: String) -> Result<ParsedEQImport, EQImportError>? {
        guard let range = text.range(of: sharePrefix, options: [.caseInsensitive]) else { return nil }
        let after = text[range.upperBound...]
        let token = String(after.prefix { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "=")
        })
        guard !token.isEmpty else { return .failure(.unrecognizedFormat) }

        var stdB64 = token
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = stdB64.count % 4
        if rem > 0 {
            stdB64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: stdB64),
              let payload = try? JSONDecoder().decode(SharePayload.self, from: data) else {
            return .failure(.unrecognizedFormat)
        }

        var bands: [PEQBand] = []
        for (idx, arr) in payload.f.enumerated() {
            guard arr.count >= 4 else { continue }
            let ft = filterType(fromCode: Int(arr[0].rounded()))
            let freq = max(10.0, min(22_000.0, arr[1]))
            let gain = max(-24.0, min(24.0, arr[2]))
            let q = max(0.1, min(18.0, arr[3]))
            let enabled = arr.count >= 5 ? (arr[4] >= 0.5) : true
            bands.append(PEQBand(id: idx, enabled: enabled, type: ft, frequency: freq, gainDB: gain, q: q))
        }
        guard !bands.isEmpty else { return .failure(.noValidBands) }

        return .success(ParsedEQImport(
            format: .tapeAmpShareCode,
            name: payload.n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入的分享预设" : payload.n,
            brand: payload.b,
            preampDB: max(-24.0, min(12.0, payload.p)),
            bands: bands,
            sourceNote: payload.s ?? "TapeAmp 分享码"
        ))
    }

    private static func tryParsePowerampJSON(from text: String, fallbackName: String?) -> Result<ParsedEQImport, EQImportError>? {
        // Locate outermost JSON object or array even if wrapped in small text
        let candidate: String
        if text.hasPrefix("{") || text.hasPrefix("[") {
            candidate = text
        } else if let objStart = text.firstIndex(of: "{"), let objEnd = text.lastIndex(of: "}"), objStart < objEnd {
            candidate = String(text[objStart...objEnd])
        } else {
            return nil
        }

        guard let data = candidate.data(using: .utf8),
              let rawJSON = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }

        let dict: [String: Any]
        if let d = rawJSON as? [String: Any] {
            dict = d
        } else if let arr = rawJSON as? [[String: Any]], let first = arr.first {
            dict = first
        } else {
            return nil
        }

        guard let rawBands = dict["bands"] as? [[String: Any]] else {
            return nil
        }

        let parsedName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (parsedName?.isEmpty == false ? parsedName! : nil) ?? fallbackName ?? "Poweramp 导入预设"

        var preampDB = (dict["preamp"] as? Double)
            ?? (dict["preampDB"] as? Double)
            ?? (dict["preamp_db"] as? Double)
            ?? 0.0

        var bands: [PEQBand] = []
        for item in rawBands {
            // Poweramp parametric JSON includes a band with `type == 0` / `"preamp"` sometimes, or numeric types:
            // Poweramp Equalizer JSON spec:
            //   type 0 = Low Pass, 1 = High Pass, 2 = Band Pass, 3 = Peaking, 4 = Low Shelf, 5 = High Shelf
            //   (Also handle string types: "PK"/"peak", "LS"/"lowShelf", "HS"/"highShelf", "LP"/"lowPass", "HP"/"highPass")
            let freq = (item["frequency"] as? Double) ?? (item["freq"] as? Double) ?? Double(item["frequency"] as? Int ?? 0)
            let gain = (item["gain"] as? Double) ?? (item["gainDB"] as? Double) ?? Double(item["gain"] as? Int ?? 0)
            let qVal = (item["q"] as? Double) ?? (item["Q"] as? Double) ?? 1.41
            guard freq >= 10.0 && freq <= 22_000.0 else { continue }

            let fType: PEQFilterType
            if let numType = item["type"] as? Int {
                switch numType {
                case 0: fType = .lowPass
                case 1: fType = .highPass
                case 4: fType = .lowShelf
                case 5: fType = .highShelf
                default: fType = .peak // 3 (and 2) -> Peak
                }
            } else if let strType = (item["type"] as? String)?.lowercased() {
                if strType.contains("lowshelf") || strType == "ls" || strType == "lsc" || strType.contains("low shelf") {
                    fType = .lowShelf
                } else if strType.contains("highshelf") || strType == "hs" || strType == "hsc" || strType.contains("high shelf") {
                    fType = .highShelf
                } else if strType.contains("lowpass") || strType == "lp" || strType == "lpq" {
                    fType = .lowPass
                } else if strType.contains("highpass") || strType == "hp" || strType == "hpq" {
                    fType = .highPass
                } else {
                    fType = .peak
                }
            } else {
                fType = .peak
            }

            let enabled = (item["enabled"] as? Bool) ?? true
            bands.append(PEQBand(
                id: bands.count,
                enabled: enabled,
                type: fType,
                frequency: max(10.0, min(22_000.0, freq)),
                gainDB: max(-24.0, min(24.0, gain)),
                q: max(0.1, min(18.0, qVal))
            ))
        }

        guard !bands.isEmpty else { return .failure(.noValidBands) }

        // If Poweramp JSON did not provide preamp, derive a safe negative preamp automatically when bands boost
        if abs(preampDB) < 0.001 {
            let maxBoost = bands.filter(\.enabled).map(\.gainDB).max() ?? 0.0
            if maxBoost > 0.5 {
                preampDB = -(maxBoost * 0.85).rounded()
            }
        }

        return .success(ParsedEQImport(
            format: .powerampJSON,
            name: name,
            brand: nil,
            preampDB: max(-24.0, min(12.0, preampDB)),
            bands: bands,
            sourceNote: "Poweramp JSON"
        ))
    }

    private static func tryParseAutoEQText(from text: String, fallbackName: String?) -> Result<ParsedEQImport, EQImportError>? {
        let lines = text.components(separatedBy: .newlines)
        var preampDB: Double = 0.0
        var hasPreamp = false
        var bands: [PEQBand] = []
        var detectedTitle: String?

        // Regex patterns (case-insensitive, tolerant of Chinese/community commentary around lines)
        let preampRegex = try? NSRegularExpression(pattern: #"preamp\s*[:：]\s*([+-]?\d+(?:\.\d+)?)\s*(?:db)?"#, options: [.caseInsensitive])
        // Standard Equalizer APO / AutoEQ / Peace / Squiglink filter line:
        // e.g. "Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70"
        // or   "Filter: ON PK Fc 1000 Hz Gain -2.3 dB Q 1.41"
        // or   "Filter 2: ON LS 6dB Fc 80 Hz Gain 3.0 dB"
        let filterRegex = try? NSRegularExpression(
            pattern: #"filter\s*\d*\s*[:：]\s*(on|off)\s+(pk|peq|peak|lsc|lsq|ls|hsc|hsq|hs|lpq|lp|hpq|hp)(?:\s+\d+db)?\s+fc\s*(\d+(?:\.\d+)?)\s*(?:hz)?(?:\s+gain\s*([+-]?\d+(?:\.\d+)?)\s*(?:db)?)?(?:\s+q\s*(\d+(?:\.\d+)?))?"#,
            options: [.caseInsensitive]
        )

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Capture optional `# Title` header comment if present before first filter
            if detectedTitle == nil && bands.isEmpty && line.hasPrefix("#") {
                let candidate = line.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty && candidate.count <= 60 {
                    detectedTitle = candidate
                }
            }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let pReg = preampRegex, let m = pReg.firstMatch(in: line, range: fullRange), m.range(at: 1).location != NSNotFound {
                if let val = Double(nsLine.substring(with: m.range(at: 1))) {
                    preampDB = max(-24.0, min(12.0, val))
                    hasPreamp = true
                }
                continue
            }

            if let fReg = filterRegex, let m = fReg.firstMatch(in: line, range: fullRange) {
                let stateStr = nsLine.substring(with: m.range(at: 1)).lowercased()
                let typeStr = nsLine.substring(with: m.range(at: 2)).lowercased()
                let freqStr = nsLine.substring(with: m.range(at: 3))
                let gainStr = m.range(at: 4).location != NSNotFound ? nsLine.substring(with: m.range(at: 4)) : "0"
                let qStr = m.range(at: 5).location != NSNotFound ? nsLine.substring(with: m.range(at: 5)) : nil

                guard let freq = Double(freqStr), freq >= 10.0 && freq <= 22_000.0 else { continue }
                let gain = max(-24.0, min(24.0, Double(gainStr) ?? 0.0))

                let fType: PEQFilterType
                let defaultQ: Double
                switch typeStr {
                case "lsc", "lsq", "ls":
                    fType = .lowShelf
                    defaultQ = 0.71
                case "hsc", "hsq", "hs":
                    fType = .highShelf
                    defaultQ = 0.71
                case "lpq", "lp":
                    fType = .lowPass
                    defaultQ = 0.71
                case "hpq", "hp":
                    fType = .highPass
                    defaultQ = 0.71
                default:
                    fType = .peak
                    defaultQ = 1.41
                }
                let qVal = max(0.1, min(18.0, qStr.flatMap(Double.init) ?? defaultQ))
                bands.append(PEQBand(
                    id: bands.count,
                    enabled: stateStr == "on",
                    type: fType,
                    frequency: freq,
                    gainDB: gain,
                    q: qVal
                ))
            }
        }

        if bands.isEmpty {
            return hasPreamp ? .failure(.noValidBands) : nil
        }

        if !hasPreamp {
            let maxBoost = bands.filter(\.enabled).map(\.gainDB).max() ?? 0.0
            if maxBoost > 0.5 {
                preampDB = -((maxBoost * 0.85) * 10.0).rounded() / 10.0
            }
        }

        let finalName = detectedTitle ?? fallbackName ?? "AutoEQ 导入预设"
        return .success(ParsedEQImport(
            format: .autoEQText,
            name: finalName,
            brand: nil,
            preampDB: preampDB,
            bands: bands,
            sourceNote: "AutoEQ / Equalizer APO"
        ))
    }
}
