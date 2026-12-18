import Foundation

public struct CueTrackEntry: Sendable, Equatable {
    public let trackNumber: Int
    public let title: String
    public let performer: String
    public let album: String
    public let albumPerformer: String
    public let genre: String
    public let year: Int
    public let audioFileName: String
    public let startSeconds: Double
    public let endSeconds: Double? // nil for last track (runs until EOF)

    public func startFrame(sampleRate: Int) -> Int64 {
        Int64((startSeconds * Double(sampleRate)).rounded())
    }

    public func endFrame(sampleRate: Int) -> Int64 {
        guard let end = endSeconds else { return 0 }
        return Int64((end * Double(sampleRate)).rounded())
    }
}

/// Parses .cue sheets (auto-detecting UTF-8 / GB18030 / Big5 / Shift-JIS) into sample-accurate virtual sub-tracks.
public enum CueSheetParser {
    public static func parse(fileURL: URL) throws -> [CueTrackEntry] {
        let content = try EncodingFixer.decodeTextFile(at: fileURL)
        return parse(content: content)
    }

    public static func parse(content: String) -> [CueTrackEntry] {
        var albumTitle = ""
        var albumPerformer = ""
        var genre = ""
        var year = 0
        var currentFile = ""

        struct PartialTrack {
            var number: Int
            var title: String = ""
            var performer: String = ""
            var fileName: String
            var index01Seconds: Double = 0
        }

        var partials: [PartialTrack] = []
        var activeTrack: PartialTrack?

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let upper = line.uppercased()

            if upper.hasPrefix("REM GENRE ") {
                genre = stripQuotes(String(line.dropFirst("REM GENRE ".count)))
            } else if upper.hasPrefix("REM DATE ") {
                let d = stripQuotes(String(line.dropFirst("REM DATE ".count)))
                if let y = Int(d.prefix(4)) { year = y }
            } else if upper.hasPrefix("FILE ") {
                // FILE "filename.flac" WAVE
                if let extracted = extractQuotedOrFirstToken(String(line.dropFirst(5))) {
                    currentFile = extracted
                }
            } else if upper.hasPrefix("TRACK ") {
                if let prev = activeTrack {
                    partials.append(prev)
                }
                let tokens = line.split(separator: " ")
                let num = tokens.count >= 2 ? (Int(tokens[1]) ?? (partials.count + 1)) : (partials.count + 1)
                activeTrack = PartialTrack(number: num, fileName: currentFile)
            } else if upper.hasPrefix("TITLE ") {
                let val = stripQuotes(String(line.dropFirst(6)))
                if activeTrack != nil {
                    activeTrack?.title = val
                } else {
                    albumTitle = val
                }
            } else if upper.hasPrefix("PERFORMER ") {
                let val = stripQuotes(String(line.dropFirst(10)))
                if activeTrack != nil {
                    activeTrack?.performer = val
                } else {
                    albumPerformer = val
                }
            } else if upper.hasPrefix("INDEX 01 ") {
                let timeStr = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                if let secs = parseCueTimestamp(timeStr) {
                    activeTrack?.index01Seconds = secs
                }
            }
        }

        if let last = activeTrack {
            partials.append(last)
        }

        var results: [CueTrackEntry] = []
        for i in 0..<partials.count {
            let cur = partials[i]
            let nextSameFile = (i + 1 < partials.count && partials[i + 1].fileName == cur.fileName)
                ? partials[i + 1].index01Seconds
                : nil

            results.append(CueTrackEntry(
                trackNumber: cur.number,
                title: cur.title.isEmpty ? "Track \(String(format: "%02d", cur.number))" : cur.title,
                performer: cur.performer.isEmpty ? albumPerformer : cur.performer,
                album: albumTitle,
                albumPerformer: albumPerformer,
                genre: genre,
                year: year,
                audioFileName: cur.fileName,
                startSeconds: cur.index01Seconds,
                endSeconds: nextSameFile
            ))
        }
        return results
    }

    /// Parses CUE timestamp MM:SS:FF where FF is 1/75th second CD frames.
    public static func parseCueTimestamp(_ str: String) -> Double? {
        let parts = str.split(separator: ":")
        guard parts.count == 3,
              let mm = Double(parts[0]),
              let ss = Double(parts[1]),
              let ff = Double(parts[2]) else { return nil }
        return mm * 60.0 + ss + (ff / 75.0)
    }

    private static func stripQuotes(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("\"") && t.hasSuffix("\"") && t.count >= 2 {
            t = String(t.dropFirst().dropLast())
        }
        return t
    }

    private static func extractQuotedOrFirstToken(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\"") {
            let rest = t.dropFirst()
            if let endQuote = rest.firstIndex(of: "\"") {
                return String(rest[..<endQuote])
            }
        }
        return t.split(separator: " ").first.map(String.init)
    }
}
