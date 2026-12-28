import Foundation

/// Online metadata candidate returned by built-in scrapers (iTunes, LRCLIB)
/// OR any enabled JS `metadataProvider` plugin (QQ Music, NetEase, KuGou, etc.).
public struct OnlineMetadataCandidate: Identifiable, Sendable, Equatable {
    public let id: String
    public let sourceId: String
    public let sourceName: String
    public let title: String
    public let artist: String
    public let album: String
    public let albumArtist: String
    public let year: Int
    public let genre: String
    public let trackNumber: Int
    public let discNumber: Int
    public let duration: Double
    public let coverURL: URL?
    public let coverDimensionHint: String
    public let syncedLyrics: String?
    public let plainLyrics: String?
    public let confidence: Double // 0.0 ... 1.0

    public init(
        id: String = UUID().uuidString,
        sourceId: String = "",
        sourceName: String,
        title: String,
        artist: String,
        album: String = "",
        albumArtist: String = "",
        year: Int = 0,
        genre: String = "",
        trackNumber: Int = 0,
        discNumber: Int = 0,
        duration: Double = 0,
        coverURL: URL? = nil,
        coverDimensionHint: String = "",
        syncedLyrics: String? = nil,
        plainLyrics: String? = nil,
        confidence: Double = 0.8
    ) {
        self.id = id
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.year = year
        self.genre = genre
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.coverURL = coverURL
        self.coverDimensionHint = coverDimensionHint
        self.syncedLyrics = syncedLyrics
        self.plainLyrics = plainLyrics
        self.confidence = confidence
    }

    public var bestLyrics: String? {
        if let s = syncedLyrics, !s.isEmpty { return s }
        if let p = plainLyrics, !p.isEmpty { return p }
        return nil
    }

    public var hasSyncedLyrics: Bool {
        guard let s = syncedLyrics, !s.isEmpty else { return false }
        return LyricsTransformTool.hasSyncedTimestamps(s)
    }

    public var hasBilingualLyrics: Bool {
        guard let lyr = bestLyrics, !lyr.isEmpty else { return false }
        return LyricsTransformTool.hasBilingualLines(lyr)
    }
}

public protocol OnlineMetadataScraperProvider: Sendable {
    var providerId: String { get }
    var providerName: String { get }
    func search(title: String, artist: String, album: String, duration: Double) async -> [OnlineMetadataCandidate]
    func search(title: String, artist: String, album: String, duration: Double, mode: ScrapeScope) async -> [OnlineMetadataCandidate]
}

public extension OnlineMetadataScraperProvider {
    func search(title: String, artist: String, album: String, duration: Double, mode: ScrapeScope) async -> [OnlineMetadataCandidate] {
        await search(title: title, artist: artist, album: album, duration: duration)
    }
}

/// MusicTag-style user-configurable scraper source toggle & priority order entry.
public struct ScraperSourcePreference: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var isEnabled: Bool

    public init(id: String, name: String, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
    }
}

/// Diff proposal for a single track inside TapeAmp's MusicTag PC-style Tag Editor.
public struct BatchTagProposal: Identifiable, Sendable {
    public var id: String { track.id }
    public let track: TrackRecord
    public var proposedTitle: String
    public var proposedArtist: String
    public var proposedAlbum: String
    public var proposedAlbumArtist: String
    public var proposedGenre: String
    public var proposedYear: Int
    public var proposedTrackNumber: Int
    public var proposedDiscNumber: Int
    public var proposedComment: String
    public var proposedLyrics: String
    public var proposedCoverURL: URL?
    public var proposedArtworkData: Data?
    public var removeArtwork: Bool
    public var baselineComment: String
    public var baselineLyrics: String
    public var hasEmbeddedArtworkOnDisk: Bool
    public var hasEmbeddedLyricsOnDisk: Bool
    public var sidecarLyricsPath: String?
    public var sidecarLyricsPreview: String?
    public var sidecarLyricsAction: SidecarLyricsAction
    public var sidecarArtworkPath: String?
    public var candidates: [OnlineMetadataCandidate]
    public var selectedCandidateId: String?
    public var isChecked: Bool
    public var statusNote: String

    public init(track: TrackRecord) {
        self.track = track
        self.proposedTitle = track.title
        self.proposedArtist = track.artist
        self.proposedAlbum = track.album
        self.proposedAlbumArtist = track.albumArtist
        self.proposedGenre = track.genre
        self.proposedYear = track.year
        self.proposedTrackNumber = track.trackNumber
        self.proposedDiscNumber = track.discNumber
        self.proposedComment = track.comment
        self.proposedLyrics = track.embeddedLyrics
        self.proposedCoverURL = nil
        self.proposedArtworkData = nil
        self.removeArtwork = false
        self.baselineComment = track.comment
        self.baselineLyrics = track.embeddedLyrics
        self.hasEmbeddedArtworkOnDisk = track.hasArtwork
        self.hasEmbeddedLyricsOnDisk = !track.embeddedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.sidecarLyricsPath = nil
        self.sidecarLyricsPreview = nil
        self.sidecarLyricsAction = .keep
        self.sidecarArtworkPath = nil
        self.candidates = []
        self.selectedCandidateId = nil
        self.isChecked = true
        self.statusNote = ""
    }

    public var selectedCandidate: OnlineMetadataCandidate? {
        guard let sid = selectedCandidateId else { return candidates.first }
        return candidates.first(where: { $0.id == sid }) ?? candidates.first
    }

    public var hasChanges: Bool {
        proposedTitle != track.title ||
        proposedArtist != track.artist ||
        proposedAlbum != track.album ||
        proposedAlbumArtist != track.albumArtist ||
        proposedGenre != track.genre ||
        proposedYear != track.year ||
        proposedTrackNumber != track.trackNumber ||
        proposedDiscNumber != track.discNumber ||
        proposedComment != baselineComment ||
        proposedLyrics != baselineLyrics ||
        removeArtwork ||
        proposedCoverURL != nil ||
        proposedArtworkData != nil ||
        sidecarLyricsAction != .keep
    }

    public var effectivelyHasArtwork: Bool {
        if proposedArtworkData != nil || proposedCoverURL != nil { return true }
        if removeArtwork { return false }
        return hasEmbeddedArtworkOnDisk || sidecarArtworkPath != nil
    }

    public var effectivelyHasLyrics: Bool {
        if !proposedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if sidecarLyricsAction == .keep, let sc = sidecarLyricsPreview, !sc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    /// Detects whether an existing track title looks like a raw unparsed filename fallback
    /// (e.g., `"01.吻别"`, `"张学友-情网"`, `"05 寂寞的男人"`, `"Maroon-What_Lovers_Do"`).
    public static func looksLikeFilenameFallback(_ title: String, filePath: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "未知标题" { return true }
        let stem = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stem.isEmpty && trimmed == stem {
            if stem.contains("_") || stem.contains(" - ") || stem.range(of: #"^\d{1,3}[\.\s\-、]"#, options: .regularExpression) != nil {
                return true
            }
        }
        if trimmed.range(of: #"^\d{1,3}[\.、\-]\s*\S"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    public static func artistNeedsRepair(_ artist: String) -> Bool {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "未知艺术家" { return true }
        return trimmed.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) }
    }

    public mutating func resetToTrackBaseline() {
        proposedTitle = track.title
        proposedArtist = track.artist
        proposedAlbum = track.album
        proposedAlbumArtist = track.albumArtist
        proposedGenre = track.genre
        proposedYear = track.year
        proposedTrackNumber = track.trackNumber
        proposedDiscNumber = track.discNumber
        proposedComment = baselineComment
        proposedLyrics = baselineLyrics
        proposedCoverURL = nil
        proposedArtworkData = nil
        removeArtwork = false
        sidecarLyricsAction = .keep
        statusNote = ""
    }

    public mutating func clearLyrics(sidecarAction: SidecarLyricsAction? = nil) {
        proposedLyrics = ""
        if let sidecarAction, sidecarLyricsPath != nil {
            sidecarLyricsAction = sidecarAction
        }
        statusNote = "已清空歌词（保存后生效）"
    }

    public mutating func clearArtwork() {
        proposedCoverURL = nil
        proposedArtworkData = nil
        removeArtwork = true
        statusNote = "已标记删除内嵌封面（保存后生效）"
    }

    public mutating func clearAllTextTags() {
        proposedTitle = ""
        proposedArtist = ""
        proposedAlbum = ""
        proposedAlbumArtist = ""
        proposedGenre = ""
        proposedYear = 0
        proposedTrackNumber = 0
        proposedDiscNumber = 0
        proposedComment = ""
        statusNote = "已清空全部文本标签（保存后生效）"
    }

    /// Incremental per-field candidate application respecting `ScrapeFieldPolicyMatrix` and `ScrapeScope`.
    /// Never wipes unrelated fields edited or matched earlier (e.g., matching cover after editing lyrics preserves both!).
    public mutating func applyCandidate(
        _ cand: OnlineMetadataCandidate,
        policy: ScrapeFieldPolicyMatrix,
        scope: ScrapeScope = .all,
        artworkMissingOnDisk: Bool = false
    ) {
        selectedCandidateId = cand.id
        var changedFields: [String] = []

        func shouldApply(_ field: TagFieldKey, currentlyMissing: Bool) -> Bool {
            switch policy.effectivePolicy(for: field, scope: scope) {
            case .skip: return false
            case .overwrite: return true
            case .fillIfEmpty: return currentlyMissing
            }
        }

        let titleMissing = Self.looksLikeFilenameFallback(proposedTitle, filePath: track.filePath)
        if !cand.title.isEmpty && shouldApply(.title, currentlyMissing: titleMissing) && proposedTitle != cand.title {
            proposedTitle = cand.title
            changedFields.append("标题")
        }

        let artistMissing = Self.artistNeedsRepair(proposedArtist)
        if !cand.artist.isEmpty && shouldApply(.artist, currentlyMissing: artistMissing) && proposedArtist != cand.artist {
            proposedArtist = cand.artist
            changedFields.append("艺术家")
        }

        let candidateAA = cand.albumArtist.isEmpty
            ? (cand.artist.components(separatedBy: " / ").first ?? cand.artist)
            : cand.albumArtist
        let aaMissing = proposedAlbumArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || Self.artistNeedsRepair(proposedAlbumArtist)
        if !candidateAA.isEmpty && shouldApply(.albumArtist, currentlyMissing: aaMissing) && proposedAlbumArtist != candidateAA {
            proposedAlbumArtist = candidateAA
            changedFields.append("专辑艺术家")
        }

        let albumMissing = proposedAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || proposedAlbum == "未知专辑"
        if !cand.album.isEmpty && shouldApply(.album, currentlyMissing: albumMissing) && proposedAlbum != cand.album {
            proposedAlbum = cand.album
            changedFields.append("专辑")
        }

        if !cand.genre.isEmpty && shouldApply(.genre, currentlyMissing: proposedGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && proposedGenre != cand.genre {
            proposedGenre = cand.genre
            changedFields.append("流派")
        }

        if cand.year > 0 && shouldApply(.year, currentlyMissing: proposedYear == 0) && proposedYear != cand.year {
            proposedYear = cand.year
            changedFields.append("年份")
        }

        if cand.trackNumber > 0 && shouldApply(.trackNumber, currentlyMissing: proposedTrackNumber == 0) && proposedTrackNumber != cand.trackNumber {
            proposedTrackNumber = cand.trackNumber
            changedFields.append("音轨号")
        }

        if cand.discNumber > 0 && shouldApply(.discNumber, currentlyMissing: proposedDiscNumber <= 0) && proposedDiscNumber != cand.discNumber {
            proposedDiscNumber = cand.discNumber
            changedFields.append("碟号")
        }

        let coverMissing = removeArtwork || (!hasEmbeddedArtworkOnDisk && proposedCoverURL == nil && proposedArtworkData == nil) || artworkMissingOnDisk
        if let cov = cand.coverURL, shouldApply(.artwork, currentlyMissing: coverMissing) {
            if proposedCoverURL != cov || removeArtwork {
                proposedCoverURL = cov
                proposedArtworkData = nil
                removeArtwork = false
                changedFields.append("封面")
            }
        }

        let currentTitleForInst = proposedTitle.isEmpty ? track.title : proposedTitle
        let skipInst = policy.skipInstrumentalLyrics && LyricsTransformTool.isInstrumentalTitle(currentTitleForInst)
        if !skipInst, var lyr = cand.bestLyrics, !lyr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !policy.preferBilingualLyrics {
                lyr = LyricsTransformTool.stripTranslationLines(lyr)
            }
            let lyricsMissing = proposedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if shouldApply(.lyrics, currentlyMissing: lyricsMissing) && proposedLyrics != lyr {
                proposedLyrics = lyr
                changedFields.append("歌词")
            }
        }

        let pct = Int(cand.confidence * 100)
        if !changedFields.isEmpty {
            statusNote = "已更新\(changedFields.joined(separator: "·"))（\(cand.sourceName) \(pct)%）"
        } else if skipInst && scope == .lyricsOnly {
            statusNote = "检测到纯音乐/伴奏，已跳过歌词"
        } else if hasChanges {
            statusNote = "已匹配 \(cand.sourceName) (\(pct)%) · 按当前规则保留已有修改"
        } else {
            statusNote = "已匹配 \(cand.sourceName) (\(pct)%) · 按当前规则无需覆盖"
        }
    }

    public mutating func applyCandidate(
        _ cand: OnlineMetadataCandidate,
        missingFieldsOnly: Bool,
        artworkMissingOnDisk: Bool = false
    ) {
        resetToTrackBaseline()
        let matrix: ScrapeFieldPolicyMatrix = missingFieldsOnly ? .fillMissing : .overwriteAll
        applyCandidate(cand, policy: matrix, scope: .all, artworkMissingOnDisk: artworkMissingOnDisk)
    }
}

/// MusicTag-aligned Batch Tag Editing & Multi-Source Online Scraping Engine.
/// Combines built-in official sources (iTunes HK/US, LRCLIB) with hot-patchable JS `metadataProvider` plugins
/// (QQ Music, NetEase Cloud Music, KuGou Music, etc.), user-defined source priority order, cross-source field enrichment,
/// and SHA-256 verified atomic write-back across FLAC, WAV, MP3, APE, and M4A/ALAC.
public final class BatchTagEngine: @unchecked Sendable {
    public static let builtInITunesID = "builtin-itunes"
    public static let builtInLRCLIBID = "builtin-lrclib"
    private static let defaultOrderIDs = [
        "scraper-qqmusic",
        "scraper-netease",
        builtInITunesID,
        "scraper-kugou",
        builtInLRCLIBID
    ]

    private let database: LibraryDatabase
    private let artworkCache: ArtworkCache
    private let session: URLSession
    private let userDefaults: UserDefaults
    private let prefsStorageKey = "com.tapeamp.scraperSourcePrefs.v1"
    private let policyMatrixStorageKey = "com.tapeamp.scrapeFieldPolicyMatrix.v1"
    private let lock = NSLock()
    private var pluginScrapers: [OnlineMetadataScraperProvider] = []
    private var savedPreferences: [ScraperSourcePreference] = []
    private var savedPolicyMatrix: ScrapeFieldPolicyMatrix = .fillMissing

    public init(
        database: LibraryDatabase,
        artworkCache: ArtworkCache = .shared,
        session: URLSession = .shared,
        userDefaults: UserDefaults = .standard
    ) {
        self.database = database
        self.artworkCache = artworkCache
        self.session = session
        self.userDefaults = userDefaults
        if let data = userDefaults.data(forKey: prefsStorageKey),
           let decoded = try? JSONDecoder().decode([ScraperSourcePreference].self, from: data) {
            self.savedPreferences = decoded
        }
        if let data = userDefaults.data(forKey: policyMatrixStorageKey),
           let decoded = try? JSONDecoder().decode(ScrapeFieldPolicyMatrix.self, from: data) {
            self.savedPolicyMatrix = decoded
        }
    }

    public func currentPolicyMatrix() -> ScrapeFieldPolicyMatrix {
        lock.withLock { savedPolicyMatrix }
    }

    public func updatePolicyMatrix(_ matrix: ScrapeFieldPolicyMatrix) {
        lock.withLock { savedPolicyMatrix = matrix }
        if let data = try? JSONEncoder().encode(matrix) {
            userDefaults.set(data, forKey: policyMatrixStorageKey)
        }
    }

    /// Hydrates full `BatchTagProposal` items with true embedded lyrics/comment/artwork provenance
    /// and sidecar `.lrc` / `cover.jpg` presence (header-only reads, zero full audio loading).
    public func hydrateProposals(for tracks: [TrackRecord]) -> [BatchTagProposal] {
        let fullById = Dictionary(
            uniqueKeysWithValues: database.fetchTracksWithLyrics(ids: tracks.map(\.id)).map { ($0.id, $0) }
        )
        return tracks.map { rawTrack in
            let hydratedTrack = fullById[rawTrack.id] ?? rawTrack
            var prop = BatchTagProposal(track: hydratedTrack)

            if hydratedTrack.originType == .local &&
               FileManager.default.fileExists(atPath: hydratedTrack.filePath) {
                let embedded = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: hydratedTrack.filePath, includeArtwork: false)
                prop.hasEmbeddedArtworkOnDisk = embedded.hasEmbeddedArtwork
                if hydratedTrack.cueStartFrame == 0 {
                    prop.hasEmbeddedLyricsOnDisk = !embedded.lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    prop.baselineLyrics = embedded.lyrics
                    prop.proposedLyrics = embedded.lyrics
                    if !embedded.comment.isEmpty || hydratedTrack.comment.isEmpty {
                        prop.baselineComment = embedded.comment
                        prop.proposedComment = embedded.comment
                    }
                    if let lrcURL = NativeTagReaderWriter.sidecarLyricsURL(forAudioFilePath: hydratedTrack.filePath) {
                        prop.sidecarLyricsPath = lrcURL.path
                        prop.sidecarLyricsPreview = try? EncodingFixer.decodeTextFile(at: lrcURL)
                    }
                }
                if let artURL = NativeTagReaderWriter.sidecarArtworkURL(near: URL(fileURLWithPath: hydratedTrack.filePath)) {
                    prop.sidecarArtworkPath = artURL.path
                }
            }
            return prop
        }
    }

    public func registerPluginScrapers(_ scrapers: [OnlineMetadataScraperProvider]) {
        lock.withLock {
            pluginScrapers = scrapers
        }
    }

    /// Returns all currently available scraper sources (enabled plugins + built-in iTunes/LRCLIB)
    /// ordered by the user's persisted priority preference.
    public func currentSourcePreferences() -> [ScraperSourcePreference] {
        lock.withLock {
            let available: [(id: String, name: String)] =
                pluginScrapers.map { ($0.providerId, $0.providerName) } +
                [(Self.builtInITunesID, "iTunes"), (Self.builtInLRCLIBID, "LRCLIB")]

            var nameByID: [String: String] = [:]
            for item in available { nameByID[item.id] = item.name }

            var ordered: [ScraperSourcePreference] = []
            var seen: Set<String> = []

            // 1. Respect user's saved order first
            for pref in savedPreferences {
                if let liveName = nameByID[pref.id], !seen.contains(pref.id) {
                    ordered.append(ScraperSourcePreference(id: pref.id, name: liveName, isEnabled: pref.isEnabled))
                    seen.insert(pref.id)
                }
            }

            // 2. Append any newly registered sources in default MusicTag priority order
            for defID in Self.defaultOrderIDs where !seen.contains(defID) {
                if let liveName = nameByID[defID] {
                    ordered.append(ScraperSourcePreference(id: defID, name: liveName, isEnabled: true))
                    seen.insert(defID)
                }
            }

            // 3. Append any remaining third-party plugin scrapers
            for item in available where !seen.contains(item.id) {
                ordered.append(ScraperSourcePreference(id: item.id, name: item.name, isEnabled: true))
                seen.insert(item.id)
            }
            return ordered
        }
    }

    public func updateSourcePreferences(_ prefs: [ScraperSourcePreference]) {
        lock.withLock {
            savedPreferences = prefs
        }
        if let data = try? JSONEncoder().encode(prefs) {
            userDefaults.set(data, forKey: prefsStorageKey)
        }
    }

    // MARK: - 1. Filename -> Tag Template Extraction & Batch Find/Replace

    /// Extracts tag values from a filename using either `{artist} - {title}` OR MusicTag PC `%artist% - %title%` syntax.
    public static func extractTags(fromFilename filename: String, template: String) -> [String: String] {
        let base = (filename as NSString).deletingPathExtension
        let supportedPlaceholders = ["artist", "title", "album", "track", "disc", "year", "genre", "albumartist", "comment"]

        var normalizedTemplate = template
        for token in supportedPlaceholders {
            normalizedTemplate = normalizedTemplate.replacingOccurrences(
                of: "%\(token)%",
                with: "{\(token)}",
                options: .caseInsensitive
            )
        }

        var regexPattern = "^"
        var groupNames: [String] = []
        var cursor = normalizedTemplate.startIndex

        while cursor < normalizedTemplate.endIndex {
            if normalizedTemplate[cursor] == "{",
               let close = normalizedTemplate[cursor...].firstIndex(of: "}") {
                let token = String(normalizedTemplate[normalizedTemplate.index(after: cursor)..<close]).lowercased()
                if supportedPlaceholders.contains(token) {
                    groupNames.append(token)
                    regexPattern += (token == "track" || token == "disc" || token == "year") ? #"(\d+)"# : #"(.+?)"#
                    cursor = normalizedTemplate.index(after: close)
                    continue
                }
            }
            let ch = String(normalizedTemplate[cursor])
            regexPattern += NSRegularExpression.escapedPattern(for: ch)
            cursor = normalizedTemplate.index(after: cursor)
        }
        regexPattern += "$"

        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: .caseInsensitive) else {
            return [:]
        }
        let nsBase = base as NSString
        guard let match = regex.firstMatch(in: base, range: NSRange(location: 0, length: nsBase.length)) else {
            return [:]
        }

        var result: [String: String] = [:]
        for (idx, name) in groupNames.enumerated() {
            let r = match.range(at: idx + 1)
            if r.location != NSNotFound {
                result[name] = nsBase.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return result
    }

    /// Applies batch find & replace across targeted proposals for either one field or all text fields.
    @discardableResult
    public static func applyFindReplace(
        to proposals: inout [BatchTagProposal],
        targetIDs: Set<String>,
        field: TagFieldKey?,
        find: String,
        replace: String,
        caseSensitive: Bool = false,
        useRegex: Bool = false
    ) -> Int {
        guard !find.isEmpty else { return 0 }
        var options: String.CompareOptions = []
        if !caseSensitive { options.insert(.caseInsensitive) }
        if useRegex { options.insert(.regularExpression) }

        let fieldsToEdit: [TagFieldKey] = field.map { [$0] } ?? [.title, .artist, .album, .albumArtist, .genre, .comment]
        var touchedTracks = 0

        for idx in proposals.indices where targetIDs.contains(proposals[idx].id) {
            var changed = false
            for f in fieldsToEdit {
                switch f {
                case .title:
                    let v = proposals[idx].proposedTitle.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedTitle { proposals[idx].proposedTitle = v; changed = true }
                case .artist:
                    let v = proposals[idx].proposedArtist.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedArtist { proposals[idx].proposedArtist = v; changed = true }
                case .album:
                    let v = proposals[idx].proposedAlbum.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedAlbum { proposals[idx].proposedAlbum = v; changed = true }
                case .albumArtist:
                    let v = proposals[idx].proposedAlbumArtist.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedAlbumArtist { proposals[idx].proposedAlbumArtist = v; changed = true }
                case .genre:
                    let v = proposals[idx].proposedGenre.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedGenre { proposals[idx].proposedGenre = v; changed = true }
                case .comment:
                    let v = proposals[idx].proposedComment.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedComment { proposals[idx].proposedComment = v; changed = true }
                case .lyrics:
                    let v = proposals[idx].proposedLyrics.replacingOccurrences(of: find, with: replace, options: options)
                    if v != proposals[idx].proposedLyrics { proposals[idx].proposedLyrics = v; changed = true }
                default:
                    break
                }
            }
            if changed { touchedTracks += 1 }
        }
        return touchedTracks
    }

    /// Generates an in-place renamed filename from track metadata (never changes directory!).
    public static func formatFilename(for proposal: BatchTagProposal, template: String) -> String {
        let ext = (proposal.track.filePath as NSString).pathExtension
        let trackPadded = proposal.proposedTrackNumber > 0 ? String(format: "%02d", proposal.proposedTrackNumber) : ""
        var out = template
            .replacingOccurrences(of: "{artist}", with: sanitizeFileComponent(proposal.proposedArtist))
            .replacingOccurrences(of: "{title}", with: sanitizeFileComponent(proposal.proposedTitle))
            .replacingOccurrences(of: "{album}", with: sanitizeFileComponent(proposal.proposedAlbum))
            .replacingOccurrences(of: "{track}", with: trackPadded)
            .replacingOccurrences(of: "{year}", with: proposal.proposedYear > 0 ? "\(proposal.proposedYear)" : "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if out.isEmpty { out = sanitizeFileComponent(proposal.proposedTitle) }
        return ext.isEmpty ? out : "\(out).\(ext)"
    }

    private static func sanitizeFileComponent(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\*?\"<>|")
        return s.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 2. Multi-Source Online Search (Priority-Aware Plugins + iTunes + LRCLIB + Split Scopes)

    public func searchOnline(
        for track: TrackRecord,
        onlySourceIds: Set<String>? = nil,
        scope: ScrapeScope = .all
    ) async -> [OnlineMetadataCandidate] {
        await searchOnline(
            customQuery: nil,
            rawTitle: track.title,
            rawArtist: track.artist,
            rawAlbum: track.album,
            duration: track.duration,
            filePath: track.filePath,
            onlySourceIds: onlySourceIds,
            scope: scope
        )
    }

    public func searchOnline(
        for proposal: BatchTagProposal,
        customQuery: String? = nil,
        onlySourceIds: Set<String>? = nil,
        scope: ScrapeScope = .all
    ) async -> [OnlineMetadataCandidate] {
        await searchOnline(
            customQuery: customQuery,
            rawTitle: proposal.proposedTitle,
            rawArtist: proposal.proposedArtist,
            rawAlbum: proposal.proposedAlbum,
            duration: proposal.track.duration,
            filePath: proposal.track.filePath,
            onlySourceIds: onlySourceIds,
            scope: scope
        )
    }

    public func searchOnline(
        customQuery: String?,
        rawTitle: String,
        rawArtist: String,
        rawAlbum: String,
        duration: Double,
        filePath: String,
        onlySourceIds: Set<String>?,
        scope: ScrapeScope = .all
    ) async -> [OnlineMetadataCandidate] {
        let title: String
        let artist: String
        if let q = customQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            title = q
            artist = ""
        } else {
            let cleaned = Self.cleanSearchQuery(title: rawTitle, artist: rawArtist, filePath: filePath)
            title = cleaned.title
            artist = cleaned.artist
        }
        let album = (rawAlbum == "未知专辑") ? "" : rawAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return [] }

        let prefs = currentSourcePreferences()
        var activeOrder: [ScraperSourcePreference]
        if let filterIDs = onlySourceIds, !filterIDs.isEmpty {
            activeOrder = prefs.filter { filterIDs.contains($0.id) }
        } else {
            activeOrder = prefs.filter(\.isEnabled)
        }
        if scope == .coverOnly || scope == .metadataOnly {
            activeOrder.removeAll { $0.id == Self.builtInLRCLIBID }
        } else if scope == .lyricsOnly {
            activeOrder.removeAll { $0.id == Self.builtInITunesID }
        }
        guard !activeOrder.isEmpty else { return [] }

        var priorityRank: [String: Int] = [:]
        for (idx, p) in activeOrder.enumerated() {
            priorityRank[p.id] = idx
        }

        let scrapersByID: [String: OnlineMetadataScraperProvider] = lock.withLock {
            Dictionary(uniqueKeysWithValues: pluginScrapers.map { ($0.providerId, $0) })
        }

        var resultsBySource: [String: [OnlineMetadataCandidate]] = [:]
        await withTaskGroup(of: (String, [OnlineMetadataCandidate]).self) { group in
            for pref in activeOrder {
                let sid = pref.id
                if sid == Self.builtInITunesID {
                    group.addTask {
                        let hits = await self.searchITunes(title: title, artist: artist, album: album, duration: duration)
                        return (sid, hits)
                    }
                } else if sid == Self.builtInLRCLIBID {
                    group.addTask {
                        let hits = await self.searchLRCLIB(title: title, artist: artist, album: album, duration: duration)
                        return (sid, hits)
                    }
                } else if let pluginScraper = scrapersByID[sid] {
                    group.addTask {
                        let rawHits = await pluginScraper.search(title: title, artist: artist, album: album, duration: duration, mode: scope)
                        let scored = rawHits.enumerated().map { idx, c -> OnlineMetadataCandidate in
                            let base = Self.matchConfidence(
                                targetTitle: title, targetArtist: artist, targetDuration: duration,
                                candTitle: c.title, candArtist: c.artist, candDuration: c.duration,
                                candAlbum: c.album, targetAlbum: album, candTrackNumber: c.trackNumber
                            )
                            let rankBonus = idx == 0 ? 0.015 : (idx == 1 ? 0.008 : 0.0)
                            let finalScore = max(0.05, min(0.99, base + rankBonus))
                            let dimHint = c.coverDimensionHint.isEmpty ? Self.inferCoverDimensionHint(c.coverURL) : c.coverDimensionHint
                            return OnlineMetadataCandidate(
                                id: c.id,
                                sourceId: sid,
                                sourceName: c.sourceName,
                                title: c.title,
                                artist: c.artist,
                                album: c.album,
                                albumArtist: c.albumArtist,
                                year: c.year,
                                genre: c.genre,
                                trackNumber: c.trackNumber,
                                discNumber: c.discNumber,
                                duration: c.duration,
                                coverURL: c.coverURL,
                                coverDimensionHint: dimHint,
                                syncedLyrics: c.syncedLyrics,
                                plainLyrics: c.plainLyrics,
                                confidence: finalScore
                            )
                        }.sorted { $0.confidence > $1.confidence }
                        return (sid, scored)
                    }
                }
            }

            for await (sid, hits) in group {
                if !hits.isEmpty {
                    resultsBySource[sid] = hits
                }
            }
        }

        if scope == .coverOnly {
            var seenURLs: Set<String> = []
            var coverHits: [OnlineMetadataCandidate] = []
            for pref in activeOrder {
                guard let hits = resultsBySource[pref.id] else { continue }
                for item in hits {
                    guard let cov = item.coverURL, seenURLs.insert(cov.absoluteString).inserted else { continue }
                    coverHits.append(item)
                }
            }
            return coverHits.sorted { lhs, rhs in
                let lRank = priorityRank[lhs.sourceId] ?? 99
                let rRank = priorityRank[rhs.sourceId] ?? 99
                let lTotal = lhs.confidence + max(0.0, 0.04 - Double(lRank) * 0.01)
                let rTotal = rhs.confidence + max(0.0, 0.04 - Double(rRank) * 0.01)
                if abs(lTotal - rTotal) > 0.001 { return lTotal > rTotal }
                return lRank < rRank
            }
        }

        if scope == .lyricsOnly {
            var lyricsHits: [OnlineMetadataCandidate] = []
            for pref in activeOrder {
                guard let hits = resultsBySource[pref.id] else { continue }
                for item in hits where item.bestLyrics != nil {
                    lyricsHits.append(item)
                }
            }
            return lyricsHits.sorted { lhs, rhs in
                let lSyncBonus = lhs.hasSyncedLyrics ? 0.06 : 0.0
                let rSyncBonus = rhs.hasSyncedLyrics ? 0.06 : 0.0
                let lRank = priorityRank[lhs.sourceId] ?? 99
                let rRank = priorityRank[rhs.sourceId] ?? 99
                let lTotal = lhs.confidence + lSyncBonus + max(0.0, 0.04 - Double(lRank) * 0.01)
                let rTotal = rhs.confidence + rSyncBonus + max(0.0, 0.04 - Double(rRank) * 0.01)
                if abs(lTotal - rTotal) > 0.001 { return lTotal > rTotal }
                return lRank < rRank
            }
        }

        let itunesHits = resultsBySource[Self.builtInITunesID] ?? []
        let bestLyricsCandidate: OnlineMetadataCandidate? = {
            for pref in activeOrder {
                if let hit = resultsBySource[pref.id]?.first(where: { $0.bestLyrics != nil }) {
                    return hit
                }
            }
            return nil
        }()
        let bestCoverCandidate: OnlineMetadataCandidate? = {
            for pref in activeOrder {
                if let hit = resultsBySource[pref.id]?.first(where: { $0.coverURL != nil }) {
                    return hit
                }
            }
            return nil
        }()

        func bestITunesMatch(for item: OnlineMetadataCandidate) -> OnlineMetadataCandidate? {
            let sameTracks = itunesHits.filter { Self.isLikelySameTrack(item, $0) }
            guard !sameTracks.isEmpty else { return nil }
            let targetAlb = !item.album.isEmpty ? item.album : album
            if !targetAlb.isEmpty {
                if let exactAlb = sameTracks.first(where: { Self.albumTextOverlapRatio(targetAlb, $0.album) >= 0.72 }) {
                    return exactAlb
                }
            }
            // Prefer non-compilation / non-single studio album for genre/year enrichment
            return sameTracks.first(where: { !Self.isSingleOrEPRelease($0.album, title: $0.title, trackNumber: $0.trackNumber) && !Self.isCompilationOrRemixAlbum($0.album, title: $0.title) })
                ?? sameTracks.first
        }

        var combined: [OnlineMetadataCandidate] = []
        for pref in activeOrder {
            guard let hits = resultsBySource[pref.id] else { continue }
            if pref.id == Self.builtInLRCLIBID {
                if combined.isEmpty {
                    combined.append(contentsOf: hits)
                } else if let top = hits.first {
                    combined.append(top)
                }
                continue
            }

            for item in hits {
                var genre = item.genre
                var year = item.year
                var cover = item.coverURL
                var synced = item.syncedLyrics
                var plain = item.plainLyrics
                var extraLabels: [String] = []

                let matchedITunes = bestITunesMatch(for: item)
                if genre.isEmpty, let it = matchedITunes, !it.genre.isEmpty {
                    genre = it.genre
                    extraLabels.append("iTunes")
                }
                if year == 0, let it = matchedITunes, it.year > 0 {
                    year = it.year
                }
                if scope == .all && cover == nil, let bc = bestCoverCandidate, Self.isLikelySameTrack(item, bc) {
                    cover = bc.coverURL
                }
                if scope == .all && synced == nil, let bl = bestLyricsCandidate, Self.isLikelySameTrack(item, bl) {
                    synced = bl.syncedLyrics
                    plain = plain ?? bl.plainLyrics
                    if bl.sourceId != item.sourceId && !extraLabels.contains(bl.sourceName) {
                        extraLabels.append("\(bl.sourceName)歌词")
                    }
                }

                let mergedSource = extraLabels.isEmpty ? item.sourceName : "\(item.sourceName) + \(extraLabels.joined(separator: " + "))"
                combined.append(OnlineMetadataCandidate(
                    id: item.id,
                    sourceId: item.sourceId,
                    sourceName: mergedSource,
                    title: item.title,
                    artist: item.artist,
                    album: item.album,
                    albumArtist: item.albumArtist,
                    year: year,
                    genre: genre,
                    trackNumber: item.trackNumber,
                    discNumber: item.discNumber,
                    duration: item.duration,
                    coverURL: cover,
                    coverDimensionHint: Self.inferCoverDimensionHint(cover),
                    syncedLyrics: synced,
                    plainLyrics: plain,
                    confidence: item.confidence
                ))
            }
        }

        return combined.sorted { lhs, rhs in
            let lRank = priorityRank[lhs.sourceId] ?? 99
            let rRank = priorityRank[rhs.sourceId] ?? 99
            let lPriBonus = max(0.0, 0.04 - Double(lRank) * 0.01)
            let rPriBonus = max(0.0, 0.04 - Double(rRank) * 0.01)
            let lRich = (lhs.coverURL != nil ? 0.02 : 0.0) + (lhs.bestLyrics != nil ? 0.015 : 0.0) + (lhs.year > 0 ? 0.005 : 0.0)
            let rRich = (rhs.coverURL != nil ? 0.02 : 0.0) + (rhs.bestLyrics != nil ? 0.015 : 0.0) + (rhs.year > 0 ? 0.005 : 0.0)
            let lTotal = lhs.confidence + lPriBonus + lRich
            let rTotal = rhs.confidence + rPriBonus + rRich
            if abs(lTotal - rTotal) > 0.001 {
                return lTotal > rTotal
            }
            return lRank < rRank
        }
    }

    private static func inferCoverDimensionHint(_ url: URL?) -> String {
        guard let s = url?.absoluteString else { return "" }
        if s.contains("1000x1000") || s.contains("1000y1000") { return "1000×1000" }
        if s.contains("800x800") || s.contains("/800/") { return "800×800" }
        if s.contains("600x600") { return "600×600" }
        if s.contains("500x500") { return "500×500" }
        return ""
    }

    public func autoMatchSingle(
        _ proposal: BatchTagProposal,
        missingFieldsOnly: Bool,
        onlySourceIds: Set<String>? = nil
    ) async -> BatchTagProposal {
        let matrix: ScrapeFieldPolicyMatrix = missingFieldsOnly ? .fillMissing : .overwriteAll
        return await matchSingle(proposal, scope: .all, policy: matrix, onlySourceIds: onlySourceIds)
    }

    public func matchSingle(
        _ proposal: BatchTagProposal,
        scope: ScrapeScope,
        policy: ScrapeFieldPolicyMatrix,
        onlySourceIds: Set<String>? = nil
    ) async -> BatchTagProposal {
        var updated = proposal
        let cands = await searchOnline(for: proposal, onlySourceIds: onlySourceIds, scope: scope)
        updated.candidates = cands
        let artMissing = !proposal.hasEmbeddedArtworkOnDisk || artworkCache.hasKnownMissing(key: proposal.track.artworkKey)
        if let best = cands.first {
            updated.applyCandidate(best, policy: policy, scope: scope, artworkMissingOnDisk: artMissing)
        } else {
            updated.statusNote = "未找到匹配结果，可切换音源或微调关键词后重搜"
        }
        return updated
    }

    /// Batch auto-match using the per-field `ScrapeFieldPolicyMatrix` and explicit `ScrapeScope`.
    public func batchMatch(
        proposals: [BatchTagProposal],
        targetIDs: Set<String>? = nil,
        scope: ScrapeScope,
        policy: ScrapeFieldPolicyMatrix,
        onlySourceIds: Set<String>? = nil,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> [BatchTagProposal] {
        var updated = proposals
        let targetIndices: [Int]
        if let ids = targetIDs, !ids.isEmpty {
            targetIndices = updated.indices.filter { ids.contains(updated[$0].id) }
        } else {
            targetIndices = updated.indices.filter { updated[$0].isChecked }
        }
        let total = targetIndices.count
        guard total > 0 else { return updated }
        var done = 0

        await withTaskGroup(of: (Int, [OnlineMetadataCandidate]).self) { group in
            var nextPos = 0
            func enqueue() {
                guard nextPos < total else { return }
                let idx = targetIndices[nextPos]
                nextPos += 1
                let prop = updated[idx]
                group.addTask {
                    let cands = await self.searchOnline(for: prop, onlySourceIds: onlySourceIds, scope: scope)
                    return (idx, cands)
                }
            }

            for _ in 0..<min(3, total) { enqueue() }
            for await (idx, cands) in group {
                updated[idx].candidates = cands
                done += 1
                onProgress?(done, total)
                enqueue()
            }
        }

        // Album-First Release Consensus Pass:
        // When matching >= 2 tracks belonging to the same album + related artist, lock onto the consensus
        // canonical studio album release (preventing single-track "Single" track-01 hijacks and split reissue years/genres).
        let chosenMap = Self.selectAlbumConsistentCandidates(
            proposals: updated,
            targetIndices: targetIndices
        )
        for idx in targetIndices {
            let artMissing = !updated[idx].hasEmbeddedArtworkOnDisk || artworkCache.hasKnownMissing(key: updated[idx].track.artworkKey)
            if let best = chosenMap[idx] ?? updated[idx].candidates.first {
                updated[idx].applyCandidate(best, policy: policy, scope: scope, artworkMissingOnDisk: artMissing)
            } else {
                updated[idx].statusNote = "未找到匹配结果，可切换音源或微调关键词后重搜"
            }
        }
        return updated
    }

    /// Re-ranks and harmonizes per-track online candidates across an album batch so tracks from the same album
    /// anchor onto the same canonical studio release (preventing Single track #1 collisions & mixed reissue years/genres).
    public static func selectAlbumConsistentCandidates(
        proposals: [BatchTagProposal],
        targetIndices: [Int]
    ) -> [Int: OnlineMetadataCandidate] {
        var result: [Int: OnlineMetadataCandidate] = [:]
        guard !targetIndices.isEmpty else { return result }

        // Group target tracks that share a non-empty normalized album AND related artist overlap
        var albumGroups: [[Int]] = []
        var ungrouped: [Int] = []

        for idx in targetIndices {
            let rawAlb = proposals[idx].proposedAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
            let normAlb = (rawAlb.isEmpty || rawAlb == "未知专辑") ? "" : AlbumConsistencyAnalyzer.normalizeAlbumKey(rawAlb)
            guard !normAlb.isEmpty else {
                ungrouped.append(idx)
                continue
            }
            let art = proposals[idx].proposedAlbumArtist.isEmpty ? proposals[idx].proposedArtist : proposals[idx].proposedAlbumArtist
            if let gIdx = albumGroups.firstIndex(where: { grp in
                guard let firstIdx = grp.first else { return false }
                let firstAlb = AlbumConsistencyAnalyzer.normalizeAlbumKey(proposals[firstIdx].proposedAlbum)
                guard firstAlb == normAlb else { return false }
                let firstArt = proposals[firstIdx].proposedAlbumArtist.isEmpty ? proposals[firstIdx].proposedArtist : proposals[firstIdx].proposedAlbumArtist
                return AlbumConsistencyAnalyzer.artistsAreRelated(art, firstArt)
                    || (!proposals[idx].track.folderPath.isEmpty && proposals[idx].track.folderPath == proposals[firstIdx].track.folderPath)
            }) {
                albumGroups[gIdx].append(idx)
            } else {
                albumGroups.append([idx])
            }
        }

        for idx in ungrouped {
            if let best = proposals[idx].candidates.first {
                result[idx] = best
            }
        }

        for grp in albumGroups {
            if grp.count < 2 {
                if let only = grp.first, let best = proposals[only].candidates.first {
                    result[only] = best
                }
                continue
            }

            let targetAlb = proposals[grp[0]].proposedAlbum.trimmingCharacters(in: .whitespacesAndNewlines)

            // 1. Vote on canonical studio year & genre across album-matching candidates in the batch
            var yearVotes: [Int: Double] = [:]
            var genreVotes: [String: Double] = [:]
            var albumSpellingVotes: [String: Double] = [:]

            for idx in grp {
                for cand in proposals[idx].candidates {
                    let albOverlap = albumTextOverlapRatio(targetAlb, cand.album)
                    guard albOverlap >= 0.72 else { continue }
                    let weight = cand.confidence
                        * (isSingleOrEPRelease(cand.album, title: cand.title, trackNumber: cand.trackNumber) ? 0.2 : 1.0)
                        * (isReissueOrDeluxeAlbum(cand.album) && !isReissueOrDeluxeAlbum(targetAlb) ? 0.55 : 1.0)
                    if cand.year >= 1920 && cand.year <= 2100 {
                        yearVotes[cand.year, default: 0] += weight
                    }
                    let g = cand.genre.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !g.isEmpty {
                        genreVotes[g, default: 0] += weight
                    }
                    let cleanAlb = cand.album.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanAlb.isEmpty && !isReissueOrDeluxeAlbum(cleanAlb) {
                        albumSpellingVotes[cleanAlb, default: 0] += weight
                    }
                }
            }

            // Pick majority year (tie-break to earliest studio release year!)
            let consensusYear: Int = yearVotes.max { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.15 { return lhs.value < rhs.value }
                return lhs.key > rhs.key
            }?.key ?? 0

            let consensusGenre: String = genreVotes.max { $0.value < $1.value }?.key ?? ""
            let consensusAlbum: String = albumSpellingVotes.max { $0.value < $1.value }?.key ?? targetAlb

            // 2. Pick each track's candidate aligned with the consensus studio release, avoiding Single track #1 collisions
            var usedTrackNumbers: Set<Int> = []
            // Sort tracks that already have unambiguous consensus album matches first so their track numbers lock cleanly
            let orderedIndices = grp.sorted { lhs, rhs in
                let lBest = proposals[lhs].candidates.first(where: { albumTextOverlapRatio(consensusAlbum, $0.album) >= 0.85 })?.confidence ?? 0
                let rBest = proposals[rhs].candidates.first(where: { albumTextOverlapRatio(consensusAlbum, $0.album) >= 0.85 })?.confidence ?? 0
                return lBest > rBest
            }

            for idx in orderedIndices {
                let cands = proposals[idx].candidates
                guard !cands.isEmpty else { continue }

                let picked = cands.max { lhs, rhs in
                    func consensusScore(_ c: OnlineMetadataCandidate) -> Double {
                        var s = c.confidence
                        let albOverlap = albumTextOverlapRatio(consensusAlbum, c.album)
                        if albOverlap >= 0.95 { s += 0.18 }
                        else if albOverlap >= 0.72 { s += 0.10 }
                        else if !c.album.isEmpty { s -= 0.18 }

                        if consensusYear > 0 && c.year > 0 {
                            if c.year == consensusYear { s += 0.06 }
                            else if abs(c.year - consensusYear) >= 3 { s -= 0.07 }
                        }
                        if isSingleOrEPRelease(c.album, title: c.title, trackNumber: c.trackNumber) {
                            s -= 0.22
                        }
                        if c.trackNumber > 0 && usedTrackNumbers.contains(c.trackNumber) {
                            s -= 0.12
                        }
                        return s
                    }
                    return consensusScore(lhs) < consensusScore(rhs)
                }!

                if picked.trackNumber > 0 && albumTextOverlapRatio(consensusAlbum, picked.album) >= 0.72 {
                    usedTrackNumbers.insert(picked.trackNumber)
                }

                // Harmonize outlier year / genre on the picked candidate when it belongs to this same album
                let sameAlbumPicked = albumTextOverlapRatio(consensusAlbum, picked.album) >= 0.72
                let finalYear = (sameAlbumPicked && consensusYear > 0) ? consensusYear : picked.year
                let finalGenre = (sameAlbumPicked && !consensusGenre.isEmpty) ? consensusGenre : picked.genre

                result[idx] = OnlineMetadataCandidate(
                    id: picked.id,
                    sourceId: picked.sourceId,
                    sourceName: picked.sourceName,
                    title: picked.title,
                    artist: picked.artist,
                    album: picked.album,
                    albumArtist: picked.albumArtist,
                    year: finalYear,
                    genre: finalGenre,
                    trackNumber: picked.trackNumber,
                    discNumber: picked.discNumber,
                    duration: picked.duration,
                    coverURL: picked.coverURL,
                    coverDimensionHint: picked.coverDimensionHint,
                    syncedLyrics: picked.syncedLyrics,
                    plainLyrics: picked.plainLyrics,
                    confidence: picked.confidence
                )
            }
        }
        return result
    }

    public func batchAutoMatch(
        proposals: [BatchTagProposal],
        missingFieldsOnly: Bool,
        onlySourceIds: Set<String>? = nil,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> [BatchTagProposal] {
        let matrix: ScrapeFieldPolicyMatrix = missingFieldsOnly ? .fillMissing : .overwriteAll
        return await batchMatch(
            proposals: proposals,
            targetIDs: nil,
            scope: .all,
            policy: matrix,
            onlySourceIds: onlySourceIds,
            onProgress: onProgress
        )
    }

    // MARK: - 3. Safe Batch Commit (DB Only OR Verified Atomic File Write-Back + Optional Sidecars)

    public struct BatchCommitResult: Sendable {
        public let succeeded: Int
        public let failed: [(trackId: String, title: String, error: String)]
        public let updatedTracks: [TrackRecord]
    }

    public func commitProposals(
        _ proposals: [BatchTagProposal],
        writeToAudioFiles: Bool,
        compressCoverMaxPx: Int = 1000,
        exportSidecarCover: Bool = false,
        exportSidecarLyrics: Bool = false
    ) async -> BatchCommitResult {
        var succeeded = 0
        var failed: [(String, String, String)] = []
        var updatedRecords: [TrackRecord] = []

        for prop in proposals where prop.isChecked && prop.hasChanges {
            var newCoverData: Data? = prop.removeArtwork ? nil : prop.proposedArtworkData
            if !prop.removeArtwork && newCoverData == nil, let url = prop.proposedCoverURL {
                var req = URLRequest(url: url)
                req.timeoutInterval = 15
                req.setValue("TapeAmp/1.0 (macOS Lossless Player)", forHTTPHeaderField: "User-Agent")
                if url.host?.contains("gtimg.cn") == true {
                    req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
                }
                var downloadError: String?
                do {
                    let (raw, resp) = try await session.data(for: req)
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 200
                    if status >= 400 {
                        downloadError = "HTTP \(status)"
                    } else if raw.count <= 256 {
                        downloadError = "图片内容为空"
                    } else {
                        newCoverData = raw
                    }
                } catch {
                    downloadError = error.localizedDescription
                }
                if newCoverData == nil {
                    failed.append((prop.track.id, prop.track.title, "在线封面下载失败（\(downloadError ?? "网络异常")）"))
                    continue
                }
            }
            if let raw = newCoverData, compressCoverMaxPx > 0 {
                newCoverData = ArtworkCache.downsampleToJPEG(raw, maxPixelSize: compressCoverMaxPx, quality: 0.88) ?? raw
            }

            if writeToAudioFiles && prop.track.originType == .local && prop.track.cueStartFrame == 0 {
                var fileArtworkData = newCoverData
                let ext = (prop.track.filePath as NSString).pathExtension.lowercased()
                if !prop.removeArtwork && fileArtworkData == nil && ext != "flac" && prop.hasEmbeddedArtworkOnDisk {
                    fileArtworkData = NativeTagReaderWriter.extractEmbeddedArtworkData(localPath: prop.track.filePath)
                }

                let tagMeta = AudioTagMetadata(
                    title: prop.proposedTitle,
                    artist: prop.proposedArtist,
                    album: prop.proposedAlbum,
                    albumArtist: prop.proposedAlbumArtist,
                    genre: prop.proposedGenre,
                    year: prop.proposedYear,
                    trackNumber: prop.proposedTrackNumber,
                    discNumber: prop.proposedDiscNumber,
                    comment: prop.proposedComment,
                    lyrics: prop.proposedLyrics,
                    replayGainTrackDB: prop.track.replayGainTrackDB,
                    replayGainAlbumDB: prop.track.replayGainAlbumDB,
                    replayGainPeak: prop.track.replayGainPeak,
                    artworkData: fileArtworkData,
                    artworkMimeType: "image/jpeg",
                    removeArtwork: prop.removeArtwork
                )
                do {
                    try NativeTagReaderWriter.writeTagsSafely(toFilePath: prop.track.filePath, metadata: tagMeta)
                } catch {
                    failed.append((prop.track.id, prop.track.title, error.localizedDescription))
                    continue
                }
            }

            // Explicit non-destructive sidecar `.lrc` / `cover.jpg` actions
            if prop.track.originType == .local {
                let audioURL = URL(fileURLWithPath: prop.track.filePath)
                if exportSidecarCover, let cov = newCoverData {
                    let coverOut = audioURL.deletingLastPathComponent().appendingPathComponent("cover.jpg")
                    try? cov.write(to: coverOut, options: .atomic)
                }

                switch prop.sidecarLyricsAction {
                case .keep:
                    if exportSidecarLyrics, !prop.proposedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let lrcOut = audioURL.deletingPathExtension().appendingPathExtension("lrc")
                        try? prop.proposedLyrics.write(to: lrcOut, atomically: true, encoding: .utf8)
                    }
                case .overwrite:
                    let lrcOut = prop.sidecarLyricsPath.map(URL.init(fileURLWithPath:))
                        ?? audioURL.deletingPathExtension().appendingPathExtension("lrc")
                    try? prop.proposedLyrics.write(to: lrcOut, atomically: true, encoding: .utf8)
                case .moveToTrash:
                    if let lrcPath = prop.sidecarLyricsPath, FileManager.default.fileExists(atPath: lrcPath) {
                        var trashed: NSURL?
                        try? FileManager.default.trashItem(at: URL(fileURLWithPath: lrcPath), resultingItemURL: &trashed)
                    }
                }
            }

            var rec = prop.track
            rec.title = prop.proposedTitle
            rec.artist = prop.proposedArtist
            rec.album = prop.proposedAlbum
            rec.albumArtist = prop.proposedAlbumArtist
            rec.genre = prop.proposedGenre
            rec.year = prop.proposedYear
            rec.trackNumber = prop.proposedTrackNumber
            rec.discNumber = prop.proposedDiscNumber
            rec.comment = prop.proposedComment
            rec.embeddedLyrics = prop.proposedLyrics

            if writeToAudioFiles && prop.track.originType == .local {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: prop.track.filePath) {
                    if let sz = attrs[.size] as? Int64 { rec.fileSize = sz }
                    if let mdate = attrs[.modificationDate] as? Date { rec.modifiedAt = mdate.timeIntervalSince1970 }
                }
            }

            if prop.removeArtwork {
                artworkCache.invalidate(key: prop.track.artworkKey)
                let newKey = ArtworkCache.makeKey(for: "\(rec.id)_cleared_\(Int(Date().timeIntervalSince1970))")
                rec.artworkKey = newKey
                if prop.track.originType == .local {
                    rec.hasArtwork = NativeTagReaderWriter.hasSidecarArtwork(near: URL(fileURLWithPath: prop.track.filePath))
                } else {
                    rec.hasArtwork = false
                }
            } else if let newCoverData {
                artworkCache.invalidate(key: prop.track.artworkKey)
                let newKey = ArtworkCache.makeKey(for: "\(rec.id)_\(Int(Date().timeIntervalSince1970))")
                artworkCache.storeRawArtwork(newCoverData, forKey: newKey)
                rec.artworkKey = newKey
                rec.hasArtwork = true
            }
            updatedRecords.append(rec)
            succeeded += 1
        }

        if !updatedRecords.isEmpty {
            database.upsertTracksBatch(updatedRecords)
        }
        return BatchCommitResult(succeeded: succeeded, failed: failed, updatedTracks: updatedRecords)
    }

    // MARK: - 4. Built-in Public Scrapers (iTunes HK/US + LRCLIB)

    private func searchITunes(title: String, artist: String, album: String = "", duration: Double) async -> [OnlineMetadataCandidate] {
        let primaryArtist = Self.primaryArtistToken(artist)
        let query = "\(title) \(primaryArtist)".trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }

        // Apple iTunes Search returns 0 songs for country=CN; use HK (zh_cn) for CJK and US for Western.
        let hasCJK = Self.containsCJK(query)
        let storefronts = hasCJK ? ["HK", "US"] : ["US", "HK"]

        for country in storefronts {
            var hits = await fetchITunesStorefront(
                query: query,
                country: country,
                targetTitle: title,
                targetArtist: artist,
                targetAlbum: album,
                targetDuration: duration
            )
            // If we know the target album and none of the primary song hits matched it (e.g. Singles/Reissues crowded top 12),
            // run one targeted album-enriched search and merge unique results!
            if !album.isEmpty && !hits.contains(where: { Self.albumTextOverlapRatio(album, $0.album) >= 0.72 }) {
                let albQuery = "\(title) \(primaryArtist) \(album)".trimmingCharacters(in: .whitespaces)
                let extra = await fetchITunesStorefront(
                    query: albQuery,
                    country: country,
                    targetTitle: title,
                    targetArtist: artist,
                    targetAlbum: album,
                    targetDuration: duration
                )
                if !extra.isEmpty {
                    var seen = Set(hits.map { "\($0.title)|\($0.album)|\($0.trackNumber)|\($0.year)" })
                    for e in extra {
                        let k = "\(e.title)|\(e.album)|\(e.trackNumber)|\(e.year)"
                        if seen.insert(k).inserted {
                            hits.append(e)
                        }
                    }
                    hits.sort { $0.confidence > $1.confidence }
                }
            }
            if !hits.isEmpty { return hits }
        }
        if !primaryArtist.isEmpty {
            return await fetchITunesStorefront(
                query: title,
                country: hasCJK ? "HK" : "US",
                targetTitle: title,
                targetArtist: artist,
                targetAlbum: album,
                targetDuration: duration
            )
        }
        return []
    }

    private func fetchITunesStorefront(
        query: String,
        country: String,
        targetTitle: String,
        targetArtist: String,
        targetAlbum: String = "",
        targetDuration: Double
    ) async -> [OnlineMetadataCandidate] {
        guard var comps = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        var items = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "12"),
            URLQueryItem(name: "country", value: country)
        ]
        if country == "HK" {
            items.append(URLQueryItem(name: "lang", value: "zh_cn"))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("TapeAmp/1.0 (macOS Lossless Player)", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await session.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else {
            return []
        }

        return results.compactMap { item in
            guard let t = item["trackName"] as? String else { return nil }
            let a = item["artistName"] as? String ?? ""
            let al = item["collectionName"] as? String ?? ""
            let g = item["primaryGenreName"] as? String ?? ""
            let trk = item["trackNumber"] as? Int ?? 0
            let disc = item["discNumber"] as? Int ?? 0
            let rel = item["releaseDate"] as? String ?? ""
            let yr = Int(rel.prefix(4)) ?? 0
            let dur = ((item["trackTimeMillis"] as? Double) ?? 0) / 1000.0
            let art100 = item["artworkUrl100"] as? String ?? ""
            let artHD = art100.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
            let score = Self.matchConfidence(
                targetTitle: targetTitle, targetArtist: targetArtist, targetDuration: targetDuration,
                candTitle: t, candArtist: a, candDuration: dur,
                candAlbum: al, targetAlbum: targetAlbum, candTrackNumber: trk
            )
            return OnlineMetadataCandidate(
                sourceId: Self.builtInITunesID,
                sourceName: "iTunes (\(country))",
                title: t,
                artist: a,
                album: al,
                albumArtist: a,
                year: yr,
                genre: g,
                trackNumber: trk,
                discNumber: disc,
                duration: dur,
                coverURL: URL(string: artHD),
                coverDimensionHint: artHD.isEmpty ? "" : "1000×1000",
                confidence: score
            )
        }.sorted { $0.confidence > $1.confidence }
    }

    private func searchLRCLIB(title: String, artist: String, album: String, duration: Double) async -> [OnlineMetadataCandidate] {
        guard !title.isEmpty else { return [] }
        let primaryArtist = Self.primaryArtistToken(artist)
        var arr = await fetchLRCLIB(title: title, artist: primaryArtist)
        if arr.isEmpty && !primaryArtist.isEmpty {
            arr = await fetchLRCLIB(title: title, artist: "")
        }

        return arr.prefix(5).compactMap { item in
            let rawT = item["trackName"] as? String ?? title
            let rawA = item["artistName"] as? String ?? artist
            let rawAl = item["albumName"] as? String ?? album
            let t = Self.stripControlCharacters(rawT)
            let a = Self.stripControlCharacters(rawA)
            let al = Self.stripControlCharacters(rawAl)
            let dur = (item["duration"] as? Double) ?? 0
            let synced = item["syncedLyrics"] as? String
            let plain = item["plainLyrics"] as? String
            guard (synced?.isEmpty == false) || (plain?.isEmpty == false) else { return nil }

            // Standalone LRCLIB carries lyrics only (no cover art, year, or genre), so cap below rich metadata sources.
            let rawScore = Self.matchConfidence(
                targetTitle: title, targetArtist: artist, targetDuration: duration,
                candTitle: t, candArtist: a, candDuration: dur, candAlbum: al
            )
            let score = min(0.72, rawScore)
            return OnlineMetadataCandidate(
                sourceId: Self.builtInLRCLIBID,
                sourceName: "LRCLIB",
                title: t,
                artist: a,
                album: al,
                duration: dur,
                syncedLyrics: synced,
                plainLyrics: plain,
                confidence: score
            )
        }.sorted { $0.confidence > $1.confidence }
    }

    private func fetchLRCLIB(title: String, artist: String) async -> [[String: Any]] {
        guard var comps = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("TapeAmp/1.0 (macOS Lossless Player)", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await session.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr
    }

    // MARK: - 5. Query Cleaning & CJK-Aware Confidence Scoring

    public static func cleanSearchQuery(title: String, artist: String, filePath: String) -> (title: String, artist: String) {
        let hints = NativeTagReaderWriter.inferHintsFromPath(filePath)
        var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var a = artist.trimmingCharacters(in: .whitespacesAndNewlines)

        if BatchTagProposal.looksLikeFilenameFallback(t, filePath: filePath) && !hints.title.isEmpty {
            t = hints.title
        }
        if BatchTagProposal.artistNeedsRepair(a) && !hints.artist.isEmpty {
            a = hints.artist
        }
        if a == "未知艺术家" { a = "" }

        t = t.replacingOccurrences(of: #"^\d{1,3}\s*[\.、\-–—]+\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let range = t.range(of: #"\s*[\(（][^\)）]{3,40}[\)）]\s*$"#, options: .regularExpression) {
            let trimmed = String(t[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { t = trimmed }
        }
        return (t, a)
    }

    private static func primaryArtistToken(_ artist: String) -> String {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "未知艺术家", !BatchTagProposal.artistNeedsRepair(trimmed) else { return "" }
        let seps = ["、", " / ", "/", " & ", "&", " feat.", " ft."]
        var out = trimmed
        for sep in seps {
            if let r = out.range(of: sep, options: .caseInsensitive) {
                let left = String(out[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !left.isEmpty { out = left }
            }
        }
        return out
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    private static func stripControlCharacters(_ s: String) -> String {
        let cleaned = s.unicodeScalars.map { scalar -> String in
            if scalar.value < 0x20 { return " " }
            return String(scalar)
        }.joined()
        let parts = cleaned.components(separatedBy: " ").filter { !$0.isEmpty }
        if parts.count == 2 && parts[0].lowercased() == parts[1].lowercased() {
            return parts[0]
        }
        return parts.joined(separator: " ")
    }

    private static func isLikelySameTrack(_ a: OnlineMetadataCandidate, _ b: OnlineMetadataCandidate) -> Bool {
        let t1 = normalizeForCompare(a.title)
        let t2 = normalizeForCompare(b.title)
        return t1 == t2 || t1.contains(t2) || t2.contains(t1)
    }

    private static func normalizeForCompare(_ s: String) -> String {
        EncodingFixer.convertChineseScript(s, to: .simplified)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripAlbumEditionSuffix(_ album: String) -> String {
        var s = normalizeForCompare(album)
        s = s.replacingOccurrences(
            of: #"\s*[\(\[\（【][^()\[\]（）【】]*(?:deluxe|bonus|anniversary|remaster|edition|version|explicit|clean|expanded|single|ep|special|standard|lp|cd|disc|重制|豪华|典藏|纪念|精装|加值|限定)[^()\[\]（）【】]*[\)\]\）】]"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        s = s.replacingOccurrences(
            of: #"\s*[-–—:]\s*(?:single|ep|deluxe(?:\s+edition)?|remastered|\d{1,2}th\s+anniversary(?:\s+edition)?)$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Computes album title similarity (`0.0 ... 1.0`), ignoring edition suffixes like `(Bonus Track Version)` / `(Deluxe)`.
    public static func albumTextOverlapRatio(_ a: String, _ b: String) -> Double {
        let rawA = AlbumConsistencyAnalyzer.normalizeAlbumKey(a)
        let rawB = AlbumConsistencyAnalyzer.normalizeAlbumKey(b)
        guard !rawA.isEmpty, !rawB.isEmpty else { return 0.0 }
        if rawA == rawB { return 1.0 }

        let coreA = AlbumConsistencyAnalyzer.normalizeAlbumKey(stripAlbumEditionSuffix(a))
        let coreB = AlbumConsistencyAnalyzer.normalizeAlbumKey(stripAlbumEditionSuffix(b))
        if !coreA.isEmpty && coreA == coreB { return 0.90 }

        let short = coreA.count <= coreB.count ? coreA : coreB
        let long = coreA.count <= coreB.count ? coreB : coreA
        if short.count >= 3 && long.hasPrefix(short) {
            return max(0.74, Double(short.count) / Double(long.count))
        }
        return AlbumConsistencyAnalyzer.artistTextOverlapRatio(coreA, coreB)
    }

    private static func isSingleOrEPRelease(_ album: String, title: String, trackNumber: Int) -> Bool {
        let low = normalizeForCompare(album)
        guard !low.isEmpty else { return false }
        if low.hasSuffix(" - single") || low.hasSuffix("(single)") || low.hasSuffix("[single]")
            || low.hasSuffix(" - ep") || low.hasSuffix("(ep)") || low.hasSuffix(" single") {
            return true
        }
        let normAlb = AlbumConsistencyAnalyzer.normalizeAlbumKey(stripAlbumEditionSuffix(album))
        let normTitle = AlbumConsistencyAnalyzer.normalizeAlbumKey(title)
        if !normAlb.isEmpty && normAlb == normTitle && trackNumber == 1 {
            return true
        }
        return false
    }

    private static func isReissueOrDeluxeAlbum(_ album: String) -> Bool {
        let low = normalizeForCompare(album)
        guard !low.isEmpty else { return false }
        let reissueKeywords = [
            "anniversary", "deluxe", "bonus track", "remaster", "expanded",
            "studio collection", "complete", "box set", "papercuts", "reissue",
            "纪念版", "豪华版", "重制版", "典藏版", "精装版"
        ]
        return reissueKeywords.contains(where: { low.contains($0) })
    }

    private static func isCompilationOrRemixAlbum(_ album: String, title: String) -> Bool {
        let low = normalizeForCompare(album)
        let titleLow = normalizeForCompare(title)
        let noisyAlbumKeywords = [
            "精选", "试音", "dsd", "合辑", "经典101", "珍藏", "golden",
            "best of", "greatest hits", "collection", "anthology", "silvester", "hits 20",
            "演唱会", "世界巡回", "live", "papercuts"
        ]
        if noisyAlbumKeywords.contains(where: { low.contains($0) }) { return true }
        if titleLow.contains("remix") && !low.isEmpty { return true }
        return false
    }

    public static func matchConfidence(
        targetTitle: String,
        targetArtist: String,
        targetDuration: Double,
        candTitle: String,
        candArtist: String,
        candDuration: Double,
        candAlbum: String = "",
        targetAlbum: String = "",
        candTrackNumber: Int = 0
    ) -> Double {
        let t1 = normalizeForCompare(targetTitle)
        let t2 = normalizeForCompare(candTitle)
        var score = 0.34
        if !t1.isEmpty && !t2.isEmpty {
            if t1 == t2 { score += 0.30 }
            else if t2.contains(t1) || t1.contains(t2) { score += 0.19 }
        }

        let a1 = normalizeForCompare(primaryArtistToken(targetArtist))
        let a2Full = normalizeForCompare(candArtist)
        let a2Primary = normalizeForCompare(primaryArtistToken(candArtist))
        if !a1.isEmpty && !a2Full.isEmpty {
            if a1 == a2Full || a1 == a2Primary { score += 0.18 }
            else if a2Full.contains(a1) || a1.contains(a2Primary) { score += 0.12 }
        }

        if targetDuration > 5 && candDuration > 5 {
            let diff = abs(targetDuration - candDuration)
            if diff <= 3.5 { score += 0.07 }
            else if diff <= 8.0 { score += 0.03 }
            else if diff > 20.0 { score -= 0.14 }
        }

        let cleanTargetAlbum = targetAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTargetAlbum = !cleanTargetAlbum.isEmpty && cleanTargetAlbum != "未知专辑"
        let candIsSingle = isSingleOrEPRelease(candAlbum, title: candTitle, trackNumber: candTrackNumber)

        if hasTargetAlbum && !candAlbum.isEmpty {
            let albOverlap = albumTextOverlapRatio(cleanTargetAlbum, candAlbum)
            if albOverlap >= 0.99 {
                score += 0.18
            } else if albOverlap >= 0.88 {
                score += 0.11
            } else if albOverlap >= 0.68 {
                score += 0.07
            } else {
                score -= 0.16
            }
            // If local track already belongs to a studio album (e.g. Meteora), strongly penalize Single releases (e.g. Somewhere I Belong - Single, track 1)
            if candIsSingle && albOverlap < 0.88 {
                score -= 0.14
            }
            if isReissueOrDeluxeAlbum(candAlbum) && !isReissueOrDeluxeAlbum(cleanTargetAlbum) {
                score -= 0.06
            }
        } else if !candAlbum.isEmpty {
            if candIsSingle {
                score -= 0.05
            }
            if isReissueOrDeluxeAlbum(candAlbum) {
                score -= 0.04
            }
        }

        if !candAlbum.isEmpty && isCompilationOrRemixAlbum(candAlbum, title: candTitle) {
            if !hasTargetAlbum || albumTextOverlapRatio(cleanTargetAlbum, candAlbum) < 0.72 {
                score -= 0.10
            }
        }
        return max(0.05, min(0.99, score))
    }
}
