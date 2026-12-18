import Foundation

/// Online metadata candidate returned by built-in scrapers (iTunes, LRCLIB, MusicBrainz)
/// OR any installed JS `metadataProvider` plugin (such as NetEase / QQ / KuGou).
public struct OnlineMetadataCandidate: Identifiable, Sendable, Equatable {
    public let id: String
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
    var providerName: String { get }
    func search(title: String, artist: String, album: String, duration: Double) async -> [OnlineMetadataCandidate]
}

/// Diff proposal for a single track inside MusicTag-style Batch Studio.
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

    public mutating func applyCandidate(_ cand: OnlineMetadataCandidate, missingFieldsOnly: Bool) {
        selectedCandidateId = cand.id
        if (!missingFieldsOnly || track.title.isEmpty || track.title == "未知标题") && !cand.title.isEmpty {
            proposedTitle = cand.title
        }
        if (!missingFieldsOnly || track.artist.isEmpty || track.artist == "未知艺术家") && !cand.artist.isEmpty {
            proposedArtist = cand.artist
        }
        if (!missingFieldsOnly || track.album.isEmpty || track.album == "未知专辑") && !cand.album.isEmpty {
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
        if let cov = cand.coverURL, (!missingFieldsOnly || !track.hasArtwork) {
            proposedCoverURL = cov
        }
        statusNote = "已匹配: \(cand.sourceName) (\(Int(cand.confidence * 100))%)"
    }
}

/// MusicTag-inspired Batch Tag Editing & Multi-Source Online Scraping Engine.
/// Features:
/// - Filename -> Tag template extraction (`{artist} - {title}`, `{track}. {title}`, etc.)
/// - Batch field edit, find/replace, Traditional<->Simplified, GBK mojibake repair
/// - One-click batch online auto-match ("魔棒") across iTunes + LRCLIB + MusicBrainz + JS Plugin Providers
/// - Safe write-back with missing-fields-only protection, HD cover JPEG compression, and audio-frame SHA-256 verification!
public final class BatchTagEngine: @unchecked Sendable {
    private let database: LibraryDatabase
    private let artworkCache: ArtworkCache
    private let session: URLSession
    private let lock = NSLock()
    private var pluginScrapers: [OnlineMetadataScraperProvider] = []

    public init(database: LibraryDatabase, artworkCache: ArtworkCache = .shared, session: URLSession = .shared) {
        self.database = database
        self.artworkCache = artworkCache
        self.session = session
    }

    public func registerPluginScrapers(_ scrapers: [OnlineMetadataScraperProvider]) {
        lock.lock()
        pluginScrapers = scrapers
        lock.unlock()
    }

    // MARK: - 1. Filename -> Tag Template Extraction (MusicTag Classic Feature)

    /// Extracts tags from a filename using templates like `{artist} - {title}`, `{track}. {title}`, `{artist}-{album}-{title}`.
    public static func extractTags(fromFilename filename: String, template: String) -> [String: String] {
        let base = (filename as NSString).deletingPathExtension
        let supportedPlaceholders = ["artist", "title", "album", "track", "year", "genre", "albumartist"]

        // Convert template into regex capture groups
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

    // MARK: - 2. Multi-Source Online Search (Built-in iTunes + LRCLIB + Plugin Scrapers)

    public func searchOnline(for track: TrackRecord) async -> [OnlineMetadataCandidate] {
        lock.lock()
        let externalScrapers = pluginScrapers
        lock.unlock()

        async let itunesTask = searchITunes(title: track.title, artist: track.artist, duration: track.duration)
        async let lrclibTask = searchLRCLIB(title: track.title, artist: track.artist, album: track.album, duration: track.duration)

        var pluginResults: [OnlineMetadataCandidate] = []
        await withTaskGroup(of: [OnlineMetadataCandidate].self) { group in
            for scraper in externalScrapers {
                group.addTask {
                    await scraper.search(title: track.title, artist: track.artist, album: track.album, duration: track.duration)
                }
            }
            for await arr in group {
                pluginResults.append(contentsOf: arr)
            }
        }

        let itunes = await itunesTask
        let lrclib = await lrclibTask

        // Merge LRCLIB synced lyrics onto top iTunes metadata match when possible for best combined result
        var combined: [OnlineMetadataCandidate] = []
        let bestLrc = lrclib.first?.syncedLyrics ?? lrclib.first?.plainLyrics

        for item in itunes {
            combined.append(OnlineMetadataCandidate(
                id: item.id,
                sourceName: bestLrc != nil ? "\(item.sourceName) + LRCLIB" : item.sourceName,
                title: item.title,
                artist: item.artist,
                album: item.album,
                year: item.year,
                genre: item.genre,
                trackNumber: item.trackNumber,
                duration: item.duration,
                coverURL: item.coverURL,
                syncedLyrics: bestLrc,
                plainLyrics: lrclib.first?.plainLyrics,
                confidence: item.confidence
            ))
        }
        combined.append(contentsOf: pluginResults)
        combined.append(contentsOf: lrclib)

        return combined.sorted { $0.confidence > $1.confidence }
    }

    /// Batch auto-match ("一键魔棒") across selected proposals with polite concurrency (3 parallel).
    public func batchAutoMatch(
        proposals: [BatchTagProposal],
        missingFieldsOnly: Bool,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> [BatchTagProposal] {
        var updated = proposals
        let total = updated.count
        var done = 0

        await withTaskGroup(of: (Int, [OnlineMetadataCandidate]).self) { group in
            var nextIdx = 0
            func enqueue() {
                guard nextIdx < total else { return }
                let idx = nextIdx
                nextIdx += 1
                let tr = updated[idx].track
                group.addTask {
                    let cands = await self.searchOnline(for: tr)
                    return (idx, cands)
                }
            }

            for _ in 0..<min(3, total) { enqueue() }
            for await (idx, cands) in group {
                updated[idx].candidates = cands
                if let best = cands.first {
                    updated[idx].applyCandidate(best, missingFieldsOnly: missingFieldsOnly)
                } else {
                    updated[idx].statusNote = "未找到高置信匹配"
                }
                done += 1
                onProgress?(done, total)
                enqueue()
            }
        }
        return updated
    }

    // MARK: - 3. Safe Batch Commit (DB Only OR Verified Atomic File Write-Back)

    public struct BatchCommitResult: Sendable {
        public let succeeded: Int
        public let failed: [(trackId: String, title: String, error: String)]
    }

    public func commitProposals(
        _ proposals: [BatchTagProposal],
        writeToAudioFiles: Bool,
        compressCoverMaxPx: Int = 1000
    ) async -> BatchCommitResult {
        var succeeded = 0
        var failed: [(String, String, String)] = []
        var updatedRecords: [TrackRecord] = []

        for prop in proposals where prop.isChecked && prop.hasChanges {
            var coverData = prop.proposedArtworkData
            if coverData == nil, let url = prop.proposedCoverURL {
                if let (raw, _) = try? await session.data(from: url), !raw.isEmpty {
                    coverData = raw
                }
            }
            if let raw = coverData, compressCoverMaxPx > 0 {
                coverData = ArtworkCache.downsampleToJPEG(raw, maxPixelSize: compressCoverMaxPx, quality: 0.88) ?? raw
            }

            if writeToAudioFiles && prop.track.originType == .local && prop.track.cueStartFrame == 0 {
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
                    artworkData: coverData,
                    artworkMimeType: "image/jpeg"
                )
                do {
                    try NativeTagReaderWriter.writeTagsSafely(toFilePath: prop.track.filePath, metadata: tagMeta)
                } catch {
                    failed.append((prop.track.id, prop.track.title, error.localizedDescription))
                    continue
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
            if let coverData {
                let newKey = ArtworkCache.makeKey(for: "\(rec.id)_\(Date().timeIntervalSince1970)")
                artworkCache.storeRawArtwork(coverData, forKey: newKey)
                rec.artworkKey = newKey
                rec.hasArtwork = true
            }
            updatedRecords.append(rec)
            succeeded += 1
        }

        if !updatedRecords.isEmpty {
            database.upsertTracksBatch(updatedRecords)
        }
        return BatchCommitResult(succeeded: succeeded, failed: failed)
    }

    // MARK: - Built-in Free Zero-Key Online Scrapers (iTunes + LRCLIB)

    private func searchITunes(title: String, artist: String, duration: Double) async -> [OnlineMetadataCandidate] {
        let query = "\(title) \(artist == "未知艺术家" ? "" : artist)".trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "country", value: "CN")
        ]
        guard let url = comps.url, let (data, _) = try? await session.data(from: url),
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
                targetTitle: title, targetArtist: artist, targetDuration: duration,
                candTitle: t, candArtist: a, candDuration: dur
            )
            return OnlineMetadataCandidate(
                sourceName: "iTunes",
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
        }
    }

    private func searchLRCLIB(title: String, artist: String, album: String, duration: Double) async -> [OnlineMetadataCandidate] {
        guard !title.isEmpty,
              var comps = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty && artist != "未知艺术家" {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("TapeAmp/1.0 (macOS Lossless Player)", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await session.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return arr.prefix(5).compactMap { item in
            let t = item["trackName"] as? String ?? title
            let a = item["artistName"] as? String ?? artist
            let al = item["albumName"] as? String ?? album
            let dur = (item["duration"] as? Double) ?? 0
            let synced = item["syncedLyrics"] as? String
            let plain = item["plainLyrics"] as? String
            guard (synced?.isEmpty == false) || (plain?.isEmpty == false) else { return nil }

            let score = Self.matchConfidence(
                targetTitle: title, targetArtist: artist, targetDuration: duration,
                candTitle: t, candArtist: a, candDuration: dur
            )
            return OnlineMetadataCandidate(
                sourceName: "LRCLIB",
                title: t,
                artist: a,
                album: al,
                duration: dur,
                syncedLyrics: synced,
                plainLyrics: plain,
                confidence: score
            )
        }
    }

    public static func matchConfidence(
        targetTitle: String,
        targetArtist: String,
        targetDuration: Double,
        candTitle: String,
        candArtist: String,
        candDuration: Double
    ) -> Double {
        let t1 = targetTitle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let t2 = candTitle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var score = 0.4
        if t1 == t2 { score += 0.3 }
        else if t2.contains(t1) || t1.contains(t2) { score += 0.18 }

        let a1 = targetArtist.lowercased()
        let a2 = candArtist.lowercased()
        if !a1.isEmpty && !a2.isEmpty {
            if a1 == a2 { score += 0.2 }
            else if a1.contains(a2) || a2.contains(a1) { score += 0.12 }
        }

        if targetDuration > 5 && candDuration > 5 {
            let diff = abs(targetDuration - candDuration)
            if diff <= 3.0 { score += 0.1 }
            else if diff > 15.0 { score -= 0.15 }
        }
        return max(0.05, min(0.99, score))
    }
}
