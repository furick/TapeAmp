import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1996 Game Boy Pocket 复古草绿薄机（Bright Grass-Green）独立复古硬件皮肤
// 架构：「高清静态底图 + 局部动态层 + 顶层玻璃反光与隐形热区 + ⌥⌘D 坐标校准」三明治 ZStack
// - 静态草绿机身底图零高频重绘（0 Hz），仅局部 1996 高对比黑白 FSTN 屏幕观测 PlaybackClockStore
// - 后台线程 4×4 Bayer 有序抖动 CoreGraphics 滤镜（92×92, <0.4ms）将任意封面转为四阶黑白银灰像素画
// - 全部子元素基于 0.0...1.0 归一化坐标定位（逐像素实测自 576×942 透明 PNG），主窗与迷你模式严丝合缝
// - 内置 ⌥⌘D 坐标校准 Debug 模式（红绿线框、拖拽微调、导入 PNG 热预览、复制 Swift 坐标）
// ============================================================================

public struct GBPocketGreenLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.6115

    // 核心动态区归一化坐标（逐像素实测自 576×942 Assets/Skins/skin_gb_pocket_green_shell.png，按 ⌥⌘D 可继续微调）
    public var screenRect = CGRect(x: 0.184, y: 0.112, width: 0.634, height: 0.354)
    public var powerLEDCenter = CGPoint(x: 0.105, y: 0.193)
    public var powerLEDRadius: CGFloat = 0.011
    public var cartridgeRect = CGRect(x: 0.180, y: -0.072, width: 0.640, height: 0.106)

    // 隐形实体按键热区（机身零中文标签，Hover 浮现轻提示，按下暗遮罩 + 1pt 下沉）
    public var dpadUp = CGRect(x: 0.168, y: 0.616, width: 0.090, height: 0.054)
    public var dpadDown = CGRect(x: 0.168, y: 0.720, width: 0.090, height: 0.054)
    public var dpadLeft = CGRect(x: 0.084, y: 0.668, width: 0.086, height: 0.054)
    public var dpadRight = CGRect(x: 0.256, y: 0.668, width: 0.086, height: 0.054)
    public var buttonB = CGRect(x: 0.614, y: 0.672, width: 0.128, height: 0.078)
    public var buttonA = CGRect(x: 0.794, y: 0.634, width: 0.128, height: 0.078)
    public var selectButton = CGRect(x: 0.366, y: 0.840, width: 0.112, height: 0.028)
    public var startButton = CGRect(x: 0.522, y: 0.840, width: 0.112, height: 0.028)

    public init() {}

    /// Exports ready-to-paste Swift layout code for permanent check-in after visual calibration.
    public func exportSwiftCode() -> String {
        func fmtRect(_ name: String, _ r: CGRect) -> String {
            String(
                format: "    public var %-14@ = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)",
                (name as NSString),
                r.origin.x,
                r.origin.y,
                r.size.width,
                r.size.height
            )
        }
        return [
            "// Calibrated GBPocketGreenLayout (0.0...1.0 normalized coordinates)",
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

public enum GBPocketScreenMode: Int, CaseIterable, Sendable {
    case nowPlaying = 0
    case queue = 1
    case lyrics = 2

    public var next: GBPocketScreenMode {
        GBPocketScreenMode(rawValue: (rawValue + 1) % Self.allCases.count) ?? .nowPlaying
    }

    public var title: String {
        switch self {
        case .nowPlaying: return "黑白封面"
        case .queue: return "专辑队列"
        case .lyrics: return "滚动歌词"
        }
    }
}

// ============================================================================
// 1. Full-Window Game Boy Pocket Green View (Desk Stage + Collapsible Rack)
// ============================================================================

public struct GBPocketGreenView: View {
    @ObservedObject var store: TapeAmpStore

    public static let plateAssetName = "skin_gb_pocket_green_shell"

    private enum CollectorTab: Int, CaseIterable {
        case cartridges = 0
        case queue = 1
        case lyrics = 2
        case comments = 3
    }

    @State private var layout = GBPocketGreenLayout()
    @State private var plateImage: NSImage?
    @State private var plateSourceLabel: String = "占位底图"
    @State private var screenMode: GBPocketScreenMode = .nowPlaying
    @State private var showVolumeOSD: Bool = false
    @State private var volumeOSDTask: Task<Void, Never>?
    @State private var isBootSplashVisible: Bool = false
    @State private var cartridgeOffsetRatio: CGFloat = 0.0
    @State private var cartridgeOpacity: Double = 1.0
    @State private var lastAlbumKey: String = ""
    @State private var lastSwapDate: Date = .distantPast
    @State private var swapAnimationTask: Task<Void, Never>?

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
            // LEFT: Pocket Handheld Desk Stage
            VStack(spacing: 10) {
                topDeskToolbar

                Spacer(minLength: 4)

                // Core 3-Layer Sandwich Hardware Plate (Scales cleanly to any window size!)
                GBPocketGreenSandwichPlate(
                    store: store,
                    plateImage: plateImage,
                    layout: $layout,
                    screenMode: $screenMode,
                    showVolumeOSD: showVolumeOSD,
                    isBootSplashVisible: isBootSplashVisible,
                    cartridgeOffsetRatio: cartridgeOffsetRatio,
                    cartridgeOpacity: cartridgeOpacity,
                    isCalibrationMode: isCalibrationMode,
                    selectedCalibrationID: $selectedCalibrationID,
                    cursorNormalized: $cursorNormalized,
                    albumTracks: loadedAlbumTracks,
                    isMiniMode: false,
                    onAdjustVolume: { delta in adjustVolume(delta) },
                    onPreviousTrack: { stepTrackInCurrentAlbum(forward: false) },
                    onNextTrack: { stepTrackInCurrentAlbum(forward: true) },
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
                        Color(red: 0.068, green: 0.118, blue: 0.092),
                        Color(red: 0.042, green: 0.072, blue: 0.058)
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
        .onDisappear {
            volumeOSDTask?.cancel()
            swapAnimationTask?.cancel()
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
            if store.activeSkin == .gbPocketGreen {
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

            // Sleek 3-generation Game Boy quick switcher pill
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
                .background(store.isLibraryWindowVisible ? Color(hex: "#2ec27e").opacity(0.24) : Color.white.opacity(0.08))
                .foregroundColor(store.isLibraryWindowVisible ? Color(hex: "#86efac") : .white.opacity(0.84))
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
                    .foregroundColor(showCollectorPane ? Color(hex: "#2ec27e") : .white.opacity(0.65))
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
                    .foregroundColor(store.isShuffled ? Color(hex: "#2ec27e") : .white.opacity(0.58))
            }
            .buttonStyle(.plain)
            .help("随机播放")

            Button(action: { store.cycleRepeatMode() }) {
                Image(systemName: store.repeatMode.icon)
                    .font(.system(size: 12))
                    .foregroundColor(store.repeatMode == .off ? .white.opacity(0.58) : Color(hex: "#2ec27e"))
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
                .tint(Color(hex: "#15803d"))
                .controlSize(.small)

                Button("重载底图") {
                    reloadPlate(force: true)
                    store.showTemporaryBanner("已重新检测底图资源：\(plateSourceLabel)")
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("重置默认") {
                    layout = GBPocketGreenLayout()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("复制 Swift 坐标") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(layout.exportSwiftCode(), forType: .string)
                    store.showTemporaryBanner("已复制归一化坐标代码，可直接粘贴回 GBPocketGreenLayout")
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
            skin: .gbPocketGreen,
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
        .background(Color(red: 0.048, green: 0.082, blue: 0.066).opacity(0.95))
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
        .background(active ? Color(hex: "#15803d").opacity(0.55) : Color.clear)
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
                                // Molded classic Pocket/DMG cartridge top grip ridges
                                HStack(spacing: 3) {
                                    ForEach(0..<8, id: \.self) { _ in
                                        Capsule().fill(Color.white.opacity(0.20)).frame(height: 2.5)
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
                                            .foregroundColor(.white.opacity(0.62))
                                            .lineLimit(1)
                                        Text("\(album.trackCount) 首")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundColor(Color(hex: "#86efac").opacity(0.85))
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(8)
                            .background(isCurrent ? Color(hex: "#15803d").opacity(0.34) : Color.white.opacity(0.055))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(isCurrent ? Color(hex: "#2ec27e").opacity(0.85) : Color.white.opacity(0.09), lineWidth: isCurrent ? 1.4 : 0.8)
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

    // MARK: - Hidden Keyboard Shortcuts (⌥⌘D Calibration + Arrow Hardware Keys)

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
                Button("") { stepTrackInCurrentAlbum(forward: false) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { stepTrackInCurrentAlbum(forward: true) }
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
        showVolumeOSD = true
        volumeOSDTask?.cancel()
        volumeOSDTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            showVolumeOSD = false
        }
    }

    /// Steps strictly within the currently inserted album cartridge (never swaps cartridges on prev/next!).
    private func stepTrackInCurrentAlbum(forward: Bool) {
        let currentAlbum = store.currentTrack?.album
        let albumQueue: [TrackRecord]
        if !loadedAlbumTracks.isEmpty,
           let curAlbum = currentAlbum,
           loadedAlbumTracks.allSatisfy({ $0.album == curAlbum }) {
            albumQueue = loadedAlbumTracks
        } else {
            albumQueue = store.playQueue
        }

        guard let cur = store.currentTrack,
              albumQueue.count > 1,
              let curIdx = albumQueue.firstIndex(where: { $0.id == cur.id }) else {
            if forward {
                store.playNextTrack()
            } else {
                store.playPreviousTrack()
            }
            return
        }

        if !forward && store.clock.currentTime > 4.0 {
            store.seek(to: 0)
            return
        }

        if store.playQueue.count == albumQueue.count,
           store.playQueue.first?.id == albumQueue.first?.id,
           store.playQueue.last?.id == albumQueue.last?.id {
            if forward {
                store.playNextTrack()
            } else {
                store.playPreviousTrack()
            }
            return
        }

        let nextIdx = forward
            ? (curIdx + 1) % albumQueue.count
            : (curIdx - 1 + albumQueue.count) % albumQueue.count
        store.playTrack(albumQueue[nextIdx], inQueue: albumQueue, triggerTapeSwap: false)
    }

    private func triggerCartridgeSwapAnimation() {
        let now = Date()
        // Coalesce back-to-back triggers fired together when playAlbum updates both hardwareSwapTrigger & currentTrack.album
        guard now.timeIntervalSince(lastSwapDate) > 0.16 else { return }
        lastSwapDate = now

        swapAnimationTask?.cancel()
        swapAnimationTask = Task { @MainActor in
            withAnimation(.easeIn(duration: 0.22)) {
                cartridgeOffsetRatio = -0.82
                cartridgeOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                cartridgeOffsetRatio = 0.0
                cartridgeOpacity = 1.0
            }
            withAnimation(.easeOut(duration: 0.24)) {
                isBootSplashVisible = true
            }
            try? await Task.sleep(nanoseconds: 760_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.20)) {
                isBootSplashVisible = false
            }
        }
    }
}

// ============================================================================
// 2. Reusable 3-Layer Sandwich Hardware Plate (Full Window + Mini Handheld!)
// ============================================================================

public struct GBPocketGreenSandwichPlate: View {
    @ObservedObject var store: TapeAmpStore
    public let plateImage: NSImage?
    @Binding public var layout: GBPocketGreenLayout
    @Binding public var screenMode: GBPocketScreenMode
    public let showVolumeOSD: Bool
    public let isBootSplashVisible: Bool
    public let cartridgeOffsetRatio: CGFloat
    public let cartridgeOpacity: Double
    public let isCalibrationMode: Bool
    @Binding public var selectedCalibrationID: String?
    @Binding public var cursorNormalized: CGPoint?
    public var albumTracks: [TrackRecord]
    public var isMiniMode: Bool
    public let onAdjustVolume: (Float) -> Void
    public let onPreviousTrack: () -> Void
    public let onNextTrack: () -> Void
    public let onToggleEQ: () -> Void
    public let onToggleDesktopLyrics: () -> Void

    public init(
        store: TapeAmpStore,
        plateImage: NSImage?,
        layout: Binding<GBPocketGreenLayout>,
        screenMode: Binding<GBPocketScreenMode>,
        showVolumeOSD: Bool,
        isBootSplashVisible: Bool,
        cartridgeOffsetRatio: CGFloat,
        cartridgeOpacity: Double,
        isCalibrationMode: Bool,
        selectedCalibrationID: Binding<String?>,
        cursorNormalized: Binding<CGPoint?>,
        albumTracks: [TrackRecord] = [],
        isMiniMode: Bool = false,
        onAdjustVolume: @escaping (Float) -> Void,
        onPreviousTrack: @escaping () -> Void,
        onNextTrack: @escaping () -> Void,
        onToggleEQ: @escaping () -> Void,
        onToggleDesktopLyrics: @escaping () -> Void
    ) {
        self.store = store
        self.plateImage = plateImage
        self._layout = layout
        self._screenMode = screenMode
        self.showVolumeOSD = showVolumeOSD
        self.isBootSplashVisible = isBootSplashVisible
        self.cartridgeOffsetRatio = cartridgeOffsetRatio
        self.cartridgeOpacity = cartridgeOpacity
        self.isCalibrationMode = isCalibrationMode
        self._selectedCalibrationID = selectedCalibrationID
        self._cursorNormalized = cursorNormalized
        self.albumTracks = albumTracks
        self.isMiniMode = isMiniMode
        self.onAdjustVolume = onAdjustVolume
        self.onPreviousTrack = onPreviousTrack
        self.onNextTrack = onNextTrack
        self.onToggleEQ = onToggleEQ
        self.onToggleDesktopLyrics = onToggleDesktopLyrics
    }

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
                        // LAYER 0 (zIndex -1): Protruding Top Classic Gray Cartridge
                        // ====================================================
                        GBPocketTopCartridgeView(
                            artwork: store.currentArtworkImage,
                            albumTitle: store.currentTrack?.album ?? "TAPEAMP",
                            accent: store.ambientPrimaryColor
                        )
                        .frame(width: cartFrame.width, height: cartFrame.height)
                        .position(
                            x: cartFrame.midX,
                            y: cartFrame.midY + cartFrame.height * cartridgeOffsetRatio
                        )
                        .opacity(cartridgeOpacity)
                        .zIndex(-1)

                        // ====================================================
                        // LAYER 1 (Bottom · 0 Hz): Static High-Res Pocket Shell Plate
                        // ====================================================
                        Group {
                            if let img = plateImage {
                                Image(nsImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: plateSize.width, height: plateSize.height)
                            } else {
                                GBPocketGreenFallbackPlateView(layout: layout)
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
                        // 2A) Isolated 1996 Monochrome FSTN Reflective LCD (ONLY this leaf observes PlaybackClockStore!)
                        GBPocketLiveFSTNDisplay(
                            store: store,
                            clock: store.clock,
                            screenMode: screenMode,
                            showVolumeOSD: showVolumeOSD,
                            isBootSplashVisible: isBootSplashVisible,
                            albumTracks: albumTracks,
                            isCompact: isMiniMode
                        )
                        .frame(width: screenFrame.width, height: screenFrame.height)
                        .clipShape(RoundedRectangle(cornerRadius: max(1.5, plateSize.width * 0.006)))
                        .position(screenFrame.centerPoint)
                        .zIndex(1)

                        // 2B) Glowing Red Power LED at Normalized Center
                        GBPocketPowerLEDIndicator(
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
                        // 3A) Static FSTN Glass Lens Specular Sheen + Recessed Inset Shadow
                        GBPocketScreenGlassFusionLayer()
                            .frame(width: screenFrame.width, height: screenFrame.height)
                            .clipShape(RoundedRectangle(cornerRadius: max(1.5, plateSize.width * 0.006)))
                            .position(screenFrame.centerPoint)
                            .allowsHitTesting(false)
                            .zIndex(3)

                        // 3B) 8 Invisible Tactile Hardware Hotspots (Zero printed labels; Hover tooltip + 1pt press!)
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
                                ) { onPreviousTrack() }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.dpadRight,
                                    plateSize: plateSize,
                                    tooltip: "下一曲",
                                    shape: .roundedRect(4)
                                ) { onNextTrack() }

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
//    Authentic 1996 Game Boy Pocket High-Contrast Monochrome FSTN LCD
// ============================================================================

private enum GBPocketFSTNPalette {
    static let bgLight = Color(hex: "#d6d9cc")   // Reflective silver-gray LCD substrate
    static let mid1 = Color(hex: "#afb4a6")      // Light ash mid-tone / unlit LCD cell ghost
    static let mid2 = Color(hex: "#4e544b")      // Dark slate mid-tone / secondary ink
    static let inkBlack = Color(hex: "#131613")  // Deep crisp monochrome black pixel ink
}

private struct GBPocketLiveFSTNDisplay: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let screenMode: GBPocketScreenMode
    let showVolumeOSD: Bool
    let isBootSplashVisible: Bool
    let albumTracks: [TrackRecord]
    let isCompact: Bool

    @State private var cachedFSTNCover: NSImage?
    @State private var cachedCoverKey: String = ""

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let s = max(0.52, w / 224.0) // proportional font & spacing scale factor

            ZStack {
                // Authentic 1996 FSTN Reflective Silver-Gray Paper Substrate
                GBPocketFSTNPalette.bgLight

                VStack(spacing: 0) {
                    // Crisp Monochrome Inverted Header Status Bar
                    HStack(spacing: 4 * s) {
                        HStack(spacing: 2.5 * s) {
                            Text(store.playbackState == .playing ? "▶" : "❚❚")
                            Text(store.playbackState == .playing ? "PLAY" : "PAUSE")
                        }
                        .foregroundColor(GBPocketFSTNPalette.bgLight)

                        Spacer(minLength: 2)

                        if showVolumeOSD {
                            let blocks = max(0, min(10, Int((store.volume * 10).rounded())))
                            Text(
                                "VOL "
                                    + String(repeating: "█", count: blocks)
                                    + String(repeating: "░", count: 10 - blocks)
                            )
                            .foregroundColor(GBPocketFSTNPalette.bgLight)
                        } else {
                            HStack(spacing: 3 * s) {
                                if store.currentTrack?.isFavorite == true {
                                    Text("♥")
                                }
                                Text("VOL \(Int((store.volume * 100).rounded()))%")
                            }
                            .foregroundColor(GBPocketFSTNPalette.bgLight)
                        }
                    }
                    .font(.system(size: max(7, 8.8 * s), weight: .black, design: .monospaced))
                    .padding(.horizontal, 6 * s)
                    .frame(height: max(13, 18 * s))
                    .background(GBPocketFSTNPalette.inkBlack)

                    // Active FSTN Screen Body (Now Playing / Album Queue / Full Lyrics)
                    switch screenMode {
                    case .nowPlaying:
                        nowPlayingBody(scale: s, width: w, height: h - max(13, 18 * s))
                    case .queue:
                        queueBody(scale: s)
                    case .lyrics:
                        lyricsBody(scale: s)
                    }
                }

                // Crisp 1.5s Floating Pixel Volume OSD Overlay (visible across all 3 screen modes)
                if showVolumeOSD {
                    let pct = max(0, min(100, Int((store.volume * 100).rounded())))
                    let filled = max(0, min(10, Int((store.volume * 10).rounded())))
                    VStack(spacing: 2 * s) {
                        Text("VOLUME \(pct)%")
                            .font(.system(size: max(7, 8.5 * s), weight: .black, design: .monospaced))
                            .foregroundColor(GBPocketFSTNPalette.inkBlack)
                        HStack(spacing: 2 * s) {
                            ForEach(0..<10, id: \.self) { idx in
                                Rectangle()
                                    .fill(idx < filled ? GBPocketFSTNPalette.inkBlack : GBPocketFSTNPalette.mid1)
                                    .frame(width: max(4, 7 * s), height: max(5, 8 * s))
                            }
                        }
                    }
                    .padding(.horizontal, 8 * s)
                    .padding(.vertical, 5 * s)
                    .background(GBPocketFSTNPalette.bgLight)
                    .overlay(Rectangle().stroke(GBPocketFSTNPalette.inkBlack, lineWidth: max(1.2, 1.8 * s)))
                    .shadow(color: GBPocketFSTNPalette.mid2.opacity(0.65), radius: 0, x: 2 * s, y: 2 * s)
                    .transition(.opacity)
                }

                // Authentic 1996 Game Boy Pocket Cartridge-Insert Boot Splash Drop-Down
                if isBootSplashVisible {
                    ZStack {
                        GBPocketFSTNPalette.bgLight
                        VStack(spacing: 4 * s) {
                            Text("TAPEAMP®")
                                .font(.system(size: max(12, 17 * s), weight: .black, design: .monospaced))
                                .tracking(1.2 * s)
                                .foregroundColor(GBPocketFSTNPalette.inkBlack)

                            Rectangle()
                                .fill(GBPocketFSTNPalette.inkBlack)
                                .frame(width: w * 0.56, height: max(1.5, 2.0 * s))

                            Text("POCKET FSTN · MONO HI-FI")
                                .font(.system(size: max(6.5, 8.0 * s), weight: .bold, design: .monospaced))
                                .foregroundColor(GBPocketFSTNPalette.mid2)
                        }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .task(id: artworkTaskKey) {
            let tid = store.currentTrack?.id ?? ""
            guard let src = store.currentArtworkImage,
                  let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                cachedFSTNCover = nil
                cachedCoverKey = tid
                return
            }

            let artToken = ObjectIdentifier(src).hashValue
            let fullKey = "\(tid)|\(artToken)"
            if cachedCoverKey == fullKey, cachedFSTNCover != nil { return }

            if let hit = GBPocketDitherCoverCache.shared.image(forTrackID: tid, artworkToken: artToken) {
                cachedFSTNCover = hit
                cachedCoverKey = fullKey
                return
            }

            let outCG = await Task.detached(priority: .userInitiated) {
                GBPocketFSTNDitherFilter.renderFSTNDitheredCGImage(from: cg, pixelSize: 92)
            }.value

            guard !Task.isCancelled else { return }
            if let outCG {
                let dithered = NSImage(cgImage: outCG, size: NSSize(width: 92, height: 92))
                GBPocketDitherCoverCache.shared.store(dithered, forTrackID: tid, artworkToken: artToken)
                cachedFSTNCover = dithered
                cachedCoverKey = fullKey
            }
        }
    }

    private var artworkTaskKey: String {
        let tid = store.currentTrack?.id ?? ""
        let token = store.currentArtworkImage.map { ObjectIdentifier($0).hashValue } ?? 0
        return "\(tid)|\(token)"
    }

    private func nowPlayingBody(scale s: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let coverSide = max(38, min(height * 0.49, width * 0.37))
        let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
        let lyricMain = store.currentLyricLineText ?? (store.currentTrack?.album ?? "等待插入无损卡带")
        let nextLyric: String = {
            if let idx = clock.activeLyricIndex, idx + 1 < store.parsedLyrics.lines.count {
                return store.parsedLyrics.lines[idx + 1].text
            }
            return store.currentTrack?.specBadge ?? "FSTN MONO READY"
        }()

        return VStack(spacing: 4.5 * s) {
            HStack(spacing: 7 * s) {
                // 4-Shade Bayer Ordered Dithered FSTN Album Cover (92×92 nearest-neighbor!)
                ZStack {
                    GBPocketFSTNPalette.mid1
                    if let img = cachedFSTNCover {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.none)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        VStack(spacing: 2 * s) {
                            Image(systemName: "opticaldisc")
                                .font(.system(size: 16 * s, weight: .bold))
                                .foregroundColor(GBPocketFSTNPalette.inkBlack)
                            Text("NO DISC")
                                .font(.system(size: max(6, 7 * s), weight: .black, design: .monospaced))
                                .foregroundColor(GBPocketFSTNPalette.mid2)
                        }
                    }
                }
                .frame(width: coverSide, height: coverSide)
                .clipped()
                .overlay(Rectangle().stroke(GBPocketFSTNPalette.inkBlack, lineWidth: max(1.2, 1.8 * s)))
                .shadow(color: GBPocketFSTNPalette.mid1, radius: 0, x: 2 * s, y: 2 * s)

                // Track Metadata + Real-Time 8-Bar Crisp Black FSTN Pixel Spectrum
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(store.currentTrack?.title ?? "TapeAmp Pocket")
                        .font(.system(size: max(8.5, 11.2 * s), weight: .black, design: .monospaced))
                        .foregroundColor(GBPocketFSTNPalette.inkBlack)
                        .lineLimit(1)

                    Text(store.currentTrack?.artist ?? "点击右侧卡带开始播放")
                        .font(.system(size: max(7, 9 * s), weight: .bold, design: .monospaced))
                        .foregroundColor(GBPocketFSTNPalette.mid2)
                        .lineLimit(1)

                    Text(store.currentTrack?.specBadge ?? "24bit/96k FLAC")
                        .font(.system(size: max(6.2, 7.6 * s), weight: .black, design: .monospaced))
                        .foregroundColor(GBPocketFSTNPalette.bgLight)
                        .padding(.horizontal, 3.5 * s)
                        .padding(.vertical, 1 * s)
                        .background(GBPocketFSTNPalette.mid2)
                        .lineLimit(1)

                    // Real-time 8-bar crisp black pixel spectrum (strictly 0 Hz when paused/occluded!)
                    GBPocketSpectrumBarsCanvas(
                        bands: store.shouldAnimateVisuals ? clock.meterSnapshot.spectrumBands : [],
                        isPlaying: store.shouldAnimateVisuals
                    )
                    .frame(height: max(14, 21 * s))
                    .padding(.top, 1.5 * s)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Two-line High-Contrast FSTN Synchronized Lyric Ticker
            VStack(alignment: .leading, spacing: 1.5 * s) {
                Text("♪ \(lyricMain)")
                    .font(.system(size: max(7, 8.8 * s), weight: .black, design: .monospaced))
                    .foregroundColor(GBPocketFSTNPalette.inkBlack)
                    .lineLimit(1)
                Text(nextLyric)
                    .font(.system(size: max(6.5, 7.8 * s), weight: .bold, design: .monospaced))
                    .foregroundColor(GBPocketFSTNPalette.mid2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5 * s)
            .padding(.vertical, 3 * s)
            .background(GBPocketFSTNPalette.mid1.opacity(0.42))
            .overlay(Rectangle().stroke(GBPocketFSTNPalette.inkBlack, lineWidth: 1.1))

            // Interactive Clickable Retro Pixel Progress Bar
            HStack(spacing: 4 * s) {
                Text(formatPocketClock(clock.currentTime))
                GeometryReader { barGeo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(GBPocketFSTNPalette.mid1)
                        Rectangle()
                            .fill(GBPocketFSTNPalette.inkBlack)
                            .frame(width: barGeo.size.width * frac)
                    }
                    .overlay(Rectangle().stroke(GBPocketFSTNPalette.inkBlack, lineWidth: 1.2))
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
                Text(formatPocketClock(clock.duration))
            }
            .font(.system(size: max(6.5, 8 * s), weight: .black, design: .monospaced))
            .foregroundColor(GBPocketFSTNPalette.inkBlack)
        }
        .padding(.horizontal, 6 * s)
        .padding(.vertical, 5 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func queueBody(scale s: CGFloat) -> some View {
        let items: [TrackRecord] = {
            if !albumTracks.isEmpty,
               let curAlb = store.currentTrack?.album,
               albumTracks.allSatisfy({ $0.album == curAlb }) {
                return albumTracks
            }
            if !store.playQueue.isEmpty {
                return store.playQueue
            }
            return Array(store.tracks.prefix(16))
        }()

        return VStack(alignment: .leading, spacing: 3 * s) {
            HStack {
                Text("ALBUM QUEUE")
                Spacer()
                Text("\(items.count) TRK · [B]")
            }
            .font(.system(size: max(7, 8.5 * s), weight: .black, design: .monospaced))
            .foregroundColor(GBPocketFSTNPalette.inkBlack)
            .padding(.bottom, 2 * s)
            .overlay(alignment: .bottom) {
                Rectangle().fill(GBPocketFSTNPalette.inkBlack).frame(height: 1.4)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2 * s) {
                    ForEach(Array(items.prefix(32).enumerated()), id: \.element.id) { idx, track in
                        let isCur = track.id == store.currentTrack?.id
                        Button(action: {
                            store.playTrack(track, inQueue: items, triggerTapeSwap: false)
                        }) {
                            HStack(spacing: 4 * s) {
                                Text(isCur ? "▶" : String(format: "%02d", idx + 1))
                                Text(track.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: max(7.5, 9 * s), weight: isCur ? .black : .bold, design: .monospaced))
                            .foregroundColor(isCur ? GBPocketFSTNPalette.bgLight : GBPocketFSTNPalette.inkBlack)
                            .padding(.horizontal, 4 * s)
                            .padding(.vertical, 2 * s)
                            .background(
                                isCur
                                    ? GBPocketFSTNPalette.inkBlack
                                    : (idx.isMultiple(of: 2) ? GBPocketFSTNPalette.mid1.opacity(0.28) : Color.clear)
                            )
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
        let activeIdx = lines.isEmpty ? 0 : min(max(0, clock.activeLyricIndex ?? 0), lines.count - 1)
        return VStack(alignment: .leading, spacing: 3 * s) {
            HStack {
                Text("POCKET LYRICS")
                Spacer()
                Text("[B:切屏]")
            }
            .font(.system(size: max(7, 8.5 * s), weight: .black, design: .monospaced))
            .foregroundColor(GBPocketFSTNPalette.inkBlack)
            .padding(.bottom, 2 * s)
            .overlay(alignment: .bottom) {
                Rectangle().fill(GBPocketFSTNPalette.inkBlack).frame(height: 1.4)
            }

            if lines.isEmpty {
                Spacer()
                Text("当前曲目暂无同步歌词")
                    .font(.system(size: max(8, 9.5 * s), weight: .bold, design: .monospaced))
                    .foregroundColor(GBPocketFSTNPalette.mid2)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                let start = max(0, activeIdx - 1)
                let end = min(lines.count - 1, start + 5)
                VStack(alignment: .leading, spacing: 3.5 * s) {
                    ForEach(start...end, id: \.self) { i in
                        let isAct = i == activeIdx
                        Text(lines[i].text)
                            .font(.system(size: max(7.5, (isAct ? 10.0 : 8.5) * s), weight: isAct ? .black : .bold, design: .monospaced))
                            .foregroundColor(isAct ? GBPocketFSTNPalette.bgLight : GBPocketFSTNPalette.mid2)
                            .padding(.horizontal, 4 * s)
                            .padding(.vertical, 2.5 * s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isAct ? GBPocketFSTNPalette.inkBlack : Color.clear)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(6 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func formatPocketClock(_ sec: Double) -> String {
        let total = max(0, Int(sec.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct GBPocketSpectrumBarsCanvas: View {
    let bands: [Float]
    let isPlaying: Bool

    var body: some View {
        Canvas { ctx, size in
            let count = 8
            let gap: CGFloat = 2.0
            let barW = max(2, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let blockH: CGFloat = 2.5
            let blockGap: CGFloat = 1.2
            let step = blockH + blockGap
            let totalRows = max(3, Int((size.height / step).rounded(.down)))

            for i in 0..<count {
                let level: CGFloat
                if isPlaying && !bands.isEmpty {
                    let srcIdx = min(bands.count - 1, (i * bands.count) / count)
                    level = CGFloat(max(0.14, min(1.0, bands[srcIdx] * 1.18)))
                } else {
                    level = 0.16
                }
                let litRows = max(1, min(totalRows, Int((CGFloat(totalRows) * level).rounded())))
                let x = CGFloat(i) * (barW + gap)

                for row in 0..<totalRows {
                    let y = size.height - CGFloat(row + 1) * step + blockGap
                    let rect = CGRect(x: x, y: y, width: barW, height: blockH)
                    let color: Color
                    if row < litRows {
                        // Crisp black LCD pixels with subtle dark-slate peak block
                        color = (row == litRows - 1 && litRows >= totalRows - 1)
                            ? GBPocketFSTNPalette.mid2
                            : GBPocketFSTNPalette.inkBlack
                    } else {
                        // Faint unlit reflective FSTN LCD ghost cell
                        color = GBPocketFSTNPalette.mid1.opacity(0.45)
                    }
                    ctx.fill(Path(rect), with: .color(color))
                }
            }
        }
    }
}

private struct GBPocketPowerLEDIndicator: View {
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
                                Color(hex: "#ff3b30").opacity(isPlaying ? 0.94 : 0.65),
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
// 4. Layer 3 Glass Fusion (FSTN Dot-Matrix Grid + Recessed Inset Shadow + Glare)
// ============================================================================

private struct GBPocketScreenGlassFusionLayer: View {
    var body: some View {
        ZStack {
            // Subtle high-resolution reflective FSTN LCD pixel-matrix grid
            Canvas { ctx, size in
                let step: CGFloat = 2.8
                for y in stride(from: 0.0, to: size.height, by: step) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(Color.black.opacity(0.055)), lineWidth: 0.5)
                }
                for x in stride(from: 0.0, to: size.width, by: step) {
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(line, with: .color(Color.black.opacity(0.045)), lineWidth: 0.5)
                }
            }

            // Soft diagonal reflective glass lens specular sheen
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.15), location: 0.0),
                    .init(color: Color.white.opacity(0.04), location: 0.27),
                    .init(color: Color.clear, location: 0.43),
                    .init(color: Color.white.opacity(0.055), location: 0.78),
                    .init(color: Color.clear, location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Recessed bezel inner shadow (sinks the reflective FSTN display behind glass!)
            Rectangle()
                .strokeBorder(Color.black.opacity(0.46), lineWidth: 2.0)
                .shadow(color: .black.opacity(0.75), radius: 3.8, x: 0, y: 2.2)
        }
    }
}

// ============================================================================
// 5. Layer 0 Protruding Top Classic Gray Game Boy Cartridge (zIndex -1)
// ============================================================================

private struct GBPocketTopCartridgeView: View {
    let artwork: NSImage?
    let albumTitle: String
    let accent: Color

    var body: some View {
        ZStack {
            // Classic matte cool-gray Game Boy monochrome cartridge housing
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#b5bbb6"), Color(hex: "#8e9691"), Color(hex: "#737b76")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(0.32), lineWidth: 1)
                )

            HStack(spacing: 6) {
                cartridgeGrip
                HStack(spacing: 5) {
                    if let artwork {
                        Image(nsImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 2.5))
                    }
                    Text(albumTitle)
                        .font(.system(size: 8.8, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [accent.opacity(0.82), Color(hex: "#1f2937").opacity(0.92)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5)
                        .stroke(Color.black.opacity(0.35), lineWidth: 0.8)
                )
                .cornerRadius(3.5)
                cartridgeGrip
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 9)
        }
        .shadow(color: .black.opacity(0.36), radius: 8, y: -2)
    }

    private var cartridgeGrip: some View {
        VStack(spacing: 2.2) {
            ForEach(0..<4, id: \.self) { _ in
                Capsule().fill(Color.black.opacity(0.30)).frame(width: 14, height: 2)
            }
        }
    }
}

// ============================================================================
// 6. Lightweight Cached Fallback Plate (Used ONLY when HD PNG isn't provided yet)
// ============================================================================

private struct GBPocketGreenFallbackPlateView: View {
    let layout: GBPocketGreenLayout

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let scr = layout.screenRect.denormalized(in: geo.size)
            let dUp = layout.dpadUp.denormalized(in: geo.size)
            let dDown = layout.dpadDown.denormalized(in: geo.size)
            let dLeft = layout.dpadLeft.denormalized(in: geo.size)
            let dRight = layout.dpadRight.denormalized(in: geo.size)
            let btnB = layout.buttonB.denormalized(in: geo.size)
            let btnA = layout.buttonA.denormalized(in: geo.size)
            let sel = layout.selectButton.denormalized(in: geo.size)
            let sta = layout.startButton.denormalized(in: geo.size)
            let led = layout.powerLEDCenter.denormalized(in: geo.size)

            ZStack {
                // Bright Grass-Green 1996 Game Boy Pocket molded shell silhouette
                UnevenRoundedRectangle(
                    topLeadingRadius: w * 0.036,
                    bottomLeadingRadius: w * 0.042,
                    bottomTrailingRadius: w * 0.165,
                    topTrailingRadius: w * 0.036,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#21a45c"), Color(hex: "#18904e"), Color(hex: "#12783f")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: w * 0.036,
                        bottomLeadingRadius: w * 0.042,
                        bottomTrailingRadius: w * 0.165,
                        topTrailingRadius: w * 0.036,
                        style: .continuous
                    )
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
                )

                // Dark matte charcoal lens bezel with rounded bottom-right bevel
                UnevenRoundedRectangle(
                    topLeadingRadius: w * 0.034,
                    bottomLeadingRadius: w * 0.034,
                    bottomTrailingRadius: w * 0.115,
                    topTrailingRadius: w * 0.034,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#2c302e"), Color(hex: "#1d201f")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: w * 0.034,
                        bottomLeadingRadius: w * 0.034,
                        bottomTrailingRadius: w * 0.115,
                        topTrailingRadius: w * 0.034,
                        style: .continuous
                    )
                    .stroke(Color.black.opacity(0.45), lineWidth: 1.4)
                )
                .frame(width: w * 0.87, height: h * 0.464)
                .position(x: w * 0.50, y: h * 0.298)

                // Screen recess opening
                Rectangle()
                    .fill(Color(hex: "#151816"))
                    .frame(width: scr.width, height: scr.height)
                    .position(scr.centerPoint)

                // POWER imprint beside LED
                VStack(spacing: 1.5) {
                    Text(")))")
                        .font(.system(size: max(6.5, w * 0.024), weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.65))
                        .offset(x: w * 0.036)
                    Text("POWER")
                        .font(.system(size: max(5.5, w * 0.018), weight: .semibold))
                        .foregroundColor(.white.opacity(0.58))
                        .offset(x: w * 0.022, y: w * 0.014)
                }
                .position(x: led.x, y: led.y + w * 0.012)

                // Bezel bottom brand ("TAPE BOY [pocket]")
                HStack(spacing: 5) {
                    Text("TAPE BOY")
                        .font(.system(size: max(9, w * 0.042), weight: .heavy, design: .rounded))
                        .italic()
                        .foregroundColor(.white.opacity(0.76))
                    Text("pocket")
                        .font(.system(size: max(7, w * 0.028), weight: .bold, design: .rounded))
                        .italic()
                        .foregroundColor(Color(hex: "#1e2120"))
                        .padding(.horizontal, w * 0.014)
                        .padding(.vertical, 1)
                        .background(Color.white.opacity(0.72))
                        .cornerRadius(2.5)
                }
                .position(x: w * 0.35, y: h * 0.498)

                // Embossed pill recess below bezel
                Capsule()
                    .stroke(Color.black.opacity(0.22), lineWidth: 1.4)
                    .frame(width: w * 0.275, height: h * 0.044)
                    .position(x: w * 0.50, y: h * 0.583)

                // Matte dark charcoal Cross D-Pad
                let dpadCenterX = (dLeft.minX + dRight.maxX) * 0.5
                let dpadCenterY = (dUp.minY + dDown.maxY) * 0.5
                let dpadVWidth = dUp.width
                let dpadVHeight = dDown.maxY - dUp.minY
                let dpadHWidth = dRight.maxX - dLeft.minX
                let dpadHHeight = dLeft.height
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: "#292c2d"))
                        .frame(width: dpadVWidth, height: dpadVHeight)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: "#292c2d"))
                        .frame(width: dpadHWidth, height: dpadHHeight)
                    Circle()
                        .fill(Color.black.opacity(0.42))
                        .frame(width: dpadVWidth * 0.60, height: dpadVWidth * 0.60)
                }
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1.5)
                .position(x: dpadCenterX, y: dpadCenterY)

                // Matte charcoal B & A round buttons
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#46494c"), Color(hex: "#232629")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: btnB.width, height: btnB.width)
                    .shadow(color: .black.opacity(0.48), radius: 2.5, y: 2)
                    .position(btnB.centerPoint)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#46494c"), Color(hex: "#232629")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: btnA.width, height: btnA.width)
                    .shadow(color: .black.opacity(0.48), radius: 2.5, y: 2)
                    .position(btnA.centerPoint)

                // Slim dark rubber SELECT & START pills
                Capsule()
                    .fill(Color(hex: "#2a2d2f"))
                    .frame(width: sel.width, height: sel.height)
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                    .position(sel.centerPoint)

                Capsule()
                    .fill(Color(hex: "#2a2d2f"))
                    .frame(width: sta.width, height: sta.height)
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                    .position(sta.centerPoint)

                // Dotted circular speaker grille in bottom-right corner
                Canvas { ctx, size in
                    let originX = size.width * 0.74
                    let originY = size.height * 0.845
                    let sp = size.width * 0.030
                    let r = size.width * 0.0075
                    for row in 0..<7 {
                        for col in 0..<7 {
                            if (row == 0 && (col == 0 || col == 6)) || (row == 6 && (col == 0 || col == 6)) {
                                continue
                            }
                            let cx = originX + CGFloat(col) * sp
                            let cy = originY + CGFloat(row) * sp
                            let dot = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                            ctx.fill(Path(ellipseIn: dot), with: .color(Color.black.opacity(0.62)))
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// 7. Compact Desktop Mini Handheld Mode (Exact Same Sandwich Coordinates!)
// ============================================================================

public struct GBPocketMiniHandheldView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = GBPocketGreenLayout()
    @State private var plateImage: NSImage?
    @State private var screenMode: GBPocketScreenMode = .nowPlaying
    @State private var showVolumeOSD: Bool = false
    @State private var volumeOSDTask: Task<Void, Never>?
    @State private var isHovered: Bool = false
    @State private var selectedCalID: String?
    @State private var cursorNorm: CGPoint?

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.048, green: 0.082, blue: 0.066).ignoresSafeArea()

            GBPocketGreenSandwichPlate(
                store: store,
                plateImage: plateImage,
                layout: $layout,
                screenMode: $screenMode,
                showVolumeOSD: showVolumeOSD,
                isBootSplashVisible: false,
                cartridgeOffsetRatio: 0,
                cartridgeOpacity: 1,
                isCalibrationMode: false,
                selectedCalibrationID: $selectedCalID,
                cursorNormalized: $cursorNorm,
                albumTracks: [],
                isMiniMode: true,
                onAdjustVolume: { delta in
                    store.stepVolume(delta)
                    showVolumeOSD = true
                    volumeOSDTask?.cancel()
                    volumeOSDTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled else { return }
                        showVolumeOSD = false
                    }
                },
                onPreviousTrack: { store.playPreviousTrack() },
                onNextTrack: { store.playNextTrack() },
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
            plateImage = SkinPlateAssetLoader.shared.loadPlate(named: GBPocketGreenView.plateAssetName)?.image
        }
        .onDisappear {
            volumeOSDTask?.cancel()
        }
    }
}

// ============================================================================
// 8. 4×4 Bayer Ordered Dithering FSTN Monochrome Cover Processor (<0.4ms, 92×92)
//    Turns any album cover into ultra-crisp 1996 silver-gray/black pixel art!
// ============================================================================

@MainActor
private final class GBPocketDitherCoverCache {
    static let shared = GBPocketDitherCoverCache()

    private struct Entry {
        let artworkToken: Int
        let image: NSImage
    }

    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private let maxEntries = 16

    private init() {}

    func image(forTrackID trackID: String, artworkToken: Int) -> NSImage? {
        guard !trackID.isEmpty, let hit = entries[trackID], hit.artworkToken == artworkToken else {
            return nil
        }
        return hit.image
    }

    func store(_ image: NSImage, forTrackID trackID: String, artworkToken: Int) {
        guard !trackID.isEmpty else { return }
        entries[trackID] = Entry(artworkToken: artworkToken, image: image)
        order.removeAll { $0 == trackID }
        order.append(trackID)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}

private enum GBPocketFSTNDitherFilter {
    // Authentic 1996 Game Boy Pocket 4-Shade FSTN Monochrome Palette (darkest -> lightest)
    // #131613 (deep ink), #4e544b (mid2), #afb4a6 (mid1), #d6d9cc (reflective silver-gray bg)
    private static let shadeR: [UInt8] = [0x13, 0x4E, 0xAF, 0xD6]
    private static let shadeG: [UInt8] = [0x16, 0x54, 0xB4, 0xD9]
    private static let shadeB: [UInt8] = [0x13, 0x4B, 0xA6, 0xCC]

    // Normalized 4×4 Bayer ordered dithering thresholds in (0, 1)
    private static let bayer4x4: [Float] = [
         0.5 / 16.0,  8.5 / 16.0,  2.5 / 16.0, 10.5 / 16.0,
        12.5 / 16.0,  4.5 / 16.0, 14.5 / 16.0,  6.5 / 16.0,
         3.5 / 16.0, 11.5 / 16.0,  1.5 / 16.0,  9.5 / 16.0,
        15.5 / 16.0,  7.5 / 16.0, 13.5 / 16.0,  5.5 / 16.0
    ]

    static func renderFSTNDitheredCGImage(from sourceCG: CGImage, pixelSize: Int = 92) -> CGImage? {
        let w = max(16, pixelSize)
        let h = max(16, pixelSize)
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
            return nil
        }

        // Fill light substrate first so album art with alpha channels stays crisp
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Aspect-fill center crop so non-square album artwork stays crisp and undistorted
        ctx.interpolationQuality = .medium
        let srcW = CGFloat(max(1, sourceCG.width))
        let srcH = CGFloat(max(1, sourceCG.height))
        let scale = max(CGFloat(w) / srcW, CGFloat(h) / srcH)
        let dw = srcW * scale
        let dh = srcH * scale
        let drawRect = CGRect(x: (CGFloat(w) - dw) * 0.5, y: (CGFloat(h) - dh) * 0.5, width: dw, height: dh)
        ctx.draw(sourceCG, in: drawRect)

        // Single-pass 4×4 Bayer Ordered Dithering into 4 authentic FSTN shades (<0.4ms for 92×92!)
        for y in 0..<h {
            let rowOffset = y * bytesPerRow
            let bayerRow = (y & 3) << 2
            for x in 0..<w {
                let idx = rowOffset + (x << 2)
                let r = Float(buf[idx])
                let g = Float(buf[idx + 1])
                let b = Float(buf[idx + 2])

                // Rec.601 perceptual luminance + crisp FSTN contrast curve
                let luma = (0.299 * r + 0.587 * g + 0.114 * b) * (1.0 / 255.0)
                let contrasted = max(0.0, min(1.0, (luma - 0.5) * 1.18 + 0.51))

                let scaled = contrasted * 3.0
                let baseLevel = min(3, Int(scaled))
                let frac = scaled - Float(baseLevel)
                let threshold = bayer4x4[bayerRow | (x & 3)]
                let shade = (baseLevel < 3 && frac > threshold) ? (baseLevel + 1) : baseLevel

                buf[idx] = shadeR[shade]
                buf[idx + 1] = shadeG[shade]
                buf[idx + 2] = shadeB[shade]
                buf[idx + 3] = 255
            }
        }

        return ctx.makeImage()
    }
}
