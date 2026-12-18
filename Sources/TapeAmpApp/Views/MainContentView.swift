import SwiftUI
import UniformTypeIdentifiers
import TapeAmpAudio
import TapeAmpSources
import TapeAmpLibrary

/// Root TapeAmp v2 Main Window View:
/// - Full-window Walkman 3D Cassette Deck & Winamp 3-Module modes
/// - Calm 2-pane Infuse × Roon modern workspace for Liquid Glass Light/Dark, Ambient Glow, Minimal Pure & HiFi Studio
/// - In-window Skin Switcher Popover (⌘⇧T), Roon Focus Filter Popover, macOS native multi-select (>=2 floating bar)
public struct MainContentView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var selectedAlbum: AlbumSummary?
    @State private var selectedArtist: ArtistSummary?
    @State private var isDropTargeted = false
    @FocusState private var isSearchFocused: Bool

    private var palette: SkinPalette {
        SkinPalette.resolve(
            skin: store.activeSkin,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    public var body: some View {
        ZStack {
            if store.isMiniPlayerVisible {
                MiniPlayerContentView(store: store)
            } else if store.showImmersiveView {
                ImmersiveNowPlayingView(store: store, palette: palette)
                    .transition(.opacity)
            } else if store.activeSkin == .cassetteDeck {
                WalkmanFullWindowView(store: store)
            } else if store.activeSkin == .winampClassic {
                WinampFullWindowView(store: store, palette: palette)
            } else {
                modernWorkspaceShell
            }

            // Floating status toast banner
            if let banner = store.statusBanner {
                VStack {
                    Text(banner)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.84))
                        .cornerRadius(20)
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                        .padding(.top, 14)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(palette.accent, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .background(palette.accent.opacity(0.08))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 38))
                                .foregroundColor(palette.accent)
                            Text("松开以添加音乐文件夹")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(palette.primaryText)
                        }
                    )
                    .padding(14)
            }
        }
        // Hidden keyboard shortcut triggers for macOS native ergonomics (⌘⇧T, ⌘F, Return, Esc)
        .background(keyboardShortcutsLayer)
        .onChange(of: store.searchFocusToken) { _, _ in
            isSearchFocused = true
        }
        .preferredColorScheme(
            store.activeSkin == .cassetteDeck
                ? (store.walkmanColorway.isDay ? .light : .dark)
                : (store.activeSkin.isDarkPreferred ? .dark : .light)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            var collected: [URL] = []
            let group = DispatchGroup()
            for p in providers {
                group.enter()
                p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        collected.append(url)
                    } else if let url = item as? URL {
                        collected.append(url)
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                store.handleDroppedURLs(collected)
            }
            return true
        }
        .sheet(item: Binding(
            get: { store.batchStudioTracks.map { BatchSheetBox(tracks: $0) } },
            set: { if $0 == nil { store.batchStudioTracks = nil } }
        )) { box in
            BatchTagStudioSheet(store: store, tracks: box.tracks)
        }
        .sheet(item: Binding(
            get: { store.addToPlaylistTrackIDs.map { PlaylistAddBox(trackIDs: $0) } },
            set: { if $0 == nil { store.addToPlaylistTrackIDs = nil } }
        )) { box in
            AddToPlaylistSheet(store: store, trackIDs: box.trackIDs)
        }
        .sheet(isPresented: $store.showCreatePlaylistSheet) {
            CreatePlaylistSheet(store: store)
        }
        .sheet(isPresented: $store.showAddRemoteSourceSheet) {
            AddRemoteSourceSheet(store: store)
        }
        .sheet(isPresented: $store.showAudioSettingsSheet) {
            AudioSettingsAndSignalPathSheet(store: store)
        }
        .sheet(isPresented: $store.showPluginManagerSheet) {
            PluginManagerSheet(store: store)
        }
        .sheet(isPresented: $store.showSkinCenterSheet) {
            SkinCenterSheet(store: store)
        }
    }

    private var keyboardShortcutsLayer: some View {
        Group {
            Button("") {
                store.showSkinPopover.toggle()
                store.showFilterPopover = false
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("") {
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: [.command])

            Button("") {
                if store.showSkinPopover || store.showFilterPopover {
                    store.showSkinPopover = false
                    store.showFilterPopover = false
                } else if store.activeRightPanel != nil {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.closeRightPanel()
                    }
                } else if store.showImmersiveView {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        store.showImmersiveView = false
                    }
                } else {
                    store.clearTrackSelection()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])

            Button("") {
                if !isSearchFocused {
                    _ = store.playSingleSelectedTrackIfAny(in: store.tracks)
                }
            }
            .keyboardShortcut(.return, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Calm 2-Pane Modern Workspace (Liquid Glass / Ambient / Minimal / HiFi)

    private var modernWorkspaceShell: some View {
        ZStack {
            skinBackgroundView

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebarView
                        .frame(width: 216)

                    Rectangle()
                        .fill(palette.border)
                        .frame(width: 1)

                    VStack(spacing: 0) {
                        topHeaderView

                        // Dedicated Genre & Active Focus Strip (zero header collisions!)
                        if (store.destination == .albums || store.destination == .allTracks) && selectedAlbum == nil {
                            genreAndFocusStrip
                        }

                        // HiFi Studio Exclusive Symmetric Dual VU Top Bridge
                        if store.activeSkin == .hifiStudio {
                            hifiVUTopBridge
                        }

                        // Center View + Floating >= 2 Multi-Select Action Pill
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

                    // Dedicated Single-Purpose Right Slide-Over Panel (Queue/History OR Comments — opened from Bottom Dock)
                    if let panel = store.activeRightPanel {
                        Rectangle()
                            .fill(palette.border)
                            .frame(width: 1)
                        RightSidePanelView(store: store, mode: panel, palette: palette)
                            .frame(width: 310)
                            .transition(.move(edge: .trailing))
                    }
                }

                // 74px Precision Now Playing Dock with Top-Edge Hairline Scrubber
                precisionNowPlayingDock
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }

    @ViewBuilder
    private var skinBackgroundView: some View {
        if palette.useVibrancy {
            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        } else if store.activeSkin == .ambientGlow {
            LinearGradient(
                colors: [
                    store.ambientPrimaryColor.opacity(0.68),
                    Color(red: 0.055, green: 0.062, blue: 0.088),
                    store.ambientAccentColor.opacity(0.18)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        } else {
            palette.windowBackground.ignoresSafeArea()
        }
    }

    // MARK: - Calm 3-Group Sidebar (音乐库 + 文件与音源 + 歌单)

    private var sidebarView: some View {
        VStack(spacing: 0) {
            // Room for macOS traffic lights + subtle wordmark
            HStack {
                Spacer()
                Text("TapeAmp")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.secondaryText.opacity(0.75))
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

                    // Group 2: Promoted Local Folders, LAN NAS & Cloud Sources (gives center browser full width!)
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
                            SidebarNavRowButton(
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
                            SidebarNavRowButton(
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
        SidebarNavRowButton(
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

    // MARK: - Single-Line 54px Clean Header + Popovers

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

    private var topHeaderView: some View {
        HStack(spacing: 10) {
            Text(currentHeaderTitle)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.primaryText)
                .lineLimit(1)

            Spacer()

            // Roon Focus Style Filter & Sort Popover Button (Albums & All Tracks)
            if (store.destination == .albums || store.destination == .allTracks) && selectedAlbum == nil {
                Button(action: {
                    store.showFilterPopover.toggle()
                    store.showSkinPopover = false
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

            // Sleek Search Capsule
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
            .frame(width: 196)

            // Quiet Borderless Action Icons: Skin Switcher (⌘⇧T) + MusicTag + Mini Player + Right Drawer
            Button(action: {
                store.showSkinPopover.toggle()
                store.showFilterPopover = false
            }) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 13.5))
                    .foregroundColor(store.showSkinPopover ? palette.accent : palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(store.showSkinPopover ? palette.accent.opacity(0.16) : Color.white.opacity(0.001))
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换皮肤外观 (⌘⇧T)")
            .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(store: store, palette: palette)
            }

            Button(action: {
                let target = store.selectedTrackIDs.isEmpty ? Array(store.tracks.prefix(150)) : store.tracks.filter { store.selectedTrackIDs.contains($0.id) }
                store.openBatchTagStudio(for: target)
            }) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 13.5))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.001))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("MusicTag 批量标签与在线刮削")

            Button(action: { store.onToggleMiniPlayer?() }) {
                Image(systemName: "pip")
                    .font(.system(size: 13.5))
                    .foregroundColor(store.isMiniPlayerVisible ? palette.accent : palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.001))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换极简迷你模式 (⌘⇧M)")
        }
        .padding(.horizontal, 24)
        .frame(height: 54)
        .overlay(Rectangle().fill(palette.border).frame(height: 1), alignment: .bottom)
    }

    private var activeSourceScopeShortLabel: String {
        switch store.libraryFilter.sourceScope {
        case .all: return "筛选与排序"
        case .localOnly: return "仅本地"
        case .source(let sid): return store.remoteSources.first(where: { $0.id == sid })?.name ?? "指定音源"
        }
    }

    // MARK: - Spacious Genre & Active Focus Sub-Strip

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

            // Quick "Local Only" Focus toggle or active removable chips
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

    // MARK: - HiFi Studio Symmetric Dual Analog VU Top Bridge

    private var hifiVUTopBridge: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("TAPEAMP · HIFI STUDIO")
                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                    .foregroundColor(Color(hex: "#38bdf8"))
                Text(store.currentTrack.map {
                    store.isEQEnabled ? "EQ · \(store.activeEQShortLabel) · \($0.specBadge)" : "无损直出 · \($0.specBadge)"
                } ?? "等待无损音频输入")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
            }
            Spacer()
            HiFiVUMeterBridgeSubView(clock: store.clock)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.15, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.11)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1), alignment: .bottom)
    }

    // MARK: - Center View Router (Pure SwiftUI)

    @ViewBuilder
    private var centerContentView: some View {
        switch store.destination {
        case .allTracks:
            let list = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? store.allFilteredTracks
                : store.tracks
            TrackListTableView(store: store, tracks: list, palette: palette)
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

    // MARK: - Progressive Multi-Select Floating Bar (ONLY when >= 2 tracks selected!)

    private var floatingBatchActionBar: some View {
        HStack(spacing: 12) {
            Text("已选 \(store.selectedTrackIDs.count) 首")
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(palette.accent)
                .cornerRadius(6)

            Text("批量整理标签或归入歌单")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.78))

            Spacer()

            Button("+ 加入歌单") {
                store.addToPlaylistTrackIDs = Array(store.selectedTrackIDs)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)

            Button("打开 MusicTag 工作台") {
                let pool: [TrackRecord]
                if store.destination == .playHistory {
                    pool = store.playHistory.map(\.track)
                } else if store.destination == .allTracks && store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pool = store.allFilteredTracks
                } else {
                    pool = store.tracks
                }
                let picked = pool.filter { store.selectedTrackIDs.contains($0.id) }
                store.openBatchTagStudio(for: picked)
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

    // MARK: - 74px Precision Now Playing Dock (Top-Edge Hairline Scrubber)

    private var precisionNowPlayingDock: some View {
        VStack(spacing: 0) {
            // Top-Edge Hairline Precision Scrubber (isolated clock observer — 0 Hz impact on library views!)
            DockScrubberBar(
                clock: store.clock,
                accent: palette.accent,
                border: palette.border
            ) { targetSec in
                store.seek(to: targetSec)
            }

            HStack(spacing: 16) {
                // Left: Expandable Artwork (→ Song Detail & Lyrics Page) + Title/Artist + Heart + Comments
                HStack(spacing: 11) {
                    DockExpandableArtworkButton(
                        image: store.currentArtworkImage,
                        enabled: store.currentTrack != nil,
                        cardSurface: palette.cardSurface,
                        secondaryText: palette.secondaryText
                    ) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            store.showImmersiveView = true
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.currentTrack?.title ?? "TapeAmp")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)
                        Text(store.currentTrack.map { "\($0.artist) · \($0.specBadge)" } ?? "选择曲目开始播放")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(1)
                    }

                    if let track = store.currentTrack {
                        HStack(spacing: 4) {
                            Button(action: { store.toggleFavorite(for: track) }) {
                                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 13))
                                    .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText)
                                    .frame(width: 26, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(track.isFavorite ? "取消红心收藏" : "红心收藏")

                            if let commentsPlugin = store.primaryCommentsPlugin {
                                let isCommentsOpen = store.activeRightPanel == .comments(commentsPlugin.id)
                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        store.toggleCommentsPanel(pluginId: commentsPlugin.id)
                                    }
                                }) {
                                    Image(systemName: isCommentsOpen ? "bubble.left.fill" : "bubble.left")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(isCommentsOpen ? palette.accent : palette.secondaryText)
                                        .frame(width: 26, height: 26)
                                        .background(isCommentsOpen ? palette.accent.opacity(0.14) : Color.clear)
                                        .cornerRadius(6)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("歌曲热评")
                            }
                        }
                    }
                }
                .frame(minWidth: 230, maxWidth: 300, alignment: .leading)

                Spacer(minLength: 10)

                // Center: Clean Transport Controls + Isolated Crisp Clock
                HStack(spacing: 12) {
                    DockTimeReadout(clock: store.clock, showDuration: false, color: palette.secondaryText)
                        .frame(width: 36, alignment: .trailing)

                    Button(action: { store.isShuffled.toggle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12))
                            .foregroundColor(store.isShuffled ? palette.accent : palette.secondaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 15))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(palette.accent)
                            .contentShape(Circle())
                    }.buttonStyle(.plain)

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    Button(action: cycleRepeatMode) {
                        Image(systemName: store.repeatMode.icon)
                            .font(.system(size: 12))
                            .foregroundColor(store.repeatMode == .off ? palette.secondaryText : palette.accent)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    DockTimeReadout(clock: store.clock, showDuration: true, color: palette.secondaryText)
                        .frame(width: 36, alignment: .leading)
                }

                Spacer(minLength: 10)

                // Right: EQ Module + System Volume + [词] Desktop Lyrics + ☰ Play Queue
                HStack(spacing: 10) {
                    eqModuleButton

                    DockVolumeControlView(
                        volume: Binding(get: { store.volume }, set: { store.setVolume($0) }),
                        accent: palette.accent,
                        secondaryText: palette.secondaryText
                    )

                    DesktopLyricsBadgeButton(
                        store: store,
                        accent: palette.accent,
                        secondaryText: palette.secondaryText
                    )

                    let isQueueOpen = store.activeRightPanel == .queue
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.toggleQueuePanel()
                        }
                    }) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 13.5, weight: isQueueOpen ? .bold : .medium))
                            .foregroundColor(isQueueOpen ? palette.accent : palette.secondaryText)
                            .frame(width: 28, height: 26)
                            .background(isQueueOpen ? palette.accent.opacity(0.14) : Color.clear)
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("播放队列与历史")
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 18)
            .frame(height: 66)
        }
        .background(palette.dockBackground)
    }

    private var eqModuleButton: some View {
        let eqOn = store.isEQEnabled
        return Button(action: { store.showAudioSettingsSheet = true }) {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(eqOn ? palette.accent : palette.secondaryText)
                Text(eqOn ? "EQ · \(store.activeEQShortLabel)" : "EQ")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(eqOn ? palette.accent : palette.primaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(eqOn ? palette.accent.opacity(0.15) : palette.cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(eqOn ? palette.accent.opacity(0.5) : palette.border, lineWidth: 1)
            )
            .cornerRadius(14)
        }
        .buttonStyle(.plain)
        .help("打开均衡器 (EQ) 与声音设置")
    }

    private func cycleRepeatMode() {
        switch store.repeatMode {
        case .off: store.repeatMode = .all
        case .all: store.repeatMode = .one
        case .one: store.repeatMode = .off
        }
    }
}

/// Full-row hit-testable macOS sidebar button with instant hover feedback.
/// Fixes macOS SwiftUI plain-button dead zones where `.background(Color.clear)` dropped clicks on empty row area!
private struct SidebarNavRowButton: View {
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

// ============================================================================
// Isolated High-Frequency Leaf Subviews (Only these re-render at 10–30 Hz!)
// ============================================================================

private struct DockScrubberBar: View {
    @ObservedObject var clock: PlaybackClockStore
    let accent: Color
    let border: Color
    let onSeek: (Double) -> Void
    @State private var isHovered = false

    var body: some View {
        GeometryReader { geo in
            let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(border.opacity(1.2))
                    .frame(height: isHovered ? 5 : 2.5)
                Rectangle()
                    .fill(accent)
                    .frame(width: geo.size.width * frac, height: isHovered ? 5 : 2.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let ratio = max(0, min(1, val.location.x / max(1, geo.size.width)))
                        onSeek(ratio * clock.duration)
                    }
            )
        }
        .frame(height: 8)
    }
}

private struct DockTimeReadout: View {
    @ObservedObject var clock: PlaybackClockStore
    let showDuration: Bool
    let color: Color

    var body: some View {
        Text(formatClock(showDuration ? clock.duration : clock.currentTime))
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(color)
    }
}

private struct HiFiVUMeterBridgeSubView: View {
    @ObservedObject var clock: PlaybackClockStore

    var body: some View {
        DualAnalogVUMeterView(
            leftLevel: clock.meterSnapshot.leftRMS,
            rightLevel: clock.meterSnapshot.rightRMS,
            compact: true
        )
    }
}

/// Exact 1:1 visual-proportion volume slider matching macOS's system HUD bar (fillWidth == volume * width).
struct DockVolumeControlView: View {
    @Binding var volume: Float
    let accent: Color
    let secondaryText: Color
    @State private var isHovered = false
    @State private var preMuteVolume: Float = 0.5

    private var speakerIcon: String {
        if volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.68 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        let clamped = max(0, min(1, Double(volume)))
        let pct = Int((clamped * 100).rounded())
        HStack(spacing: 6) {
            Button(action: {
                if volume > 0.005 {
                    preMuteVolume = volume
                    volume = 0
                } else {
                    volume = max(0.15, preMuteVolume)
                }
            }) {
                Image(systemName: speakerIcon)
                    .font(.system(size: 11))
                    .foregroundColor(secondaryText)
                    .frame(width: 14, alignment: .center)
            }
            .buttonStyle(.plain)
            .help("音量 \(pct)%（点击静音/恢复）")

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let fillW = w * clamped
                let knobD: CGFloat = isHovered ? 11 : 9
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(secondaryText.opacity(0.24))
                        .frame(height: 4.5)
                    Capsule()
                        .fill(accent)
                        .frame(width: max(0, fillW), height: 4.5)
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
                        .frame(width: knobD, height: knobD)
                        .offset(x: max(0, min(w - knobD, fillW - knobD * 0.5)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let ratio = max(0, min(1, val.location.x / w))
                            volume = Float(ratio)
                        }
                )
            }
            .frame(width: 84, height: 18)
            .onHover { isHovered = $0 }
            .help("系统音量 \(pct)%")
        }
    }
}

/// Crisp QQ Music-style `[词]` button for Desktop Floating Lyrics (right-click for lock/menu-bar lyrics).
struct DesktopLyricsBadgeButton: View {
    @ObservedObject var store: TapeAmpStore
    let accent: Color
    let secondaryText: Color

    var body: some View {
        let active = store.showDesktopLyrics
        Button(action: { store.showDesktopLyrics.toggle() }) {
            Text("词")
                .font(.system(size: 11, weight: active ? .bold : .medium))
                .foregroundColor(active ? accent : secondaryText)
                .frame(width: 22, height: 20)
                .background(active ? accent.opacity(0.14) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(active ? accent.opacity(0.75) : secondaryText.opacity(0.45), lineWidth: 1.1)
                )
                .cornerRadius(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(active ? "关闭桌面歌词（右键更多选项）" : "开启桌面歌词（右键更多选项）")
        .contextMenu {
            Toggle("桌面悬浮歌词", isOn: $store.showDesktopLyrics)
            Toggle("锁定桌面歌词穿透", isOn: $store.desktopLyricsLocked)
                .disabled(!store.showDesktopLyrics)
            Divider()
            Toggle("顶部菜单栏歌词", isOn: $store.showMenuBarLyrics)
        }
    }
}

/// Expandable bottom-left cover thumbnail with subtle hover expand icon → Song Detail & Lyrics Page.
private struct DockExpandableArtworkButton: View {
    let image: NSImage?
    let enabled: Bool
    let cardSurface: Color
    let secondaryText: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: {
            if enabled { action() }
        }) {
            ZStack {
                if let img = image {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    cardSurface
                    Image(systemName: "music.note").foregroundColor(secondaryText)
                }

                if enabled && isHovered {
                    Color.black.opacity(0.46)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(enabled ? "展开歌曲详情与歌词" : "")
    }
}

// ============================================================================
// Shared Popovers & Modals (In-Window Skin Switcher ⌘⇧T, Roon Filter, Playlists)
// ============================================================================

public struct SkinSwitcherPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("切换皮肤外观")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("⌘⇧T")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.7))
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            Divider().opacity(0.3)

            ForEach(SkinKind.allCases) { skin in
                let active = store.activeSkin == skin
                Button(action: {
                    store.customTheme = nil
                    store.activeSkin = skin
                }) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(skin.swatchColor)
                            .frame(width: 9, height: 9)
                            .shadow(color: skin.swatchColor.opacity(0.6), radius: 3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(skin.rawValue)
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                .foregroundColor(active ? palette.accent : .primary)
                            Text(skin.subtitle)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(palette.accent)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(active ? palette.accent.opacity(0.14) : Color.clear)
                    .cornerRadius(8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.3)

            // Switchable Dock Icon Picker (2 Teenage Engineering industrial editions + Easter Egg Tape Guy!)
            VStack(alignment: .leading, spacing: 6) {
                Text("Dock 应用图标")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)

                HStack(spacing: 8) {
                    ForEach(AppIconStyle.allCases) { iconStyle in
                        let selected = store.appIconStyle == iconStyle
                        Button(action: {
                            store.appIconStyle = iconStyle
                        }) {
                            VStack(spacing: 4) {
                                Group {
                                    if let img = iconStyle.loadNSImage() {
                                        Image(nsImage: img)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                    } else {
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(iconStyle == .industrialSilver ? Color.gray.opacity(0.35) : Color.orange.opacity(0.4))
                                            .overlay(Image(systemName: "recordingtape").foregroundColor(.white))
                                    }
                                }
                                .frame(width: 40, height: 40)
                                .shadow(color: .black.opacity(0.28), radius: 3, y: 1.5)

                                Text(iconStyle.rawValue)
                                    .font(.system(size: 10, weight: selected ? .bold : .medium))
                                    .foregroundColor(selected ? palette.accent : .primary)
                                Text(iconStyle.subtitle)
                                    .font(.system(size: 8.5))
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(selected ? palette.accent.opacity(0.14) : Color.primary.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(selected ? palette.accent.opacity(0.65) : Color.clear, lineWidth: 1.2)
                            )
                            .cornerRadius(9)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 4)

            Divider().opacity(0.3)

            HStack {
                Button("极简迷你模式") {
                    store.showSkinPopover = false
                    store.onToggleMiniPlayer?()
                }
                .font(.system(size: 11))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("自定义 JSON 主题...") {
                    store.showSkinPopover = false
                    store.showSkinCenterSheet = true
                }
                .font(.system(size: 11))
                .buttonStyle(.borderless)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(width: 262)
    }
}

public struct LibraryFilterPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Section 1: Source Scope (Roon Focus)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("音源范围")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("+ 添加音源") {
                        store.showFilterPopover = false
                        store.showAddRemoteSourceSheet = true
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(.plain)
                    .foregroundColor(palette.accent)
                }

                FlowPillStack {
                    scopePill("全部音源", active: store.libraryFilter.sourceScope == .all) {
                        store.applyLibraryFilter { $0.sourceScope = .all }
                    }
                    scopePill("仅本地", active: store.libraryFilter.sourceScope == .localOnly) {
                        store.applyLibraryFilter { $0.sourceScope = .localOnly }
                    }
                    ForEach(store.remoteSources.filter(\.includeInUnifiedLibrary)) { src in
                        scopePill(src.name, active: store.libraryFilter.sourceScope == .source(id: src.id)) {
                            store.applyLibraryFilter { $0.sourceScope = .source(id: src.id) }
                        }
                    }
                }

                Toggle("离线时自动隐藏不可达远端音源", isOn: Binding(
                    get: { store.libraryFilter.hideOfflineRemote },
                    set: { val in store.applyLibraryFilter { $0.hideOfflineRemote = val } }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .padding(.top, 2)
            }

            Divider().opacity(0.3)

            // Section 2: Sort Order
            VStack(alignment: .leading, spacing: 7) {
                Text("排序方式")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(LibrarySortOrder.allCases) { order in
                        let active = store.libraryFilter.sortOrder == order
                        Button(order.rawValue) {
                            store.applyLibraryFilter { $0.sortOrder = order }
                        }
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(active ? palette.accent : Color.secondary.opacity(0.12))
                        .foregroundColor(active ? .white : .primary)
                        .cornerRadius(7)
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.3)

            // Section 3: Optional Audio Spec
            VStack(alignment: .leading, spacing: 7) {
                Text("按音质规格（可选）")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                FlowPillStack {
                    ForEach(LibrarySpecFilter.allCases) { spec in
                        scopePill(spec.rawValue, active: store.libraryFilter.specFilter == spec) {
                            store.applyLibraryFilter { $0.specFilter = spec }
                        }
                    }
                }
            }

            Divider().opacity(0.3)

            HStack {
                Button("全部重置") { store.resetLibraryFilter() }
                    .font(.system(size: 11.5))
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                Spacer()
                Button("完成") { store.showFilterPopover = false }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 288)
    }

    private func scopePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: active ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? palette.accent : Color.secondary.opacity(0.12))
            .foregroundColor(active ? .white : .primary)
            .cornerRadius(7)
            .buttonStyle(.plain)
    }
}

/// Compact wrapping grid for filter pills.
private struct FlowPillStack<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], alignment: .leading, spacing: 6) {
            content
        }
    }
}

public struct CreatePlaylistSheet: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.dismiss) private var dismiss

    @State private var isSmart: Bool = false
    @State private var name: String = ""
    @State private var ruleField: SmartRuleField = .bitDepth
    @State private var ruleOp: SmartRuleOp = .greaterOrEqual
    @State private var ruleValue: String = "24"

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建歌单")
                .font(.system(size: 16, weight: .bold))

            Picker("类型", selection: $isSmart) {
                Text("自建歌单").tag(false)
                Text("智能自动歌单").tag(true)
            }
            .pickerStyle(.segmented)

            TextField(isSmart ? "例如：深夜爵士无损" : "例如：私藏华语母带", text: $name)
                .textFieldStyle(.roundedBorder)

            if isSmart {
                GroupBox("自动匹配规则") {
                    HStack(spacing: 8) {
                        Picker("", selection: $ruleField) {
                            ForEach(SmartRuleField.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
                        }.labelsHidden()
                        Picker("", selection: $ruleOp) {
                            ForEach(SmartRuleOp.allCases, id: \.self) { op in Text(op.rawValue).tag(op) }
                        }.labelsHidden()
                        TextField("匹配值", text: $ruleValue)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                    }
                    .padding(6)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if isSmart {
                        let sp = SmartPlaylistRecord(
                            name: trimmed,
                            matchAll: true,
                            rules: [SmartPlaylistRule(field: ruleField, op: ruleOp, value: ruleValue)]
                        )
                        store.database.saveSmartPlaylist(sp)
                        store.refreshLibraryState()
                        store.destination = .smartPlaylist(sp.id)
                    } else {
                        let pl = store.database.createPlaylist(name: trimmed)
                        store.refreshLibraryState()
                        store.destination = .playlist(pl.id)
                    }
                    store.reloadTracksForCurrentDestination()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 390)
    }
}

public struct AddToPlaylistSheet: View {
    @ObservedObject var store: TapeAmpStore
    public let trackIDs: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var quickName: String = ""

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("将 \(trackIDs.count) 首歌曲添加到歌单")
                .font(.system(size: 15, weight: .bold))

            if store.playlists.isEmpty {
                Text("还没有自建歌单，可以直接在下方新建并加入：")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            } else {
                List(store.playlists) { pl in
                    Button(action: {
                        store.database.addTracks(trackIDs, toPlaylist: pl.id)
                        store.refreshLibraryState()
                        store.clearTrackSelection()
                        store.showTemporaryBanner("已添加 \(trackIDs.count) 首曲目至「\(pl.name)」")
                        dismiss()
                    }) {
                        HStack {
                            Image(systemName: "music.note.list").foregroundColor(.accentColor)
                            Text(pl.name).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text("\(pl.trackCount) 首").font(.system(size: 11)).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                TextField("或输入新歌单名直接创建…", text: $quickName)
                    .textFieldStyle(.roundedBorder)
                Button("新建并加入") {
                    let n = quickName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty else { return }
                    let pl = store.database.createPlaylist(name: n)
                    store.database.addTracks(trackIDs, toPlaylist: pl.id)
                    store.refreshLibraryState()
                    store.clearTrackSelection()
                    store.showTemporaryBanner("已新建歌单「\(pl.name)」并加入 \(trackIDs.count) 首曲目")
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(quickName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
            }
        }
        .padding(18)
        .frame(width: 380)
    }
}

private struct BatchSheetBox: Identifiable {
    let id = UUID()
    let tracks: [TrackRecord]
}

private struct PlaylistAddBox: Identifiable {
    let id = UUID()
    let trackIDs: [String]
}
