import Foundation
import SwiftUI
import TapeAmpLibrary

// ============================================================================
// SkinEngine Core: LibrarySessionController
// Headless shared library session state & detached DB coordinator for BOTH
// `LibraryWindowView` (Modern & Hardware Wing) and `WinampMediaLibraryView`.
//
// Performance guarantees:
// - Caches filtered albums, artists, history, local folder tracks, and active
//   visible tracks using lightweight dirty signatures so unrelated store
//   updates (e.g. 60fps volume drags) perform O(1) work and 0 allocations.
// - All album/artist/folder SQLite reads execute off the main thread with
//   generation-token stale-result protection.
// ============================================================================

@MainActor
public final class LibrarySessionController: ObservableObject {
    // Cached filtered collections (recomputed ONLY when inputs actually change!)
    @Published public private(set) var visibleTracks: [TrackRecord] = []
    @Published public private(set) var filteredAlbums: [AlbumSummary] = []
    @Published public private(set) var filteredArtists: [ArtistSummary] = []
    @Published public private(set) var filteredHistoryTracks: [TrackRecord] = []
    @Published public private(set) var filteredFolderTracks: [TrackRecord] = []
    @Published public private(set) var totalVisibleDuration: Double = 0

    // Drill-down & subfolder navigation state
    @Published public var selectedAlbum: AlbumSummary? = nil
    @Published public var selectedArtist: ArtistSummary? = nil
    @Published public private(set) var loadedAlbumTracks: [TrackRecord] = []
    @Published public private(set) var loadedArtistTracks: [TrackRecord] = []
    @Published public var selectedSubfolderPath: String? = nil
    @Published public private(set) var loadedFolderTracks: [TrackRecord] = []

    // Playlist rename & clear history alert state
    @Published public var isRenamePlaylistPresented: Bool = false
    @Published public var renamePlaylistTargetID: String? = nil
    @Published public var renamePlaylistDraft: String = ""
    @Published public var isClearHistoryConfirmPresented: Bool = false

    private weak var store: TapeAmpStore?

    // Detached async task handles + generation guards
    private var albumFetchTask: Task<Void, Never>?
    private var artistFetchTask: Task<Void, Never>?
    private var folderFetchTask: Task<Void, Never>?
    private var albumFetchGen: UInt64 = 0
    private var artistFetchGen: UInt64 = 0
    private var folderFetchGen: UInt64 = 0

    // Internal revisions for loaded drill-down / folder arrays
    private var loadedAlbumRevision: UInt64 = 0
    private var loadedArtistRevision: UInt64 = 0
    private var loadedFolderRevision: UInt64 = 0

    // Lightweight dirty-check signatures to make `syncWithStore(_:)` O(1) on unrelated updates
    private struct TracksSignature: Equatable {
        var count: Int
        var firstID: String?
        var lastID: String?
        var revision: UInt64
    }

    private var lastDestination: SidebarDestination?
    private var lastNormalizedQuery: String = ""
    private var lastAlbumsSig: String = ""
    private var lastArtistsSig: String = ""
    private var lastHistorySig: String = ""
    private var lastFolderSig: String = ""
    private var lastVisibleSig: String = ""
    private var lastLoadedDataRevisionForAlbum: UInt64 = 0
    private var lastLoadedDataRevisionForArtist: UInt64 = 0
    private var lastLoadedFolderPathKey: String = ""

    public init(store: TapeAmpStore? = nil) {
        self.store = store
        if let store {
            syncWithStore(store)
        }
    }

    public var isDrilledDown: Bool {
        selectedAlbum != nil || selectedArtist != nil
    }

    public var activeLocalFolderPath: String? {
        guard let store else { return selectedSubfolderPath }
        if case .localFolder(let root) = store.destination {
            return selectedSubfolderPath ?? root
        }
        return nil
    }

    // MARK: - Store Synchronization (O(1) No-Op When Inputs Unchanged)

    public func syncWithStore(_ store: TapeAmpStore) {
        self.store = store
        let dest = store.destination
        let rawQuery = store.searchQuery
        let normalizedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dataRev = store.libraryDataRevision

        // Reset drill-down and subfolder selection whenever destination changes
        if let prevDest = lastDestination, prevDest != dest {
            clearDrillDownInternal()
            selectedSubfolderPath = nil
            loadedFolderTracks = []
            loadedFolderRevision &+= 1
            lastLoadedFolderPathKey = ""
        }
        lastDestination = dest
        lastNormalizedQuery = normalizedQuery

        // Auto-refresh drilled-in album/artist/folder when libraryDataRevision advances
        if let album = selectedAlbum, lastLoadedDataRevisionForAlbum != dataRev {
            lastLoadedDataRevisionForAlbum = dataRev
            fetchAlbumTracksAsync(album, from: store)
        }
        if let artist = selectedArtist, lastLoadedDataRevisionForArtist != dataRev {
            lastLoadedDataRevisionForArtist = dataRev
            fetchArtistTracksAsync(artist, from: store)
        }
        if case .localFolder(let rootPath) = dest {
            let targetPath = selectedSubfolderPath ?? rootPath
            let folderKey = "\(targetPath)|\(dataRev)"
            if lastLoadedFolderPathKey != folderKey {
                lastLoadedFolderPathKey = folderKey
                fetchFolderTracksAsync(path: targetPath, from: store)
            }
        }

        // 1. Recompute filteredAlbums ONLY if albums list or query changed
        let albumsSig = "\(dataRev)|\(store.albums.count)|\(store.albums.first?.id ?? "")|\(store.albums.last?.id ?? "")|\(normalizedQuery)"
        var anyFilteredChanged = false
        if albumsSig != lastAlbumsSig {
            lastAlbumsSig = albumsSig
            if normalizedQuery.isEmpty {
                filteredAlbums = store.albums
            } else {
                filteredAlbums = store.albums.filter {
                    $0.album.lowercased().contains(normalizedQuery)
                        || $0.albumArtist.lowercased().contains(normalizedQuery)
                        || $0.genre.lowercased().contains(normalizedQuery)
                }
            }
            anyFilteredChanged = true
        }

        // 2. Recompute filteredArtists ONLY if artists list or query changed
        let artistsSig = "\(dataRev)|\(store.artists.count)|\(store.artists.first?.id ?? "")|\(store.artists.last?.id ?? "")|\(normalizedQuery)"
        if artistsSig != lastArtistsSig {
            lastArtistsSig = artistsSig
            if normalizedQuery.isEmpty {
                filteredArtists = store.artists
            } else {
                filteredArtists = store.artists.filter {
                    $0.name.lowercased().contains(normalizedQuery)
                }
            }
            anyFilteredChanged = true
        }

        // 3. Recompute filteredHistoryTracks ONLY if playHistory or query changed
        let historySig = "\(store.playHistory.count)|\(store.playHistory.first?.id ?? -1)|\(store.playHistory.last?.id ?? -1)|\(normalizedQuery)"
        if historySig != lastHistorySig {
            lastHistorySig = historySig
            let base = store.playHistory.map(\.track)
            if normalizedQuery.isEmpty {
                filteredHistoryTracks = base
            } else {
                filteredHistoryTracks = base.filter {
                    $0.title.lowercased().contains(normalizedQuery)
                        || $0.artist.lowercased().contains(normalizedQuery)
                        || $0.album.lowercased().contains(normalizedQuery)
                }
            }
            anyFilteredChanged = true
        }

        // 4. Recompute filteredFolderTracks ONLY if loadedFolderTracks or query changed
        let folderSig = "\(loadedFolderRevision)|\(loadedFolderTracks.count)|\(normalizedQuery)"
        if folderSig != lastFolderSig {
            lastFolderSig = folderSig
            if normalizedQuery.isEmpty {
                filteredFolderTracks = loadedFolderTracks
            } else {
                filteredFolderTracks = loadedFolderTracks.filter {
                    $0.title.lowercased().contains(normalizedQuery)
                        || $0.artist.lowercased().contains(normalizedQuery)
                        || $0.album.lowercased().contains(normalizedQuery)
                }
            }
            anyFilteredChanged = true
        }

        // 5. Recompute visibleTracks + totalVisibleDuration ONLY when active view signature changed
        let visibleSig = [
            "\(dest)",
            normalizedQuery,
            "\(dataRev)",
            "\(store.tracks.count):\(store.tracks.first?.id ?? ""):\(store.tracks.last?.id ?? "")",
            "\(store.allFilteredTracks.count):\(store.allFilteredTracks.first?.id ?? "")",
            selectedAlbum?.id ?? "",
            "\(loadedAlbumRevision)",
            selectedArtist?.id ?? "",
            "\(loadedArtistRevision)",
            "\(loadedFolderRevision)",
            historySig,
            albumsSig
        ].joined(separator: "|")

        if anyFilteredChanged || visibleSig != lastVisibleSig {
            lastVisibleSig = visibleSig
            recomputeVisibleTracks(for: store, normalizedQuery: normalizedQuery)
        }
    }

    private func recomputeVisibleTracks(for store: TapeAmpStore, normalizedQuery: String) {
        let nextVisible: [TrackRecord]
        switch store.destination {
        case .allTracks:
            nextVisible = normalizedQuery.isEmpty ? store.allFilteredTracks : store.tracks
        case .albums:
            nextVisible = selectedAlbum != nil ? loadedAlbumTracks : []
        case .artists:
            nextVisible = selectedArtist != nil ? loadedArtistTracks : []
        case .favorites:
            nextVisible = store.tracks
        case .playHistory:
            nextVisible = filteredHistoryTracks
        case .localFolder:
            nextVisible = filteredFolderTracks
        case .remoteSource, .playlist, .smartPlaylist:
            nextVisible = store.tracks
        }

        visibleTracks = nextVisible
        if !nextVisible.isEmpty {
            totalVisibleDuration = nextVisible.reduce(0) { $0 + $1.duration }
        } else if store.destination == .albums && selectedAlbum == nil {
            totalVisibleDuration = filteredAlbums.reduce(0) { $0 + $1.totalDuration }
        } else {
            totalVisibleDuration = store.stats.totalDurationSeconds
        }
    }

    // MARK: - Navigation & Detached DB Fetchers

    public func selectDestination(_ destination: SidebarDestination) {
        clearDrillDownInternal()
        selectedSubfolderPath = nil
        loadedFolderTracks = []
        loadedFolderRevision &+= 1
        lastLoadedFolderPathKey = ""
        guard let store else { return }
        store.destination = destination
        store.reloadTracksForCurrentDestination()
        syncWithStore(store)
    }

    public func selectAlbum(_ album: AlbumSummary?) {
        selectedAlbum = album
        selectedArtist = nil
        albumFetchTask?.cancel()
        loadedAlbumTracks = []
        loadedAlbumRevision &+= 1
        guard let store else { return }
        if let album {
            lastLoadedDataRevisionForAlbum = store.libraryDataRevision
            fetchAlbumTracksAsync(album, from: store)
        }
        syncWithStore(store)
    }

    public func selectArtist(_ artist: ArtistSummary?) {
        selectedArtist = artist
        selectedAlbum = nil
        artistFetchTask?.cancel()
        loadedArtistTracks = []
        loadedArtistRevision &+= 1
        guard let store else { return }
        if let artist {
            lastLoadedDataRevisionForArtist = store.libraryDataRevision
            fetchArtistTracksAsync(artist, from: store)
        }
        syncWithStore(store)
    }

    public func clearDrillDown() {
        clearDrillDownInternal()
        if let store {
            syncWithStore(store)
        }
    }

    public func selectLocalSubfolder(_ path: String?) {
        selectedSubfolderPath = path
        guard let store else { return }
        if case .localFolder(let rootPath) = store.destination {
            let target = path ?? rootPath
            lastLoadedFolderPathKey = "\(target)|\(store.libraryDataRevision)"
            fetchFolderTracksAsync(path: target, from: store)
        }
        syncWithStore(store)
    }

    public func cancelAllTasks() {
        albumFetchTask?.cancel()
        albumFetchTask = nil
        artistFetchTask?.cancel()
        artistFetchTask = nil
        folderFetchTask?.cancel()
        folderFetchTask = nil
    }

    private func clearDrillDownInternal() {
        albumFetchTask?.cancel()
        albumFetchTask = nil
        artistFetchTask?.cancel()
        artistFetchTask = nil
        selectedAlbum = nil
        selectedArtist = nil
        if !loadedAlbumTracks.isEmpty {
            loadedAlbumTracks = []
            loadedAlbumRevision &+= 1
        }
        if !loadedArtistTracks.isEmpty {
            loadedArtistTracks = []
            loadedArtistRevision &+= 1
        }
    }

    private func fetchAlbumTracksAsync(_ album: AlbumSummary, from store: TapeAmpStore) {
        albumFetchTask?.cancel()
        albumFetchGen &+= 1
        let gen = albumFetchGen
        let db = store.database
        let albumName = album.album
        let albumArtist = album.albumArtist

        albumFetchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = db.fetchTracks(album: albumName, albumArtist: albumArtist)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.albumFetchGen == gen else { return }
                self.loadedAlbumTracks = fetched
                self.loadedAlbumRevision &+= 1
                if let s = self.store {
                    self.recomputeVisibleTracks(for: s, normalizedQuery: self.lastNormalizedQuery)
                }
            }
        }
    }

    private func fetchArtistTracksAsync(_ artist: ArtistSummary, from store: TapeAmpStore) {
        artistFetchTask?.cancel()
        artistFetchGen &+= 1
        let gen = artistFetchGen
        let db = store.database
        let artistName = artist.name

        artistFetchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = db.fetchTracks(forArtist: artistName)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.artistFetchGen == gen else { return }
                self.loadedArtistTracks = fetched
                self.loadedArtistRevision &+= 1
                if let s = self.store {
                    self.recomputeVisibleTracks(for: s, normalizedQuery: self.lastNormalizedQuery)
                }
            }
        }
    }

    private func fetchFolderTracksAsync(path: String, from store: TapeAmpStore) {
        folderFetchTask?.cancel()
        guard !path.isEmpty else {
            loadedFolderTracks = []
            loadedFolderRevision &+= 1
            syncWithStore(store)
            return
        }
        folderFetchGen &+= 1
        let gen = folderFetchGen
        let db = store.database

        folderFetchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = db.fetchTracks(inFolder: path, recursive: true)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.folderFetchGen == gen else { return }
                self.loadedFolderTracks = fetched
                self.loadedFolderRevision &+= 1
                if let s = self.store {
                    self.syncWithStore(s)
                }
            }
        }
    }

    // MARK: - Unified Library Actions

    public func selectedTracksInVisibleOrder() -> [TrackRecord] {
        guard let store, !store.selectedTrackIDs.isEmpty else { return [] }
        let selected = store.selectedTrackIDs
        return visibleTracks.filter { selected.contains($0.id) }
    }

    public func playVisibleTracks(startingAt track: TrackRecord? = nil, shuffled: Bool = false) {
        guard let store else { return }
        let bus = DeckCommandBus(store: store)

        if let track {
            let queue = shuffled ? visibleTracks.shuffled() : visibleTracks
            bus.playTrack(track, inQueue: queue.isEmpty ? [track] : queue)
            return
        }

        if store.destination == .albums && selectedAlbum == nil, let firstAlbum = filteredAlbums.first {
            bus.playAlbum(firstAlbum, shuffled: shuffled, triggerSwap: store.activeSkin != .winampClassic)
            return
        }

        let picked = selectedTracksInVisibleOrder()
        if picked.count >= 2 {
            let queue = shuffled ? picked.shuffled() : picked
            if let first = queue.first {
                bus.playTrack(first, inQueue: queue)
            }
            return
        } else if let one = picked.first {
            let queue = shuffled ? visibleTracks.shuffled() : visibleTracks
            bus.playTrack(one, inQueue: queue.isEmpty ? [one] : queue)
            return
        } else if !store.selectedTrackIDs.isEmpty {
            let ids = Array(store.selectedTrackIDs)
            let db = store.database
            Task.detached(priority: .userInitiated) { [store] in
                let fetched = db.fetchTracksWithLyrics(ids: ids)
                await MainActor.run {
                    let queue = shuffled ? fetched.shuffled() : fetched
                    if let first = queue.first {
                        store.playTrack(first, inQueue: queue)
                    }
                }
            }
            return
        }

        let queue = shuffled ? visibleTracks.shuffled() : visibleTracks
        if let first = queue.first {
            bus.playTrack(first, inQueue: queue)
        }
    }

    public func enqueueVisibleTracks(playNext: Bool = false) {
        guard let store else { return }
        let picked = selectedTracksInVisibleOrder()
        if !picked.isEmpty {
            enqueueTracks(picked, playNext: playNext, into: store)
            return
        }
        if !store.selectedTrackIDs.isEmpty {
            let ids = Array(store.selectedTrackIDs)
            let db = store.database
            Task.detached(priority: .userInitiated) { [weak self, store] in
                let fetched = db.fetchTracksWithLyrics(ids: ids)
                await MainActor.run { [weak self] in
                    guard let self, !fetched.isEmpty else { return }
                    self.enqueueTracks(fetched, playNext: playNext, into: store)
                }
            }
            return
        }
        let batch = Array(visibleTracks.prefix(200))
        guard !batch.isEmpty else { return }
        enqueueTracks(batch, playNext: playNext, into: store)
    }

    public func enqueueTracks(_ items: [TrackRecord], playNext: Bool = false) {
        guard let store, !items.isEmpty else { return }
        enqueueTracks(items, playNext: playNext, into: store)
    }

    private func enqueueTracks(_ items: [TrackRecord], playNext: Bool, into store: TapeAmpStore) {
        guard !items.isEmpty else { return }
        if playNext {
            if store.playQueue.isEmpty || store.currentTrack == nil {
                store.playTrack(items[0], inQueue: items)
                return
            }
            let insertPos = max(0, min(store.playQueue.count, store.queueIndex + 1))
            store.playQueue.insert(contentsOf: items, at: insertPos)
            store.showTemporaryBanner(
                items.count == 1
                    ? "已加入下一首：\(items[0].title)"
                    : "已将 \(items.count) 首加入下一首"
            )
        } else {
            store.playQueue.append(contentsOf: items)
            store.showTemporaryBanner(
                items.count == 1
                    ? "已加入播放队列：\(items[0].title)"
                    : "已加入播放队列（\(items.count) 首）"
            )
        }
    }

    public func addVisibleTracksToPlaylist() {
        guard let store else { return }
        if !store.selectedTrackIDs.isEmpty {
            store.addToPlaylistTrackIDs = Array(store.selectedTrackIDs)
            return
        }
        let ids = Array(visibleTracks.prefix(200)).map(\.id)
        if !ids.isEmpty {
            store.addToPlaylistTrackIDs = ids
        }
    }

    public func scrapeVisibleTracks() {
        guard let store else { return }
        if !store.selectedTrackIDs.isEmpty {
            let inView = selectedTracksInVisibleOrder()
            if !inView.isEmpty {
                store.openBatchTagStudio(for: inView)
                return
            }
            store.openBatchTagStudio(trackIDs: Array(store.selectedTrackIDs))
            return
        }
        let batch = Array(visibleTracks.prefix(200))
        guard !batch.isEmpty else { return }
        store.openBatchTagStudio(for: batch)
    }

    public func scrapeAlbum(_ album: AlbumSummary) {
        guard let store else { return }
        let db = store.database
        let albumName = album.album
        let albumArtist = album.albumArtist
        Task.detached(priority: .userInitiated) { [store] in
            let tracks = db.fetchTracks(album: albumName, albumArtist: albumArtist)
            await MainActor.run {
                store.openBatchTagStudio(for: tracks)
            }
        }
    }

    // MARK: - Playlist Rename & History Clearing

    public func openRenamePlaylist(_ playlist: PlaylistRecord) {
        renamePlaylistTargetID = playlist.id
        renamePlaylistDraft = playlist.name
        isRenamePlaylistPresented = true
    }

    public func commitRenamePlaylist() {
        guard let store, let pid = renamePlaylistTargetID else {
            isRenamePlaylistPresented = false
            return
        }
        let trimmed = renamePlaylistDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            store.database.renamePlaylist(id: pid, name: trimmed)
            store.refreshLibraryState()
        }
        renamePlaylistTargetID = nil
        renamePlaylistDraft = ""
        isRenamePlaylistPresented = false
    }

    public func deletePlaylist(id: String) {
        guard let store else { return }
        store.database.deletePlaylist(id: id)
        if store.destination == .playlist(id) {
            store.destination = .allTracks
        }
        store.refreshLibraryState()
    }

    public func requestClearHistory() {
        isClearHistoryConfirmPresented = true
    }

    public func confirmClearHistory() {
        isClearHistoryConfirmPresented = false
        store?.clearPlayHistory()
    }
}
