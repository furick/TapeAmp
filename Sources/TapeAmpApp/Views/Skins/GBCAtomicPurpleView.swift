import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// GBC 浅紫彩透（Atomic Purple）独立复古硬件皮肤
// 架构：「高清静态底图 + 局部动态层 + 顶层玻璃反光与隐形热区」三明治 ZStack
// - 静态底图零高频重绘（0 Hz），仅局部全彩 TFT 屏幕观测 PlaybackClockStore
// - 全部子元素基于 0.0...1.0 归一化坐标定位，窗口任意缩放与迷你模式严丝合缝
// - 内置 ⌥⌘D 坐标校准 Debug 模式（红绿线框、拖拽微调、导入 PNG 热预览、复制 Swift 坐标）
// ============================================================================

public struct GBCAtomicPurpleLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.6024

    // 核心动态区归一化坐标（已与 Assets/Skins/skin_gbc_atomic_purple_shell.png 逐像素校准，按 ⌥⌘D 可继续微调）
    public var screenRect = CGRect(x: 0.217, y: 0.097, width: 0.566, height: 0.304)
    public var powerLEDCenter = CGPoint(x: 0.116, y: 0.191)
    public var powerLEDRadius: CGFloat = 0.011
    public var cartridgeRect = CGRect(x: 0.180, y: -0.074, width: 0.640, height: 0.112)

    // 隐形实体按键热区（无中文机身标签，Hover 浮现轻提示，按下暗遮罩 + 1pt 下沉）
    public var dpadUp = CGRect(x: 0.170, y: 0.592, width: 0.090, height: 0.054)
    public var dpadDown = CGRect(x: 0.170, y: 0.694, width: 0.090, height: 0.054)
    public var dpadLeft = CGRect(x: 0.090, y: 0.642, width: 0.084, height: 0.055)
    public var dpadRight = CGRect(x: 0.256, y: 0.642, width: 0.084, height: 0.055)
    public var buttonB = CGRect(x: 0.608, y: 0.644, width: 0.130, height: 0.078)
    public var buttonA = CGRect(x: 0.786, y: 0.610, width: 0.130, height: 0.078)
    public var selectButton = CGRect(x: 0.376, y: 0.815, width: 0.112, height: 0.036)
    public var startButton = CGRect(x: 0.518, y: 0.815, width: 0.112, height: 0.036)

    public init() {}

    /// Exports ready-to-paste Swift layout code for permanent check-in after visual calibration.
    public func exportSwiftCode() -> String {
        func fmtRect(_ name: String, _ r: CGRect) -> String {
            String(format: "    public var %-14@ = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", (name as NSString), r.origin.x, r.origin.y, r.size.width, r.size.height)
        }
        return [
            "// Calibrated GBCAtomicPurpleLayout (0.0...1.0 normalized coordinates)",
            fmtRect("screenRect", screenRect),
            String(format: "    public var powerLEDCenter = CGPoint(x: %.3f, y: %.3f)", powerLEDCenter.x, powerLEDCenter.y),
            fmtRect("cartridgeRect", cartridgeRect),
            fmtRect("dpadUp", dpadUp),
            fmtRect("dpadDown", dpadDown),
            fmtRect("dpadLeft", dpadLeft),
            fmtRect("dpadRight", dpadRight),
            fmtRect("buttonB", buttonB),
            fmtRect("buttonA", buttonA),
            fmtRect("selectButton", selectButton),
            fmtRect("startButton", startButton)
        ].joined(separator: "\n")
    }
}

public enum GBCScreenMode: Int, CaseIterable, Sendable {
    case nowPlaying = 0
    case queue = 1
    case lyrics = 2

    var next: GBCScreenMode {
        GBCScreenMode(rawValue: (rawValue + 1) % Self.allCases.count) ?? .nowPlaying
    }

    var title: String {
        switch self {
        case .nowPlaying: return "全彩封面"
        case .queue: return "专辑队列"
        case .lyrics: return "滚动歌词"
        }
    }
}

// ============================================================================
// 1. Full-Window GBC Atomic Purple View (Desk Stage + Collapsible Cartridge Rack)
// ============================================================================

public struct GBCAtomicPurpleView: View {
    @ObservedObject var store: TapeAmpStore

    public static let plateAssetName = "skin_gbc_atomic_purple_shell"

    private enum CollectorTab: Int, CaseIterable {
        case cartridges = 0
        case queue = 1
        case lyrics = 2
        case comments = 3
    }

    @State private var layout = GBCAtomicPurpleLayout()
    @State private var plateImage: NSImage?
    @State private var plateSourceLabel: String = "占位底图"
    @State private var screenMode: GBCScreenMode = .nowPlaying
    @State private var volumeOSDUntil: Date = .distantPast
    @State private var isBootSplashVisible: Bool = false
    @State private var cartridgeOffsetRatio: CGFloat = 0.0
    @State private var cartridgeOpacity: Double = 1.0
    @State private var lastAlbumKey: String = ""

    @State private var isCalibrationMode: Bool = false
    @State private var selectedCalibrationID: String? = "screenRect"
    @State private var cursorNormalized: CGPoint?

    @State private var showCollectorPane: Bool = true
    @State private var collectorTab: CollectorTab = .cartridges
    @State private var rackSearchQuery: String = ""
    @State private var loadedAlbumTracks: [TrackRecord] = []
    @FocusState private var isRackSearchFocused: Bool

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var commentsPluginID: String? {
        store.primaryCommentsPlugin?.id
    }

    private var filteredAlbums: [AlbumSummary] {
        let q = rackSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.albums }
        return store.albums.filter {
            $0.album.lowercased().contains(q)
                || $0.albumArtist.lowercased().contains(q)
                || $0.genre.lowercased().contains(q)
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            // LEFT: Handheld Desk Stage
            VStack(spacing: 10) {
                topDeskToolbar

                Spacer(minLength: 4)

                // Core 3-Layer Sandwich Hardware Plate (Scales cleanly to any window size!)
                GBCAtomicPurpleSandwichPlate(
                    store: store,
                    plateImage: plateImage,
                    layout: $layout,
                    screenMode: $screenMode,
                    volumeOSDUntil: $volumeOSDUntil,
                    isBootSplashVisible: isBootSplashVisible,
                    cartridgeOffsetRatio: cartridgeOffsetRatio,
                    cartridgeOpacity: cartridgeOpacity,
                    isCalibrationMode: isCalibrationMode,
                    selectedCalibrationID: $selectedCalibrationID,
                    cursorNormalized: $cursorNormalized,
                    onAdjustVolume: { delta in adjustVolume(delta) },
                    onToggleEQ: { store.showAudioSettingsSheet = true },
                    onToggleDesktopLyrics: { store.showDesktopLyrics.toggle() }
                )
                .padding(.top, 26)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isCalibrationMode {
                    calibrationInspectorBar
                        .padding(.horizontal, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                Spacer(minLength: 4)

                bottomDeskFooter
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.115, green: 0.105, blue: 0.165),
                        Color(red: 0.068, green: 0.064, blue: 0.102)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
            )

            // RIGHT: Collapsible Collector's Cartridge Rack / Queue / Lyrics / Comments
            if showCollectorPane {
                Rectangle()
                    .fill(Color.white.opacity(0.09))
                    .frame(width: 1)

                collectorSidePane
                    .frame(width: 380)
                    .transition(.move(edge: .trailing))
            }
        }
        .background(hiddenKeyboardBridge)
        .onAppear {
            reloadPlate(force: false)
            lastAlbumKey = store.currentTrack?.album ?? ""
        }
        .onChange(of: store.currentTrack?.album) { _, newAlbum in
            let nextKey = newAlbum ?? ""
            guard !nextKey.isEmpty, !lastAlbumKey.isEmpty, nextKey != lastAlbumKey else {
                lastAlbumKey = nextKey
                return
            }
            lastAlbumKey = nextKey
            triggerCartridgeSwapAnimation()
        }
        .onChange(of: store.hardwareSwapTrigger) { _, _ in
            if store.activeSkin == .gbcAtomicPurple {
                triggerCartridgeSwapAnimation()
            }
        }
        .task(id: store.currentTrack?.album) {
            guard let cur = store.currentTrack else {
                loadedAlbumTracks = Array(store.tracks.prefix(16))
                return
            }
            let db = store.database
            let albName = cur.album
            let artName = cur.effectiveAlbumArtist
            let fetched = await Task.detached(priority: .userInitiated) {
                db.fetchTracks(album: albName, albumArtist: artName)
            }.value
            loadedAlbumTracks = fetched.isEmpty ? store.playQueue : fetched
        }
    }

    // MARK: - Quiet Desk Toolbar & Footer (Zero Clutter on Hardware Plate!)

    private var topDeskToolbar: some View {
        HStack(spacing: 8) {
            Spacer().frame(width: 72) // macOS traffic lights breathing room

            HStack(spacing: 4) {
                ForEach([
                    (SkinKind.gbDMG01, "DMG-01 砖头灰", Color(hex: "#9bbc0f")),
                    (SkinKind.gbPocketGreen, "Pocket 绿薄机", Color(hex: "#2ec27e")),
                    (SkinKind.gbcAtomicPurple, "Color 浅紫彩透", Color(hex: "#c4b5fd"))
                ], id: \.0) { kind, label, tint in
                    let active = store.activeSkin == kind
                    Button(label) {
                        store.activeSkin = kind
                    }
                    .font(.system(size: 10.5, weight: active ? .bold : .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(active ? tint : Color.clear)
                    .foregroundColor(active ? Color(hex: "#0f172a") : .white.opacity(0.76))
                    .cornerRadius(12)
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.08))
            .cornerRadius(15)

            Spacer()

            Button(action: { store.onToggleLibraryWindow?() }) {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("曲库 ⌘L")
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(store.isLibraryWindowVisible ? Color(hex: "#c4b5fd").opacity(0.24) : Color.white.opacity(0.08))
                .foregroundColor(store.isLibraryWindowVisible ? Color(hex: "#e9d5ff") : .white.opacity(0.84))
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .help("打开 / 收起独立曲库管理窗口 (⌘L)")

            Button(action: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isCalibrationMode.toggle()
                }
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isCalibrationMode ? "退出校准" : "校准")
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(isCalibrationMode ? Color(hex: "#22c55e").opacity(0.24) : Color.white.opacity(0.08))
                .foregroundColor(isCalibrationMode ? Color(hex: "#86efac") : .white.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isCalibrationMode ? Color(hex: "#22c55e").opacity(0.7) : Color.white.opacity(0.12), lineWidth: 1)
                )
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .help("开启/关闭归一化坐标校准 Debug 模式 (⌥⌘D)")

            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showCollectorPane.toggle()
                }
            }) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13))
                    .foregroundColor(showCollectorPane ? Color(hex: "#c4b5fd") : .white.opacity(0.65))
                    .frame(width: 28, height: 26)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .help("收起 / 展开右侧卡带收藏架")

            Button(action: { store.showSkinPopover.toggle() }) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.84))
                    .frame(width: 28, height: 26)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .help("切换皮肤外观 (⌘⇧T)")
            .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(
                    store: store,
                    palette: SkinPalette.resolve(
                        skin: store.activeSkin,
                        ambientPrimary: store.ambientPrimaryColor,
                        ambientAccent: store.ambientAccentColor,
                        custom: store.customTheme
                    )
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var bottomDeskFooter: some View {
        HStack(spacing: 12) {
            if let track = store.currentTrack {
                Button(action: { store.toggleFavorite(for: track) }) {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 13))
                        .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : .white.opacity(0.65))
                }
                .buttonStyle(.plain)
                .help("红心收藏")
            }

            Button(action: { store.isShuffled.toggle() }) {
                Image(systemName: "shuffle")
                    .font(.system(size: 12))
                    .foregroundColor(store.isShuffled ? Color(hex: "#c4b5fd") : .white.opacity(0.58))
            }
            .buttonStyle(.plain)
            .help("随机播放")

            Button(action: { cycleRepeatMode() }) {
                Image(systemName: store.repeatMode.icon)
                    .font(.system(size: 12))
                    .foregroundColor(store.repeatMode == .off ? .white.opacity(0.58) : Color(hex: "#c4b5fd"))
            }
            .buttonStyle(.plain)
            .help("循环模式：\(store.repeatMode.rawValue)")

            Spacer()

            Text("悬停掌机按键查看功能 · 方向键切歌/调音 · A 播停 · B 切屏 · START 开 EQ · SELECT 开桌面歌词")
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(1)

            Spacer()

            Button("迷你掌机") { store.onToggleMiniPlayer?() }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.82))
                .buttonStyle(.plain)

            Text("·").foregroundColor(.white.opacity(0.3))

            Button("切回现代皮肤") { store.activeSkin = .liquidDark }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.82))
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
    }

    // MARK: - Interactive Calibration Inspector Bar (⌥⌘D)

    private var calibrationInspectorBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                Label("坐标校准模式", systemImage: "viewfinder.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(hex: "#86efac"))

                if let pt = cursorNormalized {
                    Text(String(format: "指针 (%.3f, %.3f)", pt.x, pt.y))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#38bdf8"))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.45))
                        .cornerRadius(4)
                }

                Spacer()

                Button("导入 PNG 底图…") {
                    if let url = SkinPlateAssetLoader.shared.importPlateInteractive(targetBaseName: Self.plateAssetName) {
                        reloadPlate(force: true)
                        store.showTemporaryBanner("已加载自定义底图：\(url.lastPathComponent)")
                    }
                }
                .font(.system(size: 10.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#7c3aed"))
                .controlSize(.small)

                Button("重载底图") {
                    reloadPlate(force: true)
                    store.showTemporaryBanner("已重新检测底图资源：\(plateSourceLabel)")
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("重置默认") {
                    layout = GBCAtomicPurpleLayout()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("复制 Swift 坐标") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(layout.exportSwiftCode(), forType: .string)
                    store.showTemporaryBanner("已复制归一化坐标代码，可直接粘贴回 GBCAtomicPurpleLayout")
                }
                .font(.system(size: 10.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#16a34a"))
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Text("提示：直接拖动红/绿/青框可移动位置，拖动选中框右下角白点可缩放尺寸；底图默认读取 `Assets/Skins/\(Self.plateAssetName).png` 或用户目录。")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.62))
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.58))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(hex: "#22c55e").opacity(0.42), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    // MARK: - Collapsible Collector Side Pane (Cartridges / Queue / Lyrics / Comments)

    private var collectorSidePane: some View {
        let pal = SkinPalette.resolve(
            skin: .gbcAtomicPurple,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                collectorTabButton("卡带架", tab: .cartridges)
                collectorTabButton("队列", tab: .queue)
                collectorTabButton("歌词", tab: .lyrics)
                if commentsPluginID != nil {
                    collectorTabButton("热评", tab: .comments)
                }
            }
            .padding(10)

            Divider().opacity(0.18)

            switch collectorTab {
            case .cartridges:
                cartridgeRackContent
            case .queue:
                PlayQueueDrawerView(store: store, palette: pal)
            case .lyrics:
                SyncedLyricsView(store: store, palette: pal)
            case .comments:
                if let pid = commentsPluginID {
                    NetEaseCommentsPanelView(store: store, pluginId: pid, palette: pal)
                } else {
                    cartridgeRackContent
                }
            }
        }
        .background(Color(red: 0.068, green: 0.062, blue: 0.102).opacity(0.94))
    }

    private func collectorTabButton(_ title: String, tab: CollectorTab) -> some View {
        let active = collectorTab == tab
        return Button(title) {
            collectorTab = tab
            if tab == .comments, let pid = commentsPluginID {
                store.loadCommentsForCurrentTrack(pluginId: pid)
            }
        }
        .font(.system(size: 11.5, weight: active ? .bold : .medium))
        .foregroundColor(active ? .white : .white.opacity(0.58))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(active ? Color(hex: "#7c3aed").opacity(0.42) : Color.clear)
        .cornerRadius(7)
        .buttonStyle(.plain)
    }

    private var cartridgeRackContent: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                TextField("搜索专辑卡带、艺术家…", text: $rackSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                    .focused($isRackSearchFocused)
                if !rackSearchQuery.isEmpty {
                    Button(action: { rackSearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.07))
            .cornerRadius(8)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(filteredAlbums) { album in
                        let isCurrent = store.currentTrack?.album == album.album
                        Button(action: {
                            store.playAlbum(album, triggerTapeSwap: true)
                        }) {
                            VStack(alignment: .leading, spacing: 6) {
                                // Molded cartridge top grip stripe
                                HStack(spacing: 3) {
                                    ForEach(0..<8, id: \.self) { _ in
                                        Capsule().fill(Color.white.opacity(0.18)).frame(height: 2.5)
                                    }
                                }
                                .padding(.horizontal, 4)

                                HStack(spacing: 8) {
                                    AsyncArtworkView(
                                        artworkKey: album.sampleArtworkKey,
                                        localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                                        size: 40,
                                        cornerRadius: 5
                                    )

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.album)
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text(album.albumArtist)
                                            .font(.system(size: 10))
                                            .foregroundColor(.white.opacity(0.6))
                                            .lineLimit(1)
                                        Text("\(album.trackCount) 首")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundColor(Color(hex: "#c4b5fd").opacity(0.8))
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(8)
                            .background(isCurrent ? Color(hex: "#7c3aed").opacity(0.28) : Color.white.opacity(0.055))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(isCurrent ? Color(hex: "#c4b5fd").opacity(0.8) : Color.white.opacity(0.09), lineWidth: isCurrent ? 1.4 : 0.8)
                            )
                            .cornerRadius(9)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
        }
    }

    // MARK: - Hidden Keyboard Shortcuts (⌥⌘D Calibration + Arrow/A/B Hardware Keys)

    private var hiddenKeyboardBridge: some View {
        Group {
            Button("") {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isCalibrationMode.toggle()
                }
            }
            .keyboardShortcut("d", modifiers: [.option, .command])

            if !isRackSearchFocused {
                Button("") { adjustVolume(0.08) }
                    .keyboardShortcut(.upArrow, modifiers: [])
                Button("") { adjustVolume(-0.08) }
                    .keyboardShortcut(.downArrow, modifiers: [])
                Button("") { store.playPreviousTrack() }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { store.playNextTrack() }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Helpers

    private func reloadPlate(force: Bool) {
        if let loaded = SkinPlateAssetLoader.shared.loadPlate(named: Self.plateAssetName, forceReload: force) {
            plateImage = loaded.image
            if loaded.sourceURL.path.contains("Application Support") {
                plateSourceLabel = "热替换 PNG"
            } else {
                plateSourceLabel = "高清 PNG 底图"
            }
        } else {
            plateImage = nil
            plateSourceLabel = "占位底图 · 按 ⌥⌘D 导入 PNG"
        }
    }

    private func adjustVolume(_ delta: Float) {
        store.stepVolume(delta)
        volumeOSDUntil = Date().addingTimeInterval(1.6)
    }

    private func cycleRepeatMode() {
        let all = RepeatMode.allCases
        if let idx = all.firstIndex(of: store.repeatMode) {
            store.repeatMode = all[(idx + 1) % all.count]
        }
    }

    private func triggerCartridgeSwapAnimation() {
        withAnimation(.easeIn(duration: 0.22)) {
            cartridgeOffsetRatio = -0.78
            cartridgeOpacity = 0.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                cartridgeOffsetRatio = 0.0
                cartridgeOpacity = 1.0
            }
            isBootSplashVisible = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
                withAnimation(.easeOut(duration: 0.2)) {
                    isBootSplashVisible = false
                }
            }
        }
    }
}

// ============================================================================
// 2. Reusable 3-Layer Sandwich Hardware Plate (Full Window + Mini Handheld!)
// ============================================================================

public struct GBCAtomicPurpleSandwichPlate: View {
    @ObservedObject var store: TapeAmpStore
    public let plateImage: NSImage?
    @Binding public var layout: GBCAtomicPurpleLayout
    @Binding public var screenMode: GBCScreenMode
    @Binding public var volumeOSDUntil: Date
    public let isBootSplashVisible: Bool
    public let cartridgeOffsetRatio: CGFloat
    public let cartridgeOpacity: Double
    public let isCalibrationMode: Bool
    @Binding public var selectedCalibrationID: String?
    @Binding public var cursorNormalized: CGPoint?
    public var isMiniMode: Bool = false
    public let onAdjustVolume: (Float) -> Void
    public let onToggleEQ: () -> Void
    public let onToggleDesktopLyrics: () -> Void

    private var effectiveAspectRatio: CGFloat {
        if let img = plateImage, img.size.height > 1 {
            return img.size.width / img.size.height
        }
        return layout.fallbackAspectRatio
    }

    public var body: some View {
        // Strict fixed aspect ratio ensures normalized (0...1) overlay ALWAYS matches the rendered PNG pixel-for-pixel!
        Color.clear
            .aspectRatio(effectiveAspectRatio, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let plateSize = geo.size
                    let screenFrame = layout.screenRect.denormalized(in: plateSize)
                    let cartFrame = layout.cartridgeRect.denormalized(in: plateSize)
                    let ledPoint = layout.powerLEDCenter.denormalized(in: plateSize)
                    let ledDiameter = max(5, plateSize.width * layout.powerLEDRadius * 2.0)

                    ZStack {
                        // ====================================================
                        // LAYER 0 (zIndex -1): Protruding Top Album Cartridge
                        // ====================================================
                        GBCTopCartridgeView(
                            artwork: store.currentArtworkImage,
                            albumTitle: store.currentTrack?.album ?? "TAPEAMP",
                            accent: store.ambientPrimaryColor,
                            secondary: store.ambientAccentColor
                        )
                        .frame(width: cartFrame.width, height: cartFrame.height)
                        .position(
                            x: cartFrame.midX,
                            y: cartFrame.midY + cartFrame.height * cartridgeOffsetRatio
                        )
                        .opacity(cartridgeOpacity)
                        .zIndex(-1)

                        // ====================================================
                        // LAYER 1 (Bottom · 0 Hz): Static High-Res Shell Plate
                        // ====================================================
                        Group {
                            if let img = plateImage {
                                Image(nsImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: plateSize.width, height: plateSize.height)
                            } else {
                                GBCAtomicPurpleFallbackPlateView()
                                    .frame(width: plateSize.width, height: plateSize.height)
                                    .drawingGroup()
                            }
                        }
                        .shadow(color: .black.opacity(0.55), radius: isMiniMode ? 12 : 26, y: isMiniMode ? 6 : 14)
                        .allowsHitTesting(false)
                        .zIndex(0)

                        // ====================================================
                        // LAYER 2 (Middle): Localized Dynamic Views ONLY
                        // ====================================================
                        // 2A) Isolated Full-Color 15-bit TFT Screen (ONLY this leaf observes PlaybackClockStore!)
                        GBCLiveTFTDisplay(
                            store: store,
                            clock: store.clock,
                            screenMode: screenMode,
                            volumeOSDUntil: volumeOSDUntil,
                            isBootSplashVisible: isBootSplashVisible,
                            isCompact: isMiniMode
                        )
                        .frame(width: screenFrame.width, height: screenFrame.height)
                        .clipShape(RoundedRectangle(cornerRadius: max(1.5, plateSize.width * 0.008)))
                        .position(screenFrame.centerPoint)
                        .zIndex(1)

                        // 2B) Glowing Red Power LED at Normalized Center
                        GBCPowerLEDIndicator(
                            isPoweredOn: store.playbackState == .playing || store.currentTrack != nil,
                            isPlaying: store.playbackState == .playing,
                            diameter: ledDiameter
                        )
                        .position(ledPoint)
                        .allowsHitTesting(false)
                        .zIndex(2)

                        // ====================================================
                        // LAYER 3 (Top): Glass Fusion Glare/Shadow + Invisible Hotspots
                        // ====================================================
                        // 3A) Static Glass Lens Specular Sheen + Recessed Inset Shadow (sinks LCD behind glass!)
                        GBCScreenGlassFusionLayer()
                            .frame(width: screenFrame.width, height: screenFrame.height)
                            .clipShape(RoundedRectangle(cornerRadius: max(1.5, plateSize.width * 0.008)))
                            .position(screenFrame.centerPoint)
                            .allowsHitTesting(false)
                            .zIndex(3)

                        // 3B) Invisible Tactile Button Hotspots (Zero printed labels on shell; Hover tooltip + 1pt press!)
                        if !isCalibrationMode {
                            Group {
                                NormalizedHotspotButton(
                                    normalizedRect: layout.dpadUp,
                                    plateSize: plateSize,
                                    tooltip: "音量 +",
                                    shape: .roundedRect(4)
                                ) { onAdjustVolume(0.08) }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.dpadDown,
                                    plateSize: plateSize,
                                    tooltip: "音量 −",
                                    shape: .roundedRect(4)
                                ) { onAdjustVolume(-0.08) }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.dpadLeft,
                                    plateSize: plateSize,
                                    tooltip: "上一曲",
                                    shape: .roundedRect(4)
                                ) { store.playPreviousTrack() }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.dpadRight,
                                    plateSize: plateSize,
                                    tooltip: "下一曲",
                                    shape: .roundedRect(4)
                                ) { store.playNextTrack() }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.buttonB,
                                    plateSize: plateSize,
                                    tooltip: "B · 切换屏幕（\(screenMode.next.title)）",
                                    shape: .circle
                                ) {
                                    screenMode = screenMode.next
                                }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.buttonA,
                                    plateSize: plateSize,
                                    tooltip: store.playbackState == .playing ? "A · 暂停" : "A · 播放",
                                    shape: .circle
                                ) {
                                    store.togglePlayPause()
                                }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.selectButton,
                                    plateSize: plateSize,
                                    tooltip: store.showDesktopLyrics ? "SELECT · 关闭桌面歌词" : "SELECT · 开启桌面歌词",
                                    shape: .capsule
                                ) { onToggleDesktopLyrics() }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.startButton,
                                    plateSize: plateSize,
                                    tooltip: "START · 均衡器与 DAC 设置",
                                    shape: .capsule
                                ) { onToggleEQ() }
                            }
                            .zIndex(10)
                        }

                        // ====================================================
                        // LAYER 4 (Debug Only · ⌥⌘D): Interactive Calibration Wireframes
                        // ====================================================
                        if isCalibrationMode {
                            SkinCalibrationDebugOverlay(
                                plateSize: plateSize,
                                rectItems: calibrationRectItems,
                                pointItems: [
                                    CalibrationPointItem(
                                        id: "powerLEDCenter",
                                        label: "LED",
                                        getPoint: { layout.powerLEDCenter },
                                        setPoint: { layout.powerLEDCenter = $0 }
                                    )
                                ],
                                selectedID: $selectedCalibrationID,
                                cursorNormalized: $cursorNormalized
                            )
                            .zIndex(50)
                        }
                    }
                    .frame(width: plateSize.width, height: plateSize.height)
                }
            }
    }

    private var calibrationRectItems: [CalibrationRectItem] {
        [
            CalibrationRectItem(id: "screenRect", label: "SCREEN", kind: .screen, getRect: { layout.screenRect }, setRect: { layout.screenRect = $0 }),
            CalibrationRectItem(id: "cartridgeRect", label: "CART", kind: .cartridge, getRect: { layout.cartridgeRect }, setRect: { layout.cartridgeRect = $0 }),
            CalibrationRectItem(id: "dpadUp", label: "VOL+", kind: .button, getRect: { layout.dpadUp }, setRect: { layout.dpadUp = $0 }),
            CalibrationRectItem(id: "dpadDown", label: "VOL-", kind: .button, getRect: { layout.dpadDown }, setRect: { layout.dpadDown = $0 }),
            CalibrationRectItem(id: "dpadLeft", label: "PREV", kind: .button, getRect: { layout.dpadLeft }, setRect: { layout.dpadLeft = $0 }),
            CalibrationRectItem(id: "dpadRight", label: "NEXT", kind: .button, getRect: { layout.dpadRight }, setRect: { layout.dpadRight = $0 }),
            CalibrationRectItem(id: "buttonB", label: "BTN_B", kind: .button, getRect: { layout.buttonB }, setRect: { layout.buttonB = $0 }),
            CalibrationRectItem(id: "buttonA", label: "BTN_A", kind: .button, getRect: { layout.buttonA }, setRect: { layout.buttonA = $0 }),
            CalibrationRectItem(id: "selectButton", label: "SELECT", kind: .button, getRect: { layout.selectButton }, setRect: { layout.selectButton = $0 }),
            CalibrationRectItem(id: "startButton", label: "START", kind: .button, getRect: { layout.startButton }, setRect: { layout.startButton = $0 })
        ]
    }
}

// ============================================================================
// 3. Isolated Leaf Dynamic Views (ONLY these tick during playback!)
// ============================================================================

private struct GBCLiveTFTDisplay: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let screenMode: GBCScreenMode
    let volumeOSDUntil: Date
    let isBootSplashVisible: Bool
    let isCompact: Bool

    @State private var cachedTFTCover: NSImage?
    @State private var cachedCoverTrackID: String = ""

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let s = max(0.55, w / 210.0) // proportional font & spacing scale factor

            ZStack {
                // Clean Pale-Ivory GBC Reflective TFT Canvas
                Color(red: 0.96, green: 0.97, blue: 0.945)

                VStack(spacing: 0) {
                    // Colorful GBC Royal-Indigo Header Status Bar
                    HStack(spacing: 4 * s) {
                        HStack(spacing: 2.5 * s) {
                            Text(store.playbackState == .playing ? "▶" : "❚❚")
                                .foregroundColor(Color(hex: "#fde047"))
                            Text(store.playbackState == .playing ? "PLAY" : "PAUSE")
                                .foregroundColor(.white)
                        }
                        Spacer(minLength: 2)
                        if Date() < volumeOSDUntil {
                            let blocks = Int((store.volume * 10).rounded())
                            Text("VOL " + String(repeating: "█", count: max(0, blocks)) + String(repeating: "░", count: max(0, 10 - blocks)))
                                .foregroundColor(Color(hex: "#fde047"))
                        } else {
                            HStack(spacing: 3 * s) {
                                if store.currentTrack?.isFavorite == true {
                                    Text("♥").foregroundColor(Color(hex: "#fb7185"))
                                }
                                Text("VOL \(Int((store.volume * 100).rounded()))%")
                                    .foregroundColor(.white.opacity(0.95))
                            }
                        }
                    }
                    .font(.system(size: max(7, 8.8 * s), weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 6 * s)
                    .frame(height: max(13, 18 * s))
                    .background(
                        LinearGradient(
                            colors: [Color(hex: "#1d4ed8"), Color(hex: "#4f46e5")],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                    // Active Screen Body (Now Playing / Queue / Full Lyrics)
                    switch screenMode {
                    case .nowPlaying:
                        nowPlayingBody(scale: s, width: w, height: h - max(13, 18 * s))
                    case .queue:
                        queueBody(scale: s)
                    case .lyrics:
                        lyricsBody(scale: s)
                    }
                }

                // Authentic Cartridge-Insert Boot Splash Drop-Down
                if isBootSplashVisible {
                    ZStack {
                        Color(red: 0.96, green: 0.97, blue: 0.945)
                        VStack(spacing: 4 * s) {
                            Text("TAPEAMP®")
                                .font(.system(size: max(11, 16 * s), weight: .black, design: .monospaced))
                                .foregroundColor(Color(hex: "#1d4ed8"))
                            Text("15-BIT COLOR LOSSLESS")
                                .font(.system(size: max(7, 8.5 * s), weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#ef4444"))
                        }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .task(id: "\(store.currentTrack?.id ?? "")-\(store.currentArtworkImage != nil)") {
            let tid = store.currentTrack?.id ?? ""
            guard let src = store.currentArtworkImage else {
                cachedTFTCover = nil
                cachedCoverTrackID = tid
                return
            }
            if cachedCoverTrackID == tid, cachedTFTCover != nil { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                GBCColorTFTFilter.renderVintageColorCover(from: src, pixelSize: 136)
            }.value
            cachedTFTCover = rendered
            cachedCoverTrackID = tid
        }
    }

    private func nowPlayingBody(scale s: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let coverSide = max(38, min(height * 0.50, width * 0.37))
        let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
        let lyricMain = store.currentLyricLineText ?? (store.currentTrack?.album ?? "等待播放无损音乐")
        let nextLyric: String = {
            if let idx = clock.activeLyricIndex, idx + 1 < store.parsedLyrics.lines.count {
                return store.parsedLyrics.lines[idx + 1].text
            }
            return store.currentTrack?.specBadge ?? "BIT-PERFECT READY"
        }()

        return VStack(spacing: 4.5 * s) {
            HStack(spacing: 7 * s) {
                // Full-Color 15-bit TFT Album Cover
                ZStack {
                    Color(hex: "#1e1b4b").opacity(0.12)
                    if let img = cachedTFTCover ?? store.currentArtworkImage {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.none)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 18 * s))
                            .foregroundColor(Color(hex: "#4f46e5"))
                    }
                }
                .frame(width: coverSide, height: coverSide)
                .clipped()
                .overlay(Rectangle().stroke(Color(hex: "#1e3a8a"), lineWidth: max(1.2, 1.8 * s)))

                // Track Metadata + Real-Time 8-Band Rainbow Spectrum
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(store.currentTrack?.title ?? "TapeAmp GBC")
                        .font(.system(size: max(8.5, 11.2 * s), weight: .black, design: .rounded))
                        .foregroundColor(Color(hex: "#1e1b4b"))
                        .lineLimit(1)

                    Text(store.currentTrack?.artist ?? "点击右侧卡带开始播放")
                        .font(.system(size: max(7, 9 * s), weight: .bold))
                        .foregroundColor(Color(hex: "#374151"))
                        .lineLimit(1)

                    Text(store.currentTrack?.specBadge ?? "24bit/96k FLAC")
                        .font(.system(size: max(6.5, 8 * s), weight: .heavy, design: .monospaced))
                        .foregroundColor(Color(hex: "#b45309"))
                        .lineLimit(1)

                    // Real-time 8-band full-color GBC spectrum (strictly 0 Hz when paused/occluded!)
                    GBCSpectrumBarsCanvas(
                        bands: store.shouldAnimateVisuals ? clock.meterSnapshot.spectrumBands : [],
                        isPlaying: store.shouldAnimateVisuals
                    )
                    .frame(height: max(14, 21 * s))
                    .padding(.top, 1.5 * s)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Two-line Synchronized Color Lyric Ticker
            VStack(alignment: .leading, spacing: 1.5 * s) {
                Text("♪ \(lyricMain)")
                    .font(.system(size: max(7, 8.8 * s), weight: .heavy))
                    .foregroundColor(Color(hex: "#1e3a8a"))
                    .lineLimit(1)
                Text(nextLyric)
                    .font(.system(size: max(6.5, 7.8 * s), weight: .semibold))
                    .foregroundColor(Color(hex: "#3b82f6").opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5 * s)
            .padding(.vertical, 3 * s)
            .background(Color(hex: "#eef2ff"))
            .overlay(Rectangle().stroke(Color(hex: "#93c5fd"), lineWidth: 1))

            // Interactive Retro Progress Bar
            HStack(spacing: 4 * s) {
                Text(formatGBCClock(clock.currentTime))
                GeometryReader { barGeo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color(hex: "#dbeafe"))
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: "#ef4444"), Color(hex: "#f97316")],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: barGeo.size.width * frac)
                    }
                    .overlay(Rectangle().stroke(Color(hex: "#1e3a8a"), lineWidth: 1.2))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { val in
                                guard clock.duration > 0 else { return }
                                let ratio = max(0, min(1, val.location.x / max(1, barGeo.size.width)))
                                store.seek(to: Double(ratio) * clock.duration)
                            }
                    )
                }
                .frame(height: max(5, 7 * s))
                Text(formatGBCClock(clock.duration))
            }
            .font(.system(size: max(6.5, 8 * s), weight: .heavy, design: .monospaced))
            .foregroundColor(Color(hex: "#1e1b4b"))
        }
        .padding(.horizontal, 6 * s)
        .padding(.vertical, 5 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func queueBody(scale s: CGFloat) -> some View {
        let items = store.playQueue.isEmpty ? Array(store.tracks.prefix(15)) : store.playQueue
        return VStack(alignment: .leading, spacing: 3 * s) {
            HStack {
                Text("TRACK LIST")
                Spacer()
                Text("\(items.count) TRK · [B]")
            }
            .font(.system(size: max(7, 8.5 * s), weight: .black, design: .monospaced))
            .foregroundColor(Color(hex: "#1d4ed8"))
            .padding(.bottom, 2 * s)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color(hex: "#2563eb")).frame(height: 1.2)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2 * s) {
                    ForEach(Array(items.prefix(24).enumerated()), id: \.element.id) { idx, track in
                        let isCur = track.id == store.currentTrack?.id
                        Button(action: {
                            store.playTrack(track, inQueue: items)
                        }) {
                            HStack(spacing: 4 * s) {
                                Text(isCur ? "▶" : String(format: "%02d", idx + 1))
                                Text(track.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: max(7.5, 9 * s), weight: isCur ? .black : .semibold, design: .monospaced))
                            .foregroundColor(isCur ? .white : Color(hex: "#111827"))
                            .padding(.horizontal, 4 * s)
                            .padding(.vertical, 2 * s)
                            .background(isCur ? Color(hex: "#2563eb") : Color.clear)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(6 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lyricsBody(scale s: CGFloat) -> some View {
        let lines = store.parsedLyrics.lines
        let activeIdx = clock.activeLyricIndex ?? 0
        return VStack(alignment: .leading, spacing: 3 * s) {
            HStack {
                Text("COLOR LYRICS")
                Spacer()
                Text("[B:切屏]")
            }
            .font(.system(size: max(7, 8.5 * s), weight: .black, design: .monospaced))
            .foregroundColor(Color(hex: "#1d4ed8"))
            .padding(.bottom, 2 * s)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color(hex: "#2563eb")).frame(height: 1.2)
            }

            if lines.isEmpty {
                Spacer()
                Text("当前曲目暂无同步歌词")
                    .font(.system(size: max(8, 9.5 * s), weight: .bold))
                    .foregroundColor(Color(hex: "#64748b"))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                let start = max(0, activeIdx - 1)
                let end = min(lines.count - 1, start + 5)
                VStack(alignment: .leading, spacing: 4 * s) {
                    ForEach(start...end, id: \.self) { i in
                        let isAct = i == activeIdx
                        Text(lines[i].text)
                            .font(.system(size: max(7.5, (isAct ? 10.2 : 8.6) * s), weight: isAct ? .black : .semibold))
                            .foregroundColor(isAct ? .white : Color(hex: "#1e293b"))
                            .padding(.horizontal, 4 * s)
                            .padding(.vertical, 2.5 * s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isAct ? Color(hex: "#ef4444") : Color.clear)
                            .cornerRadius(2)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(6 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func formatGBCClock(_ sec: Double) -> String {
        let total = max(0, Int(sec.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct GBCSpectrumBarsCanvas: View {
    let bands: [Float]
    let isPlaying: Bool

    private static let palette: [Color] = [
        Color(hex: "#10b981"),
        Color(hex: "#22c55e"),
        Color(hex: "#84cc16"),
        Color(hex: "#eab308"),
        Color(hex: "#f59e0b"),
        Color(hex: "#f97316"),
        Color(hex: "#ef4444"),
        Color(hex: "#ec4899")
    ]

    var body: some View {
        Canvas { ctx, size in
            let count = 8
            let gap: CGFloat = 2.0
            let barW = max(2, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))

            for i in 0..<count {
                let level: CGFloat
                if isPlaying && !bands.isEmpty {
                    let srcIdx = min(bands.count - 1, (i * bands.count) / count)
                    level = CGFloat(max(0.12, min(1.0, bands[srcIdx] * 1.15)))
                } else {
                    level = 0.14
                }
                let h = max(3, size.height * level)
                // Quantize into crisp retro pixel blocks
                let quantizedH = max(3, (h / 3.0).rounded() * 3.0)
                let rect = CGRect(
                    x: CGFloat(i) * (barW + gap),
                    y: size.height - quantizedH,
                    width: barW,
                    height: quantizedH
                )
                ctx.fill(Path(rect), with: .color(Self.palette[i % Self.palette.count]))
            }
        }
    }
}

private struct GBCPowerLEDIndicator: View {
    let isPoweredOn: Bool
    let isPlaying: Bool
    let diameter: CGFloat

    var body: some View {
        ZStack {
            if isPoweredOn {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(hex: "#ff3b30").opacity(isPlaying ? 0.95 : 0.65),
                                Color(hex: "#ef4444").opacity(isPlaying ? 0.42 : 0.18),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: diameter * 1.65
                        )
                    )
                    .frame(width: diameter * 3.3, height: diameter * 3.3)
            }
            Circle()
                .fill(isPoweredOn ? Color(hex: "#ff453a") : Color(hex: "#3b1313"))
                .overlay(
                    Circle()
                        .fill(Color.white.opacity(isPoweredOn ? 0.72 : 0.12))
                        .frame(width: diameter * 0.34, height: diameter * 0.34)
                        .offset(x: -diameter * 0.16, y: -diameter * 0.16)
                )
                .frame(width: diameter, height: diameter)
        }
    }
}

// ============================================================================
// 4. Layer 3 Glass Fusion (RGB LCD Matrix + Inset Bezel Shadow + Specular Glare)
// ============================================================================

private struct GBCScreenGlassFusionLayer: View {
    var body: some View {
        ZStack {
            // Ultra-fine RGB TFT subpixel dot-matrix grid
            Canvas { ctx, size in
                let step: CGFloat = 3.0
                for y in stride(from: 0.0, to: size.height, by: step) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(Color.black.opacity(0.065)), lineWidth: 0.6)
                }
                for x in stride(from: 0.0, to: size.width, by: step) {
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(line, with: .color(Color.black.opacity(0.045)), lineWidth: 0.5)
                }
            }

            // Diagonal glass lens specular reflection
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.16), location: 0.0),
                    .init(color: Color.white.opacity(0.04), location: 0.28),
                    .init(color: Color.clear, location: 0.44),
                    .init(color: Color.white.opacity(0.06), location: 0.76),
                    .init(color: Color.clear, location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Recessed bezel inset shadow (makes dynamic TFT look sunk beneath glass lens!)
            Rectangle()
                .strokeBorder(Color.black.opacity(0.42), lineWidth: 2.0)
                .shadow(color: .black.opacity(0.72), radius: 3.5, x: 0, y: 2)
        }
    }
}

// ============================================================================
// 5. Layer 0 Protruding Top Album Cartridge (zIndex -1 Behind Shell Plate!)
// ============================================================================

private struct GBCTopCartridgeView: View {
    let artwork: NSImage?
    let albumTitle: String
    let accent: Color
    let secondary: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.92), secondary.opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.white.opacity(0.32), lineWidth: 1)
                )

            HStack(spacing: 6) {
                cartridgeGrip
                HStack(spacing: 5) {
                    if let artwork {
                        Image(nsImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    Text(albumTitle)
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.68))
                .cornerRadius(4)
                cartridgeGrip
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: -2)
    }

    private var cartridgeGrip: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<4, id: \.self) { _ in
                Capsule().fill(Color.black.opacity(0.32)).frame(width: 14, height: 2)
            }
        }
    }
}

// ============================================================================
// 6. Lightweight Cached Fallback Plate (Used ONLY when HD PNG isn't provided yet)
// ============================================================================

private struct GBCAtomicPurpleFallbackPlateView: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Base translucent pale smoky-lavender shell silhouette
                RoundedRectangle(cornerRadius: w * 0.055, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#dfd5f0"), Color(hex: "#c4b4dd"), Color(hex: "#ad99cb")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Crisp internal hardware hints (PCB lower-left, dark D-pad ring, copper speaker)
                Canvas { ctx, size in
                    // Lower-left square light-green PCB
                    let pcb = CGRect(x: size.width * 0.055, y: size.height * 0.76, width: size.width * 0.18, height: size.height * 0.145)
                    ctx.fill(Path(roundedRect: pcb, cornerRadius: 4), with: .color(Color(hex: "#6a9d90").opacity(0.55)))
                    ctx.stroke(Path(roundedRect: pcb, cornerRadius: 4), with: .color(Color(hex: "#3d6b60").opacity(0.6)), lineWidth: 1.5)

                    // Center dark CPU IC + gold traces
                    let cpu = CGRect(x: size.width * 0.42, y: size.height * 0.60, width: size.width * 0.16, height: size.height * 0.095)
                    ctx.fill(Path(roundedRect: cpu, cornerRadius: 3), with: .color(Color(hex: "#181424").opacity(0.45)))

                    // Circular D-Pad housing ring
                    let dRing = CGRect(x: size.width * 0.11, y: size.height * 0.58, width: size.width * 0.28, height: size.width * 0.28)
                    ctx.fill(Path(ellipseIn: dRing), with: .color(Color(hex: "#4b3570").opacity(0.28)))
                    ctx.stroke(Path(ellipseIn: dRing), with: .color(Color(hex: "#3a255e").opacity(0.48)), lineWidth: 2)

                    // Round copper speaker in bottom-right
                    let spk = CGRect(x: size.width * 0.67, y: size.height * 0.79, width: size.width * 0.25, height: size.width * 0.25)
                    ctx.fill(Path(ellipseIn: spk), with: .color(Color(hex: "#3a2a54").opacity(0.45)))
                    let coil = spk.insetBy(dx: spk.width * 0.28, dy: spk.height * 0.28)
                    ctx.fill(Path(ellipseIn: coil), with: .color(Color(hex: "#cf874c").opacity(0.65)))
                }

                // Matte black screen bezel with curved bottom lip
                RoundedRectangle(cornerRadius: w * 0.035, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#23262f"), Color(hex: "#12141a")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.89, height: h * 0.46)
                    .position(x: w * 0.50, y: h * 0.275)

                // Dark screen recess opening
                Rectangle()
                    .fill(Color.black)
                    .frame(width: w * 0.624, height: h * 0.348)
                    .position(x: w * 0.503, y: h * 0.280)

                // Bezel bottom brand
                HStack(spacing: 1.5) {
                    Text("TAPE BOY ").foregroundColor(.white.opacity(0.78))
                    Text("C").foregroundColor(Color(hex: "#ef4444"))
                    Text("O").foregroundColor(Color(hex: "#a855f7"))
                    Text("L").foregroundColor(Color(hex: "#22c55e"))
                    Text("O").foregroundColor(Color(hex: "#facc15"))
                    Text("R").foregroundColor(Color(hex: "#38bdf8"))
                }
                .font(.system(size: max(8, w * 0.036), weight: .black, design: .rounded))
                .italic()
                .position(x: w * 0.50, y: h * 0.480)

                // Matte dark charcoal Cross D-Pad
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: "#242730"))
                        .frame(width: w * 0.095, height: h * 0.175)
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: "#242730"))
                        .frame(width: w * 0.28, height: h * 0.060)
                    Circle().fill(Color.black.opacity(0.45)).frame(width: w * 0.055, height: w * 0.055)
                }
                .position(x: w * 0.249, y: h * 0.667)

                // Matte dark charcoal B & A round buttons
                Circle().fill(Color(hex: "#23262e")).frame(width: w * 0.132, height: w * 0.132)
                    .position(x: w * 0.679, y: h * 0.688)
                Circle().fill(Color(hex: "#23262e")).frame(width: w * 0.132, height: w * 0.132)
                    .position(x: w * 0.841, y: h * 0.644)

                // Horizontal SELECT & START pills
                Capsule().fill(Color(hex: "#363a45")).frame(width: w * 0.132, height: h * 0.025)
                    .position(x: w * 0.408, y: h * 0.828)
                Capsule().fill(Color(hex: "#363a45")).frame(width: w * 0.132, height: h * 0.025)
                    .position(x: w * 0.582, y: h * 0.828)

                // Thick smoky-purple translucent perimeter wall thickness + plastic sheen
                RoundedRectangle(cornerRadius: w * 0.055, style: .continuous)
                    .strokeBorder(Color(hex: "#6a47a0").opacity(0.48), lineWidth: max(4, w * 0.022))
                RoundedRectangle(cornerRadius: w * 0.055, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.55), lineWidth: 1.2)
            }
        }
    }
}

// ============================================================================
// 7. Compact Desktop Mini Handheld Mode (Exact Same Sandwich Coordinates!)
// ============================================================================

public struct GBCMiniHandheldView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = GBCAtomicPurpleLayout()
    @State private var plateImage: NSImage?
    @State private var screenMode: GBCScreenMode = .nowPlaying
    @State private var volumeOSDUntil: Date = .distantPast
    @State private var isHovered: Bool = false
    @State private var selectedCalID: String?
    @State private var cursorNorm: CGPoint?

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.075, green: 0.068, blue: 0.112).ignoresSafeArea()

            GBCAtomicPurpleSandwichPlate(
                store: store,
                plateImage: plateImage,
                layout: $layout,
                screenMode: $screenMode,
                volumeOSDUntil: $volumeOSDUntil,
                isBootSplashVisible: false,
                cartridgeOffsetRatio: 0,
                cartridgeOpacity: 1,
                isCalibrationMode: false,
                selectedCalibrationID: $selectedCalID,
                cursorNormalized: $cursorNorm,
                isMiniMode: true,
                onAdjustVolume: { delta in
                    store.stepVolume(delta)
                    volumeOSDUntil = Date().addingTimeInterval(1.4)
                },
                onToggleEQ: { store.showAudioSettingsSheet = true },
                onToggleDesktopLyrics: { store.showDesktopLyrics.toggle() }
            )
            .padding(.top, 26)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            if isHovered {
                Button(action: { store.onToggleMiniPlayer?() }) {
                    Image(systemName: "pip.exit")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(6)
                        .background(Color.black.opacity(0.72))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
                .help("还原主窗口 (⌘⇧M)")
            }
        }
        .onHover { isHovered = $0 }
        .onAppear {
            plateImage = SkinPlateAssetLoader.shared.loadPlate(named: GBCAtomicPurpleView.plateAssetName)?.image
        }
    }
}

// ============================================================================
// 8. 15-Bit Full-Color GBC TFT Album Cover Processor (Background Thread, <0.5ms)
// ============================================================================

private enum GBCColorTFTFilter {
    static func renderVintageColorCover(from source: NSImage, pixelSize: Int) -> NSImage {
        guard let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return source
        }
        let w = pixelSize
        let h = pixelSize
        let bytesPerRow = w * 4
        var buf = [UInt8](repeating: 0, count: h * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return source
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        // True 15-bit RGB555 full-color quantization + subtle warm retro TFT curve (never B&W!)
        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = Int(buf[i])
            let g = Int(buf[i + 1])
            let b = Int(buf[i + 2])
            let rq = min(255, ((r >> 3) << 3) + 4)
            let gq = min(255, ((g >> 3) << 3) + 3)
            let bq = max(0, ((b >> 3) << 3) - 2)
            buf[i] = UInt8(rq)
            buf[i + 1] = UInt8(gq)
            buf[i + 2] = UInt8(bq)
            buf[i + 3] = 255
        }

        guard let outCG = ctx.makeImage() else { return source }
        return NSImage(cgImage: outCG, size: NSSize(width: w, height: h))
    }
}

