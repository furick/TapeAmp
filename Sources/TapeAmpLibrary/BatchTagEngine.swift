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
    public let year: Int
    public let genre: String
    public let trackNumber: Int
    public let duration: Double
    public let coverURL: URL?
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
        year: Int = 0,
        genre: String = "",
        trackNumber: Int = 0,
        duration: Double = 0,
        coverURL: URL? = nil,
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
        self.year = year
        self.genre = genre
        self.trackNumber = trackNumber
        self.duration = duration
        self.coverURL = coverURL
        self.syncedLyrics = syncedLyrics
        self.plainLyrics = plainLyrics
        self.confidence = confidence
    }

    public var bestLyrics: String? {
        if let s = syncedLyrics, !s.isEmpty { return s }
        if let p = plainLyrics, !p.isEmpty { return p }
        return nil
    }
}

public protocol OnlineMetadataScraperProvider: Sendable {
    var providerId: String { get }
    var providerName: String { get }
    func search(title: String, artist: String, album: String, duration: Double) async -> [OnlineMetadataCandidate]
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

/// Diff proposal for a single track inside Batch Tag Studio.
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
    public var proposedLyrics: String
    public var proposedCoverURL: URL?
    public var proposedArtworkData: Data?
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
        self.proposedLyrics = track.embeddedLyrics
        self.proposedCoverURL = nil
        self.proposedArtworkData = nil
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
        proposedLyrics != track.embeddedLyrics ||
        proposedCoverURL != nil ||
        proposedArtworkData != nil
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
        proposedLyrics = track.embeddedLyrics
        proposedCoverURL = nil
        proposedArtworkData = nil
    }

    public mutating func applyCandidate(
        _ cand: OnlineMetadataCandidate,
        missingFieldsOnly: Bool,
        artworkMissingOnDisk: Bool = false
    ) {
        resetToTrackBaseline()
        selectedCandidateId = cand.id

        let titleMissing = Self.looksLikeFilenameFallback(track.title, filePath: track.filePath)
        let artistMissing = Self.artistNeedsRepair(track.artist)
        let albumMissing = track.album.isEmpty || track.album == "未知专辑"
        let coverMissing = !track.hasArtwork || artworkMissingOnDisk

        if (!missingFieldsOnly || titleMissing) && !cand.title.isEmpty {
            proposedTitle = cand.title
        }
        if (!missingFieldsOnly || artistMissing) && !cand.artist.isEmpty {
            proposedArtist = cand.artist
            if !missingFieldsOnly || track.albumArtist.isEmpty || Self.artistNeedsRepair(track.albumArtist) {
                proposedAlbumArtist = cand.artist.components(separatedBy: " / ").first ?? cand.artist
            }
        }
        if (!missingFieldsOnly || albumMissing) && !cand.album.isEmpty {
            proposedAlbum = cand.album
        }
        if (!missingFieldsOnly || track.genre.isEmpty) && !cand.genre.isEmpty {
            proposedGenre = cand.genre
        }
        if (!missingFieldsOnly || track.year == 0) && cand.year > 0 {
            proposedYear = cand.year
        }
        if (!missingFieldsOnly || track.trackNumber == 0) && cand.trackNumber > 0 {
            proposedTrackNumber = cand.trackNumber
        }
        if let lyr = cand.bestLyrics, (!missingFieldsOnly || track.embeddedLyrics.isEmpty) {
            proposedLyrics = lyr
        }
        if let cov = cand.coverURL, (!missingFieldsOnly || coverMissing) {
            proposedCoverURL = cov
        }

        let pct = Int(cand.confidence * 100)
        if hasChanges {
            statusNote = "已匹配: \(cand.sourceName) (\(pct)%)"
        } else if missingFieldsOnly {
            statusNote = "已匹配 \(cand.sourceName) (\(pct)%) · 原标签已完整（取消「仅补全缺失字段」可覆盖）"
        } else {
            statusNote = "已匹配 \(cand.sourceName) (\(pct)%) · 内容与原标签一致"
        }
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
    private let lock = NSLock()
    private var pluginScrapers: [OnlineMetadataScraperProvider] = []
    private var savedPreferences: [ScraperSourcePreference] = []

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

    // MARK: - 1. Filename -> Tag Template Extraction

    public static func extractTags(fromFilename filename: String, template: String) -> [String: String] {
        let base = (filename as NSString).deletingPathExtension
        let supportedPlaceholders = ["artist", "title", "album", "track", "year", "genre", "albumartist"]

        var regexPattern = "^"
        var groupNames: [String] = []
        var cursor = template.startIndex

        while cursor < template.endIndex {
            if template[cursor] == "{",
               let close = template[cursor...].firstIndex(of: "}") {
                let token = String(template[template.index(after: cursor)..<close]).lowercased()
                if supportedPlaceholders.contains(token) {
                    groupNames.append(token)
                    regexPattern += (token == "track" || token == "year") ? #"(\d+)"# : #"(.+?)"#
                    cursor = template.index(after: close)
                    continue
                }
            }
            let ch = String(template[cursor])
            regexPattern += NSRegularExpression.escapedPattern(for: ch)
            cursor = template.index(after: cursor)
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

    // MARK: - 2. Multi-Source Online Search (Priority-Aware Plugins + iTunes + LRCLIB)

    public func searchOnline(for track: TrackRecord, onlySourceIds: Set<String>? = nil) async -> [OnlineMetadataCandidate] {
        await searchOnline(
            rawTitle: track.title,
            rawArtist: track.artist,
            rawAlbum: track.album,
            duration: track.duration,
            filePath: track.filePath,
            onlySourceIds: onlySourceIds
        )
    }

    public func searchOnline(for proposal: BatchTagProposal, onlySourceIds: Set<String>? = nil) async -> [OnlineMetadataCandidate] {
        await searchOnline(
            rawTitle: proposal.proposedTitle,
            rawArtist: proposal.proposedArtist,
            rawAlbum: proposal.proposedAlbum,
            duration: proposal.track.duration,
            filePath: proposal.track.filePath,
            onlySourceIds: onlySourceIds
        )
    }

    private func searchOnline(
        rawTitle: String,
        rawArtist: String,
        rawAlbum: String,
        duration: Double,
        filePath: String,
        onlySourceIds: Set<String>?
    ) async -> [OnlineMetadataCandidate] {
        let cleaned = Self.cleanSearchQuery(title: rawTitle, artist: rawArtist, filePath: filePath)
        let title = cleaned.title
        let artist = cleaned.artist
        let album = (rawAlbum == "未知专辑") ? "" : rawAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return [] }

        let prefs = currentSourcePreferences()
        let activeOrder: [ScraperSourcePreference]
        if let filterIDs = onlySourceIds, !filterIDs.isEmpty {
            activeOrder = prefs.filter { filterIDs.contains($0.id) }
        } else {
            activeOrder = prefs.filter(\.isEnabled)
        }
        guard !activeOrder.isEmpty else { return [] }

        var priorityRank: [String: Int] = [:]
        for (idx, p) in activeOrder.enumerated() {
            priorityRank[p.id] = idx
        }

        let scrapersByID: [String: OnlineMetadataScraperProvider] = lock.withLock {
            Dictionary(uniqueKeysWithValues: pluginScrapers.map { ($0.providerId, $0) })
        }

        // Execute all active sources concurrently
        var resultsBySource: [String: [OnlineMetadataCandidate]] = [:]
        await withTaskGroup(of: (String, [OnlineMetadataCandidate]).self) { group in
            for pref in activeOrder {
                let sid = pref.id
                if sid == Self.builtInITunesID {
                    group.addTask {
                        let hits = await self.searchITunes(title: title, artist: artist, duration: duration)
                        return (sid, hits)
                    }
                } else if sid == Self.builtInLRCLIBID {
                    group.addTask {
                        let hits = await self.searchLRCLIB(title: title, artist: artist, album: album, duration: duration)
                        return (sid, hits)
                    }
                } else if let pluginScraper = scrapersByID[sid] {
                    group.addTask {
                        let rawHits = await pluginScraper.search(title: title, artist: artist, album: album, duration: duration)
                        // Re-score plugin hits uniformly in Swift so CJK normalization & studio-album preference apply evenly!
                        let scored = rawHits.enumerated().map { idx, c -> OnlineMetadataCandidate in
                            let base = Self.matchConfidence(
                                targetTitle: title, targetArtist: artist, targetDuration: duration,
                                candTitle: c.title, candArtist: c.artist, candDuration: c.duration, candAlbum: c.album
                            )
                            let rankBonus = idx == 0 ? 0.02 : (idx == 1 ? 0.01 : 0.0)
                            let finalScore = max(0.05, min(0.99, base + rankBonus))
                            return OnlineMetadataCandidate(
                                id: c.id,
                                sourceId: sid,
                                sourceName: c.sourceName,
                                title: c.title,
                                artist: c.artist,
                                album: c.album,
                                year: c.year,
                                genre: c.genre,
                                trackNumber: c.trackNumber,
                                duration: c.duration,
                                coverURL: c.coverURL,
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

        // Cross-source enrichment pools (from enabled sibling sources in user priority order)
        let itunesTop = resultsBySource[Self.builtInITunesID]?.first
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

        var combined: [OnlineMetadataCandidate] = []
        for pref in activeOrder {
            guard let hits = resultsBySource[pref.id] else { continue }
            if pref.id == Self.builtInLRCLIBID {
                // Keep standalone LRCLIB as fallback option (only top 1 if rich sources exist)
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

                if genre.isEmpty, let it = itunesTop, !it.genre.isEmpty, Self.isLikelySameTrack(item, it) {
                    genre = it.genre
                    extraLabels.append("iTunes")
                }
                if year == 0, let it = itunesTop, it.year > 0, Self.isLikelySameTrack(item, it) {
                    year = it.year
                }
                if cover == nil, let bc = bestCoverCandidate, Self.isLikelySameTrack(item, bc) {
                    cover = bc.coverURL
                }
                if synced == nil, let bl = bestLyricsCandidate, Self.isLikelySameTrack(item, bl) {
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
                    year: year,
                    genre: genre,
                    trackNumber: item.trackNumber,
                    duration: item.duration,
                    coverURL: cover,
                    syncedLyrics: synced,
                    plainLyrics: plain,
                    confidence: item.confidence
                ))
            }
        }

        // Rank combining confidence + user-configured source priority + metadata richness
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

    public func autoMatchSingle(
        _ proposal: BatchTagProposal,
        missingFieldsOnly: Bool,
        onlySourceIds: Set<String>? = nil
    ) async -> BatchTagProposal {
        var updated = proposal
        let cands = await searchOnline(for: proposal, onlySourceIds: onlySourceIds)
        updated.candidates = cands
        let artMissing = !proposal.track.hasArtwork || artworkCache.hasKnownMissing(key: proposal.track.artworkKey)
        if let best = cands.first {
            updated.applyCandidate(best, missingFieldsOnly: missingFieldsOnly, artworkMissingOnDisk: artMissing)
        } else {
            updated.statusNote = "未找到匹配结果，可切换音源或微调标题/歌手后重搜"
        }
        return updated
    }

    /// Batch auto-match across checked proposals with polite concurrency (3 parallel).
    public func batchAutoMatch(
        proposals: [BatchTagProposal],
        missingFieldsOnly: Bool,
        onlySourceIds: Set<String>? = nil,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> [BatchTagProposal] {
        var updated = proposals
        let targetIndices = updated.indices.filter { updated[$0].isChecked }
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
                    let cands = await self.searchOnline(for: prop, onlySourceIds: onlySourceIds)
                    return (idx, cands)
                }
            }

            for _ in 0..<min(3, total) { enqueue() }
            for await (idx, cands) in group {
                updated[idx].candidates = cands
                let artMissing = !updated[idx].track.hasArtwork || artworkCache.hasKnownMissing(key: updated[idx].track.artworkKey)
                if let best = cands.first {
                    updated[idx].applyCandidate(best, missingFieldsOnly: missingFieldsOnly, artworkMissingOnDisk: artMissing)
                } else {
                    updated[idx].statusNote = "未找到匹配结果，可切换音源或微调标题/歌手后重搜"
                }
                done += 1
                onProgress?(done, total)
                enqueue()
            }
        }
        return updated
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
            var newCoverData = prop.proposedArtworkData
            if newCoverData == nil, let url = prop.proposedCoverURL {
                var req = URLRequest(url: url)
                req.timeoutInterval = 15
                req.setValue("TapeAmp/1.0 (macOS Lossless Player)", forHTTPHeaderField: "User-Agent")
                if url.host?.contains("gtimg.cn") == true {
                    req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
                }
                if let (raw, resp) = try? await session.data(for: req),
                   (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                   raw.count > 256 {
                    newCoverData = raw
                }
            }
            if let raw = newCoverData, compressCoverMaxPx > 0 {
                newCoverData = ArtworkCache.downsampleToJPEG(raw, maxPixelSize: compressCoverMaxPx, quality: 0.88) ?? raw
            }

            if writeToAudioFiles && prop.track.originType == .local && prop.track.cueStartFrame == 0 {
                var fileArtworkData = newCoverData
                let ext = (prop.track.filePath as NSString).pathExtension.lowercased()
                if fileArtworkData == nil && ext != "flac" && prop.track.hasArtwork {
                    fileArtworkData = NativeTagReaderWriter.extractArtworkData(localPath: prop.track.filePath)
                }

                let tagMeta = AudioTagMetadata(
                    title: prop.proposedTitle,
                    artist: prop.proposedArtist,
                    album: prop.proposedAlbum,
                    albumArtist: prop.proposedAlbumArtist,
                    genre: prop.proposedGenre,
                    year: prop.proposedYear,
                    trackNumber: prop.proposedTrackNumber,
                    discNumber: prop.track.discNumber,
                    lyrics: prop.proposedLyrics,
                    replayGainTrackDB: prop.track.replayGainTrackDB,
                    replayGainAlbumDB: prop.track.replayGainAlbumDB,
                    replayGainPeak: prop.track.replayGainPeak,
                    artworkData: fileArtworkData,
                    artworkMimeType: "image/jpeg"
                )
                do {
                    try NativeTagReaderWriter.writeTagsSafely(toFilePath: prop.track.filePath, metadata: tagMeta)
                } catch {
                    failed.append((prop.track.id, prop.track.title, error.localizedDescription))
                    continue
                }
            }

            // Optional MusicTag-style sidecar exports (useful for NAS / Navidrome / external players)
            if prop.track.originType == .local {
                let audioURL = URL(fileURLWithPath: prop.track.filePath)
                if exportSidecarCover, let cov = newCoverData {
                    let coverOut = audioURL.deletingLastPathComponent().appendingPathComponent("cover.jpg")
                    try? cov.write(to: coverOut, options: .atomic)
                }
                if exportSidecarLyrics, !prop.proposedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let lrcOut = audioURL.deletingPathExtension().appendingPathExtension("lrc")
                    try? prop.proposedLyrics.write(to: lrcOut, atomically: true, encoding: .utf8)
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
            rec.embeddedLyrics = prop.proposedLyrics

            if writeToAudioFiles && prop.track.originType == .local {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: prop.track.filePath) {
                    if let sz = attrs[.size] as? Int64 { rec.fileSize = sz }
                    if let mdate = attrs[.modificationDate] as? Date { rec.modifiedAt = mdate.timeIntervalSince1970 }
                }
            }

            if let newCoverData {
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

    private func searchITunes(title: String, artist: String, duration: Double) async -> [OnlineMetadataCandidate] {
        let primaryArtist = Self.primaryArtistToken(artist)
        let query = "\(title) \(primaryArtist)".trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }

        // Apple iTunes Search returns 0 songs for country=CN; use HK (zh_cn) for CJK and US for Western.
        let hasCJK = Self.containsCJK(query)
        let storefronts = hasCJK ? ["HK", "US"] : ["US", "HK"]

        for country in storefronts {
            let hits = await fetchITunesStorefront(
                query: query,
                country: country,
                targetTitle: title,
                targetArtist: artist,
                targetDuration: duration
            )
            if !hits.isEmpty { return hits }
        }
        if !primaryArtist.isEmpty {
            return await fetchITunesStorefront(
                query: title,
                country: hasCJK ? "HK" : "US",
                targetTitle: title,
                targetArtist: artist,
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
        targetDuration: Double
    ) async -> [OnlineMetadataCandidate] {
        guard var comps = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        var items = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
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
            let rel = item["releaseDate"] as? String ?? ""
            let yr = Int(rel.prefix(4)) ?? 0
            let dur = ((item["trackTimeMillis"] as? Double) ?? 0) / 1000.0
            let art100 = item["artworkUrl100"] as? String ?? ""
            let artHD = art100.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
            let score = Self.matchConfidence(
                targetTitle: targetTitle, targetArtist: targetArtist, targetDuration: targetDuration,
                candTitle: t, candArtist: a, candDuration: dur, candAlbum: al
            )
            return OnlineMetadataCandidate(
                sourceId: Self.builtInITunesID,
                sourceName: "iTunes (\(country))",
                title: t,
                artist: a,
                album: al,
                year: yr,
                genre: g,
                trackNumber: trk,
                duration: dur,
                coverURL: URL(string: artHD),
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

    private static func isCompilationOrRemixAlbum(_ album: String, title: String) -> Bool {
        let low = normalizeForCompare(album)
        let titleLow = normalizeForCompare(title)
        let noisyAlbumKeywords = [
            "精选", "试音", "dsd", "合辑", "经典101", "珍藏", "golden",
            "best of", "greatest hits", "collection", "anthology", "silvester", "hits 20",
            "演唱会", "世界巡回", "live"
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
        candAlbum: String = ""
    ) -> Double {
        let t1 = normalizeForCompare(targetTitle)
        let t2 = normalizeForCompare(candTitle)
        var score = 0.36
        if !t1.isEmpty && !t2.isEmpty {
            if t1 == t2 { score += 0.34 }
            else if t2.contains(t1) || t1.contains(t2) { score += 0.22 }
        }

        let a1 = normalizeForCompare(primaryArtistToken(targetArtist))
        let a2Full = normalizeForCompare(candArtist)
        let a2Primary = normalizeForCompare(primaryArtistToken(candArtist))
        if !a1.isEmpty && !a2Full.isEmpty {
            if a1 == a2Full || a1 == a2Primary { score += 0.20 }
            else if a2Full.contains(a1) || a1.contains(a2Primary) { score += 0.14 }
        }

        if targetDuration > 5 && candDuration > 5 {
            let diff = abs(targetDuration - candDuration)
            if diff <= 3.5 { score += 0.08 }
            else if diff <= 8.0 { score += 0.03 }
            else if diff > 20.0 { score -= 0.14 }
        }

        if !candAlbum.isEmpty && isCompilationOrRemixAlbum(candAlbum, title: candTitle) {
            score -= 0.08
        }
        return max(0.05, min(0.99, score))
    }
}
