import Foundation

/// Canonical non-destructive text normalization for album & artist grouping/lookup.
/// Prevents case, whitespace, or Unicode NFD/NFC differences (e.g. `A Head Full Of Dreams` vs
/// `A Head Full of Dreams`) from splitting identical albums or artists into duplicates while
/// preserving raw user tags completely untouched.
public enum LibraryTextNormalizer {
    public static func groupingKey(_ raw: String) -> String {
        let nfc = raw.precomposedStringWithCanonicalMapping
        let trimmed = nfc.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var collapsed = ""
        collapsed.reserveCapacity(trimmed.count)
        var inWhitespace = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !inWhitespace {
                    collapsed.append(" ")
                    inWhitespace = true
                }
            } else {
                collapsed.unicodeScalars.append(scalar)
                inWhitespace = false
            }
        }
        return collapsed.lowercased()
    }

    public static func albumGroupingKey(album: String, albumArtist: String) -> String {
        "\(groupingKey(albumArtist))||\(groupingKey(album))"
    }

    /// Chooses the majority-frequency raw display spelling for a normalized group (stable tie-break).
    public static func preferredDisplaySpelling(from counts: [String: Int], fallback: String) -> String {
        counts.max { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            // Deterministic tie-break: prefer lexicographically smaller spelling
            return lhs.key > rhs.key
        }?.key ?? fallback
    }
}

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
    public var comment: String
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
        comment: String = "",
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
        self.comment = comment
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
        let trimmedAA = albumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedAA.isEmpty ? artist : trimmedAA
    }

    public var albumGroupingKey: String {
        LibraryTextNormalizer.albumGroupingKey(album: album, albumArtist: effectiveAlbumArtist)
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
    public var id: String {
        LibraryTextNormalizer.albumGroupingKey(album: album, albumArtist: albumArtist)
    }

    public func matches(track: TrackRecord) -> Bool {
        track.albumGroupingKey == id
    }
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
    public let latestAddedAt: Double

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
        sourceIds: Set<String> = ["local"],
        latestAddedAt: Double = 0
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
        self.latestAddedAt = latestAddedAt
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
    case hiRes = "Hi-Res"
    case flac = "FLAC"
    case wavApe = "WAV·APE"
    case dsd = "DSD"
    public var id: String { rawValue }
}

public enum LibrarySortContext: String, Sendable, Equatable, Codable, Hashable {
    case tracks
    case albums
    case artists
    case artistAlbums
    case artistTracks
}

public enum LibrarySortDirection: String, Codable, Sendable, CaseIterable, Hashable {
    case ascending = "asc"
    case descending = "desc"

    public var toggled: LibrarySortDirection {
        self == .ascending ? .descending : .ascending
    }

    public var iconName: String {
        self == .ascending ? "arrow.up" : "arrow.down"
    }

    public var chevronName: String {
        self == .ascending ? "chevron.up" : "chevron.down"
    }
}

public enum LibrarySortField: String, Codable, Sendable, Identifiable, Hashable {
    case addedAt
    case modifiedAt
    case title
    case artist
    case album
    case year
    case duration
    case audioSpec
    case fileSize
    case playCount
    case fileName
    case trackCount
    case albumCount

    public var id: String { rawValue }

    /// Tailored, high-signal sort dimensions per library surface (Apple Music × Salt Player × Hi-Fi).
    public static func availableFields(for context: LibrarySortContext) -> [LibrarySortField] {
        switch context {
        case .tracks:
            return [
                .title, .artist,
                .album, .fileName,
                .addedAt, .modifiedAt,
                .year, .duration,
                .audioSpec, .fileSize,
                .playCount
            ]
        case .albums:
            return [
                .title, .artist,
                .year, .addedAt,
                .audioSpec, .trackCount,
                .duration
            ]
        case .artists:
            return [
                .title, .trackCount,
                .albumCount, .addedAt,
                .year
            ]
        case .artistAlbums:
            return [
                .year, .title,
                .trackCount, .audioSpec,
                .duration, .addedAt
            ]
        case .artistTracks:
            return [
                .year, .title,
                .album, .audioSpec,
                .duration, .playCount,
                .addedAt
            ]
        }
    }

    public func label(for context: LibrarySortContext) -> String {
        switch self {
        case .addedAt: return "添加时间"
        case .modifiedAt: return "修改时间"
        case .title:
            switch context {
            case .tracks, .artistTracks: return "歌曲名"
            case .albums, .artistAlbums: return "专辑名"
            case .artists: return "艺术家名"
            }
        case .artist: return "艺术家"
        case .album: return "专辑（音轨）"
        case .year: return context == .artists ? "最新作品年份" : "发行年份"
        case .duration: return (context == .albums || context == .artistAlbums) ? "总时长" : "时长"
        case .audioSpec: return "音质规格"
        case .fileSize: return "文件大小"
        case .playCount: return "播放次数"
        case .fileName: return "文件名"
        case .trackCount: return "曲目数"
        case .albumCount: return "专辑数"
        }
    }

    public func shortLabel(for context: LibrarySortContext) -> String {
        switch self {
        case .album: return "专辑"
        case .year: return context == .artists ? "作品年份" : "发行年份"
        default: return label(for: context)
        }
    }

    public var defaultDirection: LibrarySortDirection {
        switch self {
        case .title, .artist, .album, .fileName:
            return .ascending
        case .addedAt, .modifiedAt, .year, .duration, .audioSpec, .fileSize, .playCount, .trackCount, .albumCount:
            return .descending
        }
    }

    public func directionLabel(_ direction: LibrarySortDirection) -> String {
        switch self {
        case .title, .artist, .album, .fileName:
            return direction == .ascending ? "A → Z" : "Z → A"
        case .addedAt, .modifiedAt, .year:
            return direction == .ascending ? "旧 → 新" : "新 → 旧"
        case .duration:
            return direction == .ascending ? "短 → 长" : "长 → 短"
        case .fileSize:
            return direction == .ascending ? "小 → 大" : "大 → 小"
        case .audioSpec:
            return direction == .ascending ? "标准 → 高解析" : "高解析 → 标准"
        case .playCount, .trackCount, .albumCount:
            return direction == .ascending ? "少 → 多" : "多 → 少"
        }
    }

    public func supportsAlphabetIndex(for context: LibrarySortContext) -> Bool {
        switch context {
        case .tracks:
            return self == .title || self == .artist || self == .album || self == .fileName
        case .albums:
            return self == .title || self == .artist
        case .artists:
            return self == .title
        case .artistAlbums, .artistTracks:
            return false
        }
    }

    public func alphabetIndexFieldBadge(for context: LibrarySortContext) -> String {
        switch self {
        case .artist: return "艺人"
        case .album: return "专辑"
        case .fileName: return "文件"
        default:
            switch context {
            case .tracks, .artistTracks: return "歌名"
            case .albums, .artistAlbums: return "专辑"
            case .artists: return "艺人"
            }
        }
    }
}

/// Orthogonal sort specification combining field and explicit ascending/descending direction.
public struct LibrarySortSpec: Codable, Sendable, Equatable, Hashable {
    public var field: LibrarySortField
    public var direction: LibrarySortDirection

    public init(field: LibrarySortField, direction: LibrarySortDirection? = nil) {
        self.field = field
        self.direction = direction ?? field.defaultDirection
    }

    public static func defaultSpec(for context: LibrarySortContext) -> LibrarySortSpec {
        switch context {
        case .tracks: return LibrarySortSpec(field: .addedAt, direction: .descending)
        case .albums: return LibrarySortSpec(field: .addedAt, direction: .descending)
        case .artists: return LibrarySortSpec(field: .title, direction: .ascending)
        case .artistAlbums: return LibrarySortSpec(field: .year, direction: .descending)
        case .artistTracks: return LibrarySortSpec(field: .year, direction: .descending)
        }
    }

    public func toggledDirection() -> LibrarySortSpec {
        LibrarySortSpec(field: field, direction: direction.toggled)
    }

    public func supportsAlphabetIndex(for context: LibrarySortContext) -> Bool {
        field.supportsAlphabetIndex(for: context)
    }

    public func alphabetIndexFieldBadge(for context: LibrarySortContext) -> String {
        field.alphabetIndexFieldBadge(for: context)
    }

    public var signature: String {
        "\(field.rawValue):\(direction.rawValue)"
    }
}

/// Independent per-view sort preferences persisted across app launches.
public struct PerViewLibrarySortPreferences: Codable, Sendable, Equatable, Hashable {
    public var tracks: LibrarySortSpec
    public var albums: LibrarySortSpec
    public var artists: LibrarySortSpec
    public var artistAlbums: LibrarySortSpec
    public var artistTracks: LibrarySortSpec

    private enum CodingKeys: String, CodingKey {
        case tracks, albums, artists, artistAlbums, artistTracks
    }

    public init(
        tracks: LibrarySortSpec = .defaultSpec(for: .tracks),
        albums: LibrarySortSpec = .defaultSpec(for: .albums),
        artists: LibrarySortSpec = .defaultSpec(for: .artists),
        artistAlbums: LibrarySortSpec = .defaultSpec(for: .artistAlbums),
        artistTracks: LibrarySortSpec = .defaultSpec(for: .artistTracks)
    ) {
        self.tracks = tracks
        self.albums = albums
        self.artists = artists
        self.artistAlbums = artistAlbums
        self.artistTracks = artistTracks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.tracks = try c.decodeIfPresent(LibrarySortSpec.self, forKey: .tracks) ?? .defaultSpec(for: .tracks)
        self.albums = try c.decodeIfPresent(LibrarySortSpec.self, forKey: .albums) ?? .defaultSpec(for: .albums)
        self.artists = try c.decodeIfPresent(LibrarySortSpec.self, forKey: .artists) ?? .defaultSpec(for: .artists)
        self.artistAlbums = try c.decodeIfPresent(LibrarySortSpec.self, forKey: .artistAlbums) ?? .defaultSpec(for: .artistAlbums)
        self.artistTracks = try c.decodeIfPresent(LibrarySortSpec.self, forKey: .artistTracks) ?? .defaultSpec(for: .artistTracks)
    }

    public subscript(_ context: LibrarySortContext) -> LibrarySortSpec {
        get {
            switch context {
            case .tracks: return tracks
            case .albums: return albums
            case .artists: return artists
            case .artistAlbums: return artistAlbums
            case .artistTracks: return artistTracks
            }
        }
        set {
            switch context {
            case .tracks: tracks = newValue
            case .albums: albums = newValue
            case .artists: artists = newValue
            case .artistAlbums: artistAlbums = newValue
            case .artistTracks: artistTracks = newValue
            }
        }
    }
}

public enum LibrarySortOrder: String, CaseIterable, Sendable, Identifiable {
    case defaultOrder = "默认顺序"
    case yearDesc = "发行年份"
    case titleAsc = "名称 A–Z"
    case artistAsc = "艺术家"
    public var id: String { rawValue }

    /// Converts legacy 4-way sort order to its corresponding `LibrarySortSpec`.
    public func toSortSpec(for context: LibrarySortContext) -> LibrarySortSpec {
        switch context {
        case .tracks, .albums, .artistAlbums, .artistTracks:
            switch self {
            case .defaultOrder: return .defaultSpec(for: context)
            case .titleAsc: return LibrarySortSpec(field: .title, direction: .ascending)
            case .artistAsc: return LibrarySortSpec(field: .artist, direction: .ascending)
            case .yearDesc: return LibrarySortSpec(field: .year, direction: .descending)
            }
        case .artists:
            switch self {
            case .defaultOrder: return LibrarySortSpec(field: .trackCount, direction: .descending)
            case .titleAsc: return LibrarySortSpec(field: .title, direction: .ascending)
            case .artistAsc: return LibrarySortSpec(field: .albumCount, direction: .descending)
            case .yearDesc: return LibrarySortSpec(field: .year, direction: .descending)
            }
        }
    }

    /// Context-aware display title so All Tracks, Albums, and Artists each offer 4 distinct, clear orders.
    public func label(for context: LibrarySortContext) -> String {
        switch context {
        case .tracks, .artistTracks:
            switch self {
            case .defaultOrder: return "最近添加"
            case .titleAsc: return "歌曲名 A–Z"
            case .artistAsc: return "艺术家 A–Z"
            case .yearDesc: return "发行年份"
            }
        case .albums, .artistAlbums:
            switch self {
            case .defaultOrder: return "最近添加"
            case .titleAsc: return "专辑名 A–Z"
            case .artistAsc: return "艺术家 A–Z"
            case .yearDesc: return "发行年份"
            }
        case .artists:
            switch self {
            case .defaultOrder: return "曲目最多"
            case .titleAsc: return "名称 A–Z"
            case .artistAsc: return "专辑最多"
            case .yearDesc: return "最新作品"
            }
        }
    }

    /// Whether the horizontal A–Z jump bar & keyboard direct jump apply in this context and sort mode.
    public func supportsAlphabetIndex(for context: LibrarySortContext) -> Bool {
        switch context {
        case .tracks, .albums:
            return self == .titleAsc || self == .artistAsc
        case .artists:
            return self == .titleAsc
        case .artistAlbums, .artistTracks:
            return false
        }
    }

    /// Short badge describing which field is currently indexed by the A–Z jump bar.
    public func alphabetIndexFieldBadge(for context: LibrarySortContext) -> String {
        switch context {
        case .tracks, .artistTracks:
            return self == .artistAsc ? "艺人" : "歌名"
        case .albums, .artistAlbums:
            return self == .artistAsc ? "艺人" : "专辑"
        case .artists:
            return "艺人"
        }
    }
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

    /// True ONLY when an actual narrowing filter (source scope or audio spec) is active;
    /// sorting is strictly orthogonal and never illuminates the filter funnel indicator.
    public var hasActiveFilters: Bool {
        sourceScope != .all || specFilter != .all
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

        // 2. Source Scope (All / Local Only / Specific Source)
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
        case .dsd:
            let f = t.format.uppercased()
            if f != "DSF" && f != "DFF" { return false }
        }
        return true
    }
}

public enum LibraryGenreNormalizer {
    public static func normalize(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let lower = s.lowercased()
        if lower == "unknown" || lower == "none" || lower == "n/a" || lower == "album" || lower == "未知" {
            return ""
        }
        if lower.contains("mandopop") || lower.contains("cantopop") || lower.contains("c-pop") || lower.contains("华语") || lower.contains("国语") || lower.contains("粤语") {
            return "华语流行"
        }
        if lower.contains("rock") || lower.contains("punk") || lower.contains("metal") || lower.contains("alternative") || lower.contains("britpop") || lower.contains("摇滚") || lower.contains("朋克") {
            return "摇滚"
        }
        if lower.contains("country") || lower.contains("乡村") {
            return "乡村"
        }
        if lower.contains("jazz") || lower.contains("blues") || lower.contains("bossa") || lower.contains("爵士") || lower.contains("蓝调") {
            return "爵士"
        }
        if lower.contains("folk") || lower.contains("acoustic") || lower.contains("singer") || lower.contains("民谣") {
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
    public var id: String { LibraryTextNormalizer.groupingKey(name) }
    public let name: String
    public let trackCount: Int
    public let albumCount: Int
    public let sampleArtworkKey: String
    public let sampleFilePath: String
    public let sampleRemoteURL: String?
    public let latestYear: Int
    public let latestAddedAt: Double

    public init(
        name: String,
        trackCount: Int,
        albumCount: Int,
        sampleArtworkKey: String,
        sampleFilePath: String = "",
        sampleRemoteURL: String? = nil,
        latestYear: Int = 0,
        latestAddedAt: Double = 0
    ) {
        self.name = name
        self.trackCount = trackCount
        self.albumCount = albumCount
        self.sampleArtworkKey = sampleArtworkKey
        self.sampleFilePath = sampleFilePath
        self.sampleRemoteURL = sampleRemoteURL
        self.latestYear = latestYear
        self.latestAddedAt = latestAddedAt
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

/// Persisted vertical scroll position and last-visited item anchor for a library surface
/// (e.g., Albums wall, Artists index, Artist Albums tab, All Tracks).
public struct LibraryScrollAnchor: Equatable, Sendable {
    public var offsetFromTop: Double
    public var anchorItemID: String?
    public var orderSignature: String

    public init(offsetFromTop: Double = 0, anchorItemID: String? = nil, orderSignature: String = "") {
        self.offsetFromTop = max(0, offsetFromTop)
        self.anchorItemID = anchorItemID
        self.orderSignature = orderSignature
    }
}

/// Bounded in-memory scroll-anchor table keyed by surface route (`albums`, `artists`, etc.).
/// Automatically invalidates stale anchors when the sort/filter/query signature changes while
/// preserving exact scroll offsets across drill-down -> back navigation.
public struct LibraryScrollAnchorStore: Equatable, Sendable {
    private var anchors: [String: LibraryScrollAnchor] = [:]
    private var insertionOrder: [String] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 48) {
        self.maxEntries = max(1, maxEntries)
    }

    public mutating func saveOffset(_ offsetFromTop: Double, forKey key: String, orderSignature: String) {
        var entry: LibraryScrollAnchor
        if let existing = anchors[key], existing.orderSignature == orderSignature {
            entry = existing
        } else {
            entry = LibraryScrollAnchor(orderSignature: orderSignature)
        }
        entry.offsetFromTop = max(0, offsetFromTop)
        entry.orderSignature = orderSignature
        anchors[key] = entry
        touch(key)
    }

    public mutating func saveAnchorItemID(_ itemID: String?, forKey key: String, orderSignature: String) {
        var entry: LibraryScrollAnchor
        if let existing = anchors[key], existing.orderSignature == orderSignature {
            entry = existing
        } else {
            entry = LibraryScrollAnchor(orderSignature: orderSignature)
        }
        entry.anchorItemID = itemID
        entry.orderSignature = orderSignature
        anchors[key] = entry
        touch(key)
    }

    public func anchor(forKey key: String, expectedOrderSignature: String) -> LibraryScrollAnchor? {
        guard let entry = anchors[key], entry.orderSignature == expectedOrderSignature else { return nil }
        return entry
    }

    public mutating func clear(forKey key: String) {
        anchors.removeValue(forKey: key)
        insertionOrder.removeAll { $0 == key }
    }

    public mutating func clearAll() {
        anchors.removeAll()
        insertionOrder.removeAll()
    }

    private mutating func touch(_ key: String) {
        insertionOrder.removeAll { $0 == key }
        insertionOrder.append(key)
        while insertionOrder.count > maxEntries {
            let evicted = insertionOrder.removeFirst()
            anchors.removeValue(forKey: evicted)
        }
    }
}

/// Pure formatting & double-click detection helpers for Companion Queue / History rows.
public enum PlayQueueRowHelper {
    /// Formats a 0-based queue index as a plain 1-based decimal string with NO locale thousand separators
    /// (e.g., `6783` -> `"6784"`, never `"6,784"`).
    public static func formatTrackIndex(zeroBasedIndex: Int) -> String {
        String(max(0, zeroBasedIndex) + 1)
    }

    public enum TapOutcome: Equatable, Sendable {
        case singleClickSelect
        case doubleClickPlay
    }

    /// Timestamp-delta double-click detector (avoids stacking SwiftUI double/single tap gestures).
    public struct DoubleClickTracker: Sendable {
        private var lastTapID: String?
        private var lastTapTime: Double = -Double.greatestFiniteMagnitude

        public init() {}

        public mutating func registerTap(
            itemID: String,
            at now: Double,
            doubleClickInterval: Double
        ) -> TapOutcome {
            let delta = now - lastTapTime
            if lastTapID == itemID && delta >= 0 && delta <= doubleClickInterval {
                lastTapID = nil
                lastTapTime = -Double.greatestFiniteMagnitude
                return .doubleClickPlay
            }
            lastTapID = itemID
            lastTapTime = now
            return .singleClickSelect
        }

        public mutating func reset() {
            lastTapID = nil
            lastTapTime = -Double.greatestFiniteMagnitude
        }
    }
}

/// Pure, Sendable queue & history search helper supporting substring, Pinyin initials (`zjl`),
/// full Pinyin (`zhoujielun`), and multi-token queries across title, artist, and album while
/// preserving original 0-based queue indices.
public enum PlayQueueSearchHelper {
    public struct SearchableItem: Sendable {
        public let index: Int
        public let title: String
        public let artist: String
        public let album: String

        public init(index: Int, title: String, artist: String, album: String) {
            self.index = index
            self.title = title
            self.artist = artist
            self.album = album
        }
    }

    /// Splits a raw query into lowercased non-empty whitespace tokens.
    public static func normalizedTokens(from rawQuery: String) -> [String] {
        rawQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    /// Returns `true` when EVERY token matches at least one of title, artist, or album
    /// (literal substring, Pinyin initials, or full Pinyin via `ChinesePinyinIndexer`).
    public static func matches(
        title: String,
        artist: String,
        album: String,
        tokens: [String]
    ) -> Bool {
        guard !tokens.isEmpty else { return true }
        let indexer = ChinesePinyinIndexer.shared
        for token in tokens {
            let hit = indexer.matchesSearch(title, normalizedLowerQuery: token)
                || indexer.matchesSearch(artist, normalizedLowerQuery: token)
                || indexer.matchesSearch(album, normalizedLowerQuery: token)
            if !hit { return false }
        }
        return true
    }

    /// Filters a snapshot of searchable queue items and returns matching original 0-based indices in order.
    public static func filterIndices(
        in items: [SearchableItem],
        query: String
    ) -> [Int] {
        let tokens = normalizedTokens(from: query)
        guard !tokens.isEmpty else {
            return items.map(\.index)
        }
        var result: [Int] = []
        result.reserveCapacity(min(items.count, 128))
        for item in items {
            if matches(title: item.title, artist: item.artist, album: item.album, tokens: tokens) {
                result.append(item.index)
            }
        }
        return result
    }
}

/// Pure state machine governing Synced Lyrics auto-follow vs manual browsing:
/// - Default: auto-follow (`isUserBrowsing == false`).
/// - User scrolls manually (trackpad/mouse wheel/scrollbar drag): transitions to `isUserBrowsing = true`
///   and pauses auto-scroll so active line transitions never yank the user back mid-read.
/// - Programmatic `scrollTo` suppression window prevents SwiftUI's own auto-scroll animations
///   from falsely triggering `isUserBrowsing`.
/// - Resumes auto-follow immediately on: view re-entry (`.onAppear` after switching from Comments/Queue),
///   track switch, tapping any lyric line to seek, or clicking the floating "回到当前" button.
public struct LyricsAutoFollowState: Equatable, Sendable {
    public private(set) var isUserBrowsing: Bool = false
    private var suppressUntilTimestamp: Double = -Double.greatestFiniteMagnitude

    public init() {}

    /// Marks the start of a programmatic scroll (`proxy.scrollTo`), ignoring passive bounds notifications
    /// for `suppressionWindow` seconds (default `0.45s`, safely covering `0.28s–0.34s` ease animations).
    public mutating func beginProgrammaticScroll(at now: Double, suppressionWindow: Double = 0.45) {
        suppressUntilTimestamp = max(suppressUntilTimestamp, now + suppressionWindow)
    }

    /// Registers a scroll event. When `isExplicitUserInput` is `true` (live trackpad gesture or `.scrollWheel`),
    /// interrupts immediately even during an in-flight programmatic animation so scrolling never fights the user.
    @discardableResult
    public mutating func registerUserScroll(at now: Double, isExplicitUserInput: Bool) -> Bool {
        if !isExplicitUserInput && now < suppressUntilTimestamp {
            return false
        }
        isUserBrowsing = true
        return true
    }

    /// Whether an active lyric line transition should automatically scroll the viewport.
    public var shouldAutoScrollOnActiveLineChange: Bool {
        !isUserBrowsing
    }

    /// Exits manual-browsing mode and restores auto-follow.
    public mutating func resumeAutoFollow(at now: Double, suppressionWindow: Double = 0.45) {
        isUserBrowsing = false
        beginProgrammaticScroll(at: now, suppressionWindow: suppressionWindow)
    }
}
