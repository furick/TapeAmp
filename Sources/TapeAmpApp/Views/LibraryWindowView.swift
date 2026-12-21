import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpSources
import TapeAmpLibrary

// ============================================================================
// Standalone macOS Native Library Manager Window (⌘L)
// - 100% Decoupled from Player Skins (always crisp macOS native Light / Dark / System)
// - Calm 3-Group Sidebar (音乐库 / 文件与音源 / 歌单) + Roon Focus Filter + Multi-Select
// - 44px Slim Bottom Status Bar with Draggable Hairline + "播放端 · <Skin>" Capsule
// ============================================================================

public struct LibraryWindowView: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var selectedAlbum: AlbumSummary?
    @State private var selectedArtist: ArtistSummary?
    @State private var showSkinPopover: Bool = false
    @FocusState private var isSearchFocused: Bool

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var effectiveColorScheme: ColorScheme {
        store.libraryAppearance.colorScheme ?? systemColorScheme
    }

    private var palette: SkinPalette {
        LibraryPalette.resolve(for: effectiveColorScheme)
    }

    private var currentVisibleTracks: [TrackRecord] {
        switch store.destination {
        case .allTracks:
            return store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? store.allFilteredTracks
                : store.tracks
        case .playHistory:
            return store.playHistory.map(\.track)
        default:
            return store.tracks
        }
    }

    public var body: some View {
        ZStack {
            if palette.useVibrancy {
                VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                    .ignoresSafeArea()
            } else {
                palette.windowBackground.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebarView
                        .frame(width: 218)

                    Rectangle()
                        .fill(palette.border)
                        .frame(width: 1)

                    VStack(spacing: 0) {
                        topHeaderView

                        if (store.destination == .albums || store.destination == .allTracks) && selectedAlbum == nil {
                            genreAndFocusStrip
                        }

                        ZStack(alignment: .bottom) {
                            centerContentView
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

                            if store.selectedTrackIDs.count >= 2 {
                                floatingBatchActionBar
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .clipped()
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
                }

                // 44px Slim Bottom Status Bar (Independent from Skinned Player Dock!)
                LibrarySlimStatusBar(
                    store: store,
                    palette: palette,
                    showSkinPopover: $showSkinPopover
                )
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(keyboardShortcutsLayer)
        .preferredColorScheme(store.libraryAppearance.colorScheme)
        .modifier(TapeAmpGlobalModalsModifier(store: store))
        .onChange(of: store.searchFocusToken) { _, _ in
            if NSApp.keyWindow?.title == "TapeAmp 曲库" {
                isSearchFocused = true
            }
        }
    }

    // MARK: - Keyboard Shortcuts (⌘F, Return, Esc, ⌘⇧T, ⌘⇧M)

    private var keyboardShortcutsLayer: some View {
        Group {
            Button("") {
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: [.command])

            Button("") {
                showSkinPopover.toggle()
                store.showFilterPopover = false
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("") {
                store.onToggleMiniPlayer?()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Button("") {
                if showSkinPopover || store.showFilterPopover {
                    showSkinPopover = false
                    store.showFilterPopover = false
                } else {
                    store.clearTrackSelection()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])

            Button("") {
                if !isSearchFocused {
                    _ = store.playSingleSelectedTrackIfAny(in: currentVisibleTracks)
                }
            }
            .keyboardShortcut(.return, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Calm 3-Group Sidebar (音乐库 + 文件与音源 + 歌单)

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("TapeAmp 曲库")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.secondaryText.opacity(0.8))
            }
            .padding(.horizontal, 16)
            .padding(.top, 26)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Group 1: Unified Music Library
                    VStack(alignment: .leading, spacing: 3) {
                        Text("音乐库")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(palette.secondaryText.opacity(0.75))
                            .padding(.horizontal, 12)
                            .padding(.bottom, 3)

                        sidebarRow("全部歌曲", icon: "music.note.list", dest: .allTracks, badge: "\(store.stats.totalTracks)")
                        sidebarRow("专辑", icon: "square.grid.2x2", dest: .albums, badge: "\(store.stats.totalAlbums)")
                        sidebarRow("艺术家", icon: "person.2", dest: .artists, badge: "\(store.artists.count)")
                        sidebarRow("红心收藏", icon: "heart.fill", dest: .favorites, badge: "\(store.stats.favoriteTracks)", iconColor: Color(hex: "#f43f5e"))
                        sidebarRow("历史播放", icon: "clock.arrow.circlepath", dest: .playHistory, badge: "\(store.playHistory.count)")
                    }

                    // Group 2: Local Folders, LAN NAS & Cloud Sources
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("文件与音源")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(palette.secondaryText.opacity(0.75))
                            Spacer()
                            Menu {
                                Button("添加本地音乐目录…") {
                                    store.pickAndImportLocalFolder()
                                }
                                Button("添加 NAS / 网盘 / 对象存储…") {
                                    store.showAddRemoteSourceSheet = true
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(palette.secondaryText)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("添加本地音乐目录或远端音源")
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 3)

                        if store.watchedFolders.isEmpty {
                            LibrarySidebarRowButton(
                                title: "添加本地音乐目录",
                                icon: "folder.badge.plus",
                                badge: nil,
                                iconColor: palette.secondaryText.opacity(0.75),
                                statusDotColor: nil,
                                active: false,
                                palette: palette
                            ) {
                                store.pickAndImportLocalFolder()
                            }
                        } else {
                            ForEach(store.watchedFolders, id: \.self) { folderPath in
                                let folderName = (folderPath as NSString).lastPathComponent
                                let treeCount = store.folderTrees.first(where: { $0.path == folderPath })?.trackCount ?? 0
                                sidebarRow(
                                    folderName.isEmpty ? folderPath : folderName,
                                    icon: "folder.fill",
                                    dest: .localFolder(folderPath),
                                    badge: treeCount > 0 ? "\(treeCount)" : nil,
                                    iconColor: palette.accent,
                                    statusDotColor: .green
                                )
                                .contextMenu {
                                    Button("增量扫描此目录") {
                                        Task { await store.importLocalFolders([folderPath]) }
                                    }
                                    Button("批量刮削此目录标签") {
                                        let folderTracks = store.database.fetchTracks(inFolder: folderPath, recursive: true)
                                        store.openBatchTagStudio(for: Array(folderTracks.prefix(100)))
                                    }
                                    Divider()
                                    Button("从曲库移除此目录", role: .destructive) {
                                        store.removeWatchedLocalFolder(folderPath)
                                    }
                                }
                            }
                        }

                        ForEach(store.remoteSources) { src in
                            let online = (store.sourceReachability[src.id] ?? .online) == .online
                            sidebarRow(
                                src.name,
                                icon: src.kind.systemIcon,
                                dest: .remoteSource(src.id),
                                badge: src.includeInUnifiedLibrary ? "曲库" : nil,
                                iconColor: online ? Color(hex: "#38bdf8") : palette.secondaryText.opacity(0.5),
                                statusDotColor: online ? .green : .gray
                            )
                            .contextMenu {
                                Button(src.includeInUnifiedLibrary ? "设为仅目录浏览" : "并入统一曲库") {
                                    store.toggleRemoteSourceInLibrary(src)
                                }
                                Button("重新探测在线状态") {
                                    Task { await store.probeAllRemoteSources() }
                                }
                                Divider()
                                Button("移除此音源", role: .destructive) {
                                    store.removeRemoteSource(src)
                                }
                            }
                        }

                        if store.remoteSources.isEmpty {
                            LibrarySidebarRowButton(
                                title: "添加 NAS / 网盘",
                                icon: "plus.circle",
                                badge: nil,
                                iconColor: palette.secondaryText.opacity(0.7),
                                statusDotColor: nil,
                                active: false,
                                palette: palette
                            ) {
                                store.showAddRemoteSourceSheet = true
                            }
                        }
                    }

                    // Group 3: Custom & Smart Playlists
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("歌单")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(palette.secondaryText.opacity(0.75))
                            Spacer()
                            Button(action: { store.showCreatePlaylistSheet = true }) {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(palette.secondaryText)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("新建自建或智能歌单")
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 3)

                        ForEach(store.playlists) { pl in
                            sidebarRow(pl.name, icon: "music.note", dest: .playlist(pl.id), badge: "\(pl.trackCount)")
                        }
                        ForEach(store.smartPlaylists) { sp in
                            sidebarRow(sp.name, icon: "sparkles", dest: .smartPlaylist(sp.id), iconColor: Color(hex: "#f59e0b"))
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 16)
            }

            // Quiet Bottom Source Status / Live Scan Footer
            if let prog = store.scanProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(prog.scannedCount), total: Double(max(1, prog.totalCount)))
                        .controlSize(.small)
                    Text("流式索引 \(prog.scannedCount)/\(prog.totalCount)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                }
                .padding(12)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    let srcCount = max(1, store.watchedFolders.count) + store.remoteSources.count
                    Text("\(srcCount) 音源就绪")
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText)
                    Spacer()
                    Button(action: { store.showAudioSettingsSheet = true }) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11))
                            .foregroundColor(store.isEQEnabled ? palette.accent : palette.secondaryText.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("声音与均衡器设置 (⌘,)")

                    Button(action: { store.showPluginManagerSheet = true }) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("插件中心")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background(palette.sidebarBackground)
    }

    private func sidebarRow(
        _ title: String,
        icon: String,
        dest: SidebarDestination,
        badge: String? = nil,
        iconColor: Color? = nil,
        statusDotColor: Color? = nil
    ) -> some View {
        LibrarySidebarRowButton(
            title: title,
            icon: icon,
            badge: badge,
            iconColor: iconColor,
            statusDotColor: statusDotColor,
            active: store.destination == dest,
            palette: palette
        ) {
            selectedAlbum = nil
            selectedArtist = nil
            store.destination = dest
            store.reloadTracksForCurrentDestination()
        }
    }

    // MARK: - Single-Line 54px Native Header (Focus Filter + Search + Folder/Tag + Appearance Toggle)

    private var currentHeaderTitle: String {
        switch store.destination {
        case .allTracks: return "全部歌曲"
        case .albums: return selectedAlbum?.album ?? "专辑"
        case .artists: return selectedArtist?.name ?? "艺术家"
        case .favorites: return "红心收藏"
        case .playHistory: return "历史播放"
        case .localFolder(let path):
            let name = (path as NSString).lastPathComponent
            return name.isEmpty ? path : name
        case .remoteSource(let sid):
            return store.remoteSources.first(where: { $0.id == sid })?.name ?? "远端音源"
        case .playlist(let pid): return store.playlists.first(where: { $0.id == pid })?.name ?? "歌单"
        case .smartPlaylist(let spid): return store.smartPlaylists.first(where: { $0.id == spid })?.name ?? "智能歌单"
        }
    }

    private var activeSourceScopeShortLabel: String {
        switch store.libraryFilter.sourceScope {
        case .all: return "筛选与排序"
        case .localOnly: return "仅本地"
        case .source(let sid): return store.remoteSources.first(where: { $0.id == sid })?.name ?? "指定音源"
        }
    }

    private var topHeaderView: some View {
        HStack(spacing: 10) {
            Text(currentHeaderTitle)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.primaryText)
                .lineLimit(1)

            Spacer()

            // Roon Focus Style Filter & Sort Popover Button
            if (store.destination == .albums || store.destination == .allTracks) && selectedAlbum == nil {
                Button(action: {
                    store.showFilterPopover.toggle()
                    showSkinPopover = false
                }) {
                    HStack(spacing: 5) {
                        if store.libraryFilter.hasActiveFilters {
                            Circle().fill(palette.accent).frame(width: 6, height: 6)
                        }
                        Text(activeSourceScopeShortLabel)
                            .font(.system(size: 11.5, weight: store.libraryFilter.hasActiveFilters ? .semibold : .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(store.libraryFilter.hasActiveFilters ? palette.accent.opacity(0.16) : palette.cardSurface)
                    .foregroundColor(store.libraryFilter.hasActiveFilters ? palette.accent : palette.primaryText)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $store.showFilterPopover, arrowEdge: .bottom) {
                    LibraryFilterPopoverView(store: store, palette: palette)
                }
            }

            // Sleek ⌘F Search Capsule
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.secondaryText)
                TextField("搜索歌曲、歌手…", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(palette.primaryText)
                    .focused($isSearchFocused)
                    .onChange(of: store.searchQuery) { _, _ in
                        store.reloadTracksForCurrentDestination()
                    }
                if !store.searchQuery.isEmpty {
                    Button(action: { store.searchQuery = ""; store.reloadTracksForCurrentDestination() }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("⌘F")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(palette.secondaryText.opacity(0.55))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(palette.cardSurface)
            .cornerRadius(16)
            .frame(width: 204)

            // Quick Add Local Folder & Batch Tag Actions
            Button(action: { store.pickAndImportLocalFolder() }) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 13))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("添加本地音乐文件夹")

            Button(action: openBatchTagForCurrentContext) {
                Image(systemName: "tag")
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.selectedTrackIDs.isEmpty && currentVisibleTracks.isEmpty)
            .help("批量标签与在线刮削")

            // Native Library Appearance Switcher (跟随系统 / 浅色 / 深色)
            Menu {
                ForEach(LibraryAppearanceMode.allCases) { mode in
                    Button {
                        store.libraryAppearance = mode
                    } label: {
                        if store.libraryAppearance == mode {
                            Label(mode.rawValue, systemImage: "checkmark")
                        } else {
                            Text(mode.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: appearanceIconName)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(store.libraryAppearance.rawValue)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(palette.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 5.5)
                .background(palette.cardSurface)
                .cornerRadius(7)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("曲库窗口外观（独立于播放端皮肤）")
        }
        .padding(.horizontal, 24)
        .frame(height: 54)
        .overlay(Rectangle().fill(palette.border).frame(height: 1), alignment: .bottom)
    }

    private var appearanceIconName: String {
        switch store.libraryAppearance {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    private func openBatchTagForCurrentContext() {
        if !store.selectedTrackIDs.isEmpty {
            store.openBatchTagStudio(trackIDs: Array(store.selectedTrackIDs))
        } else {
            let batch = Array(currentVisibleTracks.prefix(100))
            guard !batch.isEmpty else { return }
            store.openBatchTagStudio(for: batch)
        }
    }

    // MARK: - Genre & Active Focus Sub-Strip

    private var genreAndFocusStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    genrePill(title: "全部", isActive: store.libraryFilter.genre == nil) {
                        store.applyLibraryFilter { $0.genre = nil }
                    }
                    let genres = store.availableGenres.isEmpty ? ["华语流行", "摇滚", "爵士", "民谣"] : store.availableGenres
                    ForEach(genres, id: \.self) { g in
                        genrePill(title: g, isActive: store.libraryFilter.genre == g) {
                            store.applyLibraryFilter { $0.genre = ($0.genre == g ? nil : g) }
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if store.libraryFilter.sourceScope != .all {
                    Button(action: { store.applyLibraryFilter { $0.sourceScope = .all } }) {
                        HStack(spacing: 4) {
                            Text("音源：\(activeSourceScopeShortLabel)")
                            Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(palette.accent.opacity(0.16))
                        .foregroundColor(palette.accent)
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                } else if !store.remoteSources.isEmpty {
                    Button(action: { store.applyLibraryFilter { $0.sourceScope = .localOnly } }) {
                        Text("仅看本地")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(palette.cardSurface)
                            .foregroundColor(palette.secondaryText)
                            .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                }

                if store.libraryFilter.specFilter != .all {
                    Button(action: { store.applyLibraryFilter { $0.specFilter = .all } }) {
                        HStack(spacing: 4) {
                            Text(store.libraryFilter.specFilter.rawValue)
                            Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#f59e0b").opacity(0.16))
                        .foregroundColor(Color(hex: "#fbbf24"))
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private func genrePill(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .background(isActive ? palette.accent : palette.cardSurface)
                .foregroundColor(isActive ? .white : palette.secondaryText)
                .cornerRadius(14)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Center View Router

    @ViewBuilder
    private var centerContentView: some View {
        switch store.destination {
        case .allTracks:
            let list = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? store.allFilteredTracks
                : store.tracks
            if list.isEmpty && store.watchedFolders.isEmpty && store.remoteSources.isEmpty {
                emptyOnboardingLibraryView
            } else {
                TrackListTableView(store: store, tracks: list, palette: palette)
            }
        case .albums:
            AlbumWallView(store: store, palette: palette, selectedAlbum: $selectedAlbum)
        case .artists:
            ArtistBrowserView(store: store, palette: palette, selectedArtist: $selectedArtist)
        case .favorites:
            TrackListTableView(store: store, tracks: store.tracks, palette: palette)
        case .playHistory:
            PlayHistoryView(store: store, palette: palette)
        case .localFolder(let path):
            LocalFolderBrowserView(store: store, rootFolderPath: path, palette: palette)
        case .remoteSource(let sid):
            if let src = store.remoteSources.first(where: { $0.id == sid }) {
                RemoteSourceBrowserView(store: store, sourceConfig: src, palette: palette)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.wifi")
                        .font(.system(size: 32))
                        .foregroundColor(palette.secondaryText.opacity(0.6))
                    Text("该远端音源已移除或不可用")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .playlist(let pid):
            let pl = store.playlists.first(where: { $0.id == pid })
            PlaylistDetailView(store: store, playlist: pl, smartPlaylist: nil, tracks: store.tracks, palette: palette)
        case .smartPlaylist(let spid):
            let sp = store.smartPlaylists.first(where: { $0.id == spid })
            PlaylistDetailView(store: store, playlist: nil, smartPlaylist: sp, tracks: store.tracks, palette: palette)
        }
    }

    private var emptyOnboardingLibraryView: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.house")
                .font(.system(size: 42, weight: .light))
                .foregroundColor(palette.accent.opacity(0.85))
            Text("欢迎来到 TapeAmp 独立曲库")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(palette.primaryText)
            Text("拖拽音乐文件夹到此窗口，或选择本地目录 / NAS / 网盘音源开始无损索引")
                .font(.system(size: 12.5))
                .foregroundColor(palette.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                Button(action: { store.pickAndImportLocalFolder() }) {
                    Label("添加本地音乐目录…", systemImage: "folder.badge.plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)

                Button(action: { store.showAddRemoteSourceSheet = true }) {
                    Label("连接 NAS / 网盘…", systemImage: "externaldrive.badge.wifi")
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Progressive Multi-Select Floating Bar (>= 2 tracks selected)

    private var floatingBatchActionBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(store.selectedTrackIDs.count) 首")
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(palette.accent)
                .cornerRadius(6)

            Text("批量播放、归入歌单或在线刮削标签")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.78))
                .lineLimit(1)

            Spacer()

            Button(action: playSelectedTracks) {
                Label("播放", systemImage: "play.fill")
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)

            Button("+ 加入歌单") {
                store.addToPlaylistTrackIDs = Array(store.selectedTrackIDs)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)

            Button("批量刮削标签") {
                store.openBatchTagStudio(trackIDs: Array(store.selectedTrackIDs))
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.accent)
            .controlSize(.small)

            Button("取消") {
                store.clearTrackSelection()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundColor(.white.opacity(0.75))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(red: 0.11, green: 0.13, blue: 0.18).opacity(0.96))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private func playSelectedTracks() {
        let selectedSet = store.selectedTrackIDs
        let ordered = currentVisibleTracks.filter { selectedSet.contains($0.id) }
        if let first = ordered.first {
            store.playTrack(first, inQueue: ordered)
            return
        }
        let ids = Array(selectedSet)
        let db = store.database
        Task.detached(priority: .userInitiated) { [store] in
            let fetched = db.fetchTracksWithLyrics(ids: ids)
            await MainActor.run {
                if let first = fetched.first {
                    store.playTrack(first, inQueue: fetched)
                }
            }
        }
    }
}

// ============================================================================
// 44px Slim Bottom Status Bar for Standalone Library Window
// ============================================================================

public struct LibrarySlimStatusBar: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    @Binding public var showSkinPopover: Bool

    public init(store: TapeAmpStore, palette: SkinPalette, showSkinPopover: Binding<Bool>) {
        self.store = store
        self.palette = palette
        self._showSkinPopover = showSkinPopover
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top-edge 2.5px draggable progress hairline (isolated clock observer)
            DockScrubberBar(
                clock: store.clock,
                accent: palette.accent,
                border: palette.border,
                height: 5,
                restingThickness: 2.5,
                hoveredThickness: 4.5
            ) { targetSec in
                store.seek(to: targetSec)
            }

            HStack(spacing: 14) {
                // Left: 32px Cover + Title/Artist/Spec (click focuses Skinned Player!) + Heart
                HStack(spacing: 9) {
                    Button(action: { store.onFocusPlayerWindow?() }) {
                        HStack(spacing: 9) {
                            Group {
                                if let img = store.currentArtworkImage {
                                    Image(nsImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else {
                                    palette.cardSurface
                                        .overlay(
                                            Image(systemName: "music.note")
                                                .font(.system(size: 12))
                                                .foregroundColor(palette.secondaryText)
                                        )
                                }
                            }
                            .frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(store.currentTrack?.title ?? "TapeAmp")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(palette.primaryText)
                                    .lineLimit(1)
                                Text(store.currentTrack.map { "\($0.artist) · \($0.specBadge)" } ?? "双击曲目开始播放")
                                    .font(.system(size: 10))
                                    .foregroundColor(palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("聚焦到当前播放端窗口 (⌘1)")

                    if let track = store.currentTrack {
                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 12))
                                .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                    }
                }
                .frame(minWidth: 210, maxWidth: 320, alignment: .leading)

                Spacer(minLength: 8)

                // Center: Prev / Play-Pause / Next
                HStack(spacing: 12) {
                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 13))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 26))
                            .foregroundColor(palette.accent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 13))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")
                }

                Spacer(minLength: 8)

                // Right: Prominent「播放端 · <Skin>」Capsule + Skin Switcher Popover (⌘⇧T)
                HStack(spacing: 8) {
                    Button(action: { store.onFocusPlayerWindow?() }) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(store.activeSkin.swatchColor)
                                .frame(width: 7, height: 7)
                            Text("播放端 · \(store.activeSkin.rawValue)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(palette.primaryText)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(palette.accent)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(palette.accent.opacity(0.13))
                        .overlay(
                            Capsule()
                                .stroke(palette.accent.opacity(0.42), lineWidth: 1)
                        )
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("显示并聚焦独立皮肤播放端窗口 (⌘1)")

                    Button(action: {
                        showSkinPopover.toggle()
                        store.showFilterPopover = false
                    }) {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 13))
                            .foregroundColor(showSkinPopover ? palette.accent : palette.secondaryText)
                            .frame(width: 28, height: 26)
                            .background(showSkinPopover ? palette.accent.opacity(0.16) : palette.cardSurface)
                            .cornerRadius(7)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("切换播放端皮肤外观 (⌘⇧T)")
                    .popover(isPresented: $showSkinPopover, arrowEdge: .top) {
                        SkinSwitcherPopoverView(store: store, palette: palette) {
                            showSkinPopover = false
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 39)
        }
        .frame(height: 44)
        .background(palette.dockBackground)
    }
}

private struct LibrarySidebarRowButton: View {
    let title: String
    let icon: String
    let badge: String?
    let iconColor: Color?
    var statusDotColor: Color? = nil
    let active: Bool
    let palette: SkinPalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let dot = statusDotColor {
                    Circle()
                        .fill(dot)
                        .frame(width: 5.5, height: 5.5)
                }
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundColor(iconColor ?? (active ? palette.accent : palette.secondaryText))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? palette.primaryText : palette.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge, badge != "0" {
                    Text(badge)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(active ? palette.accent : palette.secondaryText.opacity(0.65))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        active
                            ? palette.accent.opacity(0.18)
                            : (isHovered ? palette.cardSurface : Color.white.opacity(0.001))
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { isHovered = $0 }
    }
}
