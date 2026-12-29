import Foundation
import SwiftUI
import TapeAmpLibrary
import TapeAmpSources

// ============================================================================
// SkinEngine Core: LibrarySessionController
// Headless shared library session state, global Back/Forward navigation stack,
// and detached DB coordinator for BOTH `LibraryWindowView` (Modern & Hardware
// Wing) and `WinampMediaLibraryView`.
//
// Performance guarantees:
// - Caches filtered albums, artists, history, local folder tracks, active
//   visible tracks, and A–Z alphabet section indices using dirty signatures
//   including `appliedSortOrder` & `librarySortRevision` so unrelated updates
//   (e.g. 60fps volume drags) perform O(1) work and 0 allocations.
// - Separate `renderGeneration` tokens increment ONLY on sort/filter/query/
//   destination changes (never on favorite toggle or row selection), bypassing
//   SwiftUI macOS LazyVStack/LazyVGrid O(N²) diff stalls (< 10 ms re-sort).
// - All album/artist/folder SQLite reads execute off the main thread with
//   generation-token stale-result protection.
// ============================================================================

public struct RemoteBrowseState: Equatable, Sendable {
    public var currentPath: String
    public var pathHistory: [String]

    public init(currentPath: String, pathHistory: [String] = []) {
        self.currentPath = currentPath
        self.pathHistory = pathHistory
    }
}

public struct LibrarySessionSyncKey: Equatable {
    public let destination: SidebarDestination
    public let searchQuery: String
    public let libraryDataRevision: UInt64
    public let librarySortRevision: UInt64
    public let destinationTracksRevision: UInt64
    public let sortPreferences: PerViewLibrarySortPreferences
    public let tracksCount: Int
    public let firstTrackID: String?
    public let lastTrackID: String?
    public let allFilteredCount: Int
    public let firstAllFilteredID: String?
    public let lastAllFilteredID: String?
    public let albumsCount: Int
    public let firstAlbumID: String?
    public let lastAlbumID: String?
    public let artistsCount: Int
    public let firstArtistID: String?
    public let lastArtistID: String?
    public let historyCount: Int
    public let firstHistoryID: Int64?
    public let lastHistoryID: Int64?
    public let totalDurationSeconds: Double

    @MainActor
    public init(store: TapeAmpStore) {
        self.destination = store.destination
        self.searchQuery = store.searchQuery
        self.libraryDataRevision = store.libraryDataRevision
        self.librarySortRevision = store.librarySortRevision
        self.destinationTracksRevision = store.destinationTracksRevision
        self.sortPreferences = store.appliedSortPreferences
        self.tracksCount = store.tracks.count
        self.firstTrackID = store.tracks.first?.id
        self.lastTrackID = store.tracks.last?.id
        self.allFilteredCount = store.allFilteredTracks.count
        self.firstAllFilteredID = store.allFilteredTracks.first?.id
        self.lastAllFilteredID = store.allFilteredTracks.last?.id
        self.albumsCount = store.albums.count
        self.firstAlbumID = store.albums.first?.id
        self.lastAlbumID = store.albums.last?.id
        self.artistsCount = store.artists.count
        self.firstArtistID = store.artists.first?.id
        self.lastArtistID = store.artists.last?.id
        self.historyCount = store.playHistory.count
        self.firstHistoryID = store.playHistory.first?.id
        self.lastHistoryID = store.playHistory.last?.id
        self.totalDurationSeconds = store.stats.totalDurationSeconds
    }
}

public struct LibraryNavRoute: Equatable, Sendable {
    public var destination: SidebarDestination
    public var selectedAlbum: AlbumSummary?
    public var selectedArtist: ArtistSummary?
    public var artistTab: ArtistDetailTab
    public var selectedArtistAlbum: AlbumSummary?
    public var selectedSubfolderPath: String?
    public var selectedRemotePath: String?
    public var remotePathHistory: [String]

    public init(
        destination: SidebarDestination,
        selectedAlbum: AlbumSummary? = nil,
        selectedArtist: ArtistSummary? = nil,
        artistTab: ArtistDetailTab = .tracks,
        selectedArtistAlbum: AlbumSummary? = nil,
        selectedSubfolderPath: String? = nil,
        selectedRemotePath: String? = nil,
        remotePathHistory: [String] = []
    ) {
        self.destination = destination
        self.selectedAlbum = selectedAlbum
        self.selectedArtist = selectedArtist
        self.artistTab = artistTab
        self.selectedArtistAlbum = selectedArtistAlbum
        self.selectedSubfolderPath = selectedSubfolderPath
        self.selectedRemotePath = selectedRemotePath
        self.remotePathHistory = remotePathHistory
    }
}

@MainActor
public final class LibrarySessionController: ObservableObject {
    // Cached filtered collections (recomputed ONLY when inputs actually change!)
    @Published public private(set) var visibleTracks: [TrackRecord] = []
    @Published public private(set) var filteredAlbums: [AlbumSummary] = []
    @Published public private(set) var filteredArtists: [ArtistSummary] = []
    @Published public private(set) var filteredHistoryTracks: [TrackRecord] = []
    @Published public private(set) var filteredFolderTracks: [TrackRecord] = []
    @Published public private(set) var totalVisibleDuration: Double = 0

    // Cached A–Z alphabet section indices (recomputed ONLY when sorted data changes!)
    @Published public private(set) var trackAlphabetIndex: LibraryAlphabetIndex<TrackRecord> = .empty
    @Published public private(set) var albumAlphabetIndex: LibraryAlphabetIndex<AlbumSummary> = .empty
    @Published public private(set) var artistAlphabetIndex: LibraryAlphabetIndex<ArtistSummary> = .empty

    // Render generation tokens: bump ONLY on sort/filter/query/destination changes to bypass O(N²) SwiftUI diffing
    @Published public private(set) var trackListRenderGeneration: UInt64 = 0
    @Published public private(set) var albumListRenderGeneration: UInt64 = 0
    @Published public private(set) var artistListRenderGeneration: UInt64 = 0
    @Published public private(set) var artistAlbumRenderGeneration: UInt64 = 0
    @Published public private(set) var artistTrackRenderGeneration: UInt64 = 0

    // Global Back/Forward (`< >`) navigation history state
    @Published public private(set) var canGoBack: Bool = false
    @Published public private(set) var canGoForward: Bool = false
    private var navHistory = NavigationHistoryStack<LibraryNavRoute>(maxEntries: 50)
    private var isApplyingHistoryRoute: Bool = false

    // Drill-down, Full-Width Artist Index -> Artist Profile (`歌曲 | 专辑` + independent Album Detail) & subfolder navigation state
    @Published public var selectedAlbum: AlbumSummary? = nil
    @Published public var selectedArtist: ArtistSummary? = nil
    @Published public var selectedArtistTab: ArtistDetailTab = .tracks
    @Published public var selectedArtistAlbum: AlbumSummary? = nil
    @Published public private(set) var lastVisitedAlbumID: String? = nil
    @Published public private(set) var lastVisitedArtistID: String? = nil

    // Non-published scroll-anchor store: mutating scroll offsets during scrolling NEVER triggers SwiftUI view updates (0 Hz overhead).
    private var scrollAnchorStore = LibraryScrollAnchorStore(maxEntries: 64)
    @Published public var artistIndexLayoutMode: ArtistIndexLayoutMode = {
        let raw = UserDefaults.standard.string(forKey: "com.tapeamp.artistIndexLayoutMode")
        return raw.flatMap(ArtistIndexLayoutMode.init(rawValue:)) ?? .grid
    }() {
        didSet {
            UserDefaults.standard.set(artistIndexLayoutMode.rawValue, forKey: "com.tapeamp.artistIndexLayoutMode")
        }
    }
    @Published public var artistAlbumLayoutMode: ArtistAlbumLayoutMode = {
        let raw = UserDefaults.standard.string(forKey: "com.tapeamp.artistAlbumLayoutMode")
        return raw.flatMap(ArtistAlbumLayoutMode.init(rawValue:)) ?? .grid
    }() {
        didSet {
            UserDefaults.standard.set(artistAlbumLayoutMode.rawValue, forKey: "com.tapeamp.artistAlbumLayoutMode")
        }
    }
    @Published public private(set) var loadedAlbumTracks: [TrackRecord] = []
    @Published public private(set) var loadedArtistTracks: [TrackRecord] = []
    @Published public private(set) var loadedArtistAlbums: [AlbumSummary] = []
    @Published public private(set) var loadedArtistTotalDuration: Double = 0
    @Published public private(set) var loadedArtistHasHiRes: Bool = false
    @Published public private(set) var isLoadingArtistDetail: Bool = false
    @Published public var selectedSubfolderPath: String? = nil
    @Published public private(set) var loadedFolderTracks: [TrackRecord] = []
    @Published public private(set) var remoteBrowseStates: [String: RemoteBrowseState] = [:]
    private var remoteEntriesCache: [String: (path: String, entries: [RemoteEntry])] = [:]

    // Raw (unsorted) artist caches enabling < 1 ms 0-SQLite local re-sorting inside the Artist Profile page
    private var rawArtistTracks: [TrackRecord] = []
    private var rawArtistAlbums: [AlbumSummary] = []
    private var lastArtistAlbumsSortSig: String = ""
    private var lastArtistTracksSortSig: String = ""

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
    private var lastSyncedKey: LibrarySessionSyncKey?
    private var lastSyncedDrillSig: String = ""
    private var cachedTrackAlphabetSig: String = ""
    private var cachedTrackAlphabetIndex: LibraryAlphabetIndex<TrackRecord> = .empty
    private var folderTracksCache: [String: [TrackRecord]] = [:]
    private var lastDestination: SidebarDestination?
    private var lastNormalizedQuery: String = ""
    private var lastAlbumsSig: String = ""
    private var lastArtistsSig: String = ""
    private var lastHistorySig: String = ""
    private var lastFolderSig: String = ""
    private var lastVisibleSig: String = ""
    private var lastTrackRenderOrderSig: String = ""
    private var lastAlbumRenderOrderSig: String = ""
    private var lastArtistRenderOrderSig: String = ""
    private var lastLoadedDataRevisionForAlbum: UInt64? = nil
    private var lastLoadedContentRevisionForArtist: UInt64? = nil
    private var lastLoadedNonSortFilterForArtist: LibraryQueryFilter?
    private var lastLoadedFolderPathKey: String = ""

    public init(store: TapeAmpStore? = nil) {
        self.store = store
        if let store {
            syncWithStore(store)
        }
    }

    public var isDrilledDown: Bool {
        selectedAlbum != nil || selectedArtistAlbum != nil || selectedArtist != nil
    }

    /// Tracks belonging to the independently opened album inside the Artist view (0 extra SQL queries!).
    public var loadedArtistAlbumTracks: [TrackRecord] {
        guard let album = selectedArtistAlbum else { return [] }
        return loadedArtistTracks
            .filter { album.matches(track: $0) }
            .sorted { a, b in
                if a.discNumber != b.discNumber { return a.discNumber < b.discNumber }
                if a.trackNumber != b.trackNumber { return a.trackNumber < b.trackNumber }
                return a.title < b.title
            }
    }

    // MARK: - Scroll Anchor Persistence (Zero-Overhead, Order-Signature Guarded)

    public func albumScrollOrderSignature(for store: TapeAmpStore) -> String {
        let sort = store.appliedSortSpec(for: .albums).signature
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mode = store.activeSkin == .cassetteDeck ? store.cassetteRackViewMode.rawValue : store.activeSkin.rawValue
        return "\(mode)|\(sort)|\(store.libraryFilter.genre ?? "")|\(store.libraryFilter.sourceScope)|\(store.libraryFilter.specFilter.rawValue)|\(q)"
    }

    public func artistScrollOrderSignature(for store: TapeAmpStore) -> String {
        let sort = store.appliedSortSpec(for: .artists).signature
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(artistIndexLayoutMode.rawValue)|\(sort)|\(store.libraryFilter.genre ?? "")|\(store.libraryFilter.sourceScope)|\(store.libraryFilter.specFilter.rawValue)|\(q)"
    }

    public func artistAlbumsScrollOrderSignature(for store: TapeAmpStore, artistID: String) -> String {
        let sort = store.appliedSortSpec(for: .artistAlbums).signature
        return "\(artistID)|\(artistAlbumLayoutMode.rawValue)|\(sort)"
    }

    public func allTracksScrollOrderSignature(for store: TapeAmpStore) -> String {
        let sort = store.appliedSortSpec(for: .tracks).signature
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(sort)|\(store.libraryFilter.genre ?? "")|\(store.libraryFilter.sourceScope)|\(store.libraryFilter.specFilter.rawValue)|\(q)"
    }

    public func saveScrollOffset(_ offsetFromTop: CGFloat, forKey key: String, orderSignature: String) {
        scrollAnchorStore.saveOffset(Double(offsetFromTop), forKey: key, orderSignature: orderSignature)
    }

    public func saveScrollAnchorItemID(_ itemID: String?, forKey key: String, orderSignature: String) {
        scrollAnchorStore.saveAnchorItemID(itemID, forKey: key, orderSignature: orderSignature)
    }

    public func savedScrollAnchor(forKey key: String, orderSignature: String) -> LibraryScrollAnchor? {
        scrollAnchorStore.anchor(forKey: key, expectedOrderSignature: orderSignature)
    }

    public func clearScrollAnchor(forKey key: String) {
        scrollAnchorStore.clear(forKey: key)
    }

    public var activeLocalFolderPath: String? {
        guard let store else { return selectedSubfolderPath }
        if case .localFolder(let root) = store.destination {
            return selectedSubfolderPath ?? root
        }
        return nil
    }

    // MARK: - Global Back / Forward Navigation History

    private func makeCurrentRoute(destination: SidebarDestination) -> LibraryNavRoute {
        let remoteState: RemoteBrowseState? = {
            if case .remoteSource(let sid) = destination {
                if let existing = remoteBrowseStates[sid] { return existing }
                if let src = store?.remoteSources.first(where: { $0.id == sid }) {
                    return RemoteBrowseState(currentPath: remoteDefaultRootPath(for: src), pathHistory: [])
                }
            }
            return nil
        }()
        return LibraryNavRoute(
            destination: destination,
            selectedAlbum: destination == .albums ? selectedAlbum : nil,
            selectedArtist: destination == .artists ? selectedArtist : nil,
            artistTab: destination == .artists ? selectedArtistTab : .tracks,
            selectedArtistAlbum: destination == .artists ? selectedArtistAlbum : nil,
            selectedSubfolderPath: {
                if case .localFolder = destination { return selectedSubfolderPath }
                return nil
            }(),
            selectedRemotePath: remoteState?.currentPath,
            remotePathHistory: remoteState?.pathHistory ?? []
        )
    }

    private func syncNavFlags() {
        let back = navHistory.canGoBack
        let fwd = navHistory.canGoForward
        if canGoBack != back { canGoBack = back }
        if canGoForward != fwd { canGoForward = fwd }
    }

    private func recordCurrentRoute(replace: Bool = false) {
        guard !isApplyingHistoryRoute, let store else { return }
        let route = makeCurrentRoute(destination: store.destination)
        if replace {
            navHistory.replaceCurrent(route)
        } else {
            navHistory.push(route)
        }
        syncNavFlags()
    }

    public func goBack() {
        guard let route = navHistory.goBack() else { return }
        syncNavFlags()
        applyNavigationRoute(route)
    }

    public func goForward() {
        guard let route = navHistory.goForward() else { return }
        syncNavFlags()
        applyNavigationRoute(route)
    }

    private func applyNavigationRoute(_ route: LibraryNavRoute) {
        guard let store else { return }
        isApplyingHistoryRoute = true
        defer { isApplyingHistoryRoute = false }

        let prevArtistID = selectedArtist?.id
        let prevAlbumID = selectedAlbum?.id

        // Prevent `syncWithStore` from treating this intentional restore as a sidebar destination reset
        lastDestination = route.destination
        if store.destination != route.destination {
            store.destination = route.destination
        }

        // Restore album drill-down (`.albums`)
        selectedAlbum = route.selectedAlbum
        if let album = route.selectedAlbum {
            lastVisitedAlbumID = album.id
            if prevAlbumID != album.id || loadedAlbumTracks.isEmpty {
                loadedAlbumTracks = []
                loadedAlbumRevision &+= 1
                lastLoadedDataRevisionForAlbum = store.libraryContentRevision
                fetchAlbumTracksAsync(album, from: store)
            }
        } else if !loadedAlbumTracks.isEmpty {
            albumFetchTask?.cancel()
            loadedAlbumTracks = []
            loadedAlbumRevision &+= 1
        }

        // Restore artist profile, tab & independent artist-album detail (`.artists`)
        selectedArtist = route.selectedArtist
        selectedArtistTab = route.artistTab
        selectedArtistAlbum = route.selectedArtistAlbum
        if let artist = route.selectedArtist {
            lastVisitedArtistID = artist.id
            var currentNonSortFilter = store.libraryFilter
            currentNonSortFilter.sortOrder = .defaultOrder
            let needsReload = prevArtistID != artist.id
                || lastLoadedContentRevisionForArtist != store.libraryContentRevision
                || lastLoadedNonSortFilterForArtist != currentNonSortFilter
                || rawArtistTracks.isEmpty
            if needsReload {
                rawArtistTracks = []
                rawArtistAlbums = []
                loadedArtistTracks = []
                loadedArtistAlbums = []
                loadedArtistTotalDuration = 0
                loadedArtistHasHiRes = false
                lastArtistAlbumsSortSig = ""
                lastArtistTracksSortSig = ""
                isLoadingArtistDetail = true
                lastLoadedContentRevisionForArtist = store.libraryContentRevision
                lastLoadedNonSortFilterForArtist = currentNonSortFilter
                loadedArtistRevision &+= 1
                fetchArtistTracksAsync(artist, from: store)
            } else {
                applyArtistDetailSortingIfNeeded(for: store)
            }
        } else {
            artistFetchTask?.cancel()
            isLoadingArtistDetail = false
            if !loadedArtistTracks.isEmpty || !loadedArtistAlbums.isEmpty || !rawArtistTracks.isEmpty {
                rawArtistTracks = []
                rawArtistAlbums = []
                loadedArtistTracks = []
                loadedArtistAlbums = []
                loadedArtistTotalDuration = 0
                loadedArtistHasHiRes = false
                lastArtistAlbumsSortSig = ""
                lastArtistTracksSortSig = ""
                loadedArtistRevision &+= 1
            }
        }

        // Restore local subfolder
        selectedSubfolderPath = route.selectedSubfolderPath
        if case .localFolder(let rootPath) = route.destination {
            let target = route.selectedSubfolderPath ?? rootPath
            let key = "\(target)|\(store.libraryDataRevision)"
            if lastLoadedFolderPathKey != key {
                lastLoadedFolderPathKey = key
                fetchFolderTracksAsync(path: target, from: store)
            }
        } else {
            folderFetchTask?.cancel()
            if !loadedFolderTracks.isEmpty {
                loadedFolderTracks = []
                loadedFolderRevision &+= 1
            }
            lastLoadedFolderPathKey = ""
        }

        // Restore remote source directory path & back-history
        if case .remoteSource(let sid) = route.destination {
            if let remotePath = route.selectedRemotePath {
                remoteBrowseStates[sid] = RemoteBrowseState(
                    currentPath: remotePath,
                    pathHistory: route.remotePathHistory
                )
            } else if let src = store.remoteSources.first(where: { $0.id == sid }) {
                remoteBrowseStates[sid] = RemoteBrowseState(
                    currentPath: remoteDefaultRootPath(for: src),
                    pathHistory: []
                )
            } else {
                remoteBrowseStates.removeValue(forKey: sid)
            }
        }

        store.reloadTracksForCurrentDestination()
        syncWithStore(store)
    }

    // MARK: - Store Synchronization (O(1) No-Op When Inputs Unchanged)

    public func syncWithStore(_ store: TapeAmpStore) {
        self.store = store
        let syncKey = LibrarySessionSyncKey(store: store)
        let drillSig = "\(selectedAlbum?.id ?? "")|\(selectedArtist?.id ?? "")|\(selectedArtistTab.rawValue)|\(selectedArtistAlbum?.id ?? "")|\(selectedSubfolderPath ?? "")|\(loadedAlbumRevision)|\(loadedArtistRevision)|\(loadedFolderRevision)|\(store.libraryContentRevision)"
        if lastSyncedKey == syncKey && lastSyncedDrillSig == drillSig && !navHistory.entries.isEmpty {
            return
        }
        let dest = store.destination
        let rawQuery = store.searchQuery
        let normalizedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dataRev = store.libraryDataRevision
        let sortRev = store.librarySortRevision
        let tracksSort = store.appliedSortSpec(for: .tracks)
        let albumsSort = store.appliedSortSpec(for: .albums)
        let artistsSort = store.appliedSortSpec(for: .artists)
        let indexer = ChinesePinyinIndexer.shared

        // Seed history stack on first sync
        if navHistory.entries.isEmpty {
            navHistory.seedIfEmpty(makeCurrentRoute(destination: dest))
            syncNavFlags()
        }

        // Reset drill-down and subfolder selection whenever destination changes externally
        if let prevDest = lastDestination, prevDest != dest {
            clearDrillDownInternal()
            selectedSubfolderPath = nil
            loadedFolderTracks = []
            loadedFolderRevision &+= 1
            lastLoadedFolderPathKey = ""
            if !isApplyingHistoryRoute {
                recordCurrentRoute()
            }
        }
        lastDestination = dest
        lastNormalizedQuery = normalizedQuery

        // Auto-refresh drilled-in album/artist/folder when actual content or non-sort filter advances
        var nonSortFilter = store.libraryFilter
        nonSortFilter.sortOrder = .defaultOrder
        let contentRev = store.libraryContentRevision

        if let album = selectedAlbum, lastLoadedDataRevisionForAlbum != contentRev {
            lastLoadedDataRevisionForAlbum = contentRev
            fetchAlbumTracksAsync(album, from: store)
        }
        if let artist = selectedArtist,
           (lastLoadedContentRevisionForArtist != contentRev || lastLoadedNonSortFilterForArtist != nonSortFilter) {
            lastLoadedContentRevisionForArtist = contentRev
            lastLoadedNonSortFilterForArtist = nonSortFilter
            if rawArtistTracks.isEmpty {
                isLoadingArtistDetail = true
            }
            fetchArtistTracksAsync(artist, from: store)
        } else if selectedArtist != nil {
            applyArtistDetailSortingIfNeeded(for: store)
        }
        if case .localFolder(let rootPath) = dest {
            let targetPath = selectedSubfolderPath ?? rootPath
            let folderKey = "\(targetPath)|\(dataRev)"
            if lastLoadedFolderPathKey != folderKey {
                lastLoadedFolderPathKey = folderKey
                if let cached = folderTracksCache[folderKey] {
                    folderFetchTask?.cancel()
                    loadedFolderTracks = cached
                    loadedFolderRevision &+= 1
                } else {
                    fetchFolderTracksAsync(path: targetPath, from: store, cacheKey: folderKey)
                }
            }
        }

        // 1. Recompute filteredAlbums + albumAlphabetIndex ONLY if albums, sort, or query changed
        let albumsSig = "\(dataRev)|\(sortRev)|\(albumsSort.signature)|\(store.albums.count)|\(store.albums.first?.id ?? "")|\(store.albums.last?.id ?? "")|\(normalizedQuery)"
        var anyFilteredChanged = false
        if albumsSig != lastAlbumsSig {
            lastAlbumsSig = albumsSig
            if normalizedQuery.isEmpty {
                filteredAlbums = store.albums
            } else {
                filteredAlbums = store.albums.filter {
                    indexer.matchesSearch($0.album, normalizedLowerQuery: normalizedQuery)
                        || indexer.matchesSearch($0.albumArtist, normalizedLowerQuery: normalizedQuery)
                        || indexer.matchesSearch($0.genre, normalizedLowerQuery: normalizedQuery)
                }
            }
            if albumsSort.supportsAlphabetIndex(for: .albums) {
                albumAlphabetIndex = LibrarySorter.buildAlphabetIndex(
                    from: filteredAlbums,
                    descending: albumsSort.direction == .descending
                ) { alb in
                    albumsSort.field == .artist ? alb.albumArtist : alb.album
                }
            } else if !albumAlphabetIndex.sections.isEmpty {
                albumAlphabetIndex = .empty
            }

            let albumRenderSig = "\(albumsSort.signature)|\(store.libraryFilter.genre ?? "")|\(store.libraryFilter.sourceScope)|\(store.libraryFilter.specFilter.rawValue)|\(normalizedQuery)"
            if albumRenderSig != lastAlbumRenderOrderSig {
                lastAlbumRenderOrderSig = albumRenderSig
                albumListRenderGeneration &+= 1
            }
            anyFilteredChanged = true
        }

        // 2. Recompute filteredArtists + artistAlphabetIndex ONLY if artists, sort, or query changed
        let artistsSig = "\(dataRev)|\(sortRev)|\(artistsSort.signature)|\(store.artists.count)|\(store.artists.first?.id ?? "")|\(store.artists.last?.id ?? "")|\(normalizedQuery)"
        if artistsSig != lastArtistsSig {
            lastArtistsSig = artistsSig
            if normalizedQuery.isEmpty {
                filteredArtists = store.artists
            } else {
                filteredArtists = store.artists.filter {
                    indexer.matchesSearch($0.name, normalizedLowerQuery: normalizedQuery)
                }
            }
            if artistsSort.supportsAlphabetIndex(for: .artists) {
                artistAlphabetIndex = LibrarySorter.buildAlphabetIndex(
                    from: filteredArtists,
                    descending: artistsSort.direction == .descending
                ) { $0.name }
            } else if !artistAlphabetIndex.sections.isEmpty {
                artistAlphabetIndex = .empty
            }

            let artistRenderSig = "\(artistsSort.signature)|\(store.libraryFilter.genre ?? "")|\(store.libraryFilter.sourceScope)|\(store.libraryFilter.specFilter.rawValue)|\(normalizedQuery)"
            if artistRenderSig != lastArtistRenderOrderSig {
                lastArtistRenderOrderSig = artistRenderSig
                artistListRenderGeneration &+= 1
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
                    indexer.matchesSearch($0.title, normalizedLowerQuery: normalizedQuery)
                        || indexer.matchesSearch($0.artist, normalizedLowerQuery: normalizedQuery)
                        || indexer.matchesSearch($0.album, normalizedLowerQuery: normalizedQuery)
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
                    indexer.matchesSearch($0.title, normalizedLowerQuery: normalizedQuery)
                        || indexer.matchesSearch($0.artist, normalizedLowerQuery: normalizedQuery)
                        || indexer.matchesSearch($0.album, normalizedLowerQuery: normalizedQuery)
                }
            }
            anyFilteredChanged = true
        }

        // 5. Recompute visibleTracks + trackAlphabetIndex + totalVisibleDuration ONLY when active view signature changed
        let artistAlbumsSort = store.appliedSortSpec(for: .artistAlbums)
        let artistTracksSort = store.appliedSortSpec(for: .artistTracks)
        let visibleSig = [
            "\(dest)",
            normalizedQuery,
            "\(dataRev)",
            "\(sortRev)",
            "\(store.destinationTracksRevision)",
            tracksSort.signature,
            albumsSort.signature,
            artistsSort.signature,
            artistAlbumsSort.signature,
            artistTracksSort.signature,
            "\(store.tracks.count):\(store.tracks.first?.id ?? ""):\(store.tracks.last?.id ?? "")",
            "\(store.allFilteredTracks.count):\(store.allFilteredTracks.first?.id ?? ""):\(store.allFilteredTracks.last?.id ?? "")",
            selectedAlbum?.id ?? "",
            "\(loadedAlbumRevision)",
            selectedArtist?.id ?? "",
            selectedArtistTab.rawValue,
            selectedArtistAlbum?.id ?? "",
            "\(loadedArtistRevision)",
            "\(loadedFolderRevision)",
            historySig,
            albumsSig
        ].joined(separator: "|")

        if anyFilteredChanged || visibleSig != lastVisibleSig {
            lastVisibleSig = visibleSig
            recomputeVisibleTracks(for: store, normalizedQuery: normalizedQuery)
        }
        lastSyncedKey = LibrarySessionSyncKey(store: store)
        lastSyncedDrillSig = "\(selectedAlbum?.id ?? "")|\(selectedArtist?.id ?? "")|\(selectedArtistTab.rawValue)|\(selectedArtistAlbum?.id ?? "")|\(selectedSubfolderPath ?? "")|\(loadedAlbumRevision)|\(loadedArtistRevision)|\(loadedFolderRevision)|\(store.libraryContentRevision)"
    }

    private func recomputeVisibleTracks(for store: TapeAmpStore, normalizedQuery: String) {
        let tracksSort = store.appliedSortSpec(for: .tracks)
        let nextVisible: [TrackRecord]
        switch store.destination {
        case .allTracks:
            nextVisible = normalizedQuery.isEmpty ? store.allFilteredTracks : store.tracks
        case .albums:
            nextVisible = selectedAlbum != nil ? loadedAlbumTracks : []
        case .artists:
            if selectedArtistAlbum != nil {
                nextVisible = loadedArtistAlbumTracks
            } else if selectedArtist != nil {
                nextVisible = loadedArtistTracks
            } else {
                nextVisible = []
            }
        case .favorites:
            nextVisible = store.tracks
        case .playHistory:
            nextVisible = filteredHistoryTracks
        case .localFolder:
            nextVisible = filteredFolderTracks
        case .remoteSource, .playlist, .smartPlaylist:
            nextVisible = store.tracks
        }

        if visibleTracks.count != nextVisible.count
            || visibleTracks.first?.id != nextVisible.first?.id
            || visibleTracks.last?.id != nextVisible.last?.id
            || !nextVisible.isEmpty {
            visibleTracks = nextVisible
        }

        if store.destination == .allTracks && tracksSort.supportsAlphabetIndex(for: .tracks) {
            let alphaSig = "\(store.libraryDataRevision)|\(store.librarySortRevision)|\(tracksSort.signature)|\(normalizedQuery)|\(nextVisible.count)|\(nextVisible.first?.id ?? "")|\(nextVisible.last?.id ?? "")"
            if alphaSig != cachedTrackAlphabetSig {
                cachedTrackAlphabetSig = alphaSig
                cachedTrackAlphabetIndex = LibrarySorter.buildAlphabetIndex(
                    from: nextVisible,
                    descending: tracksSort.direction == .descending
                ) { t in
                    switch tracksSort.field {
                    case .artist: return t.artist
                    case .album: return t.album
                    case .fileName: return (t.filePath as NSString).lastPathComponent
                    default: return t.title
                    }
                }
            }
            if trackAlphabetIndex.totalCount != cachedTrackAlphabetIndex.totalCount
                || trackAlphabetIndex.sections.count != cachedTrackAlphabetIndex.sections.count
                || trackAlphabetIndex.sections.first?.letter != cachedTrackAlphabetIndex.sections.first?.letter {
                trackAlphabetIndex = cachedTrackAlphabetIndex
            }
        }
        // Note: Intentionally keep `trackAlphabetIndex` warm in cache when leaving `.allTracks`
        // so rapidly clicking between sidebar tabs NEVER pays an O(N) Pinyin rebuild on return!

        let artistTracksSortSig = store.appliedSortSpec(for: .artistTracks).signature
        let trackRenderSig = [
            "\(store.destination)",
            tracksSort.signature,
            artistTracksSortSig,
            store.libraryFilter.genre ?? "",
            "\(store.libraryFilter.sourceScope)",
            store.libraryFilter.specFilter.rawValue,
            normalizedQuery,
            selectedAlbum?.id ?? "",
            selectedArtist?.id ?? "",
            selectedArtistTab.rawValue,
            selectedArtistAlbum?.id ?? ""
        ].joined(separator: "|")
        if trackRenderSig != lastTrackRenderOrderSig {
            lastTrackRenderOrderSig = trackRenderSig
            trackListRenderGeneration &+= 1
        }

        let nextDuration: Double
        if store.destination == .allTracks && normalizedQuery.isEmpty && !store.libraryFilter.hasActiveFilters {
            nextDuration = store.stats.totalDurationSeconds
        } else if !nextVisible.isEmpty {
            nextDuration = nextVisible.reduce(0) { $0 + $1.duration }
        } else if store.destination == .albums && selectedAlbum == nil {
            nextDuration = filteredAlbums.reduce(0) { $0 + $1.totalDuration }
        } else {
            nextDuration = store.stats.totalDurationSeconds
        }
        if abs(totalVisibleDuration - nextDuration) > 0.01 {
            totalVisibleDuration = nextDuration
        }
    }

    // MARK: - Navigation & Detached DB Fetchers

    public func selectDestination(_ destination: SidebarDestination) {
        guard let store else { return }
        if store.destination == destination && !isDrilledDown && selectedSubfolderPath == nil {
            return
        }
        clearDrillDownInternal()
        if selectedSubfolderPath != nil {
            selectedSubfolderPath = nil
        }

        if case .localFolder(let rootPath) = destination {
            let folderKey = "\(rootPath)|\(store.libraryDataRevision)"
            if let cached = folderTracksCache[folderKey] {
                folderFetchTask?.cancel()
                loadedFolderTracks = cached
                loadedFolderRevision &+= 1
                lastLoadedFolderPathKey = folderKey
            } else {
                if !loadedFolderTracks.isEmpty {
                    loadedFolderTracks = []
                    loadedFolderRevision &+= 1
                }
                lastLoadedFolderPathKey = ""
            }
        } else {
            folderFetchTask?.cancel()
            if !loadedFolderTracks.isEmpty {
                loadedFolderTracks = []
                loadedFolderRevision &+= 1
            }
            lastLoadedFolderPathKey = ""
        }

        lastDestination = destination
        if store.destination != destination {
            store.destination = destination
        }
        recordCurrentRoute()
        store.reloadTracksForCurrentDestination()
        syncWithStore(store)
    }

    public func selectAlbum(_ album: AlbumSummary?) {
        if album == nil,
           selectedAlbum != nil,
           navHistory.canGoBack,
           navHistory.cursor > 0,
           let prev = navHistory.entries[safe: navHistory.cursor - 1],
           prev.destination == .albums,
           prev.selectedAlbum == nil {
            goBack()
            return
        }
        if let album {
            lastVisitedAlbumID = album.id
            if let store {
                saveScrollAnchorItemID(album.id, forKey: "albums", orderSignature: albumScrollOrderSignature(for: store))
            }
        }
        selectedAlbum = album
        selectedArtist = nil
        selectedArtistAlbum = nil
        albumFetchTask?.cancel()
        loadedAlbumTracks = []
        loadedAlbumRevision &+= 1
        guard let store else { return }
        if let album {
            lastLoadedDataRevisionForAlbum = store.libraryContentRevision
            fetchAlbumTracksAsync(album, from: store)
        }
        recordCurrentRoute()
        syncWithStore(store)
    }

    public func selectArtist(_ artist: ArtistSummary?) {
        if artist == nil,
           selectedArtist != nil,
           navHistory.canGoBack,
           navHistory.cursor > 0,
           let prev = navHistory.entries[safe: navHistory.cursor - 1],
           prev.destination == .artists,
           prev.selectedArtist == nil {
            goBack()
            return
        }
        selectArtist(artist, defaultTab: .tracks, replaceHistory: false)
    }

    private func selectArtist(
        _ artist: ArtistSummary?,
        defaultTab: ArtistDetailTab,
        replaceHistory: Bool
    ) {
        var currentNonSortFilter = store?.libraryFilter
        currentNonSortFilter?.sortOrder = .defaultOrder
        if let artist,
           selectedArtist?.id == artist.id,
           selectedArtistAlbum == nil,
           let store,
           lastLoadedContentRevisionForArtist == store.libraryContentRevision,
           lastLoadedNonSortFilterForArtist == currentNonSortFilter,
           (!rawArtistTracks.isEmpty || isLoadingArtistDetail) {
            return
        }

        let sameArtist = (artist != nil && selectedArtist?.id == artist?.id)
        if let artist {
            lastVisitedArtistID = artist.id
            if let store {
                saveScrollAnchorItemID(artist.id, forKey: "artists", orderSignature: artistScrollOrderSignature(for: store))
            }
        }
        selectedArtist = artist
        selectedAlbum = nil
        selectedArtistAlbum = nil
        selectedArtistTab = defaultTab

        guard let store else { return }

        if let artist {
            let needsFetch = !sameArtist
                || lastLoadedContentRevisionForArtist != store.libraryContentRevision
                || lastLoadedNonSortFilterForArtist != currentNonSortFilter
                || (rawArtistTracks.isEmpty && !isLoadingArtistDetail)
            if needsFetch {
                artistFetchTask?.cancel()
                rawArtistTracks = []
                rawArtistAlbums = []
                loadedArtistTracks = []
                loadedArtistAlbums = []
                loadedArtistTotalDuration = 0
                loadedArtistHasHiRes = false
                lastArtistAlbumsSortSig = ""
                lastArtistTracksSortSig = ""
                loadedArtistRevision &+= 1
                isLoadingArtistDetail = true
                lastLoadedContentRevisionForArtist = store.libraryContentRevision
                lastLoadedNonSortFilterForArtist = currentNonSortFilter
                fetchArtistTracksAsync(artist, from: store)
            } else {
                applyArtistDetailSortingIfNeeded(for: store)
            }
        } else {
            artistFetchTask?.cancel()
            rawArtistTracks = []
            rawArtistAlbums = []
            loadedArtistTracks = []
            loadedArtistAlbums = []
            loadedArtistTotalDuration = 0
            loadedArtistHasHiRes = false
            lastArtistAlbumsSortSig = ""
            lastArtistTracksSortSig = ""
            loadedArtistRevision &+= 1
            isLoadingArtistDetail = false
        }

        recordCurrentRoute(replace: replaceHistory)
        syncWithStore(store)
    }

    /// Plays an artist directly from the Artist Index (0 main-thread SQLite blocking), respecting `.artistTracks` sort.
    public func playArtist(_ artist: ArtistSummary, shuffled: Bool = false) {
        guard let store, !store.isSkinTransitionInputGuarded else { return }
        let db = store.database
        let artistName = artist.name
        let activeFilter = store.libraryFilter
        let tracksSort = store.appliedSortSpec(for: .artistTracks)
        Task.detached(priority: .userInitiated) { [store] in
            let raw = db.fetchTracks(forArtist: artistName)
            let filtered = raw.filter { activeFilter.matchesTrack($0) }
            let sorted = LibrarySorter.sortTracks(filtered, by: tracksSort)
            let queue = shuffled ? sorted.shuffled() : sorted
            await MainActor.run {
                if let first = queue.first {
                    store.commandBus.playTrack(first, inQueue: queue, triggerSwap: true)
                }
            }
        }
    }

    /// Re-sorts the currently loaded Artist Profile's albums & tracks in memory (< 1 ms, 0 SQL queries) when `.artistAlbums` or `.artistTracks` changes.
    private func applyArtistDetailSortingIfNeeded(for store: TapeAmpStore, force: Bool = false) {
        guard selectedArtist != nil else { return }
        guard !rawArtistTracks.isEmpty || !rawArtistAlbums.isEmpty else { return }

        let albSpec = store.appliedSortSpec(for: .artistAlbums)
        let albSig = "\(loadedArtistRevision)|\(albSpec.signature)"
        if force || albSig != lastArtistAlbumsSortSig {
            lastArtistAlbumsSortSig = albSig
            loadedArtistAlbums = LibrarySorter.sortAlbums(rawArtistAlbums, by: albSpec)
            artistAlbumRenderGeneration &+= 1
        }

        let trkSpec = store.appliedSortSpec(for: .artistTracks)
        let trkSig = "\(loadedArtistRevision)|\(trkSpec.signature)"
        if force || trkSig != lastArtistTracksSortSig {
            lastArtistTracksSortSig = trkSig
            loadedArtistTracks = LibrarySorter.sortTracks(rawArtistTracks, by: trkSpec)
            artistTrackRenderGeneration &+= 1
        }
    }

    /// Switches between `歌曲` and `专辑` tabs on the active artist page (recorded in global `< >` history).
    public func selectArtistTab(_ tab: ArtistDetailTab) {
        guard selectedArtist != nil else { return }
        guard selectedArtistTab != tab || selectedArtistAlbum != nil else { return }
        selectedArtistTab = tab
        selectedArtistAlbum = nil
        recordCurrentRoute()
        if let store {
            recomputeVisibleTracks(for: store, normalizedQuery: lastNormalizedQuery)
        }
    }

    /// Opens an independent Album Detail page inside the Artist view (0 extra SQL queries, instant `<` return).
    public func openArtistAlbum(_ album: AlbumSummary) {
        guard let artist = selectedArtist else { return }
        if let store {
            saveScrollAnchorItemID(
                album.id,
                forKey: "artist-albums-\(artist.id)",
                orderSignature: artistAlbumsScrollOrderSignature(for: store, artistID: artist.id)
            )
        }
        selectedArtistTab = .albums
        selectedArtistAlbum = album
        recordCurrentRoute()
        if let store {
            recomputeVisibleTracks(for: store, normalizedQuery: lastNormalizedQuery)
        }
    }

    /// Pops out of the Artist's independent Album Detail page back to the Artist's `专辑` tab.
    public func closeArtistAlbum() {
        guard selectedArtistAlbum != nil else { return }
        // If previous history entry is the same artist's albums tab, step back cleanly so forward `>` works!
        if navHistory.canGoBack,
           navHistory.cursor > 0,
           let prev = navHistory.entries[safe: navHistory.cursor - 1],
           prev.destination == .artists,
           prev.selectedArtist?.id == selectedArtist?.id,
           prev.selectedArtistAlbum == nil {
            goBack()
            return
        }
        selectedArtistAlbum = nil
        selectedArtistTab = .albums
        recordCurrentRoute()
        if let store {
            recomputeVisibleTracks(for: store, normalizedQuery: lastNormalizedQuery)
        }
    }

    /// Jumps from anywhere (e.g. clicking an artist name in Album Detail) directly to that artist's profile page,
    /// pushing cleanly onto `< >` history so Back returns straight to the previous view.
    public func openArtistByName(_ rawName: String) {
        guard let store else { return }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let primaryName = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "&＆/／、;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? trimmed

        let trimmedKey = LibraryTextNormalizer.groupingKey(trimmed)
        let primaryKey = LibraryTextNormalizer.groupingKey(primaryName)
        let target = store.artists.first(where: { LibraryTextNormalizer.groupingKey($0.name) == trimmedKey })
            ?? store.artists.first(where: { LibraryTextNormalizer.groupingKey($0.name) == primaryKey })
            ?? ArtistSummary(name: primaryName, trackCount: 0, albumCount: 0, sampleArtworkKey: "")

        lastDestination = .artists
        store.destination = .artists
        selectArtist(target, defaultTab: .tracks, replaceHistory: false)
    }

    /// Ensures the desktop Master-Detail Artist split view always highlights a valid artist,
    /// updating the current route in-place (`replaceHistory: true`) so `<` returns cleanly to the previous page.
    public func ensureDefaultArtistSelectedIfNeeded(autoSelectFirst: Bool) {
        guard autoSelectFirst, let store, store.destination == .artists else { return }
        if filteredArtists.isEmpty {
            if selectedArtist != nil {
                selectArtist(nil, defaultTab: .tracks, replaceHistory: true)
            }
            return
        }
        if let current = selectedArtist {
            if !filteredArtists.contains(where: { $0.id == current.id }) {
                selectArtist(filteredArtists.first, defaultTab: .tracks, replaceHistory: true)
            }
        } else {
            selectArtist(filteredArtists.first, defaultTab: .tracks, replaceHistory: true)
        }
    }

    public func clearDrillDown() {
        if selectedArtistAlbum != nil {
            closeArtistAlbum()
            return
        }
        clearDrillDownInternal()
        recordCurrentRoute()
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
        recordCurrentRoute()
        syncWithStore(store)
    }

    // MARK: - Persistent Remote Source Directory Navigation (Preserved Across All Skins)

    public func remoteDefaultRootPath(for source: RemoteSourceConfig) -> String {
        source.rootPath.isEmpty ? "/" : source.rootPath
    }

    public func remoteBrowseState(for source: RemoteSourceConfig) -> RemoteBrowseState {
        if let existing = remoteBrowseStates[source.id] {
            return existing
        }
        return RemoteBrowseState(currentPath: remoteDefaultRootPath(for: source), pathHistory: [])
    }

    public func cachedRemoteEntries(for sourceId: String, path: String) -> [RemoteEntry]? {
        guard let cached = remoteEntriesCache[sourceId], cached.path == path else { return nil }
        return cached.entries
    }

    public func updateCachedRemoteEntries(_ entries: [RemoteEntry], for sourceId: String, path: String) {
        remoteEntriesCache[sourceId] = (path: path, entries: entries)
    }

    public func pushRemoteDirectory(for source: RemoteSourceConfig, to nextPath: String) {
        var state = remoteBrowseState(for: source)
        guard state.currentPath != nextPath else { return }
        state.pathHistory.append(state.currentPath)
        state.currentPath = nextPath
        remoteBrowseStates[source.id] = state
        recordCurrentRoute()
    }

    @discardableResult
    public func popRemoteDirectory(for source: RemoteSourceConfig) -> String? {
        var state = remoteBrowseState(for: source)
        guard let prev = state.pathHistory.popLast() else { return nil }
        state.currentPath = prev
        remoteBrowseStates[source.id] = state
        recordCurrentRoute()
        return prev
    }

    public func clearRemoteBrowseState(forSourceId sourceId: String) {
        remoteBrowseStates.removeValue(forKey: sourceId)
        remoteEntriesCache.removeValue(forKey: sourceId)
    }

    /// Releases heavy cached track/album/artist/index collections during background low-memory mode
    /// while preserving lightweight navigation routes (`selectedAlbum`, `selectedArtist`, `selectedArtistTab`,
    /// `selectedArtistAlbum`, `selectedSubfolderPath`, `remoteBrowseStates`, and Back/Forward history).
    public func releaseCachedDataForLowMemory() {
        cancelAllTasks()
        isLoadingArtistDetail = false
        visibleTracks = []
        filteredAlbums = []
        filteredArtists = []
        filteredHistoryTracks = []
        filteredFolderTracks = []
        totalVisibleDuration = 0
        trackAlphabetIndex = .empty
        cachedTrackAlphabetIndex = .empty
        cachedTrackAlphabetSig = ""
        folderTracksCache.removeAll()
        lastSyncedKey = nil
        lastSyncedDrillSig = ""
        albumAlphabetIndex = .empty
        artistAlphabetIndex = .empty
        loadedAlbumTracks = []
        loadedArtistTracks = []
        loadedArtistAlbums = []
        loadedArtistTotalDuration = 0
        loadedArtistHasHiRes = false
        rawArtistTracks = []
        rawArtistAlbums = []
        loadedFolderTracks = []
        remoteEntriesCache.removeAll()

        lastAlbumsSig = ""
        lastArtistsSig = ""
        lastHistorySig = ""
        lastFolderSig = ""
        lastVisibleSig = ""
        lastArtistAlbumsSortSig = ""
        lastArtistTracksSortSig = ""
        lastLoadedDataRevisionForAlbum = nil
        lastLoadedContentRevisionForArtist = nil
        lastLoadedNonSortFilterForArtist = nil
        lastLoadedFolderPathKey = ""
        loadedAlbumRevision &+= 1
        loadedArtistRevision &+= 1
        loadedFolderRevision &+= 1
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
        if selectedAlbum != nil { selectedAlbum = nil }
        if selectedArtist != nil { selectedArtist = nil }
        if selectedArtistAlbum != nil { selectedArtistAlbum = nil }
        if selectedArtistTab != .tracks { selectedArtistTab = .tracks }
        if isLoadingArtistDetail { isLoadingArtistDetail = false }
        if !loadedAlbumTracks.isEmpty {
            loadedAlbumTracks = []
            loadedAlbumRevision &+= 1
        }
        if !loadedArtistTracks.isEmpty || !loadedArtistAlbums.isEmpty || !rawArtistTracks.isEmpty {
            rawArtistTracks = []
            rawArtistAlbums = []
            loadedArtistTracks = []
            loadedArtistAlbums = []
            loadedArtistTotalDuration = 0
            loadedArtistHasHiRes = false
            lastArtistAlbumsSortSig = ""
            lastArtistTracksSortSig = ""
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
        let activeFilter = store.libraryFilter
        let artistAlbumsSpec = store.appliedSortSpec(for: .artistAlbums)
        let artistTracksSpec = store.appliedSortSpec(for: .artistTracks)

        artistFetchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let raw = db.fetchTracks(forArtist: artistName)
            let filtered = raw.filter { activeFilter.matchesTrack($0) }
            let rawAlbums = db.buildAlbumSummaries(from: filtered, sortOrder: .yearDesc)
            let sortedTracks = LibrarySorter.sortTracks(filtered, by: artistTracksSpec)
            let sortedAlbums = LibrarySorter.sortAlbums(rawAlbums, by: artistAlbumsSpec)
            let totalDuration = filtered.reduce(0.0) { $0 + $1.duration }
            let hasHiRes = filtered.contains(where: \.isHiRes)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.artistFetchGen == gen else { return }
                self.rawArtistTracks = filtered
                self.rawArtistAlbums = rawAlbums
                self.loadedArtistTracks = sortedTracks
                self.loadedArtistAlbums = sortedAlbums
                self.loadedArtistTotalDuration = totalDuration
                self.loadedArtistHasHiRes = hasHiRes
                if let activeAlbum = self.selectedArtistAlbum,
                   !rawAlbums.contains(where: { $0.id == activeAlbum.id }) {
                    self.selectedArtistAlbum = nil
                }
                self.isLoadingArtistDetail = false
                self.loadedArtistRevision &+= 1
                self.lastArtistAlbumsSortSig = "\(self.loadedArtistRevision)|\(artistAlbumsSpec.signature)"
                self.lastArtistTracksSortSig = "\(self.loadedArtistRevision)|\(artistTracksSpec.signature)"
                self.artistAlbumRenderGeneration &+= 1
                self.artistTrackRenderGeneration &+= 1
                if let s = self.store {
                    // In case user tweaked `.artistAlbums`/`.artistTracks` while fetch was in flight
                    self.applyArtistDetailSortingIfNeeded(for: s)
                    self.recomputeVisibleTracks(for: s, normalizedQuery: self.lastNormalizedQuery)
                }
            }
        }
    }

    private func fetchFolderTracksAsync(path: String, from store: TapeAmpStore, cacheKey: String? = nil) {
        folderFetchTask?.cancel()
        guard !path.isEmpty else {
            loadedFolderTracks = []
            loadedFolderRevision &+= 1
            syncWithStore(store)
            return
        }
        let resolvedKey = cacheKey ?? "\(path)|\(store.libraryDataRevision)"
        if let cached = folderTracksCache[resolvedKey] {
            loadedFolderTracks = cached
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
                if self.folderTracksCache.count >= 4 {
                    self.folderTracksCache.removeAll(keepingCapacity: true)
                }
                self.folderTracksCache[resolvedKey] = fetched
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
        guard let store, !store.isSkinTransitionInputGuarded else { return }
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
                        store.commandBus.playTrack(first, inQueue: queue)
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

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
