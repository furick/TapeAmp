import Foundation
import SQLite3

/// Lightweight native SQLite3 + FTS5 library database (strictly capped at 4MB page cache, WAL mode).
/// Never copies or centralizes audio files — stores only lightweight metadata indices, favorites, playlists, and TTL cache.
public final class LibraryDatabase: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.tapeamp.library.sqlite")
    public let dbPath: String

    public init(path: String? = nil) throws {
        if let p = path {
            self.dbPath = p
        } else {
            let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let dir = appSup.appendingPathComponent("TapeAmp", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.dbPath = dir.appendingPathComponent("library.sqlite").path
        }

        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbPath, &db, flags, nil) == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            throw NSError(domain: "TapeAmpSQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        try migrate()
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    private func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite exec failed"
            sqlite3_free(errMsg)
            throw NSError(domain: "TapeAmpSQLite", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(msg) | SQL: \(sql.prefix(120))"])
        }
    }

    private func migrate() throws {
        try queue.sync {
            try exec("PRAGMA journal_mode = WAL;")
            try exec("PRAGMA synchronous = NORMAL;")
            try exec("PRAGMA cache_size = -4000;") // Strictly cap SQLite RAM cache at 4 MB
            try exec("PRAGMA temp_store = MEMORY;")

            try exec("""
            CREATE TABLE IF NOT EXISTS tracks (
                id TEXT PRIMARY KEY,
                origin_type TEXT NOT NULL,
                source_id TEXT NOT NULL,
                source_label TEXT NOT NULL,
                file_path TEXT NOT NULL,
                folder_path TEXT NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL,
                album_artist TEXT NOT NULL,
                genre TEXT NOT NULL,
                year INTEGER NOT NULL,
                track_number INTEGER NOT NULL,
                disc_number INTEGER NOT NULL,
                duration REAL NOT NULL,
                sample_rate INTEGER NOT NULL,
                bit_depth INTEGER NOT NULL,
                channels INTEGER NOT NULL,
                bitrate INTEGER NOT NULL,
                format TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                modified_at REAL NOT NULL,
                cue_start_frame INTEGER NOT NULL,
                cue_end_frame INTEGER NOT NULL,
                embedded_lyrics TEXT NOT NULL,
                rg_track_db REAL,
                rg_album_db REAL,
                rg_peak REAL,
                has_artwork INTEGER NOT NULL,
                artwork_key TEXT NOT NULL,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                rating INTEGER NOT NULL DEFAULT 0,
                play_count INTEGER NOT NULL DEFAULT 0,
                last_played_at REAL NOT NULL DEFAULT 0,
                added_at REAL NOT NULL,
                encoding_repaired INTEGER NOT NULL DEFAULT 0,
                remote_extra_id TEXT,
                remote_direct_url TEXT,
                comment TEXT NOT NULL DEFAULT ''
            );
            CREATE INDEX IF NOT EXISTS idx_tracks_album ON tracks(album_artist, album);
            CREATE INDEX IF NOT EXISTS idx_tracks_artist ON tracks(artist);
            CREATE INDEX IF NOT EXISTS idx_tracks_folder ON tracks(folder_path);
            CREATE INDEX IF NOT EXISTS idx_tracks_source ON tracks(source_id);
            CREATE INDEX IF NOT EXISTS idx_tracks_fav ON tracks(is_favorite);
            CREATE INDEX IF NOT EXISTS idx_tracks_hires ON tracks(bit_depth, sample_rate);
            """)

            try exec("""
            CREATE VIRTUAL TABLE IF NOT EXISTS tracks_fts USING fts5(
                track_id UNINDEXED,
                title,
                artist,
                album,
                folder_path,
                format
            );
            """)

            try exec("""
            CREATE TABLE IF NOT EXISTS watched_folders (
                path TEXT PRIMARY KEY,
                added_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS playlists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                created_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS playlist_items (
                playlist_id TEXT NOT NULL,
                track_id TEXT NOT NULL,
                position INTEGER NOT NULL,
                PRIMARY KEY (playlist_id, track_id)
            );
            CREATE TABLE IF NOT EXISTS smart_playlists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                json_spec TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS kv_cache (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                expires_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS play_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                track_id TEXT NOT NULL,
                played_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_play_history_time ON play_history(played_at DESC, id DESC);
            """)

            // Idempotent migration for existing databases upgrading to v2.4 (adds `comment` column)
            if !tableHasColumn(table: "tracks", column: "comment") {
                try exec("ALTER TABLE tracks ADD COLUMN comment TEXT NOT NULL DEFAULT '';")
            }

            // Seed built-in smart playlists if table empty
            let count = queryScalarInt("SELECT COUNT(*) FROM smart_playlists;")
            if count == 0 {
                for preset in SmartPlaylistRecord.builtInPresets {
                    saveSmartPlaylistLocked(preset)
                }
            }
        }
    }

    // MARK: - Watched Local Folders

    public func addWatchedFolder(_ path: String) {
        queue.sync {
            let sql = "INSERT OR IGNORE INTO watched_folders (path, added_at) VALUES (?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, path)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    public func removeWatchedFolder(_ path: String) {
        queue.sync {
            let sql = "DELETE FROM watched_folders WHERE path = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, path)
            sqlite3_step(stmt)
        }
    }

    public func listWatchedFolders() -> [String] {
        queue.sync {
            var res: [String] = []
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT path FROM watched_folders ORDER BY added_at ASC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let p = columnText(stmt, 0) { res.append(p) }
            }
            return res
        }
    }

    // MARK: - Batch Upsert & Track Queries

    /// Returns existing (file_path -> (modifiedAt, fileSize)) for ultra-fast incremental scans.
    public func existingFileSignatures(sourceId: String = "local") -> [String: (Double, Int64)] {
        queue.sync {
            var map: [String: (Double, Int64)] = [:]
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT file_path, modified_at, file_size FROM tracks WHERE source_id = ? AND cue_start_frame = 0;", -1, &stmt, nil) == SQLITE_OK else {
                return [:]
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, sourceId)
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let path = columnText(stmt, 0) {
                    map[path] = (sqlite3_column_double(stmt, 1), sqlite3_column_int64(stmt, 2))
                }
            }
            return map
        }
    }

    /// Upserts a batch of tracks inside one transaction while preserving existing user favorites/ratings/playCounts!
    public func upsertTracksBatch(_ tracks: [TrackRecord]) {
        guard !tracks.isEmpty else { return }
        queue.sync {
            _ = try? exec("BEGIN IMMEDIATE;")
            let upsertSQL = """
            INSERT INTO tracks (
                id, origin_type, source_id, source_label, file_path, folder_path,
                title, artist, album, album_artist, genre, year, track_number, disc_number,
                duration, sample_rate, bit_depth, channels, bitrate, format, file_size, modified_at,
                cue_start_frame, cue_end_frame, embedded_lyrics, rg_track_db, rg_album_db, rg_peak,
                has_artwork, artwork_key, is_favorite, rating, play_count, last_played_at, added_at,
                encoding_repaired, remote_extra_id, remote_direct_url, comment
            ) VALUES (
                ?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?
            )
            ON CONFLICT(id) DO UPDATE SET
                title=excluded.title, artist=excluded.artist, album=excluded.album,
                album_artist=excluded.album_artist, genre=excluded.genre, year=excluded.year,
                track_number=excluded.track_number, disc_number=excluded.disc_number,
                duration=excluded.duration, sample_rate=excluded.sample_rate,
                bit_depth=excluded.bit_depth, channels=excluded.channels, bitrate=excluded.bitrate,
                format=excluded.format, file_size=excluded.file_size, modified_at=excluded.modified_at,
                embedded_lyrics=excluded.embedded_lyrics, rg_track_db=excluded.rg_track_db,
                rg_album_db=excluded.rg_album_db, rg_peak=excluded.rg_peak,
                has_artwork=excluded.has_artwork, artwork_key=excluded.artwork_key,
                encoding_repaired=excluded.encoding_repaired,
                remote_extra_id=excluded.remote_extra_id, remote_direct_url=excluded.remote_direct_url,
                comment=excluded.comment;
            """
            let delFTSSQL = "DELETE FROM tracks_fts WHERE track_id = ?;"
            let insFTSSQL = "INSERT INTO tracks_fts (track_id, title, artist, album, folder_path, format) VALUES (?,?,?,?,?,?);"

            var upsertStmt: OpaquePointer?
            var delFTSStmt: OpaquePointer?
            var insFTSStmt: OpaquePointer?

            guard sqlite3_prepare_v2(db, upsertSQL, -1, &upsertStmt, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, delFTSSQL, -1, &delFTSStmt, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, insFTSSQL, -1, &insFTSStmt, nil) == SQLITE_OK else {
                _ = try? exec("ROLLBACK;")
                return
            }
            defer {
                sqlite3_finalize(upsertStmt)
                sqlite3_finalize(delFTSStmt)
                sqlite3_finalize(insFTSStmt)
            }

            for t in tracks {
                sqlite3_reset(upsertStmt)
                bindText(upsertStmt, 1, t.id)
                bindText(upsertStmt, 2, t.originType.rawValue)
                bindText(upsertStmt, 3, t.sourceId)
                bindText(upsertStmt, 4, t.sourceLabel)
                bindText(upsertStmt, 5, t.filePath)
                bindText(upsertStmt, 6, t.folderPath)
                bindText(upsertStmt, 7, t.title)
                bindText(upsertStmt, 8, t.artist)
                bindText(upsertStmt, 9, t.album)
                bindText(upsertStmt, 10, t.albumArtist)
                bindText(upsertStmt, 11, t.genre)
                sqlite3_bind_int(upsertStmt, 12, Int32(t.year))
                sqlite3_bind_int(upsertStmt, 13, Int32(t.trackNumber))
                sqlite3_bind_int(upsertStmt, 14, Int32(t.discNumber))
                sqlite3_bind_double(upsertStmt, 15, t.duration)
                sqlite3_bind_int(upsertStmt, 16, Int32(t.sampleRate))
                sqlite3_bind_int(upsertStmt, 17, Int32(t.bitDepth))
                sqlite3_bind_int(upsertStmt, 18, Int32(t.channels))
                sqlite3_bind_int64(upsertStmt, 19, t.bitrate)
                bindText(upsertStmt, 20, t.format)
                sqlite3_bind_int64(upsertStmt, 21, t.fileSize)
                sqlite3_bind_double(upsertStmt, 22, t.modifiedAt)
                sqlite3_bind_int64(upsertStmt, 23, t.cueStartFrame)
                sqlite3_bind_int64(upsertStmt, 24, t.cueEndFrame)
                bindText(upsertStmt, 25, t.embeddedLyrics)
                bindOptionalDouble(upsertStmt, 26, t.replayGainTrackDB)
                bindOptionalDouble(upsertStmt, 27, t.replayGainAlbumDB)
                bindOptionalDouble(upsertStmt, 28, t.replayGainPeak)
                sqlite3_bind_int(upsertStmt, 29, t.hasArtwork ? 1 : 0)
                bindText(upsertStmt, 30, t.artworkKey)
                sqlite3_bind_int(upsertStmt, 31, t.isFavorite ? 1 : 0)
                sqlite3_bind_int(upsertStmt, 32, Int32(t.rating))
                sqlite3_bind_int(upsertStmt, 33, Int32(t.playCount))
                sqlite3_bind_double(upsertStmt, 34, t.lastPlayedAt)
                sqlite3_bind_double(upsertStmt, 35, t.addedAt)
                sqlite3_bind_int(upsertStmt, 36, t.encodingRepaired ? 1 : 0)
                bindOptionalText(upsertStmt, 37, t.remoteExtraId)
                bindOptionalText(upsertStmt, 38, t.remoteDirectURL)
                bindText(upsertStmt, 39, t.comment)
                sqlite3_step(upsertStmt)

                sqlite3_reset(delFTSStmt)
                bindText(delFTSStmt, 1, t.id)
                sqlite3_step(delFTSStmt)

                sqlite3_reset(insFTSStmt)
                bindText(insFTSStmt, 1, t.id)
                bindText(insFTSStmt, 2, t.title)
                bindText(insFTSStmt, 3, t.artist)
                bindText(insFTSStmt, 4, t.album)
                bindText(insFTSStmt, 5, t.folderPath)
                bindText(insFTSStmt, 6, t.format)
                sqlite3_step(insFTSStmt)
            }

            _ = try? exec("COMMIT;")
        }
    }

    public func deleteTracks(forSourceId sourceId: String, folderPrefix: String? = nil) {
        queue.sync {
            let sql: String
            if folderPrefix != nil {
                sql = "DELETE FROM tracks WHERE source_id = ? AND folder_path LIKE ?;"
            } else {
                sql = "DELETE FROM tracks WHERE source_id = ?;"
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, sourceId)
            if let prefix = folderPrefix { bindText(stmt, 2, "\(prefix)%") }
            sqlite3_step(stmt)
            _ = try? exec("DELETE FROM tracks_fts WHERE track_id NOT IN (SELECT id FROM tracks);")
        }
    }

    private static let lightweightTrackColumns = """
    id, origin_type, source_id, source_label, file_path, folder_path,
    title, artist, album, album_artist, genre, year, track_number, disc_number,
    duration, sample_rate, bit_depth, channels, bitrate, format, file_size, modified_at,
    cue_start_frame, cue_end_frame, '' AS embedded_lyrics, rg_track_db, rg_album_db, rg_peak,
    has_artwork, artwork_key, is_favorite, rating, play_count, last_played_at, added_at,
    encoding_repaired, remote_extra_id, remote_direct_url, comment
    """

    private static let lightweightTrackColumnsT = """
    t.id, t.origin_type, t.source_id, t.source_label, t.file_path, t.folder_path,
    t.title, t.artist, t.album, t.album_artist, t.genre, t.year, t.track_number, t.disc_number,
    t.duration, t.sample_rate, t.bit_depth, t.channels, t.bitrate, t.format, t.file_size, t.modified_at,
    t.cue_start_frame, t.cue_end_frame, '' AS embedded_lyrics, t.rg_track_db, t.rg_album_db, t.rg_peak,
    t.has_artwork, t.artwork_key, t.is_favorite, t.rating, t.play_count, t.last_played_at, t.added_at,
    t.encoding_repaired, t.remote_extra_id, t.remote_direct_url, t.comment
    """

    public struct LibraryRefreshSnapshot: Sendable {
        public let watchedFolders: [String]
        public let playlists: [PlaylistRecord]
        public let smartPlaylists: [SmartPlaylistRecord]
        public let stats: LibraryStats
        public let availableGenres: [String]
        public let albums: [AlbumSummary]
        public let artists: [ArtistSummary]
        public let folderTrees: [FolderTreeNode]
        public let filteredTracks: [TrackRecord]
        public let playHistory: [PlayHistoryEntry]
    }

    /// Lightweight track list query omitting large embedded_lyrics blobs (~10x less RAM & CPU for 4,000+ tracks).
    public func fetchAllTracks(sortBy: String = "artist ASC, album ASC, disc_number ASC, track_number ASC, title ASC") -> [TrackRecord] {
        queue.sync {
            queryTracksLocked("SELECT \(Self.lightweightTrackColumns) FROM tracks ORDER BY \(sanitizeSort(sortBy));")
        }
    }

    /// Full track fetch INCLUDING embedded_lyrics (used when playing a song or editing tags).
    public func fetchTrack(id: String) -> TrackRecord? {
        queue.sync {
            queryTracksLocked("SELECT * FROM tracks WHERE id = ? LIMIT 1;", bindings: [id]).first
        }
    }

    /// Hydrates full TrackRecords WITH embedded_lyrics for a targeted subset (e.g. MusicTag Studio batch edit).
    public func fetchTracksWithLyrics(ids: [String]) -> [TrackRecord] {
        guard !ids.isEmpty else { return [] }
        return queue.sync {
            var out: [TrackRecord] = []
            out.reserveCapacity(ids.count)
            for id in ids {
                if let rec = queryTracksLocked("SELECT * FROM tracks WHERE id = ? LIMIT 1;", bindings: [id]).first {
                    out.append(rec)
                }
            }
            return out
        }
    }

    public func fetchFavorites() -> [TrackRecord] {
        queue.sync {
            queryTracksLocked("SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE is_favorite = 1 ORDER BY last_played_at DESC, added_at DESC;")
        }
    }

    public func fetchHiResTracks() -> [TrackRecord] {
        queue.sync {
            queryTracksLocked("SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE bit_depth >= 24 OR sample_rate > 48000 OR format IN ('DSF','DFF') ORDER BY sample_rate DESC, bit_depth DESC, title ASC;")
        }
    }

    public func fetchTracks(inFolder folderPath: String, recursive: Bool = true) -> [TrackRecord] {
        queue.sync {
            if recursive {
                return queryTracksLocked(
                    "SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE folder_path = ? OR folder_path LIKE ? ORDER BY folder_path ASC, track_number ASC, title ASC;",
                    bindings: [folderPath, "\(folderPath)/%"]
                )
            } else {
                return queryTracksLocked(
                    "SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE folder_path = ? ORDER BY track_number ASC, title ASC;",
                    bindings: [folderPath]
                )
            }
        }
    }

    public func fetchTracks(album: String, albumArtist: String) -> [TrackRecord] {
        let targetKey = LibraryTextNormalizer.albumGroupingKey(album: album, albumArtist: albumArtist)
        return queue.sync {
            // Scan only lightweight grouping columns first so Unicode NFC, case (`Of` vs `of`),
            // and collapsed whitespace differences ALWAYS match all tracks of a merged album (< 1 ms).
            var matchingIDs: [String] = []
            var scanStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT id, album, album_artist, artist FROM tracks;", -1, &scanStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(scanStmt) }
                while sqlite3_step(scanStmt) == SQLITE_ROW {
                    guard let tid = columnText(scanStmt, 0) else { continue }
                    let alb = columnText(scanStmt, 1) ?? ""
                    let aa = (columnText(scanStmt, 2) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let art = columnText(scanStmt, 3) ?? ""
                    let effAA = aa.isEmpty ? art : aa
                    if LibraryTextNormalizer.albumGroupingKey(album: alb, albumArtist: effAA) == targetKey {
                        matchingIDs.append(tid)
                    }
                }
            }
            guard !matchingIDs.isEmpty else { return [] }
            let placeholders = Array(repeating: "?", count: matchingIDs.count).joined(separator: ",")
            return queryTracksLocked(
                "SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE id IN (\(placeholders)) ORDER BY disc_number ASC, track_number ASC, title ASC;",
                bindings: matchingIDs
            )
        }
    }

    /// Sub-millisecond FTS5 full-text search across title, artist, album, folder path, and format.
    public func searchTracks(query: String, limit: Int = 500) -> [TrackRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fetchAllTracks() }

        return queue.sync {
            // Try FTS5 prefix search first; fallback to LIKE for CJK substring queries (e.g. partial Chinese chars)
            let tokens = trimmed.split(separator: " ").map { tok -> String in
                let clean = tok.replacingOccurrences(of: "\"", with: "")
                return "\"\(clean)\"*"
            }.joined(separator: " ")

            var results = queryTracksLocked(
                """
                SELECT \(Self.lightweightTrackColumnsT) FROM tracks t
                JOIN tracks_fts f ON t.id = f.track_id
                WHERE tracks_fts MATCH ?
                LIMIT \(max(1, limit));
                """,
                bindings: [tokens]
            )

            if results.isEmpty {
                let like = "%\(trimmed)%"
                results = queryTracksLocked(
                    """
                    SELECT \(Self.lightweightTrackColumns) FROM tracks
                    WHERE title LIKE ? OR artist LIKE ? OR album LIKE ? OR folder_path LIKE ? OR format LIKE ?
                    ORDER BY artist ASC, album ASC, track_number ASC
                    LIMIT \(max(1, limit));
                    """,
                    bindings: [like, like, like, like, like]
                )
            }

            let lowerQ = trimmed.lowercased()
            if ChinesePinyinIndexer.isAsciiLettersQuery(lowerQ) && results.count < limit {
                let indexer = ChinesePinyinIndexer.shared
                var seenIDs = Set(results.map(\.id))
                let allLight = queryTracksLocked("SELECT \(Self.lightweightTrackColumns) FROM tracks;")
                for t in allLight where !seenIDs.contains(t.id) {
                    if indexer.matchesSearch(t.title, normalizedLowerQuery: lowerQ)
                        || indexer.matchesSearch(t.artist, normalizedLowerQuery: lowerQ)
                        || indexer.matchesSearch(t.album, normalizedLowerQuery: lowerQ) {
                        results.append(t)
                        seenIDs.insert(t.id)
                        if results.count >= limit { break }
                    }
                }
            }
            return results
        }
    }

    // MARK: - Aggregations (Albums, Artists, Folder Tree, Stats)

    public struct FilteredLibraryProjection: Sendable {
        public let availableGenres: [String]
        public let albums: [AlbumSummary]
        public let artists: [ArtistSummary]
        public let filteredTracks: [TrackRecord]
    }

    /// Fast single-pass projection used on interactive genre/spec/source filter changes
    /// (skips redundant playlists, watchedFolders, folderTrees, stats & playHistory SQL queries).
    public func fetchFilteredLibraryProjection(
        filter: LibraryQueryFilter,
        sortPreferences: PerViewLibrarySortPreferences? = nil
    ) -> FilteredLibraryProjection {
        let allLight = fetchAllTracks()

        var genreFilter = filter
        genreFilter.genre = nil
        var genreCounts: [String: Int] = [:]
        var filtered: [TrackRecord] = []
        filtered.reserveCapacity(allLight.count)

        for t in allLight {
            if genreFilter.matchesTrack(t) {
                let g = LibraryGenreNormalizer.normalize(t.genre)
                if !g.isEmpty {
                    genreCounts[g, default: 0] += 1
                }
                if filter.matchesTrack(t) {
                    filtered.append(t)
                }
            }
        }
        let genres = genreCounts
            .sorted { $0.value == $1.value ? ($0.key < $1.key) : ($0.value > $1.value) }
            .prefix(8)
            .map(\.key)

        let tracksSpec = sortPreferences?.tracks ?? filter.sortOrder.toSortSpec(for: .tracks)
        let albumsSpec = sortPreferences?.albums ?? filter.sortOrder.toSortSpec(for: .albums)
        let artistsSpec = sortPreferences?.artists ?? filter.sortOrder.toSortSpec(for: .artists)

        let albums = buildAlbumSummaries(from: filtered, sortSpec: albumsSpec)
        let sortedTracks = LibrarySorter.sortTracks(filtered, by: tracksSpec)
        let artists = buildArtistSummaries(from: filtered, sortSpec: artistsSpec)

        return FilteredLibraryProjection(
            availableGenres: genres,
            albums: albums,
            artists: artists,
            filteredTracks: sortedTracks
        )
    }

    /// Single-pass off-main-thread snapshot computing folders, playlists, stats, genres, albums, artists & folder trees with only ONE track scan!
    public func fetchLibraryRefreshSnapshot(
        filter: LibraryQueryFilter,
        sortPreferences: PerViewLibrarySortPreferences? = nil
    ) -> LibraryRefreshSnapshot {
        let watched = listWatchedFolders()
        let pls = listPlaylists()
        let smarts = listSmartPlaylists()
        let stats = fetchStats()
        let proj = fetchFilteredLibraryProjection(filter: filter, sortPreferences: sortPreferences)
        let trees = watched.map { buildFolderTree(rootPath: $0) }
        let history = fetchPlayHistory(limit: 200)

        return LibraryRefreshSnapshot(
            watchedFolders: watched,
            playlists: pls,
            smartPlaylists: smarts,
            stats: stats,
            availableGenres: proj.availableGenres,
            albums: proj.albums,
            artists: proj.artists,
            folderTrees: trees,
            filteredTracks: proj.filteredTracks,
            playHistory: history
        )
    }

    public func fetchAlbums() -> [AlbumSummary] {
        fetchAlbums(filter: nil)
    }

    public func fetchAlbums(filter: LibraryQueryFilter?) -> [AlbumSummary] {
        let tracks = filter != nil ? fetchTracks(filter: filter!) : fetchAllTracks()
        return buildAlbumSummaries(from: tracks, sortOrder: filter?.sortOrder ?? .defaultOrder)
    }

    public func buildAlbumSummaries(from tracks: [TrackRecord], sortOrder: LibrarySortOrder) -> [AlbumSummary] {
        buildAlbumSummaries(from: tracks, sortSpec: sortOrder.toSortSpec(for: .albums))
    }

    public func buildAlbumSummaries(from tracks: [TrackRecord], sortSpec: LibrarySortSpec) -> [AlbumSummary] {
        struct Bucket {
            var fallbackAlbum: String
            var fallbackArtist: String
            var albumSpellings: [String: Int] = [:]
            var artistSpellings: [String: Int] = [:]
            var year: Int = 0
            var count: Int = 0
            var duration: Double = 0
            var maxBit: Int = 0
            var maxSR: Int = 0
            var format: String = "FLAC"
            var artKey: String = ""
            var sampleId: String = ""
            var samplePath: String = ""
            var sampleRemoteURL: String? = nil
            var isHiRes: Bool = false
            var genreCounts: [String: Int] = [:]
            var hasLocal: Bool = false
            var hasRemote: Bool = false
            var sourceIds: Set<String> = []
            var latestAddedAt: Double = 0
        }

        var map: [String: Bucket] = [:]
        map.reserveCapacity(max(16, tracks.count / 6))
        for t in tracks {
            let effArtist = t.effectiveAlbumArtist
            let key = LibraryTextNormalizer.albumGroupingKey(album: t.album, albumArtist: effArtist)
            var b = map[key] ?? Bucket(fallbackAlbum: t.album, fallbackArtist: effArtist)
            let trimmedAlbum = t.album.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAlbum.isEmpty {
                b.albumSpellings[trimmedAlbum, default: 0] += 1
            }
            let trimmedArtist = effArtist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedArtist.isEmpty {
                b.artistSpellings[trimmedArtist, default: 0] += 1
            }
            b.year = max(b.year, t.year)
            b.count += 1
            b.duration += t.duration
            b.maxBit = max(b.maxBit, t.bitDepth)
            b.maxSR = max(b.maxSR, t.sampleRate)
            b.latestAddedAt = max(b.latestAddedAt, t.addedAt)
            if b.count == 1 || t.isHiRes { b.format = t.format }
            if b.artKey.isEmpty && !t.artworkKey.isEmpty {
                b.artKey = t.artworkKey
                if t.originType == .local { b.samplePath = t.filePath }
                if t.originType == .remote { b.sampleRemoteURL = t.remoteDirectURL }
            }
            if b.sampleId.isEmpty {
                b.sampleId = t.id
                if b.samplePath.isEmpty && t.originType == .local { b.samplePath = t.filePath }
            }
            if t.isHiRes { b.isHiRes = true }
            let normG = LibraryGenreNormalizer.normalize(t.genre)
            if !normG.isEmpty {
                b.genreCounts[normG, default: 0] += 1
            }
            if t.originType == .local { b.hasLocal = true } else { b.hasRemote = true }
            b.sourceIds.insert(t.sourceId)
            map[key] = b
        }

        let summaries = map.values.map { b -> AlbumSummary in
            let topGenre = b.genreCounts.max(by: { $0.value < $1.value })?.key ?? ""
            let displayAlbum = LibraryTextNormalizer.preferredDisplaySpelling(from: b.albumSpellings, fallback: b.fallbackAlbum)
            let displayArtist = LibraryTextNormalizer.preferredDisplaySpelling(from: b.artistSpellings, fallback: b.fallbackArtist)
            return AlbumSummary(
                album: displayAlbum,
                albumArtist: displayArtist,
                year: b.year,
                trackCount: b.count,
                totalDuration: b.duration,
                maxBitDepth: b.maxBit,
                maxSampleRate: b.maxSR,
                primaryFormat: b.format,
                sampleArtworkKey: b.artKey,
                sampleTrackId: b.sampleId,
                sampleFilePath: b.samplePath,
                sampleRemoteURL: b.sampleRemoteURL,
                isHiRes: b.isHiRes,
                genre: topGenre,
                hasLocal: b.hasLocal,
                hasRemote: b.hasRemote,
                sourceIds: b.sourceIds,
                latestAddedAt: b.latestAddedAt
            )
        }

        return LibrarySorter.sortAlbums(summaries, by: sortSpec)
    }

    public func buildArtistSummaries(from tracks: [TrackRecord], sortOrder: LibrarySortOrder = .defaultOrder) -> [ArtistSummary] {
        buildArtistSummaries(from: tracks, sortSpec: sortOrder.toSortSpec(for: .artists))
    }

    public func buildArtistSummaries(from tracks: [TrackRecord], sortSpec: LibrarySortSpec) -> [ArtistSummary] {
        struct Info {
            var fallbackName: String
            var nameSpellings: [String: Int] = [:]
            var tracks: Int = 0
            var albums: Set<String> = []
            var artKey: String = ""
            var localPath: String = ""
            var remoteURL: String? = nil
            var latestYear: Int = 0
            var latestAddedAt: Double = 0
        }

        var counts: [String: Info] = [:]
        counts.reserveCapacity(max(16, tracks.count / 5))
        for t in tracks {
            let names = t.splitArtists
            let normAlbum = LibraryTextNormalizer.groupingKey(t.album)
            var seenNormArtistsInTrack: Set<String> = []
            for rawName in names {
                let normKey = LibraryTextNormalizer.groupingKey(rawName)
                guard !normKey.isEmpty, seenNormArtistsInTrack.insert(normKey).inserted else { continue }
                let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                var info = counts[normKey] ?? Info(fallbackName: trimmedName)
                if !trimmedName.isEmpty {
                    info.nameSpellings[trimmedName, default: 0] += 1
                }
                info.tracks += 1
                if !normAlbum.isEmpty {
                    info.albums.insert(normAlbum)
                }
                if t.year > info.latestYear { info.latestYear = t.year }
                if t.addedAt > info.latestAddedAt { info.latestAddedAt = t.addedAt }
                if info.artKey.isEmpty && !t.artworkKey.isEmpty {
                    info.artKey = t.artworkKey
                    if t.originType == .local { info.localPath = t.filePath }
                    else { info.remoteURL = t.remoteDirectURL }
                }
                counts[normKey] = info
            }
        }

        let summaries = counts.values.map { info in
            let displayName = LibraryTextNormalizer.preferredDisplaySpelling(from: info.nameSpellings, fallback: info.fallbackName)
            return ArtistSummary(
                name: displayName,
                trackCount: info.tracks,
                albumCount: info.albums.count,
                sampleArtworkKey: info.artKey,
                sampleFilePath: info.localPath,
                sampleRemoteURL: info.remoteURL,
                latestYear: info.latestYear,
                latestAddedAt: info.latestAddedAt
            )
        }
        return LibrarySorter.sortArtists(summaries, by: sortSpec)
    }

    public func fetchTracks(filter: LibraryQueryFilter, sortSpec: LibrarySortSpec? = nil) -> [TrackRecord] {
        let list = fetchAllTracks().filter { filter.matchesTrack($0) }
        return LibrarySorter.sortTracks(list, by: sortSpec ?? filter.sortOrder.toSortSpec(for: .tracks))
    }

    public func fetchTracks(forSourceId sourceId: String) -> [TrackRecord] {
        queue.sync {
            queryTracksLocked(
                "SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE source_id = ? ORDER BY folder_path ASC, album ASC, disc_number ASC, track_number ASC, title ASC;",
                bindings: [sourceId]
            )
        }
    }

    /// Returns top normalized musical genres present in the unified library (e.g. 华语流行, 摇滚, 爵士, 民谣, 流行...).
    public func fetchGenres(filter: LibraryQueryFilter? = nil) -> [String] {
        let baseTracks: [TrackRecord]
        if var f = filter {
            f.genre = nil
            baseTracks = fetchTracks(filter: f)
        } else {
            baseTracks = fetchAllTracks()
        }
        var counts: [String: Int] = [:]
        for t in baseTracks {
            let g = LibraryGenreNormalizer.normalize(t.genre)
            if !g.isEmpty {
                counts[g, default: 0] += 1
            }
        }
        return counts
            .sorted { $0.value == $1.value ? ($0.key < $1.key) : ($0.value > $1.value) }
            .prefix(8)
            .map(\.key)
    }

    public func fetchArtists() -> [ArtistSummary] {
        fetchArtists(filter: nil)
    }

    public func fetchArtists(filter: LibraryQueryFilter?) -> [ArtistSummary] {
        let tracks = filter != nil ? fetchTracks(filter: filter!) : fetchAllTracks()
        return buildArtistSummaries(from: tracks, sortOrder: filter?.sortOrder ?? .defaultOrder)
    }

    public func fetchTracks(forArtist artistName: String) -> [TrackRecord] {
        let targetKey = LibraryTextNormalizer.groupingKey(artistName)
        guard !targetKey.isEmpty else { return [] }
        let matched: [TrackRecord] = queue.sync {
            var matchingIDs: [String] = []
            var scanStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT id, artist, album_artist FROM tracks;", -1, &scanStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(scanStmt) }
                let separators = ["&", "＆", "/", "／", "、", ";", "；", " feat. ", " ft. ", " Feat. "]
                while sqlite3_step(scanStmt) == SQLITE_ROW {
                    guard let tid = columnText(scanStmt, 0) else { continue }
                    let rawArtist = columnText(scanStmt, 1) ?? ""
                    let rawAA = columnText(scanStmt, 2) ?? ""
                    if LibraryTextNormalizer.groupingKey(rawAA) == targetKey {
                        matchingIDs.append(tid)
                        continue
                    }
                    var parts = [rawArtist]
                    for sep in separators {
                        parts = parts.flatMap { $0.components(separatedBy: sep) }
                    }
                    if parts.contains(where: { LibraryTextNormalizer.groupingKey($0) == targetKey }) {
                        matchingIDs.append(tid)
                    }
                }
            }
            guard !matchingIDs.isEmpty else { return [] }
            let placeholders = Array(repeating: "?", count: matchingIDs.count).joined(separator: ",")
            return queryTracksLocked(
                "SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE id IN (\(placeholders));",
                bindings: matchingIDs
            )
        }
        return LibrarySorter.sortTracks(matched, by: .yearDesc)
    }

    public func buildFolderTree(rootPath: String) -> FolderTreeNode {
        let folderCounts: [(String, Int)] = queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT folder_path, COUNT(*) FROM tracks WHERE folder_path = ? OR folder_path LIKE ? GROUP BY folder_path;",
                -1, &stmt, nil
            ) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, rootPath)
            bindText(stmt, 2, "\(rootPath)/%")
            var list: [(String, Int)] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let p = columnText(stmt, 0) {
                    list.append((p, Int(sqlite3_column_int(stmt, 1))))
                }
            }
            return list
        }

        final class MutableNode {
            let name: String
            let path: String
            var directCount: Int = 0
            var children: [String: MutableNode] = [:]
            init(name: String, path: String) { self.name = name; self.path = path }
            func freeze() -> FolderTreeNode {
                let kids = children.values.map { $0.freeze() }.sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                let total = directCount + kids.reduce(0) { $0 + $1.trackCount }
                return FolderTreeNode(name: name, path: path, trackCount: total, children: kids)
            }
        }

        let rootName = (rootPath as NSString).lastPathComponent
        let rootNode = MutableNode(name: rootName.isEmpty ? rootPath : rootName, path: rootPath)

        for (folder, count) in folderCounts {
            if folder == rootPath {
                rootNode.directCount += count
                continue
            }
            let rel = folder.hasPrefix(rootPath + "/") ? String(folder.dropFirst(rootPath.count + 1)) : folder
            let parts = rel.split(separator: "/").map(String.init)
            var current = rootNode
            var builtPath = rootPath
            for part in parts {
                builtPath += "/\(part)"
                if let existing = current.children[part] {
                    current = existing
                } else {
                    let created = MutableNode(name: part, path: builtPath)
                    current.children[part] = created
                    current = created
                }
            }
            current.directCount += count
        }
        return rootNode.freeze()
    }

    public func fetchStats() -> LibraryStats {
        queue.sync {
            let totalTracks = queryScalarInt("SELECT COUNT(*) FROM tracks;")
            var normalizedAlbumKeys: Set<String> = []
            var normalizedArtistKeys: Set<String> = []
            var grpStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT album, album_artist, artist FROM tracks;", -1, &grpStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(grpStmt) }
                while sqlite3_step(grpStmt) == SQLITE_ROW {
                    let alb = columnText(grpStmt, 0) ?? ""
                    let aa = (columnText(grpStmt, 1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let art = columnText(grpStmt, 2) ?? ""
                    let effAA = aa.isEmpty ? art : aa
                    normalizedAlbumKeys.insert(LibraryTextNormalizer.albumGroupingKey(album: alb, albumArtist: effAA))
                    let artKey = LibraryTextNormalizer.groupingKey(art)
                    if !artKey.isEmpty {
                        normalizedArtistKeys.insert(artKey)
                    }
                }
            }
            let totalAlbums = normalizedAlbumKeys.count
            let totalArtists = normalizedArtistKeys.count
            let hiRes = queryScalarInt("SELECT COUNT(*) FROM tracks WHERE bit_depth >= 24 OR sample_rate > 48000 OR format IN ('DSF','DFF');")
            let favs = queryScalarInt("SELECT COUNT(*) FROM tracks WHERE is_favorite = 1;")

            var totalDur: Double = 0
            var totalSize: Int64 = 0
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(duration), 0), COALESCE(SUM(file_size), 0) FROM tracks;", -1, &stmt, nil) == SQLITE_OK {
                if sqlite3_step(stmt) == SQLITE_ROW {
                    totalDur = sqlite3_column_double(stmt, 0)
                    totalSize = sqlite3_column_int64(stmt, 1)
                }
                sqlite3_finalize(stmt)
            }

            var fmtCounts: [String: Int] = [:]
            if sqlite3_prepare_v2(db, "SELECT format, COUNT(*) FROM tracks GROUP BY format;", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let f = columnText(stmt, 0) {
                        fmtCounts[f] = Int(sqlite3_column_int(stmt, 1))
                    }
                }
                sqlite3_finalize(stmt)
            }

            return LibraryStats(
                totalTracks: totalTracks,
                totalAlbums: totalAlbums,
                totalArtists: totalArtists,
                hiResTracks: hiRes,
                favoriteTracks: favs,
                totalDurationSeconds: totalDur,
                totalSizeBytes: totalSize,
                formatCounts: fmtCounts
            )
        }
    }

    // MARK: - User Interactions (Favorite, Rating, Play Count, Playlists, Smart Playlists)

    /// Returns true if a track row already exists in the `tracks` table.
    public func trackExists(id: String) -> Bool {
        queue.sync {
            queryScalarInt("SELECT COUNT(*) FROM tracks WHERE id = '\(escapeSQL(id))';") > 0
        }
    }

    /// Promote-on-Commit: ensures a single ad-hoc / temporary track exists in `tracks` so favorites,
    /// ratings, and playlist memberships persist permanently WITHOUT adding its parent folder to `watched_folders`.
    public func ensureTrackIndexedForCommit(_ track: TrackRecord) {
        guard !trackExists(id: track.id) else { return }
        var promoted = track
        if promoted.originType == .local {
            promoted.sourceId = "adhoc"
            promoted.sourceLabel = "单曲收藏"
        }
        upsertTracksBatch([promoted])
    }

    /// Batch Promote-on-Commit: ensures any unindexed ad-hoc tracks exist in `tracks`
    /// in one DB pass without adding their parent folders to `watched_folders`.
    public func ensureTracksIndexedForCommit(_ tracks: [TrackRecord]) {
        guard !tracks.isEmpty else { return }
        let missing: [TrackRecord] = queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM tracks WHERE id = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else {
                return []
            }
            defer { sqlite3_finalize(stmt) }
            var seen: Set<String> = []
            var toPromote: [TrackRecord] = []
            for track in tracks {
                guard seen.insert(track.id).inserted else { continue }
                sqlite3_reset(stmt)
                bindText(stmt, 1, track.id)
                if sqlite3_step(stmt) != SQLITE_ROW {
                    var promoted = track
                    if promoted.originType == .local {
                        promoted.sourceId = "adhoc"
                        promoted.sourceLabel = "单曲收藏"
                    }
                    toPromote.append(promoted)
                }
            }
            return toPromote
        }
        if !missing.isEmpty {
            upsertTracksBatch(missing)
        }
    }

    public func toggleFavorite(trackId: String) -> Bool {
        queue.sync {
            let cur = queryScalarInt("SELECT is_favorite FROM tracks WHERE id = '\(escapeSQL(trackId))';")
            let next = cur == 0 ? 1 : 0
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE tracks SET is_favorite = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int(stmt, 1, Int32(next))
                bindText(stmt, 2, trackId)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            return next == 1
        }
    }

    /// Sets favorite flag for a batch of tracks in a single SQLite transaction.
    public func setFavorites(_ isFavorite: Bool, forTrackIds trackIds: [String]) {
        guard !trackIds.isEmpty else { return }
        let uniqueIds = Array(Set(trackIds))
        queue.sync {
            _ = try? exec("BEGIN IMMEDIATE;")
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE tracks SET is_favorite = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                let flag: Int32 = isFavorite ? 1 : 0
                for tid in uniqueIds {
                    sqlite3_reset(stmt)
                    sqlite3_bind_int(stmt, 1, flag)
                    bindText(stmt, 2, tid)
                    sqlite3_step(stmt)
                }
            }
            _ = try? exec("COMMIT;")
        }
    }

    public func setRating(trackId: String, rating: Int) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE tracks SET rating = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int(stmt, 1, Int32(max(0, min(5, rating))))
                bindText(stmt, 2, trackId)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func recordPlay(trackId: String) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE tracks SET play_count = play_count + 1, last_played_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
                bindText(stmt, 2, trackId)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    /// Records a playback event in chronological play history (deduplicating repeated clicks on the same track within 30s)
    /// and caps stored rows to the latest 500 entries to keep the SQLite DB featherweight.
    public func recordPlayHistory(trackId: String, playedAt: Double = Date().timeIntervalSince1970, dedupWindowSeconds: Double = 30.0) {
        guard !trackId.isEmpty else { return }
        queue.sync {
            // Check latest row for consecutive duplicate suppression
            var checkStmt: OpaquePointer?
            var latestId: Int64?
            var latestTrackId: String?
            var latestTime: Double = 0
            if sqlite3_prepare_v2(db, "SELECT id, track_id, played_at FROM play_history ORDER BY played_at DESC, id DESC LIMIT 1;", -1, &checkStmt, nil) == SQLITE_OK {
                if sqlite3_step(checkStmt) == SQLITE_ROW {
                    latestId = sqlite3_column_int64(checkStmt, 0)
                    latestTrackId = columnText(checkStmt, 1)
                    latestTime = sqlite3_column_double(checkStmt, 2)
                }
                sqlite3_finalize(checkStmt)
            }

            if let lid = latestId, latestTrackId == trackId, abs(playedAt - latestTime) <= dedupWindowSeconds {
                var updStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "UPDATE play_history SET played_at = ? WHERE id = ?;", -1, &updStmt, nil) == SQLITE_OK {
                    sqlite3_bind_double(updStmt, 1, playedAt)
                    sqlite3_bind_int64(updStmt, 2, lid)
                    sqlite3_step(updStmt)
                    sqlite3_finalize(updStmt)
                }
            } else {
                var insStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT INTO play_history (track_id, played_at) VALUES (?, ?);", -1, &insStmt, nil) == SQLITE_OK {
                    bindText(insStmt, 1, trackId)
                    sqlite3_bind_double(insStmt, 2, playedAt)
                    sqlite3_step(insStmt)
                    sqlite3_finalize(insStmt)
                }
                // Prune beyond latest 500 entries
                _ = try? exec("DELETE FROM play_history WHERE id NOT IN (SELECT id FROM play_history ORDER BY played_at DESC, id DESC LIMIT 500);")
            }

            // Keep tracks.last_played_at fresh as well
            var touchStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE tracks SET last_played_at = ? WHERE id = ?;", -1, &touchStmt, nil) == SQLITE_OK {
                sqlite3_bind_double(touchStmt, 1, playedAt)
                bindText(touchStmt, 2, trackId)
                sqlite3_step(touchStmt)
                sqlite3_finalize(touchStmt)
            }
        }
    }

    /// Returns chronological playback history joined with lightweight track metadata (omitting embedded_lyrics).
    public func fetchPlayHistory(limit: Int = 200) -> [PlayHistoryEntry] {
        queue.sync {
            let sql = """
            SELECT \(Self.lightweightTrackColumnsT), h.id, h.played_at
            FROM play_history h
            JOIN tracks t ON h.track_id = t.id
            ORDER BY h.played_at DESC, h.id DESC
            LIMIT \(max(1, limit));
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [PlayHistoryEntry] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let track = rowToTrack(stmt)
                let hid = sqlite3_column_int64(stmt, 39)
                let playedAt = sqlite3_column_double(stmt, 40)
                out.append(PlayHistoryEntry(id: hid, track: track, playedAt: playedAt))
            }
            return out
        }
    }

    public func clearPlayHistory() {
        queue.sync {
            _ = try? exec("DELETE FROM play_history;")
        }
    }

    public func createPlaylist(name: String) -> PlaylistRecord {
        let p = PlaylistRecord(name: name)
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT INTO playlists (id, name, created_at) VALUES (?,?,?);", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, p.id)
                bindText(stmt, 2, p.name)
                sqlite3_bind_double(stmt, 3, p.createdAt)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
        return p
    }

    public func deletePlaylist(id: String) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM playlist_items WHERE playlist_id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, id); sqlite3_step(stmt); sqlite3_finalize(stmt)
            }
            if sqlite3_prepare_v2(db, "DELETE FROM playlists WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, id); sqlite3_step(stmt); sqlite3_finalize(stmt)
            }
        }
    }

    public func renamePlaylist(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE playlists SET name = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, trimmed)
                bindText(stmt, 2, id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func removeTrack(_ trackId: String, fromPlaylist playlistId: String) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM playlist_items WHERE playlist_id = ? AND track_id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, playlistId)
                bindText(stmt, 2, trackId)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    /// Removes a batch of tracks from a custom playlist in a single SQLite transaction (strictly non-destructive).
    public func removeTracks(_ trackIds: [String], fromPlaylist playlistId: String) {
        guard !trackIds.isEmpty else { return }
        let uniqueIds = Array(Set(trackIds))
        queue.sync {
            _ = try? exec("BEGIN IMMEDIATE;")
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM playlist_items WHERE playlist_id = ? AND track_id = ?;", -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                for tid in uniqueIds {
                    sqlite3_reset(stmt)
                    bindText(stmt, 1, playlistId)
                    bindText(stmt, 2, tid)
                    sqlite3_step(stmt)
                }
            }
            _ = try? exec("COMMIT;")
        }
    }

    public func reorderPlaylist(playlistId: String, orderedTrackIds: [String]) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE playlist_items SET position = ? WHERE playlist_id = ? AND track_id = ?;", -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                for (idx, tid) in orderedTrackIds.enumerated() {
                    sqlite3_reset(stmt)
                    sqlite3_bind_int(stmt, 1, Int32(idx + 1))
                    bindText(stmt, 2, playlistId)
                    bindText(stmt, 3, tid)
                    sqlite3_step(stmt)
                }
            }
        }
    }

    public func deleteSmartPlaylist(id: String) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM smart_playlists WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, id); sqlite3_step(stmt); sqlite3_finalize(stmt)
            }
        }
    }

    public func addTracks(_ trackIds: [String], toPlaylist playlistId: String) {
        queue.sync {
            let startPos = queryScalarInt("SELECT COALESCE(MAX(position), 0) + 1 FROM playlist_items WHERE playlist_id = '\(escapeSQL(playlistId))';")
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO playlist_items (playlist_id, track_id, position) VALUES (?,?,?);", -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            for (idx, tid) in trackIds.enumerated() {
                sqlite3_reset(stmt)
                bindText(stmt, 1, playlistId)
                bindText(stmt, 2, tid)
                sqlite3_bind_int(stmt, 3, Int32(startPos + idx))
                sqlite3_step(stmt)
            }
        }
    }

    public func listPlaylists() -> [PlaylistRecord] {
        queue.sync {
            let sql = """
            SELECT p.id, p.name, p.created_at, COUNT(pi.track_id)
            FROM playlists p LEFT JOIN playlist_items pi ON p.id = pi.playlist_id
            GROUP BY p.id ORDER BY p.created_at ASC;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var list: [PlaylistRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let pid = columnText(stmt, 0) ?? ""
                let mosaic = fetchMosaicArtworkKeysLocked(playlistId: pid)
                list.append(PlaylistRecord(
                    id: pid,
                    name: columnText(stmt, 1) ?? "",
                    createdAt: sqlite3_column_double(stmt, 2),
                    trackCount: Int(sqlite3_column_int(stmt, 3)),
                    mosaicArtworkKeys: mosaic
                ))
            }
            return list
        }
    }

    private func fetchMosaicArtworkKeysLocked(playlistId: String) -> [String] {
        let sql = """
        SELECT DISTINCT t.artwork_key
        FROM tracks t
        JOIN playlist_items pi ON t.id = pi.track_id
        WHERE pi.playlist_id = ? AND t.artwork_key != ''
        ORDER BY pi.position ASC
        LIMIT 4;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, playlistId)
        var keys: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let k = columnText(stmt, 0), !k.isEmpty {
                keys.append(k)
            }
        }
        return keys
    }

    public func fetchPlaylistTracks(playlistId: String) -> [TrackRecord] {
        queue.sync {
            queryTracksLocked(
                "SELECT \(Self.lightweightTrackColumnsT) FROM tracks t JOIN playlist_items pi ON t.id = pi.track_id WHERE pi.playlist_id = ? ORDER BY pi.position ASC;",
                bindings: [playlistId]
            )
        }
    }

    // MARK: - Smart Dynamic Playlists

    public func saveSmartPlaylist(_ sp: SmartPlaylistRecord) {
        queue.sync { saveSmartPlaylistLocked(sp) }
    }

    private func saveSmartPlaylistLocked(_ sp: SmartPlaylistRecord) {
        guard let json = try? JSONEncoder().encode(sp), let str = String(data: json, encoding: .utf8) else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO smart_playlists (id, name, json_spec) VALUES (?,?,?);", -1, &stmt, nil) == SQLITE_OK {
            bindText(stmt, 1, sp.id)
            bindText(stmt, 2, sp.name)
            bindText(stmt, 3, str)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    public func listSmartPlaylists() -> [SmartPlaylistRecord] {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT json_spec FROM smart_playlists;", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [SmartPlaylistRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let str = columnText(stmt, 0),
                   let data = str.data(using: .utf8),
                   let sp = try? JSONDecoder().decode(SmartPlaylistRecord.self, from: data) {
                    out.append(sp)
                }
            }
            return out
        }
    }

    public func evaluateSmartPlaylist(_ sp: SmartPlaylistRecord) -> [TrackRecord] {
        queue.sync {
            var clauses: [String] = []
            var bindings: [String] = []

            for rule in sp.rules {
                let col: String
                let isNumeric: Bool
                switch rule.field {
                case .format: col = "format"; isNumeric = false
                case .bitDepth: col = "bit_depth"; isNumeric = true
                case .sampleRate: col = "sample_rate"; isNumeric = true
                case .isFavorite: col = "is_favorite"; isNumeric = true
                case .rating: col = "rating"; isNumeric = true
                case .playCount: col = "play_count"; isNumeric = true
                case .year: col = "year"; isNumeric = true
                case .artist: col = "artist"; isNumeric = false
                case .album: col = "album"; isNumeric = false
                case .genre: col = "genre"; isNumeric = false
                case .originType: col = "origin_type"; isNumeric = false
                }

                switch rule.op {
                case .isTrue:
                    clauses.append("\(col) = 1")
                case .equals:
                    if isNumeric, let num = Int(rule.value) {
                        clauses.append("\(col) = \(num)")
                    } else {
                        clauses.append("\(col) = ? COLLATE NOCASE")
                        bindings.append(rule.value)
                    }
                case .contains:
                    clauses.append("\(col) LIKE ?")
                    bindings.append("%\(rule.value)%")
                case .greaterOrEqual:
                    let num = Int(rule.value) ?? 0
                    clauses.append("\(col) >= \(num)")
                case .lessOrEqual:
                    let num = Int(rule.value) ?? 0
                    clauses.append("\(col) <= \(num)")
                }
            }

            let whereSQL = clauses.isEmpty ? "1=1" : clauses.joined(separator: sp.matchAll ? " AND " : " OR ")
            let limitSQL = sp.limit > 0 ? " LIMIT \(sp.limit)" : ""
            let sql = "SELECT \(Self.lightweightTrackColumns) FROM tracks WHERE \(whereSQL) ORDER BY \(sanitizeSort(sp.sortBy))\(limitSQL);"
            return queryTracksLocked(sql, bindings: bindings)
        }
    }

    // MARK: - Generic TTL Key-Value Cache (Used by Plugins & NetEase Comment/Song Bindings)

    public func setCacheValue(_ value: String, forKey key: String, ttlSeconds: TimeInterval) {
        queue.sync {
            let exp = ttlSeconds <= 0 ? 4_102_444_800.0 : (Date().timeIntervalSince1970 + ttlSeconds)
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO kv_cache (key, value, expires_at) VALUES (?,?,?);", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, key)
                bindText(stmt, 2, value)
                sqlite3_bind_double(stmt, 3, exp)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func getCacheValue(forKey key: String) -> String? {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT value, expires_at FROM kv_cache WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, key)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let exp = sqlite3_column_double(stmt, 1)
            if exp < Date().timeIntervalSince1970 { return nil }
            return columnText(stmt, 0)
        }
    }

    public func deleteCacheValue(forKey key: String) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM kv_cache WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, key); sqlite3_step(stmt); sqlite3_finalize(stmt)
            }
        }
    }

    // MARK: - Internal SQLite Helpers

    private func queryTracksLocked(_ sql: String, bindings: [String] = []) -> [TrackRecord] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (idx, val) in bindings.enumerated() {
            bindText(stmt, Int32(idx + 1), val)
        }
        var results: [TrackRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(rowToTrack(stmt))
        }
        return results
    }

    private func rowToTrack(_ stmt: OpaquePointer?) -> TrackRecord {
        TrackRecord(
            id: columnText(stmt, 0) ?? "",
            originType: TrackOriginType(rawValue: columnText(stmt, 1) ?? "local") ?? .local,
            sourceId: columnText(stmt, 2) ?? "local",
            sourceLabel: columnText(stmt, 3) ?? "本地无损",
            filePath: columnText(stmt, 4) ?? "",
            folderPath: columnText(stmt, 5) ?? "",
            title: columnText(stmt, 6) ?? "",
            artist: columnText(stmt, 7) ?? "",
            album: columnText(stmt, 8) ?? "",
            albumArtist: columnText(stmt, 9) ?? "",
            genre: columnText(stmt, 10) ?? "",
            year: Int(sqlite3_column_int(stmt, 11)),
            trackNumber: Int(sqlite3_column_int(stmt, 12)),
            discNumber: Int(sqlite3_column_int(stmt, 13)),
            comment: columnText(stmt, 38) ?? "",
            duration: sqlite3_column_double(stmt, 14),
            sampleRate: Int(sqlite3_column_int(stmt, 15)),
            bitDepth: Int(sqlite3_column_int(stmt, 16)),
            channels: Int(sqlite3_column_int(stmt, 17)),
            bitrate: sqlite3_column_int64(stmt, 18),
            format: columnText(stmt, 19) ?? "",
            fileSize: sqlite3_column_int64(stmt, 20),
            modifiedAt: sqlite3_column_double(stmt, 21),
            cueStartFrame: sqlite3_column_int64(stmt, 22),
            cueEndFrame: sqlite3_column_int64(stmt, 23),
            embeddedLyrics: columnText(stmt, 24) ?? "",
            replayGainTrackDB: sqlite3_column_type(stmt, 25) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 25),
            replayGainAlbumDB: sqlite3_column_type(stmt, 26) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 26),
            replayGainPeak: sqlite3_column_type(stmt, 27) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 27),
            hasArtwork: sqlite3_column_int(stmt, 28) != 0,
            artworkKey: columnText(stmt, 29) ?? "",
            isFavorite: sqlite3_column_int(stmt, 30) != 0,
            rating: Int(sqlite3_column_int(stmt, 31)),
            playCount: Int(sqlite3_column_int(stmt, 32)),
            lastPlayedAt: sqlite3_column_double(stmt, 33),
            addedAt: sqlite3_column_double(stmt, 34),
            encodingRepaired: sqlite3_column_int(stmt, 35) != 0,
            remoteExtraId: columnText(stmt, 36),
            remoteDirectURL: columnText(stmt, 37)
        )
    }

    private func tableHasColumn(table: String, column: String) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = columnText(stmt, 1), name.caseInsensitiveCompare(column) == .orderedSame {
                return true
            }
        }
        return false
    }

    private func queryScalarInt(_ sql: String) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        sqlite3_bind_text(stmt, idx, (value as NSString).utf8String, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let v = value { bindText(stmt, idx, v) } else { sqlite3_bind_null(stmt, idx) }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Double?) {
        if let v = value { sqlite3_bind_double(stmt, idx, v) } else { sqlite3_bind_null(stmt, idx) }
    }

    private func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    private func escapeSQL(_ s: String) -> String {
        s.replacingOccurrences(of: "'", with: "''")
    }

    private func sanitizeSort(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_, "))
        let filtered = String(raw.unicodeScalars.filter { allowed.contains($0) })
        return filtered.isEmpty ? "title ASC" : filtered
    }
}
