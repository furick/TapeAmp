import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpAudio
import TapeAmpSources
import TapeAmpLibrary

// ============================================================================
// Unified Skin-Themed Library Workspace View (`⌘L`)
// - `.modernMainWindow`: Full QQ-Music-style window for Liquid Glass / Ambient Glow
//   (whole-window skinning + 64px QQ dock + right Comments/Queue drawer + in-window Immersive Lyrics)
// - `.attachedHardwareWing`: Collapsible skin-themed Library Wing attached cleanly beside the
//   6 live Hardware Skins (CD100 / MUJI / Discman / Walkman / HiFi VU / GBC / GBP / DMG-01)
//   with ZERO duplicate bottom transport bar!
// - `.winampStandalone`: Authentic Winamp-styled Media Library window (`ML`, zero duplicate dock)
// ============================================================================

public enum LibraryPresentationMode: Sendable, Equatable {
    case modernMainWindow
    case hardwareStandalone
    case attachedHardwareWing
    case winampStandalone
}

public struct LibraryWindowView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    public let presentation: LibraryPresentationMode
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var showSkinPopover: Bool = false
    @State private var showSortPopover: Bool = false
    @FocusState private var isSearchFocused: Bool

    @MainActor
    public init(store: TapeAmpStore, presentation: LibraryPresentationMode = .modernMainWindow) {
        self.store = store
        self.session = store.librarySession
        self.presentation = presentation
    }

    private var sessionSyncKey: LibrarySessionSyncKey {
        LibrarySessionSyncKey(store: store)
    }

    private var currentSortContext: LibrarySortContext {
        switch store.destination {
        case .albums: return .albums
        case .artists: return .artists
        default: return .tracks
        }
    }

    private var showsFilterAndSortControls: Bool {
        switch store.destination {
        case .allTracks:
            return true
        case .albums:
            return session.selectedAlbum == nil
        case .artists:
            // Strictly show the global Artist sort/genre strip ONLY on the full-width Artist Index page.
            // Once drilled into an Artist Profile or Album Detail, local Tab-scoped sorting owns the stage!
            return session.selectedArtist == nil
        default:
            return false
        }
    }

    private var effectiveColorScheme: ColorScheme {
        store.resolvedColorScheme(systemScheme: systemColorScheme)
    }

    private var palette: SkinPalette {
        if presentation == .hardwareStandalone {
            return SkinPalette.libraryWindowPalette(
                skin: store.activeSkin,
                colorScheme: effectiveColorScheme,
                walkmanColorway: store.walkmanColorway,
                cdPlayerStyle: store.cdPlayerStyle,
                ipodClassicFinish: store.ipodClassicFinish,
                ambientPrimary: store.ambientPrimaryColor,
                ambientAccent: store.ambientAccentColor,
                custom: store.customTheme
            )
        }
        return SkinPalette.resolve(
            skin: store.activeSkin,
            colorScheme: effectiveColorScheme,
            walkmanColorway: store.walkmanColorway,
            cdPlayerStyle: store.cdPlayerStyle,
            ipodClassicFinish: store.ipodClassicFinish,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    private var sidebarHeaderTitle: String {
        SkinRegistry.shared.descriptor(for: store.activeSkin).sidebarTitle
    }

    private var currentVisibleTracks: [TrackRecord] {
        session.visibleTracks
    }

    private var activeCustomPlaylistID: String? {
        if case .playlist(let pid) = store.destination {
            return pid
        }
        return nil
    }

    @ViewBuilder
    private var mainWindowBackdrop: some View {
        if presentation == .attachedHardwareWing {
            // Option C: Let the parent HardwareRecessedScreenWell (DMG olive LCD / Pocket FSTN / VFD / Brushed Aluminum) shine straight through!
            Color.clear
        } else if store.activeSkin == .ambientGlow && store.customTheme == nil {
            LinearGradient(
                colors: [
                    store.ambientPrimaryColor.opacity(0.76),
                    Color(red: 0.055, green: 0.062, blue: 0.088),
                    store.ambientAccentColor.opacity(0.24)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        } else if store.activeSkin == .hifiStudio && store.customTheme == nil {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.125, green: 0.135, blue: 0.160),
                        Color(red: 0.082, green: 0.090, blue: 0.112),
                        Color(red: 0.066, green: 0.072, blue: 0.090)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Canvas { ctx, size in
                    for y in stride(from: 2.0, to: size.height, by: 3.0) {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(p, with: .color(Color.white.opacity(Int(y) % 6 == 0 ? 0.024 : 0.010)), lineWidth: 0.7)
                    }
                }
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        } else if palette.useVibrancy {
            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        } else {
            palette.windowBackground.ignoresSafeArea()
        }
    }

    public var body: some View {
        let baseContent = ZStack {
            mainWindowBackdrop

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebarView
                        .frame(width: presentation == .attachedHardwareWing ? 168 : (presentation == .winampStandalone ? 192 : (presentation == .hardwareStandalone ? 208 : 218)))

                    Rectangle()
                        .fill(palette.border)
                        .frame(width: 1)

                    VStack(spacing: 0) {
                        if presentation != .attachedHardwareWing {
                            topHeaderView
                        }

                        if showsFilterAndSortControls {
                            genreAndFocusStrip
                        }

                        LayoutIsolationBarrier {
                            centerContentView
                                .transaction { $0.animation = nil }
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()

                    // QQ-Music-style Right Slide-Over Drawer (modern main window only; hardware skins have their own side drawers)
                    if presentation == .modernMainWindow, let panel = store.activeRightPanel {
                        Rectangle()
                            .fill(palette.border)
                            .frame(width: 1)
                        LayoutIsolationBarrier {
                            RightSidePanelView(store: store, mode: panel, palette: palette)
                        }
                        .frame(width: 318)
                        .transition(.move(edge: .trailing))
                    }
                }

                // Unified Bottom Mini Transport Dock (Modern main window + Hardware standalone Library window!)
                if presentation == .modernMainWindow || presentation == .hardwareStandalone {
                    LayoutIsolationBarrier {
                        LibrarySlimStatusBar(
                            store: store,
                            palette: palette,
                            presentation: presentation,
                            showSkinPopover: $showSkinPopover
                        )
                    }
                    .frame(height: 64)
                }
            }
            .opacity(presentation == .modernMainWindow && store.showImmersiveView ? 0 : 1)
            .allowsHitTesting(!(presentation == .modernMainWindow && store.showImmersiveView))

            // In-Window Immersive Playback Stage for Modern Skins (click bottom-left cover to enter!)
            if presentation == .modernMainWindow && store.showImmersiveView {
                ImmersiveNowPlayingView(store: store, palette: palette)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(keyboardShortcutsLayer)
        .background(
            MouseBackForwardNavigationMonitor(
                onBack: { session.goBack() },
                onForward: { session.goForward() }
            )
        )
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
        .onChange(of: store.searchFocusToken) { _, _ in
            if !(presentation == .modernMainWindow && store.showImmersiveView) {
                isSearchFocused = true
            }
        }
        .onChange(of: store.destination) { _, _ in
            showSortPopover = false
        }
        .onChange(of: store.librarySkinPopoverToggleToken) { _, _ in
            guard presentation == .modernMainWindow else { return }
            if store.showImmersiveView {
                store.showSkinPopover.toggle()
            } else {
                showSkinPopover.toggle()
            }
            store.showFilterPopover = false
            showSortPopover = false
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

        if presentation == .winampStandalone {
            baseContent
                .preferredColorScheme(.dark)
                .modifier(TapeAmpGlobalModalsModifier(store: store, dropIntoLibrary: true))
        } else if presentation == .hardwareStandalone {
            baseContent
                .preferredColorScheme(palette.isLight ? .light : .dark)
                .modifier(TapeAmpGlobalModalsModifier(store: store, dropIntoLibrary: true))
        } else {
            baseContent
        }
    }

    // MARK: - Window-Local Keyboard Shortcuts (Return, Esc, ⌘I, ⌘A, ⌫ in custom playlist)

    private var keyboardShortcutsLayer: some View {
        Group {
            Button("") {
                if showSkinPopover || showSortPopover || store.showFilterPopover || store.showSkinPopover {
                    showSkinPopover = false
                    showSortPopover = false
                    store.showSkinPopover = false
                    store.showFilterPopover = false
                } else if presentation == .modernMainWindow && store.activeRightPanel != nil {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.closeRightPanel()
                    }
                } else if presentation == .modernMainWindow && store.showImmersiveView {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        store.showImmersiveView = false
                    }
                } else if !store.selectedTrackIDs.isEmpty {
                    store.clearTrackSelection()
                } else if session.selectedArtistAlbum != nil {
                    session.closeArtistAlbum()
                } else if session.selectedAlbum != nil {
                    session.selectAlbum(nil)
                } else if session.selectedArtist != nil {
                    session.selectArtist(nil)
                } else if (presentation == .attachedHardwareWing || presentation == .hardwareStandalone) && store.isHardwareLibraryExpanded {
                    store.commandBus.closeLibrary()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])

            Button("") {
                if !(presentation == .modernMainWindow && store.showImmersiveView) {
                    session.goBack()
                }
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("") {
                if !(presentation == .modernMainWindow && store.showImmersiveView) {
                    session.goForward()
                }
            }
            .keyboardShortcut("]", modifiers: .command)

            Button("") {
                if !isSearchFocused
                    && !(NSApp.keyWindow?.firstResponder is NSTextView)
                    && !showSkinPopover
                    && !showSortPopover
                    && !store.showFilterPopover
                    && !store.showSkinPopover
                    && !store.isSkinTransitionInputGuarded
                    && !(presentation == .modernMainWindow && store.showImmersiveView) {
                    _ = store.playSelectedTracksIfAny(in: currentVisibleTracks)
                }
            }
            .keyboardShortcut(.return, modifiers: [])

            Button("") {
                if !showSkinPopover
                    && !showSortPopover
                    && !store.showFilterPopover
                    && !store.showSkinPopover
                    && !store.isSkinTransitionInputGuarded
                    && !(presentation == .modernMainWindow && store.showImmersiveView)
                    && !store.selectedTrackIDs.isEmpty {
                    let ordered = session.selectedTracksInVisibleOrder()
                    if !ordered.isEmpty {
                        store.openTagEditor(for: ordered)
                    } else {
                        store.openTagEditor(trackIDs: Array(store.selectedTrackIDs))
                    }
                }
            }
            .keyboardShortcut("i", modifiers: .command)

            if !isSearchFocused {
                Button("") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else if !showSkinPopover
                        && !showSortPopover
                        && !store.showFilterPopover
                        && !store.showSkinPopover
                        && !store.isSkinTransitionInputGuarded
                        && !(presentation == .modernMainWindow && store.showImmersiveView) {
                        let visible = currentVisibleTracks
                        if !visible.isEmpty {
                            store.selectedTrackIDs = Set(visible.map(\.id))
                            store.lastSelectedTrackID = visible.first?.id
                        }
                    }
                }
                .keyboardShortcut("a", modifiers: .command)
            }

            if activeCustomPlaylistID != nil && !isSearchFocused {
                Button("") {
                    if let pid = activeCustomPlaylistID,
                       !(NSApp.keyWindow?.firstResponder is NSTextView),
                       !showSkinPopover,
                       !showSortPopover,
                       !store.showFilterPopover,
                       !store.showSkinPopover,
                       !store.isSkinTransitionInputGuarded,
                       !(presentation == .modernMainWindow && store.showImmersiveView),
                       !store.selectedTrackIDs.isEmpty {
                        store.removeTracks(Array(store.selectedTrackIDs), fromPlaylist: pid)
                    }
                }
                .keyboardShortcut(.delete, modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Calm 3-Group Sidebar (音乐库 + 文件与音源 + 歌单)

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if presentation == .attachedHardwareWing || presentation == .hardwareStandalone {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 6, height: 6)
                } else {
                    Spacer()
                }
                Text(sidebarHeaderTitle)
                    .font(.system(size: presentation == .winampStandalone ? 11 : 12, weight: .bold, design: presentation == .winampStandalone ? .monospaced : .default))
                    .foregroundColor(presentation == .attachedHardwareWing || presentation == .hardwareStandalone || presentation == .winampStandalone ? palette.accent : palette.secondaryText.opacity(0.85))
                    .lineLimit(1)
                if presentation == .attachedHardwareWing || presentation == .hardwareStandalone {
                    Spacer()
                }
            }
            .padding(.horizontal, presentation == .attachedHardwareWing ? 12 : 16)
            .padding(.top, presentation == .attachedHardwareWing ? 12 : (presentation == .hardwareStandalone ? 34 : 26))
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Group 1: Unified Music Library
                    VStack(alignment: .leading, spacing: 3) {
                        if presentation == .modernMainWindow || presentation == .winampStandalone {
                            Text("音乐库")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(palette.secondaryText.opacity(0.75))
                                .padding(.horizontal, 12)
                                .padding(.bottom, 3)
                        }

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
                            LibraryPlaylistSidebarDropRow(
                                playlist: pl,
                                active: store.destination == .playlist(pl.id),
                                palette: palette,
                                onSelect: { session.selectDestination(.playlist(pl.id)) },
                                onRename: { session.openRenamePlaylist(pl) },
                                onDelete: { session.deletePlaylist(id: pl.id) },
                                onDropTrackIDs: { ids in
                                    store.addTracks(ids, toPlaylist: pl)
                                }
                            )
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
                HStack(spacing: 4) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    let srcCount = max(1, store.watchedFolders.count) + store.remoteSources.count
                    Text("\(srcCount) 音源就绪")
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    Button(action: { store.commandBus.openEQ() }) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10.5))
                            .foregroundColor(store.commandBus.isEQEnabled ? palette.accent : palette.secondaryText.opacity(0.8))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("声音与均衡器设置 (⌘,)")

                    Button(action: { store.showPluginManagerSheet = true }) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 10.5))
                            .foregroundColor(palette.secondaryText.opacity(0.8))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("插件中心")
                }
                .padding(.horizontal, presentation == .attachedHardwareWing ? 10 : 14)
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
            session.selectDestination(dest)
        }
    }

    // MARK: - Single-Line 54px Native Header (Focus Filter + Search + Folder/Tag + Appearance Toggle)

    private var currentHeaderTitle: String {
        switch store.destination {
        case .allTracks: return "全部歌曲"
        case .albums: return session.selectedAlbum?.album ?? "专辑"
        case .artists: return session.selectedArtistAlbum?.album ?? session.selectedArtist?.name ?? "艺术家"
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

    private var activeFilteredCountBadge: String? {
        let isFiltered = store.libraryFilter.genre != nil
            || store.libraryFilter.sourceScope != .all
            || store.libraryFilter.specFilter != .all
            || !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard isFiltered else { return nil }
        switch store.destination {
        case .allTracks:
            return "\(session.visibleTracks.count) 首"
        case .albums where session.selectedAlbum == nil:
            return "\(session.filteredAlbums.count) 张"
        case .artists where session.selectedArtist == nil:
            return "\(session.filteredArtists.count) 位"
        default:
            return nil
        }
    }

    private var topHeaderView: some View {
        HStack(spacing: 10) {
            // Global Back / Forward Navigation History (`< >` + `⌘[` / `⌘]` + Mouse Side Buttons)
            HStack(spacing: 2) {
                LibraryHeaderNavButton(
                    systemName: "chevron.left",
                    isEnabled: session.canGoBack,
                    palette: palette,
                    helpText: "后退 (⌘[)"
                ) {
                    session.goBack()
                }

                LibraryHeaderNavButton(
                    systemName: "chevron.right",
                    isEnabled: session.canGoForward,
                    palette: palette,
                    helpText: "前进 (⌘])"
                ) {
                    session.goForward()
                }
            }

            Text(currentHeaderTitle)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.primaryText)
                .lineLimit(1)

            if let filteredBadge = activeFilteredCountBadge {
                Text(filteredBadge)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(palette.accent.opacity(0.14))
                    .clipShape(Capsule())
                    .fixedSize()
            }

            LibraryHeaderSelectionPill(
                selection: store.selection,
                palette: palette,
                onClearSelection: { store.clearTrackSelection() }
            )

            Spacer()

            // Minimalist Filter Icon (Apple Music / Audirvana style — pure audio spec & optional NAS scope, zero clutter!)
            if showsFilterAndSortControls {
                let filterActive = store.libraryFilter.hasActiveFilters
                Button(action: {
                    store.showFilterPopover.toggle()
                    showSkinPopover = false
                    showSortPopover = false
                }) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: filterActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(filterActive ? palette.accent : palette.secondaryText)
                            .frame(width: 28, height: 28)
                            .background(filterActive ? palette.accent.opacity(0.16) : palette.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        if filterActive {
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 6, height: 6)
                                .offset(x: -3, y: 3)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(store.remoteSources.isEmpty ? "按音质规格筛选" : "按音质规格与音源筛选")
                .popover(isPresented: $store.showFilterPopover, arrowEdge: .bottom) {
                    LibraryFilterPopoverView(store: store, palette: palette)
                }
            }

            // Sleek ⌘F Search Capsule
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.secondaryText)
                TextField("搜索歌曲、歌手或拼音…", text: $store.searchQuery)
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
            .frame(width: presentation == .attachedHardwareWing ? 156 : 204)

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

            if presentation == .modernMainWindow {
                // Skin Switcher Popover (⌘⇧T)
                Button(action: {
                    store.commandBus.openSkinSwitcher()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(showSkinPopover ? palette.accent : palette.secondaryText)
                        Text(store.activeSkin.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(showSkinPopover ? palette.accent : palette.primaryText)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(showSkinPopover ? palette.accent.opacity(0.16) : palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("切换皮肤外观 (⌘⇧T)")
                .popover(isPresented: $showSkinPopover, arrowEdge: .bottom) {
                    SkinSwitcherPopoverView(store: store, palette: palette) {
                        showSkinPopover = false
                    }
                }

                Button(action: { store.commandBus.toggleMiniPlayer() }) {
                    Image(systemName: "pip")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(palette.cardSurface)
                        .cornerRadius(7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("切换迷你模式 (⌘⇧M)")
            } else if presentation == .hardwareStandalone {
                Button(action: {
                    store.onFocusPlayerWindow?()
                }) {
                    HStack(spacing: 4.5) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("返回播放机")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(palette.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(palette.border, lineWidth: 0.8)
                    )
                    .cornerRadius(7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("关闭曲库并返回硬件播放机 (⌘1 / ⌘L)")
            } else if presentation == .attachedHardwareWing {
                // Fold hardware library wing back cleanly into the compact hardware deck
                Button(action: {
                    store.commandBus.closeLibrary()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right.to.line")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("收起")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("折叠收起曲库面板 (⌘L)")
            }
        }
        .padding(.horizontal, presentation == .attachedHardwareWing ? 16 : 24)
        .padding(.top, (presentation == .modernMainWindow || presentation == .hardwareStandalone) ? 8 : 0)
        .frame(height: presentation == .attachedHardwareWing ? 48 : 58)
        .overlay(Rectangle().fill(palette.border).frame(height: 1), alignment: .bottom)
    }

    // MARK: - Genre & Active Focus Sub-Strip

    private var genreAndFocusStrip: some View {
        HStack(spacing: 8) {
            if presentation == .attachedHardwareWing && (session.canGoBack || session.canGoForward) {
                HStack(spacing: 2) {
                    LibraryHeaderNavButton(
                        systemName: "chevron.left",
                        isEnabled: session.canGoBack,
                        palette: palette,
                        compact: true,
                        helpText: "后退 (⌘[)"
                    ) {
                        session.goBack()
                    }
                    LibraryHeaderNavButton(
                        systemName: "chevron.right",
                        isEnabled: session.canGoForward,
                        palette: palette,
                        compact: true,
                        helpText: "前进 (⌘])"
                    ) {
                        session.goForward()
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    genrePill(title: "全部", isActive: store.libraryFilter.genre == nil) {
                        store.applyLibraryFilter { $0.genre = nil }
                    }
                    ForEach(store.availableGenres, id: \.self) { g in
                        genrePill(title: g, isActive: store.libraryFilter.genre == g) {
                            store.applyLibraryFilter { $0.genre = ($0.genre == g ? nil : g) }
                        }
                    }
                }
                .padding(.trailing, 4)
                .background(HorizontalWheelScrollBridge())
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                let activeSort = store.activeSortSpec(for: currentSortContext)
                let isAZActive = activeSort.supportsAlphabetIndex(for: currentSortContext)
                let azActiveBG = palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent
                let azActiveFG = palette.isLCDMonochrome ? palette.invertedHighlightText : Color.white

                // Quick 1-click A–Z toggle pill
                Button(action: {
                    showSortPopover = false
                    store.toggleAlphabetSort(for: currentSortContext)
                }) {
                    Text(isAZActive && activeSort.direction == .descending ? "Z–A" : "A–Z")
                        .font(.system(size: presentation == .attachedHardwareWing ? 10 : 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, presentation == .attachedHardwareWing ? 7.5 : 9)
                        .padding(.vertical, presentation == .attachedHardwareWing ? 3.5 : 4.5)
                        .background(isAZActive ? azActiveBG : palette.cardSurface)
                        .foregroundColor(isAZActive ? azActiveFG : palette.secondaryText)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .help(isAZActive ? "关闭字母定位条" : "切换为 A–Z 拼音排序并展开顶部定位条")

                // Two-part Bidirectional Sort Capsule: [ Field Picker ▾ | ↑/↓ 1-Click Flip ]
                LibrarySortCapsuleButton(
                    store: store,
                    context: currentSortContext,
                    palette: palette,
                    compact: presentation == .attachedHardwareWing,
                    externalShowPopover: $showSortPopover,
                    onWillPresentPopover: {
                        store.showFilterPopover = false
                        showSkinPopover = false
                    }
                )

                // Grid / Compact List view toggle for Full-Width Artist Index (`selectedArtist == nil`)
                if store.destination == .artists && session.selectedArtist == nil {
                    HStack(spacing: 2) {
                        ForEach(ArtistIndexLayoutMode.allCases) { mode in
                            let active = session.artistIndexLayoutMode == mode
                            Button(action: {
                                session.artistIndexLayoutMode = mode
                            }) {
                                Image(systemName: mode.iconName)
                                    .font(.system(size: presentation == .attachedHardwareWing ? 10 : 11, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? (palette.isLCDMonochrome ? palette.invertedHighlightText : .white) : palette.secondaryText)
                                    .frame(width: presentation == .attachedHardwareWing ? 23 : 26, height: presentation == .attachedHardwareWing ? 20 : 22)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(active ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent) : Color.clear)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help(mode == .grid ? "圆形头像网格视图" : "紧凑列表视图")
                        }
                    }
                    .padding(2)
                    .background(palette.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(palette.border, lineWidth: 0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .fixedSize()
                }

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
                        .clipShape(Capsule())
                        .contentShape(Capsule())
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
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, presentation == .attachedHardwareWing ? 12 : 24)
        .padding(.top, presentation == .attachedHardwareWing ? 7 : 10)
        .padding(.bottom, 4)
    }

    private func genrePill(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        let activeBG = palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent
        let activeFG = palette.isLCDMonochrome ? palette.invertedHighlightText : Color.white
        return Button(action: action) {
            Text(title)
                .font(.system(size: presentation == .attachedHardwareWing ? 10.5 : 11.5, weight: isActive ? .bold : .regular))
                .padding(.horizontal, presentation == .attachedHardwareWing ? 8.5 : 11)
                .padding(.vertical, presentation == .attachedHardwareWing ? 3.5 : 4.5)
                .background(isActive ? activeBG : palette.cardSurface)
                .foregroundColor(isActive ? activeFG : palette.secondaryText)
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Center View Router

    @ViewBuilder
    private var centerContentView: some View {
        let compactTables = (presentation == .attachedHardwareWing)
        switch store.destination {
        case .allTracks:
            let list = session.visibleTracks
            if list.isEmpty && store.watchedFolders.isEmpty && store.remoteSources.isEmpty {
                emptyOnboardingLibraryView
            } else {
                let tracksSort = store.appliedSortSpec(for: .tracks)
                let showAlpha = tracksSort.supportsAlphabetIndex(for: .tracks)
                    && !session.trackAlphabetIndex.sections.isEmpty
                TrackListTableView(
                    store: store,
                    tracks: list,
                    palette: palette,
                    compact: compactTables,
                    alphabetIndex: showAlpha ? session.trackAlphabetIndex : nil,
                    alphabetFieldBadge: tracksSort.alphabetIndexFieldBadge(for: .tracks),
                    alphabetDescending: tracksSort.direction == .descending,
                    activeSortSpec: store.activeSortSpec(for: .tracks),
                    onSortColumn: { field in
                        store.setSortField(field, for: .tracks)
                    },
                    renderGeneration: session.trackListRenderGeneration,
                    session: session,
                    scrollKey: "allTracks",
                    scrollOrderSignature: session.allTracksScrollOrderSignature(for: store)
                )
            }
        case .albums:
            AlbumWallView(store: store, session: session, palette: palette, compact: compactTables)
        case .artists:
            ArtistBrowserView(store: store, session: session, palette: palette, compact: compactTables)
        case .favorites:
            let favTracks = session.visibleTracks
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: "#f43f5e"))
                    Text("红心收藏 · \(favTracks.count) 首")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.secondaryText)

                    Spacer()

                    if !favTracks.isEmpty {
                        Button(action: {
                            if let first = favTracks.first {
                                store.commandBus.playTrack(first, inQueue: favTracks)
                            }
                        }) {
                            Label("播放全部", systemImage: "play.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, compactTables ? 16 : 24)
                .padding(.top, 10)
                .padding(.bottom, 8)

                TrackListTableView(
                    store: store,
                    tracks: favTracks,
                    palette: palette,
                    compact: compactTables,
                    activeSortSpec: store.activeSortSpec(for: .tracks),
                    onSortColumn: { field in
                        store.setSortField(field, for: .tracks)
                    },
                    renderGeneration: session.trackListRenderGeneration
                )
            }
        case .playHistory:
            PlayHistoryView(store: store, session: session, palette: palette, compact: compactTables)
        case .localFolder(let path):
            LocalFolderBrowserView(store: store, session: session, rootFolderPath: path, palette: palette, compact: compactTables)
        case .remoteSource(let sid):
            if let src = store.remoteSources.first(where: { $0.id == sid }) {
                RemoteSourceBrowserView(store: store, session: session, sourceConfig: src, palette: palette)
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
            PlaylistDetailView(store: store, session: session, playlist: pl, smartPlaylist: nil, tracks: session.visibleTracks, palette: palette, compact: compactTables)
        case .smartPlaylist(let spid):
            let sp = store.smartPlaylists.first(where: { $0.id == spid })
            PlaylistDetailView(store: store, session: session, playlist: nil, smartPlaylist: sp, tracks: session.visibleTracks, palette: palette, compact: compactTables)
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

}

/// Isolated leaf view observing ONLY `TrackSelectionStore` so multi-selecting rows
/// in a 6,790+ track library NEVER triggers `LibraryWindowView.body` invalidation.
private struct LibraryHeaderSelectionPill: View {
    @ObservedObject var selection: TrackSelectionStore
    let palette: SkinPalette
    let onClearSelection: () -> Void

    var body: some View {
        let count = selection.selectedTrackIDs.count
        if count >= 2 {
            let fg: Color = palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent
            let bg: Color = palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.14)
            HStack(spacing: 4) {
                Text(verbatim: "已选 \(count) 首")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(fg)
                    .lineLimit(1)

                Button(action: onClearSelection) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(fg.opacity(0.85))
                        .frame(width: 14, height: 14)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("取消选择 (Esc)")
            }
            .padding(.leading, 8)
            .padding(.trailing, 5)
            .padding(.vertical, 2.5)
            .background(bg)
            .overlay(
                Capsule()
                    .strokeBorder(palette.isLCDMonochrome ? Color.clear : palette.accent.opacity(0.24), lineWidth: 0.7)
            )
            .clipShape(Capsule())
            .fixedSize()
            .help("右键或按 ⌘I 批量操作 · Esc 取消选择")
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }
    }
}

/// Custom playlist sidebar row accepting drag-and-drop track batches with local target highlight state.
private struct LibraryPlaylistSidebarDropRow: View {
    let playlist: PlaylistRecord
    let active: Bool
    let palette: SkinPalette
    let onSelect: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onDropTrackIDs: ([String]) -> Void

    @State private var isDropTargeted: Bool = false

    var body: some View {
        let cornerRadius: CGFloat = palette.isLCDMonochrome ? 5 : 8
        LibrarySidebarRowButton(
            title: playlist.name,
            icon: "music.note",
            badge: "\(playlist.trackCount)",
            iconColor: nil,
            statusDotColor: nil,
            active: active,
            palette: palette,
            action: onSelect
        )
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isDropTargeted ? palette.accent.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(isDropTargeted ? palette.accent : Color.clear, lineWidth: 1.5)
        )
        .onDrop(of: [.plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .contextMenu {
            Button("重命名歌单…", action: onRename)
            Divider()
            Button("删除歌单", role: .destructive, action: onDelete)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
            return false
        }
        let dropHandler = onDropTrackIDs
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let nsText = object as? NSString,
                  let ids = TrackDragPayload.decode(nsText as String) else {
                return
            }
            Task { @MainActor in
                dropHandler(ids)
            }
        }
        return true
    }
}

// ============================================================================
// Unified QQ-Music-Style 64px Bottom Player Dock
// - Left: Clickable Album Cover (expands in-window Immersive View or focuses Hardware Deck)
//         + Title/Artist + Heart + Comments (💬)
// - Center: Time + Shuffle / Prev / Play-Pause / Next / Repeat + Duration
// - Right: EQ Pill + Volume + Desktop Lyrics ([词]) + Play Queue (≡)
// ============================================================================

public struct LibrarySlimStatusBar: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    public let presentation: LibraryPresentationMode
    @Binding public var showSkinPopover: Bool

    @State private var isCoverHovered: Bool = false

    public init(
        store: TapeAmpStore,
        palette: SkinPalette,
        presentation: LibraryPresentationMode = .modernMainWindow,
        showSkinPopover: Binding<Bool>
    ) {
        self.store = store
        self.palette = palette
        self.presentation = presentation
        self._showSkinPopover = showSkinPopover
    }

    private var isModernSingleWindow: Bool {
        presentation == .modernMainWindow && (store.activeSkin.isModernDeck || store.customTheme != nil)
    }

    private var isCommentsOpen: Bool {
        if case .comments = store.activeRightPanel { return true }
        return false
    }

    public var body: some View {
        let bus = store.commandBus
        VStack(spacing: 0) {
            // Top-edge draggable progress hairline (isolated clock observer)
            DockScrubberBar(
                clock: store.clock,
                accent: palette.accent,
                border: palette.border,
                height: 6,
                restingThickness: 2.5,
                hoveredThickness: 4.5
            ) { targetSec in
                bus.seek(to: targetSec)
            }

            HStack(spacing: 14) {
                // Left: Clickable 42px Album Cover + Title/Artist + Heart + Comments
                HStack(spacing: 10) {
                    Button(action: handleCoverTap) {
                        ZStack {
                            if let img = store.currentArtworkImage {
                                Image(nsImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                palette.cardSurface
                                    .overlay(
                                        Image(systemName: "music.note")
                                            .font(.system(size: 16))
                                            .foregroundColor(palette.secondaryText)
                                    )
                            }

                            if isCoverHovered {
                                Color.black.opacity(0.46)
                                Image(systemName: isModernSingleWindow ? "arrow.up.left.and.arrow.down.right" : "arrow.up.forward.app")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                        }
                        .frame(width: 42, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(palette.border, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { isCoverHovered = $0 }
                    .help(isModernSingleWindow ? "展开沉浸式歌曲播放页" : "显示当前硬件皮肤播放窗 (⌘1)")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(store.currentTrack?.title ?? "TapeAmp")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(palette.primaryText)
                                .lineLimit(1)

                            if let track = store.currentTrack, !track.specBadge.isEmpty {
                                Text(track.specBadge)
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundColor(track.isHiRes ? Color(hex: "#f59e0b") : palette.secondaryText)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(palette.cardSurface)
                                    .cornerRadius(4)
                                    .lineLimit(1)
                            }
                        }

                        HStack(spacing: 8) {
                            Text(store.currentTrack?.artist ?? "双击曲目开始播放")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                                .lineLimit(1)

                            if let track = store.currentTrack {
                                Button(action: { bus.toggleFavorite(for: track) }) {
                                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                            }

                            if presentation == .modernMainWindow {
                                Button(action: handleCommentsTap) {
                                    Image(systemName: isCommentsOpen ? "bubble.left.fill" : "bubble.left")
                                        .font(.system(size: 12))
                                        .foregroundColor(isCommentsOpen ? palette.accent : palette.secondaryText)
                                        .frame(width: 22, height: 22)
                                        .background(isCommentsOpen ? palette.accent.opacity(0.16) : Color.clear)
                                        .cornerRadius(5)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("歌曲评论")
                            }
                        }
                    }
                }
                .frame(minWidth: 230, maxWidth: 340, alignment: .leading)

                Spacer(minLength: 8)

                // Center: Elapsed + Shuffle / Prev / Play-Pause / Next / Repeat + Duration
                HStack(spacing: 11) {
                    DockTimeReadout(clock: store.clock, showDuration: false, color: palette.secondaryText)
                        .frame(width: 36, alignment: .trailing)

                    Button(action: { bus.toggleShuffle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11.5))
                            .foregroundColor(bus.isShuffled ? palette.accent : palette.secondaryText)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(bus.isShuffled ? "关闭随机播放" : "开启随机播放")

                    Button(action: { bus.previousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 14))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { bus.playPause() }) {
                        Image(systemName: bus.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(palette.accent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { bus.nextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 14))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    Button(action: { bus.cycleRepeatMode() }) {
                        Image(systemName: bus.repeatMode.icon)
                            .font(.system(size: 11.5))
                            .foregroundColor(bus.repeatMode == .off ? palette.secondaryText : palette.accent)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("循环模式：\(bus.repeatMode.rawValue)")

                    DockTimeReadout(clock: store.clock, showDuration: true, color: palette.secondaryText)
                        .frame(width: 36, alignment: .leading)
                }

                Spacer(minLength: 8)

                // Right: EQ Pill + Volume + [词] Desktop Lyrics + ☰ Play Queue
                HStack(spacing: 10) {
                    CompactEQPillButton(store: store, accent: palette.accent, isLight: palette.isLight)

                    DockVolumeControlView(
                        store: store,
                        accent: palette.accent,
                        secondaryText: palette.secondaryText,
                        sliderWidth: 74
                    )

                    DesktopLyricsBadgeButton(
                        store: store,
                        accent: palette.accent,
                        secondaryText: palette.secondaryText
                    )

                    if presentation == .modernMainWindow {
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
                                .background(isQueueOpen ? palette.accent.opacity(0.16) : Color.clear)
                                .cornerRadius(6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("播放列表与历史")
                    } else {
                        Button(action: { store.onFocusPlayerWindow?() }) {
                            Image(systemName: "hifispeaker")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.secondaryText)
                                .frame(width: 28, height: 26)
                                .background(palette.cardSurface)
                                .cornerRadius(6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("返回硬件播放机 (⌘1)")
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
        }
        .frame(height: 64)
        .background(palette.dockBackground)
    }

    private func handleCoverTap() {
        if store.activeSkin.isModernDeck {
            store.commandBus.openImmersiveLyrics()
        } else if isModernSingleWindow {
            withAnimation(.easeInOut(duration: 0.24)) {
                store.showImmersiveView = true
            }
        } else {
            store.onFocusPlayerWindow?()
        }
    }

    private func handleCommentsTap() {
        if let commentsPlugin = store.primaryCommentsPlugin {
            withAnimation(.easeInOut(duration: 0.2)) {
                store.toggleCommentsPanel(pluginId: commentsPlugin.id)
            }
        } else {
            store.showPluginManagerSheet = true
            store.showTemporaryBanner("请在插件中心启用评论插件")
        }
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
        let useLCDInvert = active && palette.isLCDMonochrome
        let textFG: Color = useLCDInvert ? palette.invertedHighlightText : (active ? palette.primaryText : palette.secondaryText)
        let icoFG: Color = useLCDInvert ? palette.invertedHighlightText : (iconColor ?? (active ? palette.accent : palette.secondaryText))
        let badgeFG: Color = useLCDInvert ? palette.invertedHighlightText.opacity(0.9) : (active ? palette.accent : palette.secondaryText.opacity(0.72))

        Button(action: action) {
            HStack(spacing: 6) {
                if let dot = statusDotColor {
                    Circle()
                        .fill(dot)
                        .frame(width: 5.5, height: 5.5)
                }
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundColor(icoFG)
                    .frame(width: 13)
                Text(title)
                    .font(.system(size: 12, weight: active ? .bold : .medium))
                    .foregroundColor(textFG)
                    .lineLimit(1)
                Spacer(minLength: 3)
                if let badge, badge != "0" {
                    Text(badge)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(badgeFG)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: palette.isLCDMonochrome ? 5 : 8, style: .continuous)
                    .fill(
                        useLCDInvert
                            ? palette.invertedHighlightBg
                            : (active ? palette.accent.opacity(0.18) : (isHovered ? palette.cardSurface : Color.white.opacity(0.001)))
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct LibraryHeaderNavButton: View {
    let systemName: String
    let isEnabled: Bool
    let palette: SkinPalette
    var compact: Bool = false
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let side: CGFloat = compact ? 22 : 26
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                .foregroundColor(isEnabled ? (isHovered ? palette.accent : palette.primaryText) : palette.secondaryText.opacity(0.28))
                .frame(width: side, height: side)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isEnabled && isHovered ? palette.cardSurface : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}
