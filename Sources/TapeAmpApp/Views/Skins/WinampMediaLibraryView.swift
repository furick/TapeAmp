import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary
import TapeAmpSources

// ============================================================================
// Module 6: Authentic 1998 Winamp 2.9 / 5.x Classic Media Library (`WINAMP MEDIA LIBRARY`)
// Zero macOS titlebar, zero traffic lights, zero rounded corners (`0px` sharp bevels).
// Magnetically docks 0pt flush beside MAIN/EQ/PL/ART/LRC with WindowShade & /// resize.
// Strictly 0 Hz idle timers — never observes `store.clock`!
// ============================================================================

public struct WinampMediaLibraryView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    @ObservedObject var dockState: WinampDockState
    unowned let dock: WinampDesktopDockController

    @State private var isResizing: Bool = false

    @FocusState private var isSearchFocused: Bool

    @MainActor
    public init(store: TapeAmpStore, dock: WinampDesktopDockController, dockState: WinampDockState) {
        self.store = store
        self.session = store.librarySession
        self.dock = dock
        self.dockState = dockState
    }

    private var winampPalette: SkinPalette {
        SkinPalette.resolve(
            skin: .winampClassic,
            colorScheme: .dark,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor
        )
    }

    /// O(1) dirty-check key driving `session.syncWithStore(store)` so unrelated store
    /// updates (e.g. 60fps volume drags) never re-run O(N) search filtering or duration sums.
    private var sessionSyncKey: LibrarySessionSyncKey {
        LibrarySessionSyncKey(store: store)
    }

    private var showGenreStrip: Bool {
        (store.destination == .allTracks || store.destination == .albums) && session.selectedAlbum == nil
    }

    private var totalSourceCount: Int {
        max(1, store.watchedFolders.count) + store.remoteSources.count
    }

    public var body: some View {
        WinampChassisFrame {
            if dockState.isMediaLibraryShaded {
                mediaLibraryWindowShadeBar
            } else {
                VStack(spacing: 0) {
                    WinampScanlineTitleBar(
                        title: "WINAMP MEDIA LIBRARY",
                        isActive: dockState.activeModule == .mediaLibrary,
                        isShaded: false,
                        showMinimize: true,
                        showLightningMenu: false,
                        onDragBegan: { dock.beginDrag(kind: .mediaLibrary) },
                        onDragChanged: { dock.updateDrag(kind: .mediaLibrary) },
                        onDragEnded: { dock.endDrag(kind: .mediaLibrary) },
                        onLightningTap: nil,
                        onMinimize: { dock.minimizeModule(.mediaLibrary) },
                        onToggleShade: { dock.toggleShade(for: .mediaLibrary) },
                        onClose: { dock.closeModule(.mediaLibrary) }
                    )

                    HStack(spacing: 6) {
                        leftDirectoryPane
                            .frame(width: 204)

                        rightWorkspacePane
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .background(keyboardShortcutsLayer)
        .background(
            MouseBackForwardNavigationMonitor(
                onBack: { session.goBack() },
                onForward: { session.goForward() }
            )
        )
        .onChange(of: dockState.mediaLibrarySearchFocusToken) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: store.searchFocusToken) { _, _ in
            if dockState.activeModule == .mediaLibrary {
                isSearchFocused = true
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                session.syncWithStore(store)
            }
        }
        .onChange(of: sessionSyncKey) { _, _ in
            DispatchQueue.main.async {
                session.syncWithStore(store)
            }
        }
        .alert("重命名歌单", isPresented: $session.isRenamePlaylistPresented) {
            TextField("歌单名称", text: $session.renamePlaylistDraft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                session.commitRenamePlaylist()
            }
        }
        .alert("清空历史播放记录？", isPresented: $session.isClearHistoryConfirmPresented) {
            Button("取消", role: .cancel) {}
            Button("确认清空", role: .destructive) {
                session.confirmClearHistory()
            }
        } message: {
            Text("仅清除历史播放列表，不会删除本地音频文件或影响红心收藏。")
        }
        .modifier(TapeAmpGlobalModalsModifier(store: store))
    }

    // MARK: - Keyboard Shortcuts (Esc / Return)

    private var keyboardShortcutsLayer: some View {
        Group {
            Button("") {
                if store.showFilterPopover {
                    store.showFilterPopover = false
                } else if isSearchFocused {
                    if !store.searchQuery.isEmpty {
                        store.searchQuery = ""
                        store.reloadTracksForCurrentDestination()
                    }
                    isSearchFocused = false
                } else if !store.selectedTrackIDs.isEmpty {
                    store.clearTrackSelection()
                } else if session.selectedArtistAlbum != nil {
                    session.closeArtistAlbum()
                } else if session.selectedAlbum != nil {
                    session.selectAlbum(nil)
                } else if session.selectedArtist != nil {
                    session.selectArtist(nil)
                }
            }
            .keyboardShortcut(.escape, modifiers: [])

            Button("") {
                session.goBack()
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("") {
                session.goForward()
            }
            .keyboardShortcut("]", modifiers: .command)

            Button("") {
                if !isSearchFocused && !dockState.showSkinPopover && !store.isSkinTransitionInputGuarded {
                    _ = store.playSingleSelectedTrackIfAny(in: session.visibleTracks)
                }
            }
            .keyboardShortcut(.return, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - WindowShade Compact Bar (`26pt`)

    private var mediaLibraryWindowShadeBar: some View {
        HStack(spacing: 7) {
            Text("WINAMP ML")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundColor(dockState.activeModule == .mediaLibrary ? Winamp2Theme.titleGold : Winamp2Theme.titleGoldDim)

            WinampInsetWell(backgroundColor: Winamp2Theme.crtBackground) {
                HStack(spacing: 6) {
                    Text("\(store.stats.totalTracks.formatted(.number)) TRACKS · \(store.stats.totalAlbums.formatted(.number)) ALBUMS")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(store.searchQuery.isEmpty ? "⌘F SEARCH" : "FILTER: \(store.searchQuery)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(store.searchQuery.isEmpty ? Winamp2Theme.titleGold.opacity(0.75) : Winamp2Theme.hiResAmber)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
            }
            .frame(height: 17)
            .contentShape(Rectangle())
            .onTapGesture {
                dock.focusMediaLibrarySearch()
            }

            HStack(spacing: 2) {
                shadeMicroButton("minus", help: "最小化") {
                    dock.minimizeModule(.mediaLibrary)
                }
                shadeMicroButton("square.split.1x2", help: "展开媒体库") {
                    dock.toggleShade(for: .mediaLibrary)
                }
                shadeMicroButton("xmark", help: "关闭媒体库") {
                    dock.closeModule(.mediaLibrary)
                }
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    dock.beginDragIfNeeded(kind: .mediaLibrary)
                    dock.updateDrag(kind: .mediaLibrary)
                }
                .onEnded { _ in dock.endDrag(kind: .mediaLibrary) }
        )
        .onTapGesture(count: 2) { dock.toggleShade(for: .mediaLibrary) }
    }

    private func shadeMicroButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 7.5, weight: .black))
                .foregroundColor(Color(hex: "#1B1E2B"))
                .frame(width: 14, height: 14)
                .background(
                    LinearGradient(
                        colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Left Directory Tree Pane (`204pt`)

    private var leftDirectoryPane: some View {
        VStack(spacing: 6) {
            WinampInsetWell(backgroundColor: Winamp2Theme.crtBackground) {
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        // Section 1: LOCAL MEDIA
                        VStack(alignment: .leading, spacing: 1) {
                            treeSectionHeader("LOCAL MEDIA", expanded: $dockState.isMLLocalMediaExpanded)
                            if dockState.isMLLocalMediaExpanded {
                                treeDestRow("Audio (全部歌曲)", badge: "\(store.stats.totalTracks)", dest: .allTracks)
                                treeDestRow("Albums (专辑)", badge: "\(store.stats.totalAlbums)", dest: .albums)
                                treeDestRow("Artists (艺术家)", badge: "\(store.artists.count)", dest: .artists)
                                treeDestRow("Favorites (红心)", badge: "\(store.stats.favoriteTracks)", dest: .favorites)
                                treeDestRow("Recent (历史播放)", badge: "\(store.playHistory.count)", dest: .playHistory)
                            }
                        }

                        // Section 2: SOURCES & NAS
                        VStack(alignment: .leading, spacing: 1) {
                            treeSectionHeader("SOURCES & NAS", expanded: $dockState.isMLSourcesExpanded)
                            if dockState.isMLSourcesExpanded {
                                if store.watchedFolders.isEmpty {
                                    WinampMLTreeRow(
                                        title: "+ Add Local Folder...",
                                        badge: nil,
                                        textColor: Winamp2Theme.lcdGreen.opacity(0.55),
                                        badgeColor: Winamp2Theme.lcdGreen.opacity(0.5),
                                        isActive: false
                                    ) {
                                        store.pickAndImportLocalFolder()
                                    }
                                } else {
                                    ForEach(store.watchedFolders, id: \.self) { folderPath in
                                        let folderName = (folderPath as NSString).lastPathComponent
                                        let display = folderName.isEmpty ? folderPath : folderName
                                        WinampMLTreeRow(
                                            title: display,
                                            badge: "ON",
                                            textColor: Winamp2Theme.lcdGreen,
                                            badgeColor: Winamp2Theme.lcdGreen,
                                            badgeBold: true,
                                            isActive: store.destination == .localFolder(folderPath)
                                        ) {
                                            selectDestination(.localFolder(folderPath))
                                        }
                                        .contextMenu {
                                            Button("增量扫描此目录") {
                                                Task { await store.importLocalFolders([folderPath]) }
                                            }
                                            Button("编辑此目录元信息…") {
                                                let folderTracks = store.database.fetchTracks(inFolder: folderPath, recursive: true)
                                                store.openTagEditor(for: Array(folderTracks.prefix(500)))
                                            }
                                            Divider()
                                            Button("从曲库移除此目录", role: .destructive) {
                                                store.removeWatchedLocalFolder(folderPath)
                                            }
                                        }
                                    }
                                }

                                ForEach(store.remoteSources) { src in
                                    let isOnline = (store.sourceReachability[src.id] ?? .online) == .online
                                    WinampMLTreeRow(
                                        title: src.name,
                                        badge: isOnline ? "ON" : "OFF",
                                        textColor: isOnline ? Winamp2Theme.lcdGreen : Color(hex: "#738294"),
                                        badgeColor: isOnline ? Winamp2Theme.lcdGreen : Color(hex: "#6F7B8F"),
                                        badgeBold: true,
                                        isActive: store.destination == .remoteSource(src.id)
                                    ) {
                                        selectDestination(.remoteSource(src.id))
                                    }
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
                            }
                        }

                        // Section 3: PLAYLISTS
                        VStack(alignment: .leading, spacing: 1) {
                            treeSectionHeader("PLAYLISTS", expanded: $dockState.isMLPlaylistsExpanded)
                            if dockState.isMLPlaylistsExpanded {
                                ForEach(store.smartPlaylists) { sp in
                                    WinampMLTreeRow(
                                        title: "* \(sp.name)",
                                        badge: nil,
                                        textColor: Winamp2Theme.hiResAmber,
                                        badgeColor: Color(hex: "#8994A8"),
                                        isActive: store.destination == .smartPlaylist(sp.id)
                                    ) {
                                        selectDestination(.smartPlaylist(sp.id))
                                    }
                                }

                                ForEach(store.playlists) { pl in
                                    WinampMLTreeRow(
                                        title: "* \(pl.name)",
                                        badge: "\(pl.trackCount)",
                                        textColor: Winamp2Theme.lcdGreen,
                                        badgeColor: Color(hex: "#6E9C7B"),
                                        isActive: store.destination == .playlist(pl.id)
                                    ) {
                                        selectDestination(.playlist(pl.id))
                                    }
                                    .contextMenu {
                                        Button("重命名歌单…") {
                                            session.openRenamePlaylist(pl)
                                        }
                                        Divider()
                                        Button("删除歌单", role: .destructive) {
                                            session.deletePlaylist(id: pl.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                }
            }
            .frame(maxHeight: .infinity)

            // Bottom 3 Sharp 0px Winamp Steel Keys (`[+ DIR] [+ NAS] [+ LIST]`)
            HStack(spacing: 4) {
                WinampClassicActionKey(title: "+ DIR", height: 22, horizontalPadding: 4, fontSize: 8.5, help: "添加本地音乐目录") {
                    store.pickAndImportLocalFolder()
                }
                .frame(maxWidth: .infinity)

                WinampClassicActionKey(title: "+ NAS", height: 22, horizontalPadding: 4, fontSize: 8.5, help: "连接 NAS / 网盘 / 对象存储") {
                    store.showAddRemoteSourceSheet = true
                }
                .frame(maxWidth: .infinity)

                WinampClassicActionKey(title: "+ LIST", height: 22, horizontalPadding: 4, fontSize: 8.5, help: "新建自建或智能歌单") {
                    store.showCreatePlaylistSheet = true
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func treeSectionHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button(action: { expanded.wrappedValue.toggle() }) {
            HStack(spacing: 4) {
                Text(expanded.wrappedValue ? "[-]" : "[+]")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                Text(title)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .tracking(0.4)
                Spacer()
            }
            .foregroundColor(Winamp2Theme.titleGold)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func treeDestRow(_ title: String, badge: String?, dest: SidebarDestination) -> some View {
        WinampMLTreeRow(
            title: title,
            badge: badge,
            textColor: Winamp2Theme.lcdGreen,
            badgeColor: Color(hex: "#789F84"),
            isActive: store.destination == dest
        ) {
            selectDestination(dest)
        }
    }

    private func selectDestination(_ dest: SidebarDestination) {
        session.syncWithStore(store)
        session.selectDestination(dest)
    }

    // MARK: - Right Workspace Pane (Search + Genre Strip + CRT Viewport + Bottom Bar)

    private var rightWorkspacePane: some View {
        VStack(spacing: 6) {
            topSearchAndFilterBar

            if showGenreStrip {
                crtGenreStrip
            }

            // Main Recessed CRT Viewport
            WinampInsetWell(backgroundColor: Winamp2Theme.crtBackground) {
                centerViewportContent
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

            bottomControlAndLCDBar
        }
    }

    // MARK: - Top Search & Action Bar

    private var topSearchAndFilterBar: some View {
        HStack(spacing: 6) {
            Text("SEARCH:")
                .font(.system(size: 9.5, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)
                .fixedSize()

            WinampInsetWell(backgroundColor: Winamp2Theme.crtBackground) {
                HStack(spacing: 5) {
                    Text("SEARCH_>")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(isSearchFocused || !store.searchQuery.isEmpty ? Winamp2Theme.lcdGreen : Winamp2Theme.lcdGreen.opacity(0.65))
                        .fixedSize()

                    TextField("搜索歌曲、艺术家、专辑...", text: $store.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen)
                        .focused($isSearchFocused)
                        .onChange(of: store.searchQuery) { _, _ in
                            store.reloadTracksForCurrentDestination()
                        }
                        .onSubmit {
                            session.playVisibleTracks()
                        }
                        .onExitCommand {
                            if !store.searchQuery.isEmpty {
                                store.searchQuery = ""
                                store.reloadTracksForCurrentDestination()
                            }
                            isSearchFocused = false
                        }

                    if !store.searchQuery.isEmpty {
                        Button(action: {
                            store.searchQuery = ""
                            store.reloadTracksForCurrentDestination()
                        }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .black))
                                .foregroundColor(Winamp2Theme.titleGold)
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("清空搜索")
                    } else {
                        Text("⌘F")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.45))
                    }
                }
                .padding(.horizontal, 7)
            }
            .frame(height: 23)
            .overlay(
                Rectangle()
                    .stroke(isSearchFocused ? Winamp2Theme.lcdGreen.opacity(0.75) : Color.clear, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .onTapGesture { isSearchFocused = true }

            // [FILTER] — highlights gold when filters active
            WinampClassicActionKey(
                title: "FILTER",
                isHighlighted: store.libraryFilter.hasActiveFilters || store.showFilterPopover,
                height: 22,
                horizontalPadding: 9,
                help: "音源、音质规格与排序筛选"
            ) {
                store.showFilterPopover.toggle()
            }
            .popover(isPresented: $store.showFilterPopover, arrowEdge: .bottom) {
                LibraryFilterPopoverView(store: store, palette: winampPalette)
            }

            // [LOCAL] — classic Winamp LED keycap toggling local-only source scope
            WinampLEDKeycap(
                title: "LOCAL",
                isOn: store.libraryFilter.sourceScope == .localOnly,
                height: 22
            ) {
                store.applyLibraryFilter { filter in
                    filter.sourceScope = (filter.sourceScope == .localOnly) ? .all : .localOnly
                }
            }
            .help("仅显示本地音乐文件")
        }
    }

    // MARK: - 0px Sharp Rectangular CRT Genre Strip

    private var crtGenreStrip: some View {
        let genres = store.availableGenres.isEmpty ? ["华语流行", "摇滚", "爵士", "民谣"] : store.availableGenres
        let isHiResOnly = store.libraryFilter.specFilter == .hiRes

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                crtGenreBlock(title: "ALL", isActive: store.libraryFilter.genre == nil) {
                    store.applyLibraryFilter { $0.genre = nil }
                }

                ForEach(genres, id: \.self) { g in
                    crtGenreBlock(title: g, isActive: store.libraryFilter.genre == g) {
                        store.applyLibraryFilter { $0.genre = ($0.genre == g ? nil : g) }
                    }
                }

                // Amber 24-BIT HI-RES quick toggle block (authentic to Concept 03!)
                Button(action: {
                    store.applyLibraryFilter { filter in
                        filter.specFilter = (filter.specFilter == .hiRes) ? .all : .hiRes
                    }
                }) {
                    Text("24-BIT HI-RES")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(isHiResOnly ? Winamp2Theme.crtBackground : Winamp2Theme.hiResAmber)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(isHiResOnly ? Winamp2Theme.hiResAmber : Winamp2Theme.crtBackground)
                        .overlay(
                            Rectangle()
                                .stroke(isHiResOnly ? Winamp2Theme.hiResAmber : Color(hex: "#59441A"), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("快速筛选 24-bit / DSD 高解析无损")

                if store.libraryFilter.specFilter != .all && store.libraryFilter.specFilter != .hiRes {
                    Button(action: {
                        store.applyLibraryFilter { $0.specFilter = .all }
                    }) {
                        Text("\(store.libraryFilter.specFilter.rawValue) ×")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(Winamp2Theme.crtBackground)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Winamp2Theme.hiResAmber)
                            .overlay(Rectangle().stroke(Winamp2Theme.hiResAmber, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                if store.libraryFilter.hasActiveFilters || store.libraryFilter.genre != nil {
                    Button(action: { store.resetLibraryFilter() }) {
                        Text("RESET")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Winamp2Theme.titleGold)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Color(hex: "#181C26"))
                            .overlay(Rectangle().stroke(Winamp2Theme.insetLight.opacity(0.6), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("重置全部筛选条件")
                }
            }
            .padding(.vertical, 1)
            .padding(.trailing, 4)
            .background(HorizontalWheelScrollBridge())
        }
    }

    private func crtGenreBlock(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: isActive ? .black : .bold, design: .monospaced))
                .foregroundColor(isActive ? Winamp2Theme.crtBackground : Winamp2Theme.lcdGreen)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(isActive ? Winamp2Theme.lcdGreen : Winamp2Theme.crtBackground)
                .overlay(
                    Rectangle()
                        .stroke(isActive ? Winamp2Theme.lcdGreen : Winamp2Theme.genreBorder, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Recessed CRT Viewport Router

    @ViewBuilder
    private var centerViewportContent: some View {
        switch store.destination {
        case .allTracks:
            let list = session.visibleTracks
            if list.isEmpty && store.watchedFolders.isEmpty && store.remoteSources.isEmpty {
                emptyOnboardingTerminal
            } else {
                makeTrackTable(tracks: list, activePlaylistID: nil)
            }

        case .albums:
            if let album = session.selectedAlbum {
                albumDrillDownView(album)
            } else {
                crtAlbumsGridView
            }

        case .artists:
            if let artist = session.selectedArtist {
                if let artistAlbum = session.selectedArtistAlbum {
                    artistAlbumDrillDownView(artist: artist, album: artistAlbum)
                } else {
                    artistDrillDownView(artist)
                }
            } else {
                crtArtistsGridView
            }

        case .favorites:
            let list = session.visibleTracks
            VStack(spacing: 0) {
                crtSubHeaderBar(title: "FAVORITES (红心收藏)", subtitle: "\(list.count) TRACKS") {
                    if !list.isEmpty {
                        WinampClassicActionKey(title: "PLAY ALL", height: 19, horizontalPadding: 7, fontSize: 8) {
                            if let first = list.first {
                                store.commandBus.playTrack(first, inQueue: list)
                            }
                        }
                    }
                }
                makeTrackTable(tracks: list, activePlaylistID: nil)
            }

        case .playHistory:
            let list = session.filteredHistoryTracks
            VStack(spacing: 0) {
                crtSubHeaderBar(title: "RECENT HISTORY (历史播放)", subtitle: "\(list.count) PLAYS") {
                    if !list.isEmpty {
                        WinampClassicActionKey(title: "PLAY ALL", height: 19, horizontalPadding: 7, fontSize: 8) {
                            if let first = list.first {
                                store.commandBus.playTrack(first, inQueue: list)
                            }
                        }
                        WinampClassicActionKey(title: "CLEAR", height: 19, horizontalPadding: 7, fontSize: 8) {
                            session.requestClearHistory()
                        }
                    }
                }
                makeTrackTable(tracks: list, activePlaylistID: nil)
            }

        case .localFolder(let rootPath):
            localFolderTerminalView(rootPath: rootPath)

        case .remoteSource(let sid):
            if let src = store.remoteSources.first(where: { $0.id == sid }) {
                WinampMLRemoteBrowserView(store: store, session: session, sourceConfig: src)
            } else {
                crtMessageState(title: "SOURCE UNAVAILABLE", detail: "该远端音源已移除或不可用")
            }

        case .playlist(let pid):
            let pl = store.playlists.first(where: { $0.id == pid })
            let list = session.visibleTracks
            VStack(spacing: 0) {
                crtSubHeaderBar(title: "PLAYLIST: \(pl?.name ?? "歌单")", subtitle: "\(list.count) TRACKS") {
                    if !list.isEmpty {
                        WinampClassicActionKey(title: "PLAY", height: 19, horizontalPadding: 7, fontSize: 8) {
                            if let f = list.first { store.commandBus.playTrack(f, inQueue: list) }
                        }
                        WinampClassicActionKey(title: "SHUF", height: 19, horizontalPadding: 7, fontSize: 8) {
                            let shuffled = list.shuffled()
                            if let f = shuffled.first { store.commandBus.playTrack(f, inQueue: shuffled) }
                        }
                    }
                    if let pl {
                        WinampClassicActionKey(title: "RENAME", height: 19, horizontalPadding: 7, fontSize: 8) {
                            session.openRenamePlaylist(pl)
                        }
                        WinampClassicActionKey(title: "DEL", height: 19, horizontalPadding: 7, fontSize: 8) {
                            session.deletePlaylist(id: pl.id)
                        }
                    }
                }
                makeTrackTable(tracks: list, activePlaylistID: pid)
            }

        case .smartPlaylist(let spid):
            let sp = store.smartPlaylists.first(where: { $0.id == spid })
            let list = session.visibleTracks
            VStack(spacing: 0) {
                crtSubHeaderBar(title: "SMART: \(sp?.name ?? "智能歌单")", subtitle: "\(list.count) TRACKS") {
                    if !list.isEmpty {
                        WinampClassicActionKey(title: "PLAY", height: 19, horizontalPadding: 7, fontSize: 8) {
                            if let f = list.first { store.commandBus.playTrack(f, inQueue: list) }
                        }
                        WinampClassicActionKey(title: "SHUF", height: 19, horizontalPadding: 7, fontSize: 8) {
                            let shuffled = list.shuffled()
                            if let f = shuffled.first { store.commandBus.playTrack(f, inQueue: shuffled) }
                        }
                    }
                }
                makeTrackTable(tracks: list, activePlaylistID: nil)
            }
        }
    }

    private func crtSubHeaderBar<Actions: View>(
        title: String,
        subtitle: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)
                .lineLimit(1)
            Text("· \(subtitle)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.8))
                .lineLimit(1)
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                actions()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Color(hex: "#121622"))
        .overlay(Rectangle().fill(Color(hex: "#262E42")).frame(height: 1), alignment: .bottom)
    }

    private var emptyOnboardingTerminal: some View {
        VStack(spacing: 12) {
            Text("*** WINAMP MEDIA LIBRARY READY ***")
                .font(.system(size: 12, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)
            Text("拖拽音乐文件夹至此窗口，或添加本地目录 / NAS / 云端音源开始索引")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 8) {
                WinampClassicActionKey(title: "+ ADD LOCAL FOLDER", height: 24, horizontalPadding: 10, fontSize: 9) {
                    store.pickAndImportLocalFolder()
                }
                WinampClassicActionKey(title: "+ ADD NAS / CLOUD", height: 24, horizontalPadding: 10, fontSize: 9) {
                    store.showAddRemoteSourceSheet = true
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func crtMessageState(title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)
            Text(detail)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.68))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Local Folder CRT Browser

    private func localFolderTerminalView(rootPath: String) -> some View {
        let activePath = session.activeLocalFolderPath ?? rootPath
        let treeNode = store.folderTrees.first(where: { $0.path == rootPath })
            ?? store.folderTrees.first(where: { rootPath.hasPrefix($0.path) })
        let list = session.filteredFolderTracks

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("DIR:")
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .foregroundColor(Winamp2Theme.titleGold)
                Text(activePath)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Winamp2Theme.lcdGreen)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                WinampClassicActionKey(title: "FINDER", height: 19, horizontalPadding: 7, fontSize: 8) {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: activePath)
                }
                WinampClassicActionKey(title: "RESCAN", height: 19, horizontalPadding: 7, fontSize: 8) {
                    Task { await store.importLocalFolders([rootPath]) }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color(hex: "#121622"))
            .overlay(Rectangle().fill(Color(hex: "#262E42")).frame(height: 1), alignment: .bottom)

            if let root = treeNode, !root.children.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        crtGenreBlock(title: "ALL (\(root.trackCount))", isActive: activePath == root.path) {
                            session.selectLocalSubfolder(nil)
                        }
                        ForEach(root.children.prefix(32)) { child in
                            crtGenreBlock(title: "\(child.name) (\(child.trackCount))", isActive: activePath == child.path) {
                                session.selectLocalSubfolder(child.path)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .background(Color(hex: "#0C1018"))
                .overlay(Rectangle().fill(Color(hex: "#202738")).frame(height: 1), alignment: .bottom)
            }

            makeTrackTable(tracks: list, activePlaylistID: nil)
        }
    }

    // MARK: - 0px Sharp CRT Albums Grid & Drill-Down

    private var crtAlbumsGridView: some View {
        let albums = session.filteredAlbums
        return Group {
            if albums.isEmpty {
                VStack(spacing: 10) {
                    Text("NO MATCHING ALBUMS")
                        .font(.system(size: 11.5, weight: .black, design: .monospaced))
                        .foregroundColor(Winamp2Theme.titleGold)
                    if store.libraryFilter.hasActiveFilters || store.libraryFilter.genre != nil || !store.searchQuery.isEmpty {
                        WinampClassicActionKey(title: "RESET FILTERS", height: 22, horizontalPadding: 10) {
                            store.searchQuery = ""
                            store.resetLibraryFilter()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        let cols = [GridItem(.adaptive(minimum: 128, maximum: 156), spacing: 10)]
                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(albums) { album in
                                let isCurrent = store.currentTrack.map { album.matches(track: $0) } ?? false
                                WinampMLAlbumCard(
                                    album: album,
                                    isCurrent: isCurrent,
                                    onPlay: { store.commandBus.playAlbum(album, shuffled: false, triggerSwap: false) },
                                    onOpen: { session.selectAlbum(album) },
                                    onScrape: { session.scrapeAlbum(album) }
                                )
                                .id(album.id)
                            }
                        }
                        .padding(10)
                        .background(alignment: .topLeading) {
                            ScrollViewPersistenceBridge(
                                session: session,
                                scrollKey: "albums",
                                orderSignature: session.albumScrollOrderSignature(for: store),
                                onFallbackScrollToID: { anchorID in
                                    scrollProxy.scrollTo(anchorID, anchor: .center)
                                }
                            )
                            .frame(width: 1, height: 1)
                        }
                    }
                }
            }
        }
    }

    private func albumDrillDownView(_ album: AlbumSummary) -> some View {
        let albumTracks = session.loadedAlbumTracks
        let first = albumTracks.first
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                WinampClassicActionKey(title: "< BACK", height: 21, horizontalPadding: 8, fontSize: 8.5) {
                    session.selectAlbum(nil)
                }

                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: first?.originType == .local ? first?.filePath : (album.sampleFilePath.isEmpty ? nil : album.sampleFilePath),
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 50,
                    cornerRadius: 0,
                    bucket: .wall
                )
                .overlay(Rectangle().stroke(Winamp2Theme.bevelLight.opacity(0.75), lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(album.album)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        if let hr = album.hiResBadge {
                            Text(hr)
                                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                .foregroundColor(Winamp2Theme.crtBackground)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Winamp2Theme.hiResAmber)
                        }
                    }
                    Text(verbatim: "\(album.albumArtist) | \(album.year > 0 ? "\(String(album.year)) | " : "")\(album.trackCount) TRACKS | \(formatClock(album.totalDuration))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.82))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    WinampClassicActionKey(title: "PLAY ALBUM", isHighlighted: true, isDisabled: albumTracks.isEmpty, height: 21, horizontalPadding: 8) {
                        if let f = albumTracks.first {
                            store.commandBus.playTrack(f, inQueue: albumTracks)
                        }
                    }
                    WinampClassicActionKey(title: "SHUF", isDisabled: albumTracks.isEmpty, height: 21, horizontalPadding: 7) {
                        let s = albumTracks.shuffled()
                        if let f = s.first { store.commandBus.playTrack(f, inQueue: s) }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Color(hex: "#121622"))
            .overlay(Rectangle().fill(Color(hex: "#2B3248")).frame(height: 1), alignment: .bottom)

            makeTrackTable(tracks: albumTracks, activePlaylistID: nil)
        }
    }

    // MARK: - 0px Sharp CRT Artists Grid & Drill-Down

    private var crtArtistsGridView: some View {
        let artists = session.filteredArtists
        return Group {
            if artists.isEmpty {
                crtMessageState(title: "NO MATCHING ARTISTS", detail: "当前检索条件下暂无艺术家")
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        let cols = [GridItem(.adaptive(minimum: 120, maximum: 148), spacing: 10)]
                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(artists) { artist in
                                WinampMLArtistCard(artist: artist) {
                                    session.selectArtist(artist)
                                }
                                .id(artist.id)
                            }
                        }
                        .padding(10)
                        .background(alignment: .topLeading) {
                            ScrollViewPersistenceBridge(
                                session: session,
                                scrollKey: "artists",
                                orderSignature: session.artistScrollOrderSignature(for: store),
                                onFallbackScrollToID: { anchorID in
                                    scrollProxy.scrollTo(anchorID, anchor: .center)
                                }
                            )
                            .frame(width: 1, height: 1)
                        }
                    }
                }
            }
        }
    }

    private func artistDrillDownView(_ artist: ArtistSummary) -> some View {
        let artistTracks = session.loadedArtistTracks
        let artistAlbums = session.loadedArtistAlbums
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                WinampClassicActionKey(title: "< BACK", height: 21, horizontalPadding: 8, fontSize: 8.5) {
                    session.selectArtist(nil)
                }

                AsyncArtworkView(
                    artworkKey: artist.sampleArtworkKey,
                    localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                    remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 46,
                    cornerRadius: 0,
                    bucket: .wall
                )
                .overlay(Rectangle().stroke(Winamp2Theme.bevelLight.opacity(0.75), lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name)
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("\(artistAlbums.isEmpty ? artist.albumCount : artistAlbums.count) ALBUMS | \(artistTracks.isEmpty ? artist.trackCount : artistTracks.count) TRACKS")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.82))
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    WinampClassicActionKey(
                        title: "TRACKS",
                        isHighlighted: session.selectedArtistTab == .tracks,
                        height: 21,
                        horizontalPadding: 7,
                        fontSize: 8
                    ) {
                        session.selectArtistTab(.tracks)
                    }
                    WinampClassicActionKey(
                        title: "ALBUMS",
                        isHighlighted: session.selectedArtistTab == .albums,
                        height: 21,
                        horizontalPadding: 7,
                        fontSize: 8
                    ) {
                        session.selectArtistTab(.albums)
                    }
                    WinampClassicActionKey(title: "PLAY ALL", isHighlighted: true, isDisabled: artistTracks.isEmpty, height: 21, horizontalPadding: 8) {
                        if let f = artistTracks.first {
                            store.commandBus.playTrack(f, inQueue: artistTracks)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Color(hex: "#121622"))
            .overlay(Rectangle().fill(Color(hex: "#2B3248")).frame(height: 1), alignment: .bottom)

            if session.selectedArtistTab == .albums {
                if artistAlbums.isEmpty {
                    crtMessageState(title: "NO ALBUMS", detail: "当前筛选条件下暂无专辑")
                } else {
                    ScrollView {
                        let cols = [GridItem(.adaptive(minimum: 128, maximum: 156), spacing: 10)]
                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(artistAlbums) { album in
                                let isCurrent = store.currentTrack.map { album.matches(track: $0) } ?? false
                                WinampMLAlbumCard(
                                    album: album,
                                    isCurrent: isCurrent,
                                    onPlay: { store.commandBus.playAlbum(album, shuffled: false, triggerSwap: false) },
                                    onOpen: { session.openArtistAlbum(album) },
                                    onScrape: { session.scrapeAlbum(album) }
                                )
                            }
                        }
                        .padding(10)
                    }
                }
            } else {
                makeTrackTable(tracks: artistTracks, activePlaylistID: nil)
            }
        }
    }

    private func artistAlbumDrillDownView(artist: ArtistSummary, album: AlbumSummary) -> some View {
        let albumTracks = session.loadedArtistAlbumTracks
        let first = albumTracks.first
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                WinampClassicActionKey(title: "< \(artist.name)", height: 21, horizontalPadding: 8, fontSize: 8.5) {
                    session.closeArtistAlbum()
                }

                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: first?.originType == .local ? first?.filePath : (album.sampleFilePath.isEmpty ? nil : album.sampleFilePath),
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 50,
                    cornerRadius: 0,
                    bucket: .wall
                )
                .overlay(Rectangle().stroke(Winamp2Theme.bevelLight.opacity(0.75), lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(album.album)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        if let hr = album.hiResBadge {
                            Text(hr)
                                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                .foregroundColor(Winamp2Theme.crtBackground)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Winamp2Theme.hiResAmber)
                        }
                    }
                    Text(verbatim: "\(album.albumArtist) | \(album.year > 0 ? "\(String(album.year)) | " : "")\(album.trackCount) TRACKS | \(formatClock(album.totalDuration))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.82))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    WinampClassicActionKey(title: "PLAY ALBUM", isHighlighted: true, isDisabled: albumTracks.isEmpty, height: 21, horizontalPadding: 8) {
                        if let f = albumTracks.first {
                            store.commandBus.playTrack(f, inQueue: albumTracks)
                        }
                    }
                    WinampClassicActionKey(title: "SHUF", isDisabled: albumTracks.isEmpty, height: 21, horizontalPadding: 7) {
                        let s = albumTracks.shuffled()
                        if let f = s.first { store.commandBus.playTrack(f, inQueue: s) }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Color(hex: "#121622"))
            .overlay(Rectangle().fill(Color(hex: "#2B3248")).frame(height: 1), alignment: .bottom)

            makeTrackTable(tracks: albumTracks, activePlaylistID: nil)
        }
    }

    // MARK: - Track Table Wiring

    private func makeTrackTable(tracks: [TrackRecord], activePlaylistID: String?) -> some View {
        WinampMLTrackTable(
            store: store,
            tracks: tracks,
            activeCustomPlaylistID: activePlaylistID,
            onPlayNext: { track in
                session.enqueueTracks([track], playNext: true)
            }
        )
    }

    // MARK: - Bottom Control & LCD Status Bar

    private var bottomControlAndLCDBar: some View {
        let list = session.visibleTracks
        let totalDuration = session.totalVisibleDuration
        let itemCountText: String = {
            if store.destination == .albums && session.selectedAlbum == nil {
                return "\(session.filteredAlbums.count.formatted(.number)) ALBUMS"
            }
            if store.destination == .artists && session.selectedArtist == nil {
                return "\(session.filteredArtists.count.formatted(.number)) ARTISTS"
            }
            return "\(list.count.formatted(.number)) ITEMS"
        }()

        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                WinampClassicActionKey(
                    title: "PLAY",
                    isDisabled: list.isEmpty && !(store.destination == .albums && session.selectedAlbum == nil && !session.filteredAlbums.isEmpty),
                    height: 22,
                    horizontalPadding: 9,
                    help: "播放已选曲目或当前列表"
                ) {
                    session.playVisibleTracks()
                }

                WinampClassicActionKey(
                    title: "ENQUEUE",
                    isDisabled: list.isEmpty && store.selectedTrackIDs.isEmpty,
                    height: 22,
                    horizontalPadding: 9,
                    help: "加入当前播放队列"
                ) {
                    session.enqueueVisibleTracks(playNext: false)
                }

                WinampClassicActionKey(
                    title: "+ PLAYLIST",
                    isDisabled: list.isEmpty && store.selectedTrackIDs.isEmpty,
                    height: 22,
                    horizontalPadding: 9,
                    help: "将所选或当前歌曲加入歌单"
                ) {
                    session.addVisibleTracksToPlaylist()
                }
            }

            // Middle Recessed Black CRT LCD Readout
            WinampInsetWell(backgroundColor: Winamp2Theme.crtBackground) {
                if let prog = store.scanProgress {
                    HStack(spacing: 6) {
                        Text("INDEXING \(prog.scannedCount)/\(prog.totalCount)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(Winamp2Theme.lcdGreen)
                            .lineLimit(1)
                        GeometryReader { geo in
                            let frac = Double(prog.scannedCount) / Double(max(1, prog.totalCount))
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color(hex: "#15261A"))
                                Rectangle().fill(Winamp2Theme.lcdGreen).frame(width: geo.size.width * max(0, min(1, frac)))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.horizontal, 8)
                } else {
                    HStack(spacing: 7) {
                        WinampMLSelectionBadge(selection: store.selection)
                        Text(itemCountText)
                            .foregroundColor(Winamp2Theme.lcdGreen)
                        Text("|").foregroundColor(Winamp2Theme.titleGold.opacity(0.65))
                        Text(formatTotalDuration(totalDuration))
                            .foregroundColor(Winamp2Theme.titleGold)
                        Text("|").foregroundColor(Winamp2Theme.titleGold.opacity(0.65))
                        Text("\(totalSourceCount) SOURCES READY")
                            .foregroundColor(Winamp2Theme.lcdGreen)
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .frame(height: 22)

            // Bottom-Right Authentic Winamp Diagonal Resize Grip (`///`)
            WinampCornerResizeGrip(isResizing: $isResizing) {
                dock.beginResize(kind: .mediaLibrary)
            } onUpdate: {
                dock.updateResize(kind: .mediaLibrary)
            } onEnd: {
                dock.endResize(kind: .mediaLibrary)
            }
            .help("拖拽自由缩放 Winamp 媒体库尺寸")
        }
    }
}

// ============================================================================
// Subcomponent 1: Isolated Directory Tree Row (`O(1)` Hover, Cobalt Selection)
// ============================================================================

private struct WinampMLTreeRow: View {
    let title: String
    let badge: String?
    let textColor: Color
    let badgeColor: Color
    var badgeBold: Bool = false
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .bold : .regular, design: .monospaced))
                    .foregroundColor(isActive ? .white : textColor)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge, badge != "0" {
                    Text(badge)
                        .font(.system(size: 10, weight: (isActive || badgeBold) ? .bold : .regular, design: .monospaced))
                        .foregroundColor(isActive ? .white : badgeColor)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 7)
            .frame(height: 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isActive
                    ? Winamp2Theme.plSelectBlue
                    : (isHovered ? Winamp2Theme.crtHover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// ============================================================================
// Subcomponent 2: High-Density Winamp 2.9 CRT Track Table
// ============================================================================

private struct WinampMLSelectionBadge: View {
    @ObservedObject var selection: TrackSelectionStore

    var body: some View {
        if selection.selectedTrackIDs.count >= 2 {
            Text(verbatim: "\(selection.selectedTrackIDs.count) SELECTED")
                .foregroundColor(Winamp2Theme.hiResAmber)
            Text("|").foregroundColor(Winamp2Theme.titleGold.opacity(0.65))
        }
    }
}

private struct WinampMLTrackTable: View {
    let store: TapeAmpStore
    let tracks: [TrackRecord]
    let activeCustomPlaylistID: String?
    let onPlayNext: (TrackRecord) -> Void

    private struct ColumnWidths {
        let indexW: CGFloat
        let titleW: CGFloat
        let artistW: CGFloat
        let albumW: CGFloat
        let specW: CGFloat
        let timeW: CGFloat
        let heartW: CGFloat

        init(totalWidth: CGFloat) {
            let usable = max(360, totalWidth - 6) // account for 6x 1px column dividers
            self.indexW = 42
            self.timeW = 46
            self.heartW = 26
            self.specW = usable >= 600 ? 108 : 88
            let flex = max(140, usable - indexW - specW - timeW - heartW)
            self.titleW = floor(flex * 0.41)
            self.artistW = floor(flex * 0.28)
            self.albumW = max(60, flex - titleW - artistW)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let cols = ColumnWidths(totalWidth: geo.size.width)
            VStack(spacing: 0) {
                headerRow(cols: cols)

                if tracks.isEmpty {
                    VStack(spacing: 6) {
                        Text("NO TRACKS MATCHING FILTER")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<tracks.count, id: \.self) { idx in
                                if idx < tracks.count {
                                    let track = tracks[idx]
                                    WinampMLTrackRow(
                                        selection: store.selection,
                                        playbackRowState: store.playbackRowState,
                                        track: track,
                                        index: idx + 1,
                                        isOffline: track.originType == .remote && (store.sourceReachability[track.sourceId] == .offline),
                                        cols: cols,
                                        activeCustomPlaylistID: activeCustomPlaylistID,
                                        onSingleClick: {
                                            let ids = NSEvent.modifierFlags.contains(.shift) ? tracks.map(\.id) : []
                                            store.handleTrackRowClick(trackID: track.id, visibleTrackIDs: ids)
                                        },
                                        onDoubleClick: {
                                            store.commandBus.playTrack(track, inQueue: tracks)
                                        },
                                        onPlayNext: {
                                            onPlayNext(track)
                                        },
                                        onToggleFavorite: {
                                            store.commandBus.toggleFavorite(for: track)
                                        },
                                        onAddToPlaylist: {
                                            let ids = store.selectedTrackIDs.contains(track.id)
                                                ? Array(store.selectedTrackIDs)
                                                : [track.id]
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
                    }
                }
            }
        }
    }

    private func headerRow(cols: ColumnWidths) -> some View {
        HStack(spacing: 0) {
            headerCell("#", width: cols.indexW, alignment: .trailing)
            headerDivider
            headerCell("TITLE / 曲目", width: cols.titleW, alignment: .leading)
            headerDivider
            headerCell("ARTIST / 艺术家", width: cols.artistW, alignment: .leading)
            headerDivider
            headerCell("ALBUM / 专辑", width: cols.albumW, alignment: .leading)
            headerDivider
            headerCell("SPEC / 规格", width: cols.specW, alignment: .leading)
            headerDivider
            headerCell("TIME", width: cols.timeW, alignment: .trailing)
            headerDivider
            headerCell("♥", width: cols.heartW, alignment: .center)
        }
        .frame(height: 22)
        .background(
            LinearGradient(
                colors: [Winamp2Theme.headerTop, Winamp2Theme.headerBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(Rectangle().fill(Winamp2Theme.bevelLight.opacity(0.65)).frame(height: 1), alignment: .top)
        .overlay(Rectangle().fill(Winamp2Theme.bevelDark).frame(height: 1), alignment: .bottom)
    }

    private var headerDivider: some View {
        Rectangle()
            .fill(Color.black.opacity(0.65))
            .frame(width: 1)
            .overlay(
                Rectangle()
                    .fill(Winamp2Theme.bevelLight.opacity(0.35))
                    .frame(width: 0.5)
                    .offset(x: 0.5)
            )
    }

    private func headerCell(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundColor(Color(hex: "#D5DCEA"))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: width, alignment: alignment)
    }

    // Isolated row observing ONLY selection & playbackRowState + hover/double-click timestamp for O(visible rows) diffing!
    private struct WinampMLTrackRow: View {
        @ObservedObject var selection: TrackSelectionStore
        @ObservedObject var playbackRowState: PlaybackRowStateStore
        let track: TrackRecord
        let index: Int
        let isOffline: Bool
        let cols: ColumnWidths
        let activeCustomPlaylistID: String?
        let onSingleClick: () -> Void
        let onDoubleClick: () -> Void
        let onPlayNext: () -> Void
        let onToggleFavorite: () -> Void
        let onAddToPlaylist: () -> Void
        let onRemoveFromPlaylist: (String) -> Void
        let onOpenBatchStudio: () -> Void

        @State private var isHovered: Bool = false
        @State private var lastTapTime: CFAbsoluteTime = 0

        private var isCurrent: Bool { playbackRowState.currentTrackID == track.id }
        private var isPlaying: Bool { playbackRowState.isPlaying }
        private var isSelected: Bool { selection.selectedTrackIDs.contains(track.id) }

        private var rowBackground: Color {
            if isSelected { return Winamp2Theme.plSelectBlue }
            if isHovered { return Winamp2Theme.crtHover }
            return index % 2 == 0 ? Winamp2Theme.crtStripeAlt : Winamp2Theme.crtBackground
        }

        private var compactSpecText: String {
            if track.format == "DSF" || track.format == "DFF" {
                let mult = max(64, Int((Double(track.sampleRate) / 44100.0).rounded()))
                return "DSD\(mult) \(track.format)"
            }
            let khz = track.sampleRate % 1000 == 0
                ? "\(track.sampleRate / 1000)k"
                : String(format: "%.1fk", Double(track.sampleRate) / 1000.0)
            return "\(track.bitDepth)b/\(khz) \(track.format)"
        }

        var body: some View {
            let emphasis = isSelected || isCurrent
            let titleColor: Color = emphasis ? .white : Winamp2Theme.lcdGreen
            let metaColor: Color = emphasis ? .white : Color(hex: "#6ED88A")
            let albumColor: Color = emphasis ? .white.opacity(0.95) : Color(hex: "#65B97E")
            let specColor: Color = {
                if isSelected { return track.isHiRes ? Color(hex: "#FDE047") : .white }
                if track.isHiRes { return Winamp2Theme.hiResAmber }
                return Color(hex: "#8F9BB0")
            }()

            HStack(spacing: 0) {
                // # / Play Arrow
                Group {
                    if isCurrent {
                        Text(isPlaying ? "▶" : "⏸")
                            .font(.system(size: 9.5, weight: .black, design: .monospaced))
                            .foregroundColor(Winamp2Theme.titleGold)
                    } else {
                        Text(verbatim: "\(index).")
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .regular, design: .monospaced))
                            .foregroundColor(isSelected ? .white : Winamp2Theme.lcdGreen.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: cols.indexW, alignment: .trailing)

                Spacer().frame(width: 1)

                // TITLE
                HStack(spacing: 4) {
                    Text(track.title)
                        .font(.system(size: 11, weight: emphasis ? .bold : .regular, design: .monospaced))
                        .foregroundColor(titleColor)
                        .lineLimit(1)
                    if track.originType == .remote {
                        Text(isOffline ? "[OFF]" : "[NET]")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(isOffline ? Color(hex: "#7A8499") : Color(hex: "#38BDF8"))
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: cols.titleW, alignment: .leading)

                Spacer().frame(width: 1)

                // ARTIST
                Text(track.artist)
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .regular, design: .monospaced))
                    .foregroundColor(metaColor)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(width: cols.artistW, alignment: .leading)

                Spacer().frame(width: 1)

                // ALBUM
                Text(track.album)
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .regular, design: .monospaced))
                    .foregroundColor(albumColor)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(width: cols.albumW, alignment: .leading)

                Spacer().frame(width: 1)

                // SPEC
                Text(compactSpecText)
                    .font(.system(size: 10, weight: (track.isHiRes || isSelected) ? .bold : .regular, design: .monospaced))
                    .foregroundColor(specColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .padding(.horizontal, 6)
                    .frame(width: cols.specW, alignment: .leading)

                Spacer().frame(width: 1)

                // TIME
                Text(formatClock(track.duration))
                    .font(.system(size: 10.5, weight: emphasis ? .bold : .regular, design: .monospaced))
                    .foregroundColor(emphasis ? .white : Winamp2Theme.lcdGreen.opacity(0.9))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(width: cols.timeW, alignment: .trailing)

                Spacer().frame(width: 1)

                // ♥ FAVORITE
                Button(action: onToggleFavorite) {
                    Group {
                        if track.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 10))
                                .foregroundColor(Color(hex: "#FF3B5C"))
                        } else if isHovered || isSelected {
                            Image(systemName: "heart")
                                .font(.system(size: 9.5))
                                .foregroundColor(isSelected ? .white.opacity(0.75) : Color(hex: "#6F7B8F"))
                        } else {
                            Text("·")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#303A4F"))
                        }
                    }
                    .frame(width: cols.heartW, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
            }
            .frame(height: 26)
            .background(rowBackground)
            .opacity(isOffline ? 0.5 : 1.0)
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
                Button("加入下一首", action: onPlayNext)
                Button(track.isFavorite ? "取消红心收藏" : "红心收藏", action: onToggleFavorite)
                Divider()
                Button("添加到歌单...", action: onAddToPlaylist)
                if let pid = activeCustomPlaylistID {
                    Button("移出当前歌单") {
                        onRemoveFromPlaylist(pid)
                    }
                }
                Button("编辑元信息…", action: onOpenBatchStudio)
                if track.originType == .local {
                    Divider()
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: track.filePath)])
                    }
                }
            }
        }
    }
}

// ============================================================================
// Subcomponent 3: 0px Sharp CRT Album & Artist Cards (Isolated Hover State)
// ============================================================================

private struct WinampMLAlbumCard: View {
    let album: AlbumSummary
    let isCurrent: Bool
    let onPlay: () -> Void
    let onOpen: () -> Void
    let onScrape: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomTrailing) {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 120,
                    cornerRadius: 0,
                    bucket: .wall
                )
                .frame(maxWidth: .infinity)
                .frame(height: 120)
                .clipped()
                .background(Color.black)
                .overlay(
                    Rectangle()
                        .stroke(
                            isCurrent ? Winamp2Theme.lcdGreen : (isHovered ? Winamp2Theme.titleGold : Winamp2Theme.insetLight.opacity(0.65)),
                            lineWidth: isCurrent ? 1.5 : 1
                        )
                )

                if album.isHiRes {
                    VStack {
                        HStack {
                            Spacer()
                            Text(album.primaryFormat == "DSF" || album.primaryFormat == "DFF" ? "DSD" : "24B")
                                .font(.system(size: 8, weight: .black, design: .monospaced))
                                .foregroundColor(Winamp2Theme.crtBackground)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(Winamp2Theme.hiResAmber)
                        }
                        Spacer()
                    }
                    .padding(4)
                }

                if isHovered {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .black))
                            .foregroundColor(Winamp2Theme.crtBackground)
                            .frame(width: 24, height: 24)
                            .background(Winamp2Theme.lcdGreen)
                            .overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(5)
                }
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(album.album)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(isCurrent ? .white : Winamp2Theme.lcdGreen)
                    .lineLimit(1)
                Text(album.albumArtist)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Color(hex: "#6E9C7B"))
                    .lineLimit(1)
                Text(verbatim: album.year > 0 ? "\(String(album.year)) · \(album.trackCount) TRK" : "\(album.trackCount) TRK")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Winamp2Theme.titleGold.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .padding(6)
        .background(isCurrent ? Winamp2Theme.plSelectBlue.opacity(0.55) : (isHovered ? Color(hex: "#141B29") : Color(hex: "#0D111A")))
        .overlay(
            Rectangle()
                .stroke(isCurrent ? Winamp2Theme.lcdGreen : (isHovered ? Winamp2Theme.bevelLight.opacity(0.7) : Color(hex: "#1E2536")), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onOpen)
        .contextMenu {
            Button("立即播放专辑", action: onPlay)
            Button("查看专辑曲目", action: onOpen)
            Divider()
            Button("编辑元信息…", action: onScrape)
        }
    }
}

private struct WinampMLArtistCard: View {
    let artist: ArtistSummary
    let onOpen: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            AsyncArtworkView(
                artworkKey: artist.sampleArtworkKey,
                localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                size: 112,
                cornerRadius: 0,
                bucket: .wall
            )
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .clipped()
            .background(Color.black)
            .overlay(
                Rectangle()
                    .stroke(isHovered ? Winamp2Theme.lcdGreen : Winamp2Theme.insetLight.opacity(0.65), lineWidth: 1)
            )

            Text(artist.name)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(isHovered ? .white : Winamp2Theme.lcdGreen)
                .lineLimit(1)

            Text("\(artist.albumCount) ALB · \(artist.trackCount) TRK")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold.opacity(0.8))
                .lineLimit(1)
        }
        .padding(6)
        .background(isHovered ? Color(hex: "#141B29") : Color(hex: "#0D111A"))
        .overlay(
            Rectangle()
                .stroke(isHovered ? Winamp2Theme.bevelLight.opacity(0.75) : Color(hex: "#1E2536"), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onOpen)
    }
}

// ============================================================================
// Subcomponent 4: Winamp CRT Remote Source Directory Browser (NAS / WebDAV / S3)
// ============================================================================

private struct WinampMLRemoteBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    let sourceConfig: RemoteSourceConfig

    @State private var entries: [RemoteEntry] = []
    @State private var selectedEntryID: String?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var isIndexing: Bool = false
    @State private var loadGeneration: UInt64 = 0

    private var browseState: RemoteBrowseState {
        session.remoteBrowseState(for: sourceConfig)
    }

    private var currentPath: String {
        browseState.currentPath
    }

    private var pathHistory: [String] {
        browseState.pathHistory
    }

    private var isOnline: Bool {
        (store.sourceReachability[sourceConfig.id] ?? .online) == .online
    }

    private var filteredEntries: [RemoteEntry] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter {
            ($0.title ?? $0.name).lowercased().contains(q)
                || ($0.artist ?? "").lowercased().contains(q)
                || ($0.album ?? "").lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // CRT Remote Breadcrumb & Controls
            HStack(spacing: 6) {
                WinampClassicActionKey(title: "< UP", isDisabled: pathHistory.isEmpty, height: 19, horizontalPadding: 6, fontSize: 8) {
                    goBack()
                }

                Text(isOnline ? "ON" : "OFF")
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .foregroundColor(isOnline ? Winamp2Theme.crtBackground : Color(hex: "#CBD5E1"))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(isOnline ? Winamp2Theme.lcdGreen : Color(hex: "#3B4254"))

                Text("[\(sourceConfig.kind.rawValue)]")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Winamp2Theme.titleGold)
                    .fixedSize()

                Text(sourceConfig.endpointURL.isEmpty ? currentPath : "\(sourceConfig.endpointURL)\(currentPath == "/" ? "" : currentPath)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Winamp2Theme.lcdGreen)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                WinampLEDKeycap(title: "LIB", isOn: sourceConfig.includeInUnifiedLibrary, height: 19) {
                    store.toggleRemoteSourceInLibrary(sourceConfig)
                }
                .help("并入 / 移出统一曲库")

                WinampClassicActionKey(title: "SYNC", isHighlighted: isIndexing, isDisabled: isIndexing, height: 19, horizontalPadding: 7, fontSize: 8, help: "同步当前远端目录至曲库") {
                    indexCurrentDirectoryIntoUnifiedLibrary()
                }

                WinampClassicActionKey(title: "RELOAD", height: 19, horizontalPadding: 7, fontSize: 8) {
                    loadDirectory(path: currentPath)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 29)
            .background(Color(hex: "#121622"))
            .overlay(Rectangle().fill(Color(hex: "#2B3248")).frame(height: 1), alignment: .bottom)

            // Column Header
            HStack(spacing: 8) {
                Text("TYPE").frame(width: 40, alignment: .leading)
                Text("NAME / 曲目").frame(maxWidth: .infinity, alignment: .leading)
                Text("SIZE").frame(width: 68, alignment: .trailing)
                Text("TIME").frame(width: 46, alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundColor(Color(hex: "#D5DCEA"))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                LinearGradient(
                    colors: [Winamp2Theme.headerTop, Winamp2Theme.headerBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(Rectangle().fill(Winamp2Theme.bevelDark).frame(height: 1), alignment: .bottom)

            // Body
            if isLoading {
                VStack(spacing: 8) {
                    Text("CONNECTING TO \(sourceConfig.name.uppercased())...")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = errorMessage {
                VStack(spacing: 10) {
                    Text("CONNECTION ERROR")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundColor(Winamp2Theme.hiResAmber)
                    Text(err)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    WinampClassicActionKey(title: "RETRY", height: 22, horizontalPadding: 10) {
                        loadDirectory(path: currentPath)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let list = filteredEntries
                if list.isEmpty {
                    Text("DIRECTORY EMPTY")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.55))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { idx, entry in
                                WinampMLRemoteRow(
                                    entry: entry,
                                    index: idx + 1,
                                    isCurrent: store.currentTrack?.id == entry.id,
                                    isSelected: selectedEntryID == entry.id,
                                    onSingleClick: { selectedEntryID = entry.id },
                                    onDoubleClick: {
                                        if entry.isDirectory {
                                            selectedEntryID = nil
                                            session.pushRemoteDirectory(for: sourceConfig, to: entry.path)
                                        } else {
                                            store.playRemoteEntry(entry, source: sourceConfig, siblings: entries)
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            syncOrLoadDirectory(path: currentPath)
        }
        .onChange(of: sourceConfig.id) { _, _ in
            selectedEntryID = nil
            syncOrLoadDirectory(path: currentPath)
        }
        .onChange(of: currentPath) { _, newPath in
            selectedEntryID = nil
            syncOrLoadDirectory(path: newPath)
        }
    }

    private func goBack() {
        selectedEntryID = nil
        _ = session.popRemoteDirectory(for: sourceConfig)
    }

    private func syncOrLoadDirectory(path: String, forceReload: Bool = false) {
        if !forceReload, let cached = session.cachedRemoteEntries(for: sourceConfig.id, path: path) {
            self.entries = cached
            self.errorMessage = nil
            self.isLoading = false
            return
        }
        loadDirectory(path: path)
    }

    private func loadDirectory(path: String) {
        loadGeneration &+= 1
        let gen = loadGeneration
        let targetSourceID = sourceConfig.id
        isLoading = true
        errorMessage = nil
        Task {
            do {
                guard let provider = store.remoteManager.provider(for: sourceConfig) else {
                    throw AudioSourceError.notFound("未找到数据源处理器，请确认对应云盘插件已启用")
                }
                let list = try await provider.listDirectory(path: path)
                guard loadGeneration == gen, sourceConfig.id == targetSourceID, currentPath == path else { return }
                self.entries = list
                session.updateCachedRemoteEntries(list, for: targetSourceID, path: path)
                store.sourceReachability[targetSourceID] = .online
            } catch {
                guard loadGeneration == gen, sourceConfig.id == targetSourceID, currentPath == path else { return }
                self.errorMessage = error.localizedDescription
                store.sourceReachability[targetSourceID] = .offline
            }
            if loadGeneration == gen {
                self.isLoading = false
            }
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

    private struct WinampMLRemoteRow: View {
        let entry: RemoteEntry
        let index: Int
        let isCurrent: Bool
        let isSelected: Bool
        let onSingleClick: () -> Void
        let onDoubleClick: () -> Void

        @State private var isHovered: Bool = false
        @State private var lastTapTime: CFAbsoluteTime = 0

        var body: some View {
            let bg: Color = isSelected
                ? Winamp2Theme.plSelectBlue
                : (isHovered ? Winamp2Theme.crtHover : (index % 2 == 0 ? Winamp2Theme.crtStripeAlt : Winamp2Theme.crtBackground))
            let primaryColor: Color = (isSelected || isCurrent)
                ? .white
                : (entry.isDirectory ? Winamp2Theme.titleGold : Winamp2Theme.lcdGreen)

            HStack(spacing: 8) {
                Text(entry.isDirectory ? "[DIR]" : (isCurrent ? "  ▶  " : "TRK"))
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(isCurrent ? Winamp2Theme.titleGold : primaryColor.opacity(0.9))
                    .frame(width: 40, alignment: .leading)

                HStack(spacing: 6) {
                    Text(entry.title ?? entry.name)
                        .font(.system(size: 11, weight: (isSelected || isCurrent || entry.isDirectory) ? .bold : .regular, design: .monospaced))
                        .foregroundColor(primaryColor)
                        .lineLimit(1)
                    if let artist = entry.artist, !artist.isEmpty {
                        Text("— \(artist)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(isSelected ? .white.opacity(0.85) : Color(hex: "#6E9C7B"))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(entry.size.flatMap { $0 > 0 ? ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) : nil } ?? (entry.isDirectory ? "<DIR>" : "--"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(isSelected ? .white : Color(hex: "#8F9BB0"))
                    .frame(width: 68, alignment: .trailing)

                Text(entry.duration.flatMap { $0 > 0 ? formatClock($0) : nil } ?? "--:--")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(isSelected ? .white : Winamp2Theme.lcdGreen.opacity(0.85))
                    .frame(width: 46, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(bg)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .onTapGesture {
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastTapTime <= NSEvent.doubleClickInterval {
                    lastTapTime = 0
                    onDoubleClick()
                } else {
                    lastTapTime = now
                    onSingleClick()
                }
            }
            .contextMenu {
                Button(entry.isDirectory ? "打开目录" : "立即播放", action: onDoubleClick)
            }
        }
    }
}

// ============================================================================
// Helper: Classic LCD Duration Formatter (`HHH:MM:SS` or `MM:SS`)
// ============================================================================

private func formatTotalDuration(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}
