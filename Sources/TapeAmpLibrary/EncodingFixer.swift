import Foundation
import CoreFoundation

/// Automatic legacy CJK encoding detector & Traditional/Simplified Chinese converter.
/// Fixes classic GBK/GB18030/Big5/Shift-JIS mojibake in WAV RIFF INFO, ID3v1/v2, and CUE sheets
/// (such as "张学友 - 05 寂寞的男人.wav") completely in-memory without touching original files.
public enum EncodingFixer {
    private static let gb18030Encoding: String.Encoding = {
        let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String.Encoding(rawValue: cfEnc)
    }()

    private static let big5Encoding: String.Encoding = {
        let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
        return String.Encoding(rawValue: cfEnc)
    }()

    /// Decodes raw tag bytes cleanly, preferring valid UTF-8, then falling back to GB18030 -> Big5 -> Shift-JIS -> Latin1.
    public static func decodeRawBytes(_ data: Data) -> (text: String, wasRepaired: Bool) {
        // Strip trailing NUL bytes
        var trimmed = data
        while let last = trimmed.last, last == 0 {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return ("", false) }

        // Check UTF-16 BOM
        if trimmed.count >= 2 {
            if (trimmed[0] == 0xFF && trimmed[1] == 0xFE) || (trimmed[0] == 0xFE && trimmed[1] == 0xFF) {
                if let s = String(data: trimmed, encoding: .utf16) {
                    return (cleanNulls(s), false)
                }
            }
        }
        // Check UTF-8 BOM
        if trimmed.count >= 3 && trimmed[0] == 0xEF && trimmed[1] == 0xBB && trimmed[2] == 0xBF {
            if let s = String(data: trimmed.dropFirst(3), encoding: .utf8) {
                return (cleanNulls(s), false)
            }
        }

        // Pure ASCII fast path
        if trimmed.allSatisfy({ $0 < 0x80 }) {
            return (cleanNulls(String(data: trimmed, encoding: .ascii) ?? ""), false)
        }

        // Strict valid UTF-8 check
        if let utf8 = String(data: trimmed, encoding: .utf8), !containsSuspiciousMojibake(utf8) {
            return (cleanNulls(utf8), false)
        }

        // Legacy CJK detection: GB18030 (superset of GBK/GB2312) -> Big5 -> Shift-JIS
        let candidates: [String.Encoding] = [gb18030Encoding, big5Encoding, .shiftJIS]
        var bestText: String?
        var bestScore = Int.min

        for enc in candidates {
            if let decoded = String(data: trimmed, encoding: enc) {
                let score = scoreCJKPlausibility(decoded)
                if score > bestScore {
                    bestScore = score
                    bestText = decoded
                }
            }
        }

        if let best = bestText, bestScore > 0 {
            return (cleanNulls(best), true)
        }

        if let utf8 = String(data: trimmed, encoding: .utf8) {
            return (cleanNulls(utf8), false)
        }
        return (cleanNulls(String(data: trimmed, encoding: .isoLatin1) ?? ""), false)
    }

    /// Repairs strings that were already wrongly decoded as ISO-8859-1 / Latin-1 from GBK bytes.
    public static func repairMojibakeStringIfNeeded(_ input: String) -> (text: String, wasRepaired: Bool) {
        guard !input.isEmpty else { return ("", false) }
        // If all characters fit in ISO-8859-1 (0x00...0xFF) and contain high bytes (>=0x80),
        // re-extract the original raw bytes and test GB18030/UTF-8!
        let hasHighLatin1 = input.unicodeScalars.contains { $0.value >= 0x80 && $0.value <= 0xFF }
        let allFitLatin1 = input.unicodeScalars.allSatisfy { $0.value <= 0xFF }
        if hasHighLatin1 && allFitLatin1, let rawBytes = input.data(using: .isoLatin1) {
            let (decoded, repaired) = decodeRawBytes(rawBytes)
            if repaired || scoreCJKPlausibility(decoded) > scoreCJKPlausibility(input) + 4 {
                return (decoded, true)
            }
        }
        return (input, false)
    }

    /// Detects text files (like .cue / .lrc) encoding cleanly.
    public static func decodeTextFile(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return decodeRawBytes(data).text
    }

    /// Converts Traditional Chinese <-> Simplified Chinese using macOS ICU built-in CFStringTransform.
    public enum ChineseScriptMode: String, Codable, Sendable, CaseIterable {
        case original = "原版"
        case simplified = "简体"
        case traditional = "繁体"
    }

    public static func convertChineseScript(_ text: String, to mode: ChineseScriptMode) -> String {
        switch mode {
        case .original:
            return text
        case .simplified:
            let mutable = NSMutableString(string: text)
            CFStringTransform(mutable, nil, "Hant-Hans" as CFString, false)
            return mutable as String
        case .traditional:
            let mutable = NSMutableString(string: text)
            CFStringTransform(mutable, nil, "Hans-Hant" as CFString, false)
            return mutable as String
        }
    }

    private static func cleanNulls(_ s: String) -> String {
        s.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsSuspiciousMojibake(_ s: String) -> Bool {
        if s.contains("\u{FFFD}") { return true }
        var highLatinCount = 0
        var cjkCount = 0
        for scalar in s.unicodeScalars {
            if scalar.value >= 0xC0 && scalar.value <= 0xFF { highLatinCount += 1 }
            if scalar.value >= 0x4E00 && scalar.value <= 0x9FFF { cjkCount += 1 }
        }
        // Multiple accented Latin-1 chars together with zero CJK is often GBK read as Latin-1
        return highLatinCount >= 3 && cjkCount == 0 && s.unicodeScalars.allSatisfy { $0.value <= 0xFF }
    }

    private static func scoreCJKPlausibility(_ s: String) -> Int {
        var score = 0
        for scalar in s.unicodeScalars {
            let v = scalar.value
            if v == 0xFFFD { score -= 50 }
            else if (0x4E00...0x9FFF).contains(v) { score += 5 }        // Common CJK Unified Ideographs
            else if (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) { score += 2 } // CJK punctuation
            else if (0x3040...0x30FF).contains(v) { score += 3 }        // Japanese Kana
            else if (0x20...0x7E).contains(v) { score += 1 }            // Normal ASCII
            else if v < 0x20 && v != 0x0A && v != 0x0D && v != 0x09 { score -= 15 }
            else { score -= 2 }
        }
        return score
    }
}
