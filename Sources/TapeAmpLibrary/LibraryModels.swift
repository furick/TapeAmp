import Foundation

public enum TrackOriginType: String, Codable, Sendable {
    case local = "local"
    case remote = "remote"
}

public struct TrackRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var originType: TrackOriginType
    public var sourceId: String          // "local" or RemoteSourceConfig.id
    public var sourceLabel: String       // "本地无损", "NAS · SMB", "阿里云 OSS", "阿里云盘", etc.
    public var filePath: String          // Local absolute path OR remote logical path
    public var folderPath: String        // Parent directory path for Folder Tree view
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var genre: String
    public var year: Int
    public var trackNumber: Int
    public var discNumber: Int
    public var duration: Double
    public var sampleRate: Int
    public var bitDepth: Int
    public var channels: Int
    public var bitrate: Int64
    public var format: String            // FLAC, WAV, APE, ALAC, MP3, DSF, DFF, CUE
    public var fileSize: Int64
    public var modifiedAt: Double
    public var cueStartFrame: Int64
    public var cueEndFrame: Int64
    public var embeddedLyrics: String
    public var replayGainTrackDB: Double?
    public var replayGainAlbumDB: Double?
    public var replayGainPeak: Double?
    public var hasArtwork: Bool
    public var artworkKey: String        // Key in ArtworkCache
    public var isFavorite: Bool
    public var rating: Int               // 0...5
    public var playCount: Int
    public var lastPlayedAt: Double
    public var addedAt: Double
    public var encodingRepaired: Bool    // True if GBK/Big5/Shift-JIS mojibake was auto-fixed
    public var remoteExtraId: String?    // Subsonic/Jellyfin/Cloud fileId
    public var remoteDirectURL: String?  // Optional direct/cover URL hint

    public init(
        id: String,
        originType: TrackOriginType = .local,
        sourceId: String = "local",
        sourceLabel: String = "本地无损",
        filePath: String,
        folderPath: String,
        title: String,
        artist: String = "未知艺术家",
        album: String = "未知专辑",
        albumArtist: String = "",
        genre: String = "",
        year: Int = 0,
        trackNumber: Int = 0,
        discNumber: Int = 1,
        duration: Double = 0,
        sampleRate: Int = 44100,
        bitDepth: Int = 16,
        channels: Int = 2,
        bitrate: Int64 = 0,
        format: String = "FLAC",
        fileSize: Int64 = 0,
        modifiedAt: Double = 0,
        cueStartFrame: Int64 = 0,
        cueEndFrame: Int64 = 0,
        embeddedLyrics: String = "",
        replayGainTrackDB: Double? = nil,
        replayGainAlbumDB: Double? = nil,
        replayGainPeak: Double? = nil,
        hasArtwork: Bool = false,
        artworkKey: String = "",
        isFavorite: Bool = false,
        rating: Int = 0,
        playCount: Int = 0,
        lastPlayedAt: Double = 0,
        addedAt: Double = Date().timeIntervalSince1970,
        encodingRepaired: Bool = false,
        remoteExtraId: String? = nil,
        remoteDirectURL: String? = nil
    ) {
        self.id = id
        self.originType = originType
        self.sourceId = sourceId
        self.sourceLabel = sourceLabel
        self.filePath = filePath
        self.folderPath = folderPath
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.bitrate = bitrate
        self.format = format
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.cueStartFrame = cueStartFrame
        self.cueEndFrame = cueEndFrame
        self.embeddedLyrics = embeddedLyrics
        self.replayGainTrackDB = replayGainTrackDB
        self.replayGainAlbumDB = replayGainAlbumDB
        self.replayGainPeak = replayGainPeak
        self.hasArtwork = hasArtwork
        self.artworkKey = artworkKey
        self.isFavorite = isFavorite
        self.rating = rating
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.addedAt = addedAt
        self.encodingRepaired = encodingRepaired
        self.remoteExtraId = remoteExtraId
        self.remoteDirectURL = remoteDirectURL
    }

    public var isHiRes: Bool {
        format == "DSF" || format == "DFF" || bitDepth >= 24 || sampleRate > 48000
    }

    public var specBadge: String {
        if format == "DSF" || format == "DFF" {
            let mult = max(64, Int((Double(sampleRate) / 44100.0).rounded()))
            return "DSD\(mult)"
        }
        let khz = sampleRate % 1000 == 0
            ? "\(sampleRate / 1000)k"
            : String(format: "%.1fk", Double(sampleRate) / 1000.0)
        return "\(bitDepth)bit/\(khz) \(format)"
    }

    public var effectiveAlbumArtist: String {
        albumArtist.isEmpty ? artist : albumArtist
    }

    /// Splits multi-artist tags like "袁咏琳&周杰伦" or "Jay Chou / Lara" into individual artist credits.
    public var splitArtists: [String] {
        let separators = ["&", "＆", "/", "／", "、", ";", "；", " feat. ", " ft. ", " Feat. "]
        var parts = [artist]
        for sep in separators {
            parts = parts.flatMap { $0.components(separatedBy: sep) }
        }
        let cleaned = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return cleaned.isEmpty ? [artist] : cleaned
    }
}

public struct AlbumSummary: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { "\(albumArtist)||\(album)" }
    public let album: String
    public let albumArtist: String
    public let year: Int
    public let trackCount: Int
    public let totalDuration: Double
    public let maxBitDepth: Int
    public let maxSampleRate: Int
    public let primaryFormat: String
    public let sampleArtworkKey: String
    public let sampleTrackId: String
    public let sampleFilePath: String
    public let sampleRemoteURL: String?
    public let isHiRes: Bool
    public let genre: String
    public let hasLocal: Bool
    public let hasRemote: Bool
    public let sourceIds: Set<String>

    public init(
        album: String,
        albumArtist: String,
        year: Int,
        trackCount: Int,
        totalDuration: Double,
        maxBitDepth: Int,
        maxSampleRate: Int,
        primaryFormat: String,
        sampleArtworkKey: String,
        sampleTrackId: String,
        sampleFilePath: String = "",
        sampleRemoteURL: String? = nil,
        isHiRes: Bool,
        genre: String = "",
        hasLocal: Bool = true,
        hasRemote: Bool = false,
        sourceIds: Set<String> = ["local"]
    ) {
        self.album = album
        self.albumArtist = albumArtist
        self.year = year
        self.trackCount = trackCount
        self.totalDuration = totalDuration
        self.maxBitDepth = maxBitDepth
        self.maxSampleRate = maxSampleRate
        self.primaryFormat = primaryFormat
        self.sampleArtworkKey = sampleArtworkKey
        self.sampleTrackId = sampleTrackId
        self.sampleFilePath = sampleFilePath
        self.sampleRemoteURL = sampleRemoteURL
        self.isHiRes = isHiRes
        self.genre = genre
        self.hasLocal = hasLocal
        self.hasRemote = hasRemote
        self.sourceIds = sourceIds
    }

    public var hiResBadge: String? {
        guard isHiRes else { return nil }
        if primaryFormat == "DSF" || primaryFormat == "DFF" { return "DSD" }
        let khz = maxSampleRate % 1000 == 0 ? "\(maxSampleRate / 1000)kHz" : String(format: "%.1fkHz", Double(maxSampleRate) / 1000.0)
        return "\(maxBitDepth)bit/\(khz)"
    }
}

/// Roon Focus-inspired unified library query filter (Musical Genre + Source Scope + Optional Audio Spec + Sort + Offline Protection).
public enum LibrarySourceScope: Equatable, Hashable, Sendable {
    case all
    case localOnly
    case source(id: String)
}

public enum LibrarySpecFilter: String, CaseIterable, Sendable, Identifiable {
    case all = "不限"
    case hiRes = "仅高解析 24-bit"
    case flac = "FLAC"
    case wavApe = "WAV / APE"
    public var id: String { rawValue }
}

public enum LibrarySortOrder: String, CaseIterable, Sendable, Identifiable {
    case defaultOrder = "默认顺序"
    case yearDesc = "发行年份"
    case titleAsc = "名称 A–Z"
    case artistAsc = "艺术家"
    public var id: String { rawValue }
}

public struct LibraryQueryFilter: Equatable, Sendable {
    public var genre: String?                 // nil = "全部"
    public var sourceScope: LibrarySourceScope
    public var specFilter: LibrarySpecFilter
    public var sortOrder: LibrarySortOrder
    public var hideOfflineRemote: Bool
    public var onlineSourceIds: Set<String>
    public var includedRemoteSourceIds: Set<String>? // nil = allow all remote sources in DB

    public init(
        genre: String? = nil,
        sourceScope: LibrarySourceScope = .all,
        specFilter: LibrarySpecFilter = .all,
        sortOrder: LibrarySortOrder = .defaultOrder,
        hideOfflineRemote: Bool = true,
        onlineSourceIds: Set<String> = [],
        includedRemoteSourceIds: Set<String>? = nil
    ) {
        self.genre = genre
        self.sourceScope = sourceScope
        self.specFilter = specFilter
        self.sortOrder = sortOrder
        self.hideOfflineRemote = hideOfflineRemote
        self.onlineSourceIds = onlineSourceIds
        self.includedRemoteSourceIds = includedRemoteSourceIds
    }

    public var hasActiveFilters: Bool {
        sourceScope != .all || specFilter != .all || sortOrder != .defaultOrder
    }

    public func matchesTrack(_ t: TrackRecord) -> Bool {
        // 1. Respect per-source "Include in Unified Library" toggle for remote sources
        if t.originType == .remote {
            if let allowed = includedRemoteSourceIds, !allowed.contains(t.sourceId) {
                return false
            }
            if hideOfflineRemote && !onlineSourceIds.contains(t.sourceId) {
                return false
            }
        }

        // 2. Source Scope (Roon Focus: All / Local Only / Specific Source)
        switch sourceScope {
        case .all: break
        case .localOnly:
            if t.originType != .local { return false }
        case .source(let sid):
            if t.sourceId != sid { return false }
        }

        // 3. Musical Genre
        if let g = genre, !g.isEmpty, g != "全部" {
            if LibraryGenreNormalizer.normalize(t.genre) != g {
                return false
            }
        }

        // 4. Optional Audio Spec Filter
        switch specFilter {
        case .all: break
        case .hiRes:
            if !t.isHiRes { return false }
        case .flac:
            if t.format.uppercased() != "FLAC" { return false }
        case .wavApe:
            let f = t.format.uppercased()
            if f != "WAV" && f != "APE" && f != "AIFF" { return false }
        }
        return true
    }
}

public enum LibraryGenreNormalizer {
    public static func normalize(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "流行" }
        let lower = s.lowercased()
        if lower.contains("mandopop") || lower.contains("cantopop") || lower.contains("c-pop") || lower.contains("华语") || lower.contains("国语") || lower.contains("粤语") {
            return "华语流行"
        }
        if lower.contains("rock") || lower.contains("punk") || lower.contains("metal") || lower.contains("alternative") || lower.contains("britpop") || lower.contains("摇滚") || lower.contains("朋克") {
            return "摇滚"
        }
        if lower.contains("jazz") || lower.contains("blues") || lower.contains("bossa") || lower.contains("爵士") || lower.contains("蓝调") {
            return "爵士"
        }
        if lower.contains("folk") || lower.contains("acoustic") || lower.contains("singer") || lower.contains("民谣") || lower.contains("原声") {
            return "民谣"
        }
        if lower.contains("classical") || lower.contains("symphony") || lower.contains("orchestra") || lower.contains("古典") || lower.contains("交响") {
            return "古典"
        }
        if lower.contains("r&b") || lower.contains("rnb") || lower.contains("soul") || lower.contains("hip-hop") || lower.contains("hip hop") || lower.contains("rap") || lower.contains("灵魂") {
            return "R&B"
        }
        if lower.contains("electronic") || lower.contains("ambient") || lower.contains("dance") || lower.contains("电音") || lower.contains("电子") {
            return "电子"
        }
        if lower.contains("soundtrack") || lower.contains("ost") || lower.contains("原声") || lower.contains("影视") {
            return "影视原声"
        }
        if lower.contains("pop") || lower.contains("流行") {
            return "流行"
        }
        return s.count > 10 ? String(s.prefix(10)) : s
    }
}

public struct ArtistSummary: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { name }
    public let name: String
    public let trackCount: Int
    public let albumCount: Int
    public let sampleArtworkKey: String
    public let sampleFilePath: String
    public let sampleRemoteURL: String?

    public init(
        name: String,
        trackCount: Int,
        albumCount: Int,
        sampleArtworkKey: String,
        sampleFilePath: String = "",
        sampleRemoteURL: String? = nil
    ) {
        self.name = name
        self.trackCount = trackCount
        self.albumCount = albumCount
        self.sampleArtworkKey = sampleArtworkKey
        self.sampleFilePath = sampleFilePath
        self.sampleRemoteURL = sampleRemoteURL
    }
}

public struct PlaylistRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var createdAt: Double
    public var trackCount: Int
    public var mosaicArtworkKeys: [String]

    public init(
        id: String = UUID().uuidString,
        name: String,
        createdAt: Double = Date().timeIntervalSince1970,
        trackCount: Int = 0,
        mosaicArtworkKeys: [String] = []
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.trackCount = trackCount
        self.mosaicArtworkKeys = mosaicArtworkKeys
    }
}

public enum SmartRuleField: String, Codable, Sendable, CaseIterable {
    case format = "格式"
    case bitDepth = "位深 (bit)"
    case sampleRate = "采样率 (Hz)"
    case isFavorite = "红心收藏"
    case rating = "星级评分"
    case playCount = "播放次数"
    case year = "年份"
    case artist = "歌手"
    case album = "专辑"
    case genre = "流派"
    case originType = "来源类型"
}

public enum SmartRuleOp: String, Codable, Sendable, CaseIterable {
    case equals = "等于"
    case contains = "包含"
    case greaterOrEqual = "大于等于"
    case lessOrEqual = "小于等于"
    case isTrue = "为真"
}

public struct SmartPlaylistRule: Codable, Sendable, Equatable, Identifiable {
    public var id: String = UUID().uuidString
    public var field: SmartRuleField
    public var op: SmartRuleOp
    public var value: String

    public init(id: String = UUID().uuidString, field: SmartRuleField, op: SmartRuleOp, value: String) {
        self.id = id
        self.field = field
        self.op = op
        self.value = value
    }
}

public struct SmartPlaylistRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var matchAll: Bool // true = AND, false = OR
    public var rules: [SmartPlaylistRule]
    public var sortBy: String // "play_count DESC", "added_at DESC", "title ASC", etc.
    public var limit: Int     // 0 = unlimited

    public init(id: String = UUID().uuidString, name: String, matchAll: Bool = true, rules: [SmartPlaylistRule], sortBy: String = "added_at DESC", limit: Int = 0) {
        self.id = id
        self.name = name
        self.matchAll = matchAll
        self.rules = rules
        self.sortBy = sortBy
        self.limit = limit
    }

    public static let builtInPresets: [SmartPlaylistRecord] = [
        SmartPlaylistRecord(
            id: "smart-hires",
            name: "24-bit 高解析 Hi-Res",
            matchAll: false,
            rules: [
                SmartPlaylistRule(field: .bitDepth, op: .greaterOrEqual, value: "24"),
                SmartPlaylistRule(field: .sampleRate, op: .greaterOrEqual, value: "88200")
            ],
            sortBy: "sample_rate DESC, title ASC"
        ),
        SmartPlaylistRecord(
            id: "smart-flac",
            name: "FLAC 原盘无损",
            matchAll: true,
            rules: [SmartPlaylistRule(field: .format, op: .equals, value: "FLAC")],
            sortBy: "artist ASC, album ASC, track_number ASC"
        ),
        SmartPlaylistRecord(
            id: "smart-most-played",
            name: "最近常听热曲",
            matchAll: true,
            rules: [SmartPlaylistRule(field: .playCount, op: .greaterOrEqual, value: "1")],
            sortBy: "play_count DESC, last_played_at DESC",
            limit: 100
        ),
        SmartPlaylistRecord(
            id: "smart-remote",
            name: "NAS 与云端曲目",
            matchAll: true,
            rules: [SmartPlaylistRule(field: .originType, op: .equals, value: "remote")],
            sortBy: "added_at DESC"
        )
    ]
}

public struct FolderTreeNode: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let trackCount: Int
    public var children: [FolderTreeNode]

    public init(name: String, path: String, trackCount: Int, children: [FolderTreeNode] = []) {
        self.name = name
        self.path = path
        self.trackCount = trackCount
        self.children = children
    }
}

public struct LibraryStats: Sendable, Equatable {
    public let totalTracks: Int
    public let totalAlbums: Int
    public let totalArtists: Int
    public let hiResTracks: Int
    public let favoriteTracks: Int
    public let totalDurationSeconds: Double
    public let totalSizeBytes: Int64
    public let formatCounts: [String: Int]

    public static let empty = LibraryStats(
        totalTracks: 0, totalAlbums: 0, totalArtists: 0, hiResTracks: 0,
        favoriteTracks: 0, totalDurationSeconds: 0, totalSizeBytes: 0, formatCounts: [:]
    )
}

/// Chronological playback history record pairing a unique history event ID + timestamp with its lightweight TrackRecord.
public struct PlayHistoryEntry: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let track: TrackRecord
    public let playedAt: Double

    public init(id: Int64, track: TrackRecord, playedAt: Double) {
        self.id = id
        self.track = track
        self.playedAt = playedAt
    }
}
