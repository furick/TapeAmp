import Foundation

public struct LyricLine: Identifiable, Sendable, Equatable {
    public let id: Int
    public let timestamp: Double      // Seconds (-1 for unsynced plain lyrics)
    public let text: String
    public let translation: String?   // Optional bilingual translation line with matching timestamp

    public init(id: Int, timestamp: Double, text: String, translation: String? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.translation = translation
    }
}

public struct ParsedLyrics: Sendable, Equatable {
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let rawText: String

    public static let empty = ParsedLyrics(lines: [], isSynced: false, rawText: "")

    /// Binary search for the active lyric line index at a given playback time (with optional user offset).
    public func activeLineIndex(at seconds: Double, offsetSeconds: Double = 0) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        let target = seconds + offsetSeconds
        if target < lines[0].timestamp { return nil }

        var lo = 0
        var hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].timestamp <= target {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    public func convertingChinese(to mode: EncodingFixer.ChineseScriptMode) -> ParsedLyrics {
        guard mode != .original else { return self }
        let converted = lines.map { line in
            LyricLine(
                id: line.id,
                timestamp: line.timestamp,
                text: EncodingFixer.convertChineseScript(line.text, to: mode),
                translation: line.translation.map { EncodingFixer.convertChineseScript($0, to: mode) }
            )
        }
        return ParsedLyrics(lines: converted, isSynced: isSynced, rawText: rawText)
    }
}

/// Unified LRC parser supporting:
/// - Multi-timestamp lines ([00:12.34][01:45.67]Chorus)
/// - Millisecond precision ([mm:ss.xx] & [mm:ss.xxx])
/// - [offset:±ms] global tag shift
/// - Automatic bilingual grouping (consecutive lines sharing identical timestamps become primary + translation!)
/// - Unsynced plain-text lyric fallback & sidecar .lrc discovery
public enum LyricsEngine {
    private static let timestampRegex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]"#)
    private static let offsetRegex = try! NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#, options: .caseInsensitive)

    public static func parse(_ raw: String) -> ParsedLyrics {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty
        }

        // Parse optional [offset:ms]
        var globalOffsetSec: Double = 0
        let fullNS = normalized as NSString
        if let m = offsetRegex.firstMatch(in: normalized, range: NSRange(location: 0, length: fullNS.length)),
           let ms = Double(fullNS.substring(with: m.range(at: 1))) {
            globalOffsetSec = ms / 1000.0
        }

        var rawEntries: [(time: Double, text: String, order: Int)] = []
        var orderCounter = 0

        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            let nsLine = trimmed as NSString
            let matches = timestampRegex.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }

            // Extract text after last timestamp bracket
            let lastEnd = matches.last!.range.upperBound
            let text = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }

            for m in matches {
                let minVal = Double(nsLine.substring(with: m.range(at: 1))) ?? 0
                let secVal = Double(nsLine.substring(with: m.range(at: 2))) ?? 0
                var fracVal = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: m.range(at: 3))
                    if fracStr.count == 2 {
                        fracVal = (Double(fracStr) ?? 0) / 100.0
                    } else if fracStr.count == 3 {
                        fracVal = (Double(fracStr) ?? 0) / 1000.0
                    } else if fracStr.count == 1 {
                        fracVal = (Double(fracStr) ?? 0) / 10.0
                    }
                }
                let ts = max(0, minVal * 60.0 + secVal + fracVal - globalOffsetSec)
                rawEntries.append((ts, text, orderCounter))
                orderCounter += 1
            }
        }

        if rawEntries.isEmpty {
            // Unsynced plain lyrics fallback
            let plainLines = normalized.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) }
                .enumerated()
                .map { idx, t in LyricLine(id: idx, timestamp: -1, text: t) }
            return ParsedLyrics(lines: plainLines, isSynced: false, rawText: normalized)
        }

        // Stable sort by timestamp, preserving original order for bilingual pairing
        rawEntries.sort { a, b in
            if abs(a.time - b.time) < 0.02 { return a.order < b.order }
            return a.time < b.time
        }

        // Merge consecutive entries sharing the exact same timestamp (<20ms) as Bilingual (Original + Translation)
        var merged: [LyricLine] = []
        var idx = 0
        while idx < rawEntries.count {
            let cur = rawEntries[idx]
            if idx + 1 < rawEntries.count && abs(rawEntries[idx + 1].time - cur.time) < 0.02 && rawEntries[idx + 1].text != cur.text {
                merged.append(LyricLine(
                    id: merged.count,
                    timestamp: cur.time,
                    text: cur.text,
                    translation: rawEntries[idx + 1].text
                ))
                idx += 2
            } else {
                merged.append(LyricLine(
                    id: merged.count,
                    timestamp: cur.time,
                    text: cur.text,
                    translation: nil
                ))
                idx += 1
            }
        }

        return ParsedLyrics(lines: merged, isSynced: true, rawText: normalized)
    }

    /// Loads sidecar .lrc file next to a local audio track if present.
    public static func loadSidecarLyrics(forAudioFilePath path: String) -> String? {
        let lrcURL = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("lrc")
        guard FileManager.default.fileExists(atPath: lrcURL.path) else { return nil }
        return try? EncodingFixer.decodeTextFile(at: lrcURL)
    }

    /// Resolves the best lyrics between embedded tags and a sidecar `.lrc`:
    /// - Uses sidecar when embedded is empty.
    /// - Prefers a timestamp-synced sidecar `.lrc` over unsynced plain-text embedded `USLT` lyrics.
    public static func preferredLyrics(embedded: String, sidecar: String?) -> String {
        guard let sidecar, !sidecar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return embedded
        }
        if embedded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return sidecar
        }
        if !parse(embedded).isSynced && parse(sidecar).isSynced {
            return sidecar
        }
        return embedded
    }
}
