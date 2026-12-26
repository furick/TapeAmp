import Foundation

// MARK: - Per-Field Scrape Policy Matrix & Independent Scrape Scopes

/// All editable / scrapable audio tag fields supported by TapeAmp's MusicTag PC-style editor.
public enum TagFieldKey: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case title
    case artist
    case album
    case albumArtist
    case year
    case genre
    case trackNumber
    case discNumber
    case comment
    case artwork
    case lyrics

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .title: return "标题"
        case .artist: return "艺术家"
        case .album: return "专辑"
        case .albumArtist: return "专辑艺术家"
        case .year: return "年份"
        case .genre: return "流派"
        case .trackNumber: return "音轨号"
        case .discNumber: return "碟号"
        case .comment: return "注释"
        case .artwork: return "封面"
        case .lyrics: return "歌词"
        }
    }

    public var isTextMetadataField: Bool {
        self != .artwork && self != .lyrics
    }

    public static let textMetadataFields: [TagFieldKey] = [
        .title, .artist, .album, .albumArtist, .year, .genre, .trackNumber, .discNumber, .comment
    ]
}

/// Three-state per-field write policy during online scraping.
public enum FieldWritePolicy: String, CaseIterable, Codable, Sendable, Identifiable {
    case fillIfEmpty = "仅补缺"
    case overwrite   = "强制覆盖"
    case skip        = "不修改"

    public var id: String { rawValue }
}

/// Independent scraping target scope (mirrors Windows MusicTag PC split actions).
public enum ScrapeScope: String, CaseIterable, Codable, Sendable, Identifiable {
    case all          = "all"
    case metadataOnly = "metadata"
    case coverOnly    = "cover"
    case lyricsOnly   = "lyrics"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "一键综合匹配"
        case .metadataOnly: return "仅匹配标签"
        case .coverOnly: return "仅匹配封面"
        case .lyricsOnly: return "仅匹配歌词"
        }
    }
}

/// Explicit, non-destructive user-selected action for an existing sidecar `.lrc` file beside a local audio track.
public enum SidecarLyricsAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case keep        = "保留不变"
    case overwrite   = "同步覆写外挂 .lrc"
    case moveToTrash = "移至废纸篓"

    public var id: String { rawValue }
}

/// Named one-click presets for `ScrapeFieldPolicyMatrix`.
public enum ScrapePolicyPreset: String, CaseIterable, Sendable, Identifiable {
    case fillMissing  = "仅补全缺失"
    case overwriteAll = "全部覆盖"
    case lyricsOnly   = "仅覆盖歌词"
    case coverOnly    = "仅覆盖封面"
    case metadataOnly = "仅覆盖标签"

    public var id: String { rawValue }
}

/// Persisted per-field scraping policy matrix & scraping preferences.
public struct ScrapeFieldPolicyMatrix: Codable, Equatable, Sendable {
    public var policies: [TagFieldKey: FieldWritePolicy]
    public var skipInstrumentalLyrics: Bool
    public var preferBilingualLyrics: Bool
    public var compressCoverMaxPx: Int
    public var exportSidecarCover: Bool
    public var exportSidecarLyrics: Bool

    public init(
        policies: [TagFieldKey: FieldWritePolicy] = [:],
        skipInstrumentalLyrics: Bool = true,
        preferBilingualLyrics: Bool = true,
        compressCoverMaxPx: Int = 1000,
        exportSidecarCover: Bool = false,
        exportSidecarLyrics: Bool = false
    ) {
        var resolved: [TagFieldKey: FieldWritePolicy] = [:]
        for key in TagFieldKey.allCases {
            resolved[key] = policies[key] ?? (key == .comment ? .skip : .fillIfEmpty)
        }
        self.policies = resolved
        self.skipInstrumentalLyrics = skipInstrumentalLyrics
        self.preferBilingualLyrics = preferBilingualLyrics
        self.compressCoverMaxPx = compressCoverMaxPx
        self.exportSidecarCover = exportSidecarCover
        self.exportSidecarLyrics = exportSidecarLyrics
    }

    public func policy(for field: TagFieldKey) -> FieldWritePolicy {
        policies[field] ?? .fillIfEmpty
    }

    public mutating func setPolicy(_ policy: FieldWritePolicy, for field: TagFieldKey) {
        policies[field] = policy
    }

    /// Resolves the effective write policy for `field` under an explicit `ScrapeScope`.
    /// - `.all`: strictly follows per-field matrix.
    /// - `.metadataOnly`: forces `.skip` on `.artwork` and `.lyrics`; uses per-field policies on text fields
    ///   (falling back to `.fillIfEmpty` if every text field was previously set to `.skip`).
    /// - `.coverOnly`: forces `.skip` on everything except `.artwork` (upgrades `.skip` on `.artwork` to `.overwrite`).
    /// - `.lyricsOnly`: forces `.skip` on everything except `.lyrics` (upgrades `.skip` on `.lyrics` to `.overwrite`).
    public func effectivePolicy(for field: TagFieldKey, scope: ScrapeScope) -> FieldWritePolicy {
        switch scope {
        case .all:
            return policy(for: field)
        case .metadataOnly:
            guard field.isTextMetadataField else { return .skip }
            let anyTextActive = TagFieldKey.textMetadataFields.contains { policy(for: $0) != .skip }
            if !anyTextActive {
                return field == .comment ? .skip : .fillIfEmpty
            }
            return policy(for: field)
        case .coverOnly:
            guard field == .artwork else { return .skip }
            let cur = policy(for: .artwork)
            return cur == .skip ? .overwrite : cur
        case .lyricsOnly:
            guard field == .lyrics else { return .skip }
            let cur = policy(for: .lyrics)
            return cur == .skip ? .overwrite : cur
        }
    }

    public static let fillMissing = ScrapeFieldPolicyMatrix(
        policies: Dictionary(uniqueKeysWithValues: TagFieldKey.allCases.map { ($0, $0 == .comment ? .skip : .fillIfEmpty) })
    )

    public static let overwriteAll = ScrapeFieldPolicyMatrix(
        policies: Dictionary(uniqueKeysWithValues: TagFieldKey.allCases.map { ($0, $0 == .comment ? .skip : .overwrite) })
    )

    public static let lyricsOnly = ScrapeFieldPolicyMatrix(
        policies: Dictionary(uniqueKeysWithValues: TagFieldKey.allCases.map { ($0, $0 == .lyrics ? .overwrite : .skip) })
    )

    public static let coverOnly = ScrapeFieldPolicyMatrix(
        policies: Dictionary(uniqueKeysWithValues: TagFieldKey.allCases.map { ($0, $0 == .artwork ? .overwrite : .skip) })
    )

    public static let metadataOnly = ScrapeFieldPolicyMatrix(
        policies: Dictionary(uniqueKeysWithValues: TagFieldKey.allCases.map {
            ($0, ($0.isTextMetadataField && $0 != .comment) ? .overwrite : .skip)
        })
    )

    public static func preset(_ preset: ScrapePolicyPreset, preservingOptionsFrom base: ScrapeFieldPolicyMatrix? = nil) -> ScrapeFieldPolicyMatrix {
        var m: ScrapeFieldPolicyMatrix
        switch preset {
        case .fillMissing: m = .fillMissing
        case .overwriteAll: m = .overwriteAll
        case .lyricsOnly: m = .lyricsOnly
        case .coverOnly: m = .coverOnly
        case .metadataOnly: m = .metadataOnly
        }
        if let base {
            m.skipInstrumentalLyrics = base.skipInstrumentalLyrics
            m.preferBilingualLyrics = base.preferBilingualLyrics
            m.compressCoverMaxPx = base.compressCoverMaxPx
            m.exportSidecarCover = base.exportSidecarCover
            m.exportSidecarLyrics = base.exportSidecarLyrics
        }
        return m
    }
}

// MARK: - Multi-Select <keep> Batch Tag Resolver (MusicTag PC / Mp3tag Semantics)

public enum MultiSelectFieldState: Equatable, Sendable {
    case uniform(String)
    case mixed

    public var displayText: String {
        switch self {
        case .uniform(let s): return s
        case .mixed: return MultiSelectTagResolver.mixedPlaceholder
        }
    }

    public var isMixed: Bool {
        if case .mixed = self { return true }
        return false
    }
}

public enum MultiSelectTagResolver {
    public static let keepToken = "<keep>"
    public static let mixedPlaceholder = "保持原值"

    public static func resolveStrings(_ values: [String]) -> MultiSelectFieldState {
        guard let first = values.first else { return .uniform("") }
        for v in values.dropFirst() where v != first {
            return .mixed
        }
        return .uniform(first)
    }

    public static func resolveInts(_ values: [Int], zeroAsEmpty: Bool = true) -> MultiSelectFieldState {
        let strs = values.map { (zeroAsEmpty && $0 == 0) ? "" : "\($0)" }
        return resolveStrings(strs)
    }

    /// Applies user text input to an existing field value:
    /// - `mixedPlaceholder` (`保持原值`) leaves the track's existing value untouched.
    /// - Any string containing `<keep>` substitutes `<keep>` with the track's original value (prefix/suffix batch edit).
    /// - Any other string replaces the value directly (including empty string to clear).
    public static func applyStringInput(_ input: String, to existing: String) -> String {
        if input == mixedPlaceholder {
            return existing
        }
        if input.contains(keepToken) {
            return input.replacingOccurrences(of: keepToken, with: existing)
        }
        return input
    }

    public static func applyIntInput(_ input: String, to existing: Int) -> Int {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == mixedPlaceholder || trimmed == keepToken {
            return existing
        }
        if trimmed.isEmpty {
            return 0
        }
        return Int(trimmed) ?? existing
    }
}

// MARK: - Split-Album Consistency Analyzer

public enum AlbumAnomalyReason: String, Sendable, Equatable {
    case sameFolderSplit       = "同目录专辑/专辑艺术家不一致"
    case similarAlbumNameSplit = "相似专辑名存在格式/简繁/专辑艺术家差异"
}

public struct AlbumBucketSnapshot: Identifiable, Sendable, Equatable {
    public var id: String { "\(albumArtist)||\(album)" }
    public let album: String
    public let albumArtist: String
    public let trackCount: Int

    public init(album: String, albumArtist: String, trackCount: Int) {
        self.album = album
        self.albumArtist = albumArtist
        self.trackCount = trackCount
    }
}

public struct AlbumAnomalyGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let reason: AlbumAnomalyReason
    public let reasonDetail: String
    public let folderPath: String?
    public let trackIDs: [String]
    public let buckets: [AlbumBucketSnapshot]
    public let suggestedAlbum: String
    public let suggestedAlbumArtist: String

    public init(
        id: String,
        reason: AlbumAnomalyReason,
        reasonDetail: String,
        folderPath: String?,
        trackIDs: [String],
        buckets: [AlbumBucketSnapshot],
        suggestedAlbum: String,
        suggestedAlbumArtist: String
    ) {
        self.id = id
        self.reason = reason
        self.reasonDetail = reasonDetail
        self.folderPath = folderPath
        self.trackIDs = trackIDs
        self.buckets = buckets
        self.suggestedAlbum = suggestedAlbum
        self.suggestedAlbumArtist = suggestedAlbumArtist
    }
}

public enum AlbumConsistencyAnalyzer {
    /// Normalizes an album name for fuzzy split-album comparison (Trad->Simp, lowercase, strips whitespace & full/half punctuation).
    public static func normalizeAlbumKey(_ album: String) -> String {
        let simp = EncodingFixer.convertChineseScript(album, to: .simplified)
            .lowercased()
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "【", with: "[")
            .replacingOccurrences(of: "】", with: "]")
            .replacingOccurrences(of: "　", with: " ")
        let filtered = simp.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) &&
            !CharacterSet.punctuationCharacters.contains(scalar)
        }
        return String(String.UnicodeScalarView(filtered))
    }

    private static func effectiveAlbumArtist(for p: BatchTagProposal) -> String {
        let aa = p.proposedAlbumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !aa.isEmpty { return aa }
        return p.proposedArtist.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func primaryArtist(_ artist: String) -> String {
        let seps = [" / ", "/", " & ", "&", "、", " feat. ", " ft. "]
        var out = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        for sep in seps {
            if let r = out.range(of: sep, options: .caseInsensitive) {
                let left = String(out[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !left.isEmpty { out = left }
            }
        }
        return out
    }

    /// Scans proposals to detect albums fragmented into multiple LibraryDatabase album buckets
    /// (`"\(effectiveAlbumArtist)||\(album)"`), returning actionable merge suggestions.
    public static func analyze(proposals: [BatchTagProposal]) -> [AlbumAnomalyGroup] {
        guard proposals.count >= 2 else { return [] }
        var anomalies: [AlbumAnomalyGroup] = []
        var coveredTrackSets: [Set<String>] = []

        func buildBuckets(_ items: [BatchTagProposal]) -> [AlbumBucketSnapshot] {
            var counts: [String: (album: String, albumArtist: String, count: Int)] = [:]
            for p in items {
                let alb = p.proposedAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
                let aa = effectiveAlbumArtist(for: p)
                let key = "\(aa)||\(alb)"
                if var existing = counts[key] {
                    existing.count += 1
                    counts[key] = existing
                } else {
                    counts[key] = (alb, aa, 1)
                }
            }
            return counts.values
                .map { AlbumBucketSnapshot(album: $0.album, albumArtist: $0.albumArtist, trackCount: $0.count) }
                .sorted { lhs, rhs in
                    if lhs.trackCount != rhs.trackCount { return lhs.trackCount > rhs.trackCount }
                    return lhs.album.localizedStandardCompare(rhs.album) == .orderedAscending
                }
        }

        func chooseSuggestedValues(_ items: [BatchTagProposal]) -> (album: String, albumArtist: String) {
            // 1. Majority non-placeholder album name
            var albumCounts: [String: Int] = [:]
            for p in items {
                let alb = p.proposedAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
                if !alb.isEmpty && alb != "未知专辑" {
                    albumCounts[alb, default: 0] += 1
                }
            }
            let suggestedAlbum = albumCounts.max { a, b in
                if a.value != b.value { return a.value < b.value }
                return a.key.count > b.key.count
            }?.key ?? items.first?.proposedAlbum ?? ""

            // 2. Explicit albumArtist majority first, then primary artist majority, else "Various Artists"
            var explicitAA: [String: Int] = [:]
            var primaryCounts: [String: Int] = [:]
            for p in items {
                let aa = p.proposedAlbumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
                if !aa.isEmpty && aa != "未知艺术家" {
                    explicitAA[aa, default: 0] += 1
                }
                let pa = primaryArtist(p.proposedArtist)
                if !pa.isEmpty && pa != "未知艺术家" {
                    primaryCounts[pa, default: 0] += 1
                }
            }
            if let topExplicit = explicitAA.max(by: { $0.value < $1.value }) {
                return (suggestedAlbum, topExplicit.key)
            }
            if let topPrimary = primaryCounts.max(by: { $0.value < $1.value }) {
                if Double(topPrimary.value) / Double(items.count) >= 0.45 || primaryCounts.count <= 2 {
                    return (suggestedAlbum, topPrimary.key)
                }
                return (suggestedAlbum, "Various Artists")
            }
            return (suggestedAlbum, items.first.map(effectiveAlbumArtist) ?? "")
        }

        // Pass 1: Same physical folder containing tracks with similar album names (or all in an album subfolder) split across buckets.
        // Guard against flat multi-album directories (e.g. a single "无损音乐/" folder with 50 unrelated albums):
        // only flag a folder if at least 2 tracks share a normalized album name OR the folder has <= 40 tracks & majority share an album/artist!
        let byFolder = Dictionary(grouping: proposals) { $0.track.folderPath }
        for (folder, folderTracks) in byFolder.sorted(by: { $0.key < $1.key }) where folderTracks.count >= 2 && !folder.isEmpty {
            let buckets = buildBuckets(folderTracks)
            guard buckets.count >= 2 else { continue }

            let distinctNormAlbums = Set(folderTracks.map { normalizeAlbumKey($0.proposedAlbum) }.filter { !$0.isEmpty && $0 != "未知专辑" })
            let folderName = URL(fileURLWithPath: folder).lastPathComponent
            let looksLikeAlbumFolder = distinctNormAlbums.count == 1
                || (distinctNormAlbums.count <= 2 && folderTracks.count <= 40 && buckets.count <= 6)
            guard looksLikeAlbumFolder else { continue }

            let suggested = chooseSuggestedValues(folderTracks)
            let ids = folderTracks.map(\.id)
            coveredTrackSets.append(Set(ids))
            let detail = "目录「\(folderName)」中 \(folderTracks.count) 首曲目被拆分为 \(buckets.count) 个专辑分组"
            anomalies.append(AlbumAnomalyGroup(
                id: "folder:\(folder)",
                reason: .sameFolderSplit,
                reasonDetail: detail,
                folderPath: folder,
                trackIDs: ids,
                buckets: buckets,
                suggestedAlbum: suggested.album,
                suggestedAlbumArtist: suggested.albumArtist
            ))
        }

        // Pass 2: Same normalized album name (ignoring spaces/case/punctuation/Trad-Simp) split across multiple buckets.
        let byNormAlbum = Dictionary(grouping: proposals) { p -> String in
            let raw = p.proposedAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty || raw == "未知专辑" { return "" }
            return normalizeAlbumKey(raw)
        }
        for (normKey, groupTracks) in byNormAlbum.sorted(by: { $0.key < $1.key }) where !normKey.isEmpty && groupTracks.count >= 2 {
            let buckets = buildBuckets(groupTracks)
            guard buckets.count >= 2 else { continue }
            let idSet = Set(groupTracks.map(\.id))
            if coveredTrackSets.contains(where: { idSet.isSubset(of: $0) }) { continue }

            let suggested = chooseSuggestedValues(groupTracks)
            let detail = "专辑「\(suggested.album)」共 \(groupTracks.count) 首曲目被拆分为 \(buckets.count) 个分组（存在命名或专辑艺术家不一致）"
            anomalies.append(AlbumAnomalyGroup(
                id: "album:\(normKey)",
                reason: .similarAlbumNameSplit,
                reasonDetail: detail,
                folderPath: nil,
                trackIDs: groupTracks.map(\.id),
                buckets: buckets,
                suggestedAlbum: suggested.album,
                suggestedAlbumArtist: suggested.albumArtist
            ))
        }

        return anomalies
    }
}

// MARK: - Lyrics Transformation & Instrumental Detection Utilities

public enum LyricsTransformTool {
    private static let timestampRegex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]"#)

    public static func hasSyncedTimestamps(_ raw: String) -> Bool {
        let ns = raw as NSString
        return timestampRegex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) != nil
    }

    public static func hasBilingualLines(_ raw: String) -> Bool {
        let parsed = LyricsEngine.parse(raw)
        return parsed.lines.contains { $0.translation != nil }
    }

    /// Shifts every `[mm:ss.xx]` timestamp in an LRC document by `offsetSeconds` (clamped at 00:00.00).
    public static func shiftTimestamps(_ raw: String, offsetSeconds: Double) -> String {
        guard abs(offsetSeconds) > 0.0001 else { return raw }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let outLines = lines.map { line -> String in
            let ns = line as NSString
            let matches = timestampRegex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return line }
            var mutable = line
            for m in matches.reversed() {
                let minVal = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let secVal = Double(ns.substring(with: m.range(at: 2))) ?? 0
                var frac = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let fracStr = ns.substring(with: m.range(at: 3))
                    if fracStr.count == 2 { frac = (Double(fracStr) ?? 0) / 100.0 }
                    else if fracStr.count == 3 { frac = (Double(fracStr) ?? 0) / 1000.0 }
                    else if fracStr.count == 1 { frac = (Double(fracStr) ?? 0) / 10.0 }
                }
                let shifted = max(0, minVal * 60.0 + secVal + frac + offsetSeconds)
                let totalCentis = Int((shifted * 100.0).rounded())
                let newMin = totalCentis / 6000
                let newSec = (totalCentis % 6000) / 100
                let newCenti = totalCentis % 100
                let formatted = String(format: "[%02d:%02d.%02d]", newMin, newSec, newCenti)
                if let range = Range(m.range, in: mutable) {
                    mutable.replaceSubrange(range, with: formatted)
                }
            }
            return mutable
        }
        return outLines.joined(separator: "\n")
    }

    /// Removes secondary translation lines that share identical timestamps with the primary lyric line.
    public static func stripTranslationLines(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var seenTimestamps: Set<String> = []
        var kept: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let ns = trimmed as NSString
            let matches = timestampRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            if matches.count == 1, let m = matches.first, m.range.location == 0 {
                let tsKey = ns.substring(with: m.range)
                if seenTimestamps.contains(tsKey) {
                    continue
                }
                seenTimestamps.insert(tsKey)
            }
            kept.append(line)
        }
        return kept.joined(separator: "\n")
    }

    /// Normalizes line endings, trims trailing spaces, and collapses excessive empty lines.
    public static func cleanFormatting(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        var prevBlank = false
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !prevBlank && !out.isEmpty {
                    out.append("")
                    prevBlank = true
                }
            } else {
                out.append(trimmed)
                prevBlank = false
            }
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    /// Detects instrumental / karaoke / accompaniment track titles so lyrics scraping can be safely skipped.
    public static func isInstrumentalTitle(_ title: String) -> Bool {
        let low = EncodingFixer.convertChineseScript(title, to: .simplified).lowercased()
        let keywords = [
            "instrumental", "off vocal", "karaoke", "backing track",
            "(inst)", "[inst]", "(inst.)", "[inst.]", " inst.",
            "伴奏", "纯音乐", "无人声", "卡拉ok"
        ]
        return keywords.contains { low.contains($0) }
    }
}
