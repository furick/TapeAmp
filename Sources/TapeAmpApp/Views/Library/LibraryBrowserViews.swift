import SwiftUI
import AppKit
import TapeAmpLibrary
import TapeAmpSources

/// Lazily loads strictly ImageIO-downsampled (280px/600px) & smart border-trimmed thumbnails via ArtworkCache.
/// Upholds <= 24 MB RAM cap even across 4,000+ albums.
public struct AsyncArtworkView: View {
    public let artworkKey: String
    public let localAudioPath: String?
    public let remoteCoverURL: URL?
    public let size: CGFloat
    public var cornerRadius: CGFloat = 10
    public var bucket: ArtworkCache.SizeBucket = .wall

    @State private var image: NSImage?

    public init(
        artworkKey: String,
        localAudioPath: String? = nil,
        remoteCoverURL: URL? = nil,
        size: CGFloat,
        cornerRadius: CGFloat = 10,
        bucket: ArtworkCache.SizeBucket = .wall
    ) {
        self.artworkKey = artworkKey
        self.localAudioPath = localAudioPath
        self.remoteCoverURL = remoteCoverURL
        self.size = size
        self.cornerRadius = cornerRadius
        self.bucket = bucket
    }

    public var body: some View {
        let displayImg = image ?? ArtworkCache.shared.cachedImageInMemory(key: artworkKey, bucket: bucket)
        Group {
            if let displayImg {
                Image(nsImage: displayImg)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color.white.opacity(0.08), Color.white.opacity(0.03)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.system(size: max(12, size * 0.32), weight: .light))
                        .foregroundColor(.secondary.opacity(0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: artworkKey) {
            if let hit = ArtworkCache.shared.cachedImageInMemory(key: artworkKey, bucket: bucket) {
                image = hit
                return
            }
            image = nil
            let loaded = await ArtworkCache.shared.loadImage(
                key: artworkKey,
                localAudioPath: localAudioPath,
                remoteCoverURL: remoteCoverURL,
                bucket: bucket
            )
            if !Task.isCancelled {
                image = loaded
            }
        }
    }
}

/// 2×2 real album cover mosaic artwork for custom & smart playlists.
public struct PlaylistMosaicArtworkView: View {
    public let artworkKeys: [String]
    public let size: CGFloat
    public var cornerRadius: CGFloat = 14
    public var accent: Color = .pink

    public var body: some View {
        let valid = artworkKeys.filter { !$0.isEmpty }
        Group {
            if valid.count >= 4 {
                let half = size / 2
                VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        AsyncArtworkView(artworkKey: valid[0], size: half, cornerRadius: 0)
                        AsyncArtworkView(artworkKey: valid[1], size: half, cornerRadius: 0)
                    }
                    HStack(spacing: 1) {
                        AsyncArtworkView(artworkKey: valid[2], size: half, cornerRadius: 0)
                        AsyncArtworkView(artworkKey: valid[3], size: half, cornerRadius: 0)
                    }
                }
            } else if let first = valid.first {
                AsyncArtworkView(artworkKey: first, size: size, cornerRadius: cornerRadius, bucket: .player)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [accent.opacity(0.75), accent.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note.list")
                        .font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
    }
}

// ============================================================================
// 1. Unified Album Cover Wall (Clean Full-Bleed Art + Hover-Only Play Overlay)
// ============================================================================

public struct AlbumWallView: View {
    @ObservedObject var store: TapeAmpStore
    let palette: SkinPalette
    @Binding var selectedAlbum: AlbumSummary?

    @State private var loadedAlbumTracks: [TrackRecord] = []

    public var body: some View {
        if let album = selectedAlbum {
            albumDetailView(album)
                .task(id: "\(album.id)|\(store.libraryDataRevision)") {
                    let db = store.database
                    let albName = album.album
                    let albArtist = album.albumArtist
                    let fetched = await Task.detached(priority: .userInitiated) {
                        db.fetchTracks(album: albName, albumArtist: albArtist)
                    }.value
                    loadedAlbumTracks = fetched
                }
        } else {
            let visibleAlbums = filteredAlbums
            if visibleAlbums.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 32))
                        .foregroundColor(palette.secondaryText.opacity(0.45))
                    Text("当前筛选条件下暂无专辑")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(palette.secondaryText)
                    if store.libraryFilter.hasActiveFilters || store.libraryFilter.genre != nil || !store.searchQuery.isEmpty {
                        Button("重置全部筛选") {
                            store.searchQuery = ""
                            store.resetLibraryFilter()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    let cols = [GridItem(.adaptive(minimum: 158, maximum: 192), spacing: 20)]
                    LazyVGrid(columns: cols, spacing: 22) {
                        ForEach(visibleAlbums) { album in
                            AlbumCardItemView(
                                album: album,
                                palette: palette,
                                onPlay: { store.playAlbum(album, triggerTapeSwap: false) },
                                onSelect: {
                                    loadedAlbumTracks = []
                                    selectedAlbum = album
                                },
                                onScrapeAlbum: {
                                    let db = store.database
                                    let albName = album.album
                                    let albArtist = album.albumArtist
                                    Task.detached(priority: .userInitiated) {
                                        let tracks = db.fetchTracks(album: albName, albumArtist: albArtist)
                                        await MainActor.run {
                                            store.openBatchTagStudio(for: tracks)
                                        }
                                    }
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            }
        }
    }

    private var filteredAlbums: [AlbumSummary] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.albums }
        return store.albums.filter {
            $0.album.lowercased().contains(q)
                || $0.albumArtist.lowercased().contains(q)
                || $0.genre.lowercased().contains(q)
        }
    }

    private func albumDetailView(_ album: AlbumSummary) -> some View {
        let albumTracks = loadedAlbumTracks
        let first = albumTracks.first
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: { selectedAlbum = nil }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("返回专辑")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.cardSurface)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: { store.addToPlaylistTrackIDs = albumTracks.map(\.id) }) {
                    Label("加入歌单", systemImage: "text.badge.plus")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(albumTracks.isEmpty)

                Button(action: { store.openBatchTagStudio(for: albumTracks) }) {
                    Label("标签与刮削", systemImage: "tag")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(albumTracks.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            HStack(alignment: .bottom, spacing: 22) {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: first?.originType == .local ? first?.filePath : (album.sampleFilePath.isEmpty ? nil : album.sampleFilePath),
                    size: 146,
                    cornerRadius: 14,
                    bucket: .player
                )
                .shadow(color: .black.opacity(0.32), radius: 14, y: 6)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if let badge = album.hiResBadge {
                            Text("HI-RES · \(badge)")
                                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(hex: "#f59e0b").opacity(0.18))
                                .foregroundColor(Color(hex: "#fbbf24"))
                                .cornerRadius(5)
                        }
                        Text(album.genre)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(palette.secondaryText)
                    }
                    Text(album.album)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(2)
                    Text("\(album.albumArtist) · \(album.year > 0 ? "\(String(album.year)) · " : "")\(album.trackCount) 首 · \(formatClock(album.totalDuration))")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)

                    HStack(spacing: 10) {
                        Button(action: {
                            if let f = albumTracks.first { store.playTrack(f, inQueue: albumTracks) }
                        }) {
                            Label("播放专辑", systemImage: "play.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(albumTracks.isEmpty)

                        Button(action: {
                            let shuffled = albumTracks.shuffled()
                            if let f = shuffled.first { store.playTrack(f, inQueue: shuffled) }
                        }) {
                            Label("随机播放", systemImage: "shuffle")
                                .font(.system(size: 12))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                        .disabled(albumTracks.isEmpty)
                    }
                    .padding(.top, 6)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)

            TrackListTableView(store: store, tracks: albumTracks, palette: palette)
        }
    }
}

/// Isolated album card owning its own hover state so hovering 1 album NEVER diffs the 978-album grid!
private struct AlbumCardItemView: View {
    let album: AlbumSummary
    let palette: SkinPalette
    let onPlay: () -> Void
    let onSelect: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 164,
                    cornerRadius: 12
                )
                .shadow(color: .black.opacity(isHovered ? 0.34 : 0.22), radius: isHovered ? 12 : 7, y: isHovered ? 6 : 3)
                .scaleEffect(isHovered ? 1.02 : 1.0)
                .animation(.easeOut(duration: 0.16), value: isHovered)

                if album.isHiRes {
                    VStack {
                        HStack {
                            Spacer()
                            Text(album.primaryFormat == "DSF" || album.primaryFormat == "DFF" ? "DSD" : "24-bit")
                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.62))
                                .foregroundColor(Color(hex: "#fbbf24"))
                                .cornerRadius(4)
                                .padding(7)
                        }
                        Spacer()
                    }
                }

                if isHovered {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(palette.accent)
                            .clipShape(Circle())
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(9)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .frame(width: 164, height: 164)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(album.album)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    if album.hasRemote && !album.hasLocal {
                        Image(systemName: "icloud")
                            .font(.system(size: 9.5))
                            .foregroundColor(.cyan.opacity(0.85))
                    }
                }
                Text(album.year > 0 ? "\(album.albumArtist) · \(String(album.year))" : album.albumArtist)
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: 164)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("播放专辑", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑标签 / 在线刮削...", action: onScrapeAlbum)
        }
    }
}

// ============================================================================
// 2. Circular Artist Wall + Artist Detail Page (Apple Music / Roon Style)
// ============================================================================

public struct ArtistBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    let palette: SkinPalette
    @Binding var selectedArtist: ArtistSummary?
    @State private var loadedArtistTracks: [TrackRecord] = []

    public var body: some View {
        if let artist = selectedArtist {
            artistDetailView(artist)
                .task(id: "\(artist.id)|\(store.libraryDataRevision)") {
                    let db = store.database
                    let name = artist.name
                    let tracks = await Task.detached(priority: .userInitiated) {
                        db.fetchTracks(forArtist: name)
                    }.value
                    loadedArtistTracks = tracks
                }
        } else {
            ScrollView {
                let cols = [GridItem(.adaptive(minimum: 132, maximum: 158), spacing: 20)]
                LazyVGrid(columns: cols, spacing: 24) {
                    ForEach(filteredArtists) { artist in
                        VStack(spacing: 10) {
                            AsyncArtworkView(
                                artworkKey: artist.sampleArtworkKey,
                                localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                                remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                                size: 118,
                                cornerRadius: 59
                            )
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)

                            VStack(spacing: 2) {
                                Text(artist.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(palette.primaryText)
                                    .lineLimit(1)
                                Text("\(artist.albumCount) 张专辑 · \(artist.trackCount) 首")
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.secondaryText)
                            }
                        }
                        .frame(width: 132)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            loadedArtistTracks = []
                            selectedArtist = artist
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
        }
    }

    private var filteredArtists: [ArtistSummary] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.artists }
        return store.artists.filter { $0.name.lowercased().contains(q) }
    }

    private func artistDetailView(_ artist: ArtistSummary) -> some View {
        let artistTracks = loadedArtistTracks
        return VStack(spacing: 0) {
            HStack {
                Button(action: { selectedArtist = nil }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("返回艺术家")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.cardSurface)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            HStack(spacing: 20) {
                AsyncArtworkView(
                    artworkKey: artist.sampleArtworkKey,
                    localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                    remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 108,
                    cornerRadius: 54,
                    bucket: .player
                )
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(artist.name)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(palette.primaryText)
                    Text("\(artist.albumCount) 张专辑 · \(artist.trackCount) 首无损曲目")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)
                    Button(action: {
                        if let f = artistTracks.first { store.playTrack(f, inQueue: artistTracks) }
                    }) {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
                    .padding(.top, 4)
                    .disabled(artistTracks.isEmpty)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            TrackListTableView(store: store, tracks: artistTracks, palette: palette)
        }
    }
}

// ============================================================================
// 3. Playlist Detail View (2×2 Mosaic Cover + Custom & Smart Controls)
// ============================================================================

public struct PlaylistDetailView: View {
    @ObservedObject var store: TapeAmpStore
    public let playlist: PlaylistRecord?
    public let smartPlaylist: SmartPlaylistRecord?
    public let tracks: [TrackRecord]
    public let palette: SkinPalette

    @State private var showRenameAlert = false
    @State private var renameDraft = ""

    public var body: some View {
        let title = playlist?.name ?? smartPlaylist?.name ?? "歌单"
        let isSmart = smartPlaylist != nil
        let keys: [String] = {
            if let p = playlist, !p.mosaicArtworkKeys.isEmpty { return p.mosaicArtworkKeys }
            var unique: [String] = []
            for t in tracks where !t.artworkKey.isEmpty {
                if !unique.contains(t.artworkKey) { unique.append(t.artworkKey) }
                if unique.count == 4 { break }
            }
            return unique
        }()

        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 22) {
                PlaylistMosaicArtworkView(artworkKeys: keys, size: 138, cornerRadius: 14, accent: palette.accent)

                VStack(alignment: .leading, spacing: 6) {
                    Text(isSmart ? "✦ 智能自动歌单" : "自建歌单")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(palette.accent)
                    Text(title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(palette.primaryText)
                    let totalDur = tracks.reduce(0) { $0 + $1.duration }
                    Text("\(tracks.count) 首曲目 · 共 \(formatClock(totalDur))")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)

                    HStack(spacing: 10) {
                        Button(action: {
                            if let f = tracks.first { store.playTrack(f, inQueue: tracks) }
                        }) {
                            Label("播放歌单", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(tracks.isEmpty)

                        Button(action: {
                            let s = tracks.shuffled()
                            if let f = s.first { store.playTrack(f, inQueue: s) }
                        }) {
                            Label("随机播放", systemImage: "shuffle")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.bordered)
                        .disabled(tracks.isEmpty)

                        if let pl = playlist {
                            Button("重命名") {
                                renameDraft = pl.name
                                showRenameAlert = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button(role: .destructive, action: {
                                store.database.deletePlaylist(id: pl.id)
                                store.destination = .allTracks
                                store.refreshLibraryState()
                            }) {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.top, 6)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)

            if tracks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28))
                        .foregroundColor(palette.secondaryText.opacity(0.45))
                    Text("歌单暂时空空如也")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText)
                    Text("在曲目列表悬停点击「+」或 ⌘ 多选曲目即可快速归入此歌单")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TrackListTableView(
                    store: store,
                    tracks: tracks,
                    palette: palette,
                    activeCustomPlaylistID: playlist?.id
                )
            }
        }
        .alert("重命名歌单", isPresented: $showRenameAlert) {
            TextField("歌单名称", text: $renameDraft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let pl = playlist {
                    store.database.renamePlaylist(id: pl.id, name: renameDraft)
                    store.refreshLibraryState()
                }
            }
        }
    }
}

// ============================================================================
// 4. Native macOS Track Table (Finder / Apple Music Multi-Select + Compact Mode!)
// ============================================================================

public struct TrackListTableView: View {
    @ObservedObject var store: TapeAmpStore
    public let tracks: [TrackRecord]
    public let palette: SkinPalette
    public var activeCustomPlaylistID: String? = nil
    public var compact: Bool = false

    public init(
        store: TapeAmpStore,
        tracks: [TrackRecord],
        palette: SkinPalette,
        activeCustomPlaylistID: String? = nil,
        compact: Bool = false
    ) {
        self.store = store
        self.tracks = tracks
        self.palette = palette
        self.activeCustomPlaylistID = activeCustomPlaylistID
        self.compact = compact
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("#")
                    .frame(width: compact ? 24 : 30, alignment: .trailing)
                Text(compact ? "歌曲 / 艺术家" : "歌曲 / 专辑")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !compact {
                    Text("艺术家")
                        .frame(width: 132, alignment: .leading)
                }
                Text("规格")
                    .frame(width: compact ? 88 : 106, alignment: .leading)
                Text("时长")
                    .frame(width: 44, alignment: .trailing)
                Text("操作")
                    .frame(width: 50, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(palette.secondaryText)
            .padding(.horizontal, compact ? 14 : 24)
            .padding(.vertical, 7)

            Divider().opacity(0.18).padding(.horizontal, compact ? 14 : 24)

            if tracks.isEmpty {
                VStack(spacing: 10) {
                    Text("暂无匹配的曲目")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(0..<tracks.count, id: \.self) { idx in
                            if idx < tracks.count {
                                let track = tracks[idx]
                                TrackRowItemView(
                                    track: track,
                                    index: idx + 1,
                                    resolvedLocalAudioPath: store.resolvedLocalAudioPath(for: track),
                                    isCurrent: store.currentTrack?.id == track.id,
                                    isPlaying: store.playbackState == .playing,
                                    isSelected: store.selectedTrackIDs.contains(track.id),
                                    isOffline: track.originType == .remote && (store.sourceReachability[track.sourceId] == .offline),
                                    isCached: track.originType == .remote && store.isTrackPrefixCached(track),
                                    palette: palette,
                                    activeCustomPlaylistID: activeCustomPlaylistID,
                                    compact: compact,
                                    onSingleClick: {
                                        let ids = NSEvent.modifierFlags.contains(.shift) ? tracks.map(\.id) : []
                                        store.handleTrackRowClick(trackID: track.id, visibleTrackIDs: ids)
                                    },
                                    onDoubleClick: {
                                        store.playTrack(track, inQueue: tracks)
                                    },
                                    onToggleFavorite: {
                                        store.toggleFavorite(for: track)
                                    },
                                    onAddToPlaylist: {
                                        let ids = store.selectedTrackIDs.contains(track.id) ? Array(store.selectedTrackIDs) : [track.id]
                                        store.addToPlaylistTrackIDs = ids
                                    },
                                    onRemoveFromPlaylist: { pid in
                                        store.database.removeTrack(track.id, fromPlaylist: pid)
                                        store.refreshLibraryState()
                                    },
                                    onOpenBatchStudio: {
                                        let picked = store.selectedTrackIDs.contains(track.id)
                                            ? tracks.filter { store.selectedTrackIDs.contains($0.id) }
                                            : [track]
                                        store.openBatchTagStudio(for: picked)
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, compact ? 10 : 18)
                    .padding(.vertical, 6)
                    .padding(.bottom, 22)
                }
            }
        }
    }
}

/// Isolated track row owning its own hover state so mouse movement over 3,933 rows is strictly O(1)!
private struct TrackRowItemView: View {
    let track: TrackRecord
    let index: Int
    let resolvedLocalAudioPath: String?
    let isCurrent: Bool
    let isPlaying: Bool
    let isSelected: Bool
    let isOffline: Bool
    let isCached: Bool
    let palette: SkinPalette
    let activeCustomPlaylistID: String?
    let compact: Bool
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onToggleFavorite: () -> Void
    let onAddToPlaylist: () -> Void
    let onRemoveFromPlaylist: (String) -> Void
    let onOpenBatchStudio: () -> Void

    @State private var isHovered = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    var body: some View {
        let isRemote = track.originType == .remote

        HStack(spacing: 10) {
            Group {
                if isCurrent {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .foregroundColor(palette.accent)
                } else {
                    Text("\(index)")
                        .foregroundColor(palette.secondaryText.opacity(0.65))
                }
            }
            .font(.system(size: 11, weight: isCurrent ? .bold : .regular, design: .monospaced))
            .frame(width: compact ? 24 : 30, alignment: .trailing)

            HStack(spacing: 10) {
                AsyncArtworkView(
                    artworkKey: track.artworkKey,
                    localAudioPath: resolvedLocalAudioPath,
                    remoteCoverURL: track.remoteDirectURL.flatMap(URL.init(string:)),
                    size: 36,
                    cornerRadius: 6
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                            .foregroundColor(isCurrent ? palette.accent : palette.primaryText)
                            .lineLimit(1)

                        if isRemote {
                            HStack(spacing: 3) {
                                Image(systemName: track.sourceLabel.contains("NAS") || track.sourceLabel.contains("SMB") ? "externaldrive.connected.to.line.below" : "icloud")
                                    .font(.system(size: 9))
                                if isOffline {
                                    Text("离线").font(.system(size: 8.5, weight: .semibold))
                                } else if isCached {
                                    Circle().fill(Color.green).frame(width: 4.5, height: 4.5)
                                }
                            }
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(isOffline ? Color.gray.opacity(0.22) : Color.cyan.opacity(0.14))
                            .foregroundColor(isOffline ? .secondary : .cyan)
                            .cornerRadius(4)
                            .help(isOffline ? "远端音源离线" : (isCached ? "已缓存" : track.sourceLabel))
                        }
                    }

                    Text(compact ? "\(track.artist) · \(track.album)" : track.album)
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !compact {
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .frame(width: 132, alignment: .leading)
            }

            Text(track.specBadge)
                .font(.system(size: 10, weight: track.isHiRes ? .semibold : .regular, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(track.isHiRes ? Color(hex: "#f59e0b").opacity(0.16) : palette.cardSurface)
                .foregroundColor(track.isHiRes ? Color(hex: "#fbbf24") : palette.secondaryText)
                .cornerRadius(5)
                .lineLimit(1)
                .frame(width: compact ? 88 : 106, alignment: .leading)

            Text(formatClock(track.duration))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(palette.secondaryText)
                .frame(width: 44, alignment: .trailing)

            HStack(spacing: 8) {
                if let pid = activeCustomPlaylistID {
                    Button(action: { onRemoveFromPlaylist(pid) }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovered ? 0.85 : 0.0)
                    .help("移出当前歌单")
                } else {
                    Button(action: onAddToPlaylist) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovered ? 0.85 : 0.0)
                    .help("加入歌单")
                }

                Button(action: onToggleFavorite) {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                        .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText.opacity(isHovered ? 0.7 : 0.28))
                }
                .buttonStyle(.plain)
                .help("红心收藏")
            }
            .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isSelected ? palette.accent.opacity(0.18)
                    : (isCurrent ? palette.accent.opacity(0.09) : (isHovered ? palette.cardSurface : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? palette.accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .opacity(isOffline ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            let mods = NSEvent.modifierFlags
            let hasMultiSelectMod = mods.contains(.command) || mods.contains(.shift)
            if !hasMultiSelectMod && (now - lastTapTime <= NSEvent.doubleClickInterval) {
                lastTapTime = 0
                onDoubleClick()
            } else {
                lastTapTime = now
                onSingleClick()
            }
        }
        .contextMenu {
            Button("立即播放", action: onDoubleClick)
            Button(track.isFavorite ? "取消红心" : "加入红心收藏", action: onToggleFavorite)
            Divider()
            Button("添加到歌单...", action: onAddToPlaylist)
            Button("编辑标签 / 在线刮削...", action: onOpenBatchStudio)
            if track.originType == .local {
                Divider()
                Button("在访达中显示原始文件") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: track.filePath)])
                }
            }
        }
    }
}

// ============================================================================
// 5. PLAY HISTORY VIEW (「历史播放」— Persistent Timeline with Relative Timestamps)
// ============================================================================

public func formatRelativePlayTime(_ timestamp: Double, now: Date = Date()) -> String {
    let date = Date(timeIntervalSince1970: timestamp)
    let diff = now.timeIntervalSince(date)
    if diff < 60 {
        return "刚刚"
    }
    if diff < 3600 {
        return "\(Int(diff / 60)) 分钟前"
    }
    let cal = Calendar.current
    let timeFmt = DateFormatter()
    timeFmt.locale = Locale(identifier: "zh_CN")
    if cal.isDateInToday(date) {
        timeFmt.dateFormat = "今天 HH:mm"
        return timeFmt.string(from: date)
    }
    if cal.isDateInYesterday(date) {
        timeFmt.dateFormat = "昨天 HH:mm"
        return timeFmt.string(from: date)
    }
    if cal.component(.year, from: date) == cal.component(.year, from: now) {
        timeFmt.dateFormat = "MM-dd HH:mm"
        return timeFmt.string(from: date)
    }
    timeFmt.dateFormat = "yyyy-MM-dd"
    return timeFmt.string(from: date)
}

public struct PlayHistoryView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    @State private var showClearConfirm = false

    private var visibleEntries: [PlayHistoryEntry] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.playHistory }
        return store.playHistory.filter { e in
            e.track.title.lowercased().contains(q)
                || e.track.artist.lowercased().contains(q)
                || e.track.album.lowercased().contains(q)
        }
    }

    public var body: some View {
        let entries = visibleEntries
        let queueTracks = entries.map(\.track)

        VStack(spacing: 0) {
            // Action header bar
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.accent)
                Text("最近播放 · \(entries.count) 条记录")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.secondaryText)

                Spacer()

                if !entries.isEmpty {
                    Button(action: {
                        if let first = queueTracks.first {
                            store.playTrack(first, inQueue: queueTracks)
                        }
                    }) {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)

                    Button(action: { showClearConfirm = true }) {
                        Label("清空历史", systemImage: "trash")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 8)

            // Column headers
            HStack(spacing: 10) {
                Text("#")
                    .frame(width: 30, alignment: .trailing)
                Text("歌曲 / 专辑")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("艺术家")
                    .frame(width: 132, alignment: .leading)
                Text("规格")
                    .frame(width: 102, alignment: .leading)
                Text("播放时间")
                    .frame(width: 82, alignment: .trailing)
                Text("操作")
                    .frame(width: 50, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(palette.secondaryText)
            .padding(.horizontal, 24)
            .padding(.vertical, 7)

            Divider().opacity(0.18).padding(.horizontal, 24)

            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 32))
                        .foregroundColor(palette.secondaryText.opacity(0.45))
                    Text(store.searchQuery.isEmpty ? "还没有历史播放记录" : "未找到匹配的历史曲目")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(palette.primaryText.opacity(0.85))
                    Text("播放任意曲目后，这里会自动按时间记录你的听歌足迹")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                            let track = entry.track
                            PlayHistoryRowItemView(
                                entry: entry,
                                index: idx + 1,
                                resolvedLocalAudioPath: store.resolvedLocalAudioPath(for: track),
                                isCurrent: store.currentTrack?.id == track.id,
                                isPlaying: store.playbackState == .playing,
                                isSelected: store.selectedTrackIDs.contains(track.id),
                                palette: palette,
                                onSingleClick: {
                                    let ids = NSEvent.modifierFlags.contains(.shift) ? queueTracks.map(\.id) : []
                                    store.handleTrackRowClick(trackID: track.id, visibleTrackIDs: ids)
                                },
                                onDoubleClick: {
                                    store.playTrack(track, inQueue: queueTracks)
                                },
                                onToggleFavorite: {
                                    store.toggleFavorite(for: track)
                                },
                                onAddToPlaylist: {
                                    let ids = store.selectedTrackIDs.contains(track.id) ? Array(store.selectedTrackIDs) : [track.id]
                                    store.addToPlaylistTrackIDs = ids
                                },
                                onOpenBatchStudio: {
                                    let picked = store.selectedTrackIDs.contains(track.id)
                                        ? queueTracks.filter { store.selectedTrackIDs.contains($0.id) }
                                        : [track]
                                    store.openBatchTagStudio(for: picked)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                    .padding(.bottom, 22)
                }
            }
        }
        .alert("清空历史播放记录？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认清空", role: .destructive) {
                store.clearPlayHistory()
            }
        } message: {
            Text("仅清除历史播放列表，不会删除本地音频文件或影响红心收藏。")
        }
    }
}

private struct PlayHistoryRowItemView: View {
    let entry: PlayHistoryEntry
    let index: Int
    let resolvedLocalAudioPath: String?
    let isCurrent: Bool
    let isPlaying: Bool
    let isSelected: Bool
    let palette: SkinPalette
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onToggleFavorite: () -> Void
    let onAddToPlaylist: () -> Void
    let onOpenBatchStudio: () -> Void

    @State private var isHovered = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    var body: some View {
        let track = entry.track
        HStack(spacing: 10) {
            Group {
                if isCurrent {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .foregroundColor(palette.accent)
                } else {
                    Text("\(index)")
                        .foregroundColor(palette.secondaryText.opacity(0.65))
                }
            }
            .font(.system(size: 11, weight: isCurrent ? .bold : .regular, design: .monospaced))
            .frame(width: 30, alignment: .trailing)

            HStack(spacing: 10) {
                AsyncArtworkView(
                    artworkKey: track.artworkKey,
                    localAudioPath: resolvedLocalAudioPath,
                    remoteCoverURL: track.remoteDirectURL.flatMap(URL.init(string:)),
                    size: 36,
                    cornerRadius: 6
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                        .foregroundColor(isCurrent ? palette.accent : palette.primaryText)
                        .lineLimit(1)
                    Text(track.album)
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.artist)
                .font(.system(size: 12))
                .foregroundColor(palette.secondaryText)
                .lineLimit(1)
                .frame(width: 132, alignment: .leading)

            Text(track.specBadge)
                .font(.system(size: 10, weight: track.isHiRes ? .semibold : .regular, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(track.isHiRes ? Color(hex: "#f59e0b").opacity(0.16) : palette.cardSurface)
                .foregroundColor(track.isHiRes ? Color(hex: "#fbbf24") : palette.secondaryText)
                .cornerRadius(5)
                .lineLimit(1)
                .frame(width: 102, alignment: .leading)

            Text(formatRelativePlayTime(entry.playedAt))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(palette.secondaryText)
                .lineLimit(1)
                .frame(width: 82, alignment: .trailing)

            HStack(spacing: 8) {
                Button(action: onAddToPlaylist) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 0.85 : 0.0)
                .help("加入歌单")

                Button(action: onToggleFavorite) {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                        .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText.opacity(isHovered ? 0.7 : 0.28))
                }
                .buttonStyle(.plain)
                .help("红心收藏")
            }
            .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isSelected ? palette.accent.opacity(0.18)
                    : (isCurrent ? palette.accent.opacity(0.09) : (isHovered ? palette.cardSurface : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? palette.accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            let mods = NSEvent.modifierFlags
            let hasMultiSelectMod = mods.contains(.command) || mods.contains(.shift)
            if !hasMultiSelectMod && (now - lastTapTime <= NSEvent.doubleClickInterval) {
                lastTapTime = 0
                onDoubleClick()
            } else {
                lastTapTime = now
                onSingleClick()
            }
        }
        .contextMenu {
            Button("立即播放", action: onDoubleClick)
            Button(track.isFavorite ? "取消红心" : "加入红心收藏", action: onToggleFavorite)
            Divider()
            Button("添加到歌单...", action: onAddToPlaylist)
            Button("编辑标签 / 在线刮削...", action: onOpenBatchStudio)
            if track.originType == .local {
                Divider()
                Button("在访达中显示原始文件") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: track.filePath)])
                }
            }
        }
    }
}

// ============================================================================
// 6. FULL-WIDTH LOCAL FOLDER BROWSER (Promoted Sources live in Left Sidebar!)
// ============================================================================

public struct LocalFolderBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    public let rootFolderPath: String
    public let palette: SkinPalette

    @State private var selectedSubfolderPath: String?
    @State private var loadedFolderTracks: [TrackRecord] = []

    private var activePath: String {
        selectedSubfolderPath ?? rootFolderPath
    }

    private var visibleTracks: [TrackRecord] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return loadedFolderTracks }
        return loadedFolderTracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

    public var body: some View {
        let treeNode = store.folderTrees.first(where: { $0.path == rootFolderPath })
            ?? store.folderTrees.first(where: { rootFolderPath.hasPrefix($0.path) })
        let displayTracks = visibleTracks

        VStack(spacing: 12) {
            // Full-width single-line status & action bar
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 12))
                    .foregroundColor(palette.accent)
                Text(activePath.isEmpty ? "尚未添加本地目录" : activePath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

                if !activePath.isEmpty {
                    Button(action: {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: activePath)
                    }) {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("在访达中打开此文件夹")

                    Button(action: { Task { await store.importLocalFolders([rootFolderPath]) } }) {
                        Label("增量扫描", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: { store.openBatchTagStudio(for: Array(displayTracks.prefix(200))) }) {
                        Label("批量刮削标签", systemImage: "wand.and.stars")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
                    .disabled(displayTracks.isEmpty)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(palette.cardSurface.opacity(0.75))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Quick subfolder chips (Finder-style instant drilldown!)
            if let root = treeNode, !root.children.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        subfolderChip(label: "全部目录 (\(root.trackCount))", active: activePath == root.path) {
                            selectedSubfolderPath = nil
                        }
                        ForEach(root.children.prefix(32)) { child in
                            subfolderChip(label: "\(child.name) (\(child.trackCount))", active: activePath == child.path) {
                                selectedSubfolderPath = child.path
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }

            // Full-width rich track table (non-compact! Artist + full Spec Badge + Actions!)
            TrackListTableView(store: store, tracks: displayTracks, palette: palette, compact: false)
                .background(palette.cardSurface.opacity(0.3))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .onChange(of: rootFolderPath) { _, _ in
            selectedSubfolderPath = nil
        }
        .task(id: "\(activePath)|\(store.libraryDataRevision)") {
            guard !activePath.isEmpty else { loadedFolderTracks = []; return }
            let db = store.database
            let target = activePath
            let fetched = await Task.detached(priority: .userInitiated) {
                db.fetchTracks(inFolder: target, recursive: true)
            }.value
            loadedFolderTracks = fetched
        }
    }

    private func subfolderChip(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 10))
                Text(label).font(.system(size: 11, weight: active ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? palette.accent : palette.cardSurface)
            .foregroundColor(active ? .white : palette.primaryText)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

// ============================================================================
// 7. Live Full-Width Remote Source Browser Pane (NAS / Cloud / Object Storage)
// ============================================================================

public struct RemoteSourceBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    public let sourceConfig: RemoteSourceConfig
    public let palette: SkinPalette

    @State private var currentPath: String = "/"
    @State private var pathHistory: [String] = []
    @State private var entries: [RemoteEntry] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var isIndexing: Bool = false

    private var isOnline: Bool {
        (store.sourceReachability[sourceConfig.id] ?? .online) == .online
    }

    public var body: some View {
        VStack(spacing: 12) {
            // Crisp compact remote header bar (zero noisy caption paragraphs!)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: goBack) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(pathHistory.isEmpty)

                    Circle().fill(isOnline ? Color.green : Color.orange).frame(width: 7, height: 7)

                    Text(sourceConfig.kind.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.cyan.opacity(0.15))
                        .foregroundColor(.cyan)
                        .cornerRadius(5)

                    Text(sourceConfig.endpointURL.isEmpty ? currentPath : "\(sourceConfig.endpointURL)\(currentPath == "/" ? "" : currentPath)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    Button(action: { loadDirectory(path: currentPath) }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { sourceConfig.includeInUnifiedLibrary },
                        set: { _ in store.toggleRemoteSourceInLibrary(sourceConfig) }
                    )) {
                        Text("并入统一曲库")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .toggleStyle(.checkbox)

                    Button(action: { Task { await store.probeAllRemoteSources() } }) {
                        Text(isOnline ? "在线探测" : "重新探测")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button(action: indexCurrentDirectoryIntoUnifiedLibrary) {
                        Label(isIndexing ? "索引中..." : "同步目录至曲库", systemImage: "tray.and.arrow.down")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
                    .disabled(isIndexing)
                    .accessibilityIdentifier("syncRemoteDirectoryButton")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(palette.cardSurface.opacity(0.75))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Directory & Track Listing
            Group {
                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在连接 \(sourceConfig.name)...")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = errorMessage {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 26))
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundColor(palette.primaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("重试连接") { loadDirectory(path: currentPath) }
                            .buttonStyle(.borderedProminent)
                            .tint(palette.accent)
                            .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entries.isEmpty {
                    Text("此目录下暂无音频文件")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(entries) { entry in
                                remoteEntryRow(entry)
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .background(palette.cardSurface.opacity(0.3))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .onAppear {
            currentPath = sourceConfig.rootPath.isEmpty ? "/" : sourceConfig.rootPath
            loadDirectory(path: currentPath)
        }
        .onChange(of: sourceConfig.id) { _, _ in
            pathHistory.removeAll()
            currentPath = sourceConfig.rootPath.isEmpty ? "/" : sourceConfig.rootPath
            loadDirectory(path: currentPath)
        }
    }

    private func remoteEntryRow(_ entry: RemoteEntry) -> some View {
        let isPlayingThis = store.currentTrack?.id == entry.id
        return HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder.fill" : (isPlayingThis ? "waveform" : "music.note"))
                .foregroundColor(entry.isDirectory ? palette.accent : (isPlayingThis ? palette.accent : palette.secondaryText))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title ?? entry.name)
                    .font(.system(size: 13, weight: isPlayingThis ? .semibold : .regular))
                    .foregroundColor(isPlayingThis ? palette.accent : palette.primaryText)
                    .lineLimit(1)
                if let artist = entry.artist {
                    Text([artist, entry.album].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer()

            if let sz = entry.size, sz > 0 {
                Text(ByteCountFormatter.string(fromByteCount: sz, countStyle: .file))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
            }
            if let dur = entry.duration, dur > 0 {
                Text(formatClock(dur))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(isPlayingThis ? palette.accent.opacity(0.14) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if entry.isDirectory {
                pathHistory.append(currentPath)
                currentPath = entry.path
                loadDirectory(path: entry.path)
            } else {
                store.playRemoteEntry(entry, source: sourceConfig, siblings: entries)
            }
        }
    }

    private func goBack() {
        guard let prev = pathHistory.popLast() else { return }
        currentPath = prev
        loadDirectory(path: prev)
    }

    private func loadDirectory(path: String) {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                guard let provider = store.remoteManager.provider(for: sourceConfig) else {
                    throw AudioSourceError.notFound("未找到数据源处理器，请确认对应云盘插件已启用")
                }
                let list = try await provider.listDirectory(path: path)
                self.entries = list
                store.sourceReachability[sourceConfig.id] = .online
            } catch {
                self.errorMessage = error.localizedDescription
                store.sourceReachability[sourceConfig.id] = .offline
            }
            self.isLoading = false
        }
    }

    private func indexCurrentDirectoryIntoUnifiedLibrary() {
        isIndexing = true
        Task {
            do {
                guard let provider = store.remoteManager.provider(for: sourceConfig) else { return }
                let count = try await store.scanner.indexRemoteDirectory(provider: provider, rootPath: currentPath)
                _ = store.remoteManager.addIndexedPath(sourceId: sourceConfig.id, path: currentPath)
                store.showTemporaryBanner("已同步 \(count) 首曲目至曲库")
                store.refreshLibraryState()
            } catch {
                store.showTemporaryBanner("远程索引失败: \(error.localizedDescription)")
            }
            isIndexing = false
        }
    }
}
