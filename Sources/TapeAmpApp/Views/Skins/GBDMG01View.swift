import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1989 Game Boy DMG-01 砖头灰独立复古硬件皮肤
// 架构：「高清静态底图 + 局部动态层 + 顶层玻璃反光与隐形热区 + ⌥⌘D 坐标校准」三明治 ZStack
// - 静态底图零高频重绘（0 Hz），仅局部 4 阶菠菜绿点阵 LCD 观测 PlaybackClockStore
// - 全部子元素基于 0.0...1.0 归一化坐标定位，窗口任意缩放与迷你模式严丝合缝
// - 内置后台线程 4×4 Bayer 有序抖动滤镜（88×88 像素，<0.4 ms），还原 1989 菠菜绿点阵封面
// - 内置 ⌥⌘D 坐标校准 Debug 模式（红绿线框、拖拽微调、导入 PNG 热预览、复制 Swift 坐标）
// ============================================================================

public struct GBDMG01Layout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.5993

    // 核心动态区归一化坐标（已与 652×1088 透明底图 skin_gb_dmg01_shell.png 逐像素校准，按 ⌥⌘D 可继续微调）
    public var screenRect = CGRect(x: 0.228, y: 0.132, width: 0.546, height: 0.296)
    public var powerLEDCenter = CGPoint(x: 0.143, y: 0.236)
    public var powerLEDRadius: CGFloat = 0.012
    public var cartridgeRect = CGRect(x: 0.180, y: -0.072, width: 0.640, height: 0.106)

    // 隐形实体按键热区（机身零中文印刷标签，Hover 浮现轻提示，按下暗遮罩 + 1pt 下沉）
    public var dpadUp = CGRect(x: 0.172, y: 0.606, width: 0.088, height: 0.052)
    public var dpadDown = CGRect(x: 0.172, y: 0.708, width: 0.088, height: 0.052)
    public var dpadLeft = CGRect(x: 0.090, y: 0.656, width: 0.084, height: 0.054)
    public var dpadRight = CGRect(x: 0.258, y: 0.656, width: 0.084, height: 0.054)
    public var buttonB = CGRect(x: 0.638, y: 0.658, width: 0.128, height: 0.076)
    public var buttonA = CGRect(x: 0.796, y: 0.610, width: 0.128, height: 0.076)
    public var selectButton = CGRect(x: 0.312, y: 0.798, width: 0.124, height: 0.044)
    public var startButton = CGRect(x: 0.484, y: 0.798, width: 0.124, height: 0.044)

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
            "// Calibrated GBDMG01Layout (0.0...1.0 normalized coordinates)",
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

public enum GBDMGScreenMode: Int, CaseIterable, Sendable {
    case nowPlaying = 0
    case queue = 1
    case lyrics = 2

    var next: GBDMGScreenMode {
        GBDMGScreenMode(rawValue: (rawValue + 1) % Self.allCases.count) ?? .nowPlaying
    }

    var title: String {
        switch self {
        case .nowPlaying: return "点阵封面"
        case .queue: return "专辑队列"
        case .lyrics: return "滚动歌词"
        }
    }
}

/// Authentic 1989 DMG-01 4-Shade Spinach-Green Dot-Matrix LCD Palette.
private enum GBDMGPalette {
    static let bg   = Color(hex: "#9bbc0f") // Shade 0 · Lightest LCD background
    static let mid1 = Color(hex: "#8bac0f") // Shade 1 · Soft olive halftone
    static let mid2 = Color(hex: "#306230") // Shade 2 · Dark olive midtone
    static let ink  = Color(hex: "#0f380f") // Shade 3 · Deepest forest dot-matrix ink

    static let magentaAccent = Color(hex: "#c92263") // Iconic DMG-01 A/B burgundy-magenta
}

// ============================================================================
// 1. Full-Window 1989 Game Boy DMG-01 Brick View (Desk Stage + Collector Rack)
// ============================================================================

public struct GBDMG01View: View {
    @ObservedObject var store: TapeAmpStore

    public static let plateAssetName = "skin_gb_dmg01_shell"

    private enum CollectorTab: Int, CaseIterable {
        case cartridges = 0
        case queue = 1
        case lyrics = 2
        case comments = 3
    }

    @State private var layout = GBDMG01Layout()
    @State private var plateImage: NSImage?
    @State private var plateSourceLabel: String = "占位底图"
    @State private var screenMode: GBDMGScreenMode = .nowPlaying
    @State private var isVolumeOSDVisible: Bool = false
    @State private var volumeOSDTask: Task<Void, Never>?
    @State private var isBootSplashVisible: Bool = false
    @State private var cartridgeOffsetRatio: CGFloat = 0.0
    @State private var cartridgeOpacity: Double = 1.0
    @State private var lastAlbumKey: String = ""
    @State private var lastSwapTimestamp: CFAbsoluteTime = 0
    @State private var swapTask: Task<Void, Never>?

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
            // LEFT: 1989 DMG-01 Studio Desk Stage
            VStack(spacing: 8) {
                topDeskToolbar

                Spacer(minLength: 4)

                // Core 3-Layer Sandwich Hardware Plate (Scales cleanly to any window size!)
                GBDMG01SandwichPlate(
                    store: store,
                    plateImage: plateImage,
                    layout: $layout,
                    screenMode: $screenMode,
                    isVolumeOSDVisible: isVolumeOSDVisible,
                    isBootSplashVisible: isBootSplashVisible,
                    cartridgeOffsetRatio: cartridgeOffsetRatio,
                    cartridgeOpacity: cartridgeOpacity,
                    albumTracksFallback: loadedAlbumTracks,
                    isCalibrationMode: isCalibrationMode,
                    selectedCalibrationID: $selectedCalibrationID,
                    cursorNormalized: $cursorNormalized,
                    onAdjustVolume: { delta in adjustVolume(delta) },
                    onPreviousTrack: { playPreviousInCurrentAlbum() },
                    onNextTrack: { playNextInCurrentAlbum() },
                    onToggleEQ: { store.showAudioSettingsSheet = true },
                    onToggleDesktopLyrics: { store.showDesktopLyrics.toggle() }
                )
                .padding(.top, 24)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isCalibrationMode {
                    calibrationInspectorBar
                        .padding(.horizontal, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                Spacer(minLength: 4)

                bottomDeskFooter
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.118, green: 0.123, blue: 0.138),
                        Color(red: 0.078, green: 0.082, blue: 0.094)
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
                    .frame(width: 368)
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
            volumeOSDTask = nil
            swapTask?.cancel()
            swapTask = nil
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
            if store.activeSkin == .gbDMG01 {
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

    // MARK: - Quiet Desk Toolbar (3-Gen Switcher + Library ⌘L + Calibrate + Rack + Skin)

    private var topDeskToolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Spacer().frame(width: 70) // macOS traffic lights breathing room

                HStack(spacing: 5) {
                    Circle()
                        .fill(GBDMGPalette.bg)
                        .frame(width: 7, height: 7)
                    Text("1989 DMG-01")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(.white.opacity(0.88))
                    Text("(\(plateSourceLabel))")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.white.opacity(0.46))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                // Independent Library Manager Window toggle (⌘L)
                Button(action: { store.onToggleLibraryWindow?() }) {
                    HStack(spacing: 4) {
                        Text("🗂")
                            .font(.system(size: 10.5))
                        Text("曲库")
                            .font(.system(size: 11, weight: .semibold))
                        Text("⌘L")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(store.isLibraryWindowVisible ? GBDMGPalette.bg.opacity(0.24) : Color.white.opacity(0.08))
                    .foregroundColor(store.isLibraryWindowVisible ? GBDMGPalette.bg : .white.opacity(0.86))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(store.isLibraryWindowVisible ? GBDMGPalette.bg.opacity(0.6) : Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("打开 / 收起独立曲库窗口 (⌘L)")

                // Interactive Calibration Mode toggle (⌥⌘D)
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isCalibrationMode.toggle()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isCalibrationMode ? "退出校准" : "校准")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(isCalibrationMode ? Color(hex: "#22c55e").opacity(0.24) : Color.white.opacity(0.08))
                    .foregroundColor(isCalibrationMode ? Color(hex: "#86efac") : .white.opacity(0.84))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(isCalibrationMode ? Color(hex: "#22c55e").opacity(0.7) : Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("开启/关闭归一化坐标校准 Debug 模式 (⌥⌘D)")

                // Right Cartridge Rack collapse toggle (◫)
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showCollectorPane.toggle()
                    }
                }) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 12.5))
                        .foregroundColor(showCollectorPane ? GBDMGPalette.bg : .white.opacity(0.65))
                        .frame(width: 27, height: 25)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("收起 / 展开右侧卡带收藏架")

                // Skin Switcher Popover (⌘⇧T)
                Button(action: { store.showSkinPopover.toggle() }) {
                    Image(systemName: "paintpalette")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.86))
                        .frame(width: 27, height: 25)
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
            .padding(.horizontal, 14)
            .padding(.top, 12)

            // Sleek 3-Generation Game Boy Quick Switcher Pill
            HStack(spacing: 3) {
                generationPillButton("DMG-01 砖头灰", skin: .gbDMG01, swatch: Color(hex: "#9bbc0f"))
                generationPillButton("Pocket 绿薄机", skin: .gbPocketGreen, swatch: Color(hex: "#2ec27e"))
                generationPillButton("Color 浅紫彩透", skin: .gbcAtomicPurple, swatch: Color(hex: "#c4b5fd"))
            }
            .padding(3)
            .background(Color.white.opacity(0.06))
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.11), lineWidth: 0.8)
            )
            .clipShape(Capsule())
        }
    }

    private func generationPillButton(_ title: String, skin: SkinKind, swatch: Color) -> some View {
        let isActive = store.activeSkin == skin
        return Button(action: {
            if store.activeSkin != skin {
                store.activeSkin = skin
            }
        }) {
            HStack(spacing: 5) {
                Circle()
                    .fill(swatch)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 10.5, weight: isActive ? .bold : .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundColor(isActive ? Color(hex: "#0f172a") : .white.opacity(0.76))
            .background(isActive ? swatch : Color.clear)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Quiet Desk Footer

    private var bottomDeskFooter: some View {
        HStack(spacing: 12) {
            if let track = store.currentTrack {
                Button(action: { store.toggleFavorite(for: track) }) {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 13))
                        .foregroundColor(track.isFavorite ? GBDMGPalette.magentaAccent : .white.opacity(0.65))
                }
                .buttonStyle(.plain)
                .help("红心收藏")
            }

            Button(action: { store.isShuffled.toggle() }) {
                Image(systemName: "shuffle")
                    .font(.system(size: 12))
                    .foregroundColor(store.isShuffled ? GBDMGPalette.bg : .white.opacity(0.58))
            }
            .buttonStyle(.plain)
            .help("随机播放")

            Button(action: { store.cycleRepeatMode() }) {
                Image(systemName: store.repeatMode.icon)
                    .font(.system(size: 12))
                    .foregroundColor(store.repeatMode == .off ? .white.opacity(0.58) : GBDMGPalette.bg)
            }
            .buttonStyle(.plain)
            .help("循环模式：\(store.repeatMode.rawValue)")

            Spacer(minLength: 4)

            Text("悬停掌机按键查看功能 · 方向键切歌/调音 · A 播停 · B 切屏 · START 开 EQ · SELECT 开桌面歌词")
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(1)

            Spacer(minLength: 4)

            Button("迷你掌机") { store.onToggleMiniPlayer?() }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.84))
                .buttonStyle(.plain)

            Text("·").foregroundColor(.white.opacity(0.3))

            Button("切回现代皮肤") { store.activeSkin = .liquidDark }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.84))
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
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
                .tint(GBDMGPalette.magentaAccent)
                .controlSize(.small)

                Button("重载底图") {
                    reloadPlate(force: true)
                    store.showTemporaryBanner("已重新检测底图资源：\(plateSourceLabel)")
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("重置默认") {
                    layout = GBDMG01Layout()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("复制 Swift 坐标") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(layout.exportSwiftCode(), forType: .string)
                    store.showTemporaryBanner("已复制归一化坐标代码，可直接粘贴回 GBDMG01Layout")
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
            skin: .gbDMG01,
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
        .background(Color(red: 0.072, green: 0.075, blue: 0.086).opacity(0.95))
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
        .foregroundColor(active ? Color(hex: "#0f380f") : .white.opacity(0.62))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(active ? GBDMGPalette.bg : Color.clear)
        .cornerRadius(7)
        .buttonStyle(.plain)
    }

    private var cartridgeRackContent: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                TextField("搜索 1989 灰卡带、艺术家…", text: $rackSearchQuery)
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
                                // Iconic 1989 Game Boy gray cartridge molded top grip grooves
                                HStack(spacing: 3) {
                                    ForEach(0..<8, id: \.self) { _ in
                                        Capsule()
                                            .fill(isCurrent ? GBDMGPalette.bg.opacity(0.55) : Color.white.opacity(0.18))
                                            .frame(height: 2.5)
                                    }
                                }
                                .padding(.horizontal, 4)

                                HStack(spacing: 8) {
                                    AsyncArtworkView(
                                        artworkKey: album.sampleArtworkKey,
                                        localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                                        size: 40,
                                        cornerRadius: 4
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
                                            .foregroundColor(GBDMGPalette.bg.opacity(0.88))
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(8)
                            .background(isCurrent ? GBDMGPalette.mid2.opacity(0.45) : Color.white.opacity(0.055))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(isCurrent ? GBDMGPalette.bg.opacity(0.82) : Color.white.opacity(0.10), lineWidth: isCurrent ? 1.4 : 0.8)
                            )
                            .cornerRadius(8)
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
                Button("") { playPreviousInCurrentAlbum() }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { playNextInCurrentAlbum() }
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
            plateSourceLabel = "占位底图 · ⌥⌘D 导入"
        }
    }

    private func adjustVolume(_ delta: Float) {
        store.stepVolume(delta)
        isVolumeOSDVisible = true
        volumeOSDTask?.cancel()
        volumeOSDTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            isVolumeOSDVisible = false
        }
    }

    /// Steps to previous track within the current album without ejecting or swapping the cartridge.
    private func playPreviousInCurrentAlbum() {
        if let cur = store.currentTrack,
           loadedAlbumTracks.count > 1,
           let idx = loadedAlbumTracks.firstIndex(where: { $0.id == cur.id }) {
            let queueMatchesAlbum = !store.playQueue.isEmpty && store.playQueue.allSatisfy { $0.album == cur.album }
            if queueMatchesAlbum {
                store.playPreviousTrack()
            } else if store.clock.currentTime > 4.0 {
                store.seek(to: 0)
            } else {
                let prevIdx = (idx - 1 + loadedAlbumTracks.count) % loadedAlbumTracks.count
                store.playTrack(loadedAlbumTracks[prevIdx], inQueue: loadedAlbumTracks, triggerTapeSwap: false)
            }
        } else {
            store.playPreviousTrack()
        }
    }

    /// Steps to next track within the current album without ejecting or swapping the cartridge.
    private func playNextInCurrentAlbum() {
        if let cur = store.currentTrack,
           loadedAlbumTracks.count > 1,
           let idx = loadedAlbumTracks.firstIndex(where: { $0.id == cur.id }) {
            let queueMatchesAlbum = !store.playQueue.isEmpty && store.playQueue.allSatisfy { $0.album == cur.album }
            if queueMatchesAlbum {
                store.playNextTrack()
            } else {
                let nextIdx = (idx + 1) % loadedAlbumTracks.count
                store.playTrack(loadedAlbumTracks[nextIdx], inQueue: loadedAlbumTracks, triggerTapeSwap: false)
            }
        } else {
            store.playNextTrack()
        }
    }

    /// Vertical top cartridge swap + authentic 1989 TAPEAMP® drop-down boot splash (ONLY on album switch!).
    private func triggerCartridgeSwapAnimation() {
        let now = CFAbsoluteTimeGetCurrent()
        // Coalesce simultaneous album-change & hardwareSwapTrigger signals from playAlbum()
        guard now - lastSwapTimestamp > 0.16 else { return }
        lastSwapTimestamp = now

        swapTask?.cancel()
        swapTask = Task { @MainActor in
            withAnimation(.easeIn(duration: 0.20)) {
                cartridgeOffsetRatio = -0.82
                cartridgeOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 230_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) {
                cartridgeOffsetRatio = 0.0
                cartridgeOpacity = 1.0
            }
            withAnimation(.easeOut(duration: 0.28)) {
                isBootSplashVisible = true
            }
            try? await Task.sleep(nanoseconds: 780_000_000)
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

public struct GBDMG01SandwichPlate: View {
    @ObservedObject var store: TapeAmpStore
    public let plateImage: NSImage?
    @Binding public var layout: GBDMG01Layout
    @Binding public var screenMode: GBDMGScreenMode
    public let isVolumeOSDVisible: Bool
    public let isBootSplashVisible: Bool
    public let cartridgeOffsetRatio: CGFloat
    public let cartridgeOpacity: Double
    public var albumTracksFallback: [TrackRecord] = []
    public let isCalibrationMode: Bool
    @Binding public var selectedCalibrationID: String?
    @Binding public var cursorNormalized: CGPoint?
    public var isMiniMode: Bool = false
    public let onAdjustVolume: (Float) -> Void
    public let onPreviousTrack: () -> Void
    public let onNextTrack: () -> Void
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
                        // LAYER 0 (zIndex -1): Protruding Classic 1989 Gray Cartridge
                        // ====================================================
                        GBDMGTopCartridgeView(
                            artwork: store.currentArtworkImage,
                            albumTitle: store.currentTrack?.album ?? "TAPEAMP DMG-01"
                        )
                        .frame(width: cartFrame.width, height: cartFrame.height)
                        .position(
                            x: cartFrame.midX,
                            y: cartFrame.midY + cartFrame.height * cartridgeOffsetRatio
                        )
                        .opacity(cartridgeOpacity)
                        .zIndex(-1)

                        // ====================================================
                        // LAYER 1 (Bottom · 0 Hz): Static High-Res DMG-01 Shell Plate
                        // ====================================================
                        Group {
                            if let img = plateImage {
                                Image(nsImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: plateSize.width, height: plateSize.height)
                            } else {
                                GBDMG01FallbackPlateView()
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
                        // 2A) Isolated 4-Shade Spinach-Green Dot-Matrix LCD (ONLY this leaf observes PlaybackClockStore!)
                        GBDMGLiveLCDDisplay(
                            store: store,
                            clock: store.clock,
                            screenMode: screenMode,
                            isVolumeOSDVisible: isVolumeOSDVisible,
                            isBootSplashVisible: isBootSplashVisible,
                            albumTracksFallback: albumTracksFallback,
                            isCompact: isMiniMode
                        )
                        .frame(width: screenFrame.width, height: screenFrame.height)
                        .clipShape(RoundedRectangle(cornerRadius: max(1.5, plateSize.width * 0.006)))
                        .position(screenFrame.centerPoint)
                        .zIndex(1)

                        // 2B) Glowing Red BATTERY LED at Normalized Center
                        GBDMGPowerLEDIndicator(
                            isPoweredOn: store.playbackState == .playing || store.currentTrack != nil,
                            isPlaying: store.playbackState == .playing,
                            diameter: ledDiameter
                        )
                        .position(ledPoint)
                        .allowsHitTesting(false)
                        .zIndex(2)

                        // ====================================================
                        // LAYER 3 (Top): Dot-Matrix Glass Fusion + 8 Invisible Hotspots
                        // ====================================================
                        // 3A) Static LCD Dot-Matrix Grid + Glass Reflection + Recessed Inset Shadow
                        GBDMGScreenGlassFusionLayer()
                            .frame(width: screenFrame.width, height: screenFrame.height)
                            .clipShape(RoundedRectangle(cornerRadius: max(1.5, plateSize.width * 0.006)))
                            .position(screenFrame.centerPoint)
                            .allowsHitTesting(false)
                            .zIndex(3)

                        // 3B) 8 Invisible Tactile Button Hotspots (Zero labels on shell; Hover bubble + 1pt press!)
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
// ============================================================================

private struct GBDMGLiveLCDDisplay: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let screenMode: GBDMGScreenMode
    let isVolumeOSDVisible: Bool
    let isBootSplashVisible: Bool
    let albumTracksFallback: [TrackRecord]
    let isCompact: Bool

    @State private var cachedDitherCover: NSImage?
    @State private var cachedCoverKey: String = ""

    private var artworkTaskKey: String {
        let tid = store.currentTrack?.id ?? ""
        let imgID = store.currentArtworkImage.map { ObjectIdentifier($0).hashValue } ?? 0
        return "\(tid)-\(imgID)"
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let s = max(0.55, w / 205.0) // proportional dot-matrix scale factor
            let headerH = max(13, 18 * s)

            ZStack {
                // Authentic 1989 DMG-01 Spinach-Green Reflective STN LCD Canvas
                GBDMGPalette.bg

                VStack(spacing: 0) {
                    // Inverted Deep-Forest Dot-Matrix Status Header Bar
                    HStack(spacing: 4 * s) {
                        HStack(spacing: 2.5 * s) {
                            Text(store.playbackState == .playing ? "▶" : (store.playbackState == .paused ? "❚❚" : "■"))
                            Text(store.playbackState == .playing ? "PLAY" : (store.playbackState == .paused ? "PAUSE" : "STOP"))
                        }
                        .foregroundColor(GBDMGPalette.bg)

                        Spacer(minLength: 2)

                        HStack(spacing: 3 * s) {
                            if store.currentTrack?.isFavorite == true {
                                Text("♥")
                                    .foregroundColor(GBDMGPalette.bg)
                            }
                            Text("VOL \(Int((store.volume * 100).rounded()))%")
                                .foregroundColor(GBDMGPalette.bg)
                        }
                    }
                    .font(.system(size: max(7, 8.6 * s), weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 6 * s)
                    .frame(height: headerH)
                    .background(GBDMGPalette.ink)

                    // Active LCD Mode Body (Now Playing / Album Queue / Full Lyrics)
                    switch screenMode {
                    case .nowPlaying:
                        nowPlayingBody(scale: s, width: w, height: max(40, h - headerH))
                    case .queue:
                        queueBody(scale: s)
                    case .lyrics:
                        lyricsBody(scale: s)
                    }
                }

                // 1.5s Crisp Pixel Volume OSD Banner (visible in all screen modes!)
                if isVolumeOSDVisible && !isBootSplashVisible {
                    let pct = Int((store.volume * 100).rounded())
                    let filled = max(0, min(10, Int((store.volume * 10).rounded())))
                    VStack {
                        Spacer()
                        HStack(spacing: 5 * s) {
                            Text("VOL")
                            Text(String(repeating: "█", count: filled) + String(repeating: "░", count: 10 - filled))
                            Text(String(format: "%3d%%", pct))
                        }
                        .font(.system(size: max(7, 8.5 * s), weight: .black, design: .monospaced))
                        .foregroundColor(GBDMGPalette.bg)
                        .padding(.horizontal, 7 * s)
                        .padding(.vertical, 3.5 * s)
                        .background(GBDMGPalette.ink)
                        .overlay(
                            Rectangle()
                                .stroke(GBDMGPalette.mid1, lineWidth: 1)
                        )
                        .padding(.bottom, 6 * s)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Authentic 1989 DMG-01 Cartridge-Insert Drop-Down Boot Splash
                if isBootSplashVisible {
                    ZStack {
                        GBDMGPalette.bg
                        VStack(spacing: 4.5 * s) {
                            Text("TAPEAMP®")
                                .font(.system(size: max(12, 17 * s), weight: .black, design: .monospaced))
                                .tracking(1.0 * s)
                                .foregroundColor(GBDMGPalette.ink)
                                .padding(.horizontal, 8 * s)
                                .padding(.vertical, 3 * s)
                                .overlay(
                                    Rectangle()
                                        .stroke(GBDMGPalette.ink, lineWidth: max(1.5, 2.0 * s))
                                )

                            Text("DOT MATRIX HI-FI · 1989")
                                .font(.system(size: max(6.5, 8.0 * s), weight: .heavy, design: .monospaced))
                                .foregroundColor(GBDMGPalette.mid2)
                        }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .task(id: artworkTaskKey) {
            let key = artworkTaskKey
            guard let src = store.currentArtworkImage,
                  let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                cachedDitherCover = nil
                cachedCoverKey = key
                return
            }
            if cachedCoverKey == key, cachedDitherCover != nil { return }
            if let hit = GBDMGBayerDitherFilter.cachedImage(forKey: key) {
                cachedDitherCover = hit
                cachedCoverKey = key
                return
            }
            let ditheredCG = await Task.detached(priority: .userInitiated) {
                GBDMGBayerDitherFilter.render4ShadeBayerCover(from: cg, pixelSize: 88)
            }.value
            guard !Task.isCancelled else { return }
            if let outCG = ditheredCG {
                let nsImg = NSImage(cgImage: outCG, size: NSSize(width: 88, height: 88))
                GBDMGBayerDitherFilter.storeCachedImage(nsImg, forKey: key)
                cachedDitherCover = nsImg
            } else {
                cachedDitherCover = nil
            }
            cachedCoverKey = key
        }
    }

    private func nowPlayingBody(scale s: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let coverSide = max(38, min(height * 0.50, width * 0.37))
        let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
        let lyricMain = store.currentLyricLineText ?? (store.currentTrack?.album ?? "INSERT GAME PAK TO PLAY")
        let nextLyric: String = {
            if let idx = clock.activeLyricIndex, idx + 1 < store.parsedLyrics.lines.count {
                return store.parsedLyrics.lines[idx + 1].text
            }
            return store.currentTrack?.specBadge ?? "4-SHADE DOT MATRIX READY"
        }()

        return VStack(spacing: 4.5 * s) {
            HStack(spacing: 7 * s) {
                // 4-Shade Bayer Ordered-Dithered 88×88 Olive-Green Album Cover
                ZStack {
                    GBDMGPalette.mid1
                    if let dithered = cachedDitherCover {
                        Image(nsImage: dithered)
                            .resizable()
                            .interpolation(.none)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        VStack(spacing: 2 * s) {
                            Image(systemName: "opticaldisc")
                                .font(.system(size: 17 * s, weight: .bold))
                                .foregroundColor(GBDMGPalette.ink)
                            Text("DMG-01")
                                .font(.system(size: max(6, 7 * s), weight: .black, design: .monospaced))
                                .foregroundColor(GBDMGPalette.mid2)
                        }
                    }
                }
                .frame(width: coverSide, height: coverSide)
                .clipped()
                .overlay(
                    Rectangle()
                        .stroke(GBDMGPalette.ink, lineWidth: max(1.4, 2.0 * s))
                )

                // Track Metadata + Real-Time 8-Bar Olive-Green Pixel Spectrum
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(store.currentTrack?.title ?? "TAPEAMP DMG-01")
                        .font(.system(size: max(8.5, 11.0 * s), weight: .black, design: .monospaced))
                        .foregroundColor(GBDMGPalette.ink)
                        .lineLimit(1)

                    Text(store.currentTrack?.artist ?? "点击右侧灰卡带开始播放")
                        .font(.system(size: max(7, 8.8 * s), weight: .bold, design: .monospaced))
                        .foregroundColor(GBDMGPalette.mid2)
                        .lineLimit(1)

                    Text(store.currentTrack?.specBadge ?? "16bit/44.1k PCM")
                        .font(.system(size: max(6.5, 7.6 * s), weight: .heavy, design: .monospaced))
                        .foregroundColor(GBDMGPalette.ink)
                        .padding(.horizontal, 3.5 * s)
                        .padding(.vertical, 1 * s)
                        .background(GBDMGPalette.mid1)
                        .lineLimit(1)

                    // Real-time 8-bar olive-green pixel spectrum (strictly 0 Hz when paused/occluded!)
                    GBDMGSpectrumBarsCanvas(
                        bands: store.shouldAnimateVisuals ? clock.meterSnapshot.spectrumBands : [],
                        isPlaying: store.shouldAnimateVisuals
                    )
                    .frame(height: max(14, 20 * s))
                    .padding(.top, 1.5 * s)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Two-Line Olive-Green Dot-Matrix Lyric Ticker
            VStack(alignment: .leading, spacing: 1.5 * s) {
                Text("♪ \(lyricMain)")
                    .font(.system(size: max(7, 8.6 * s), weight: .black, design: .monospaced))
                    .foregroundColor(GBDMGPalette.ink)
                    .lineLimit(1)
                Text(nextLyric)
                    .font(.system(size: max(6.5, 7.6 * s), weight: .bold, design: .monospaced))
                    .foregroundColor(GBDMGPalette.mid2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5 * s)
            .padding(.vertical, 3 * s)
            .background(GBDMGPalette.mid1)
            .overlay(Rectangle().stroke(GBDMGPalette.mid2, lineWidth: 1.0))

            // Interactive Clickable Dot-Matrix Progress Bar
            HStack(spacing: 4 * s) {
                Text(formatDMGClock(clock.currentTime))
                GeometryReader { barGeo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(GBDMGPalette.mid1)
                        Rectangle()
                            .fill(GBDMGPalette.ink)
                            .frame(width: barGeo.size.width * frac)
                    }
                    .overlay(Rectangle().stroke(GBDMGPalette.ink, lineWidth: 1.3))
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
                Text(formatDMGClock(clock.duration))
            }
            .font(.system(size: max(6.5, 7.8 * s), weight: .heavy, design: .monospaced))
            .foregroundColor(GBDMGPalette.ink)
        }
        .padding(.horizontal, 6 * s)
        .padding(.vertical, 5 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func queueBody(scale s: CGFloat) -> some View {
        let items: [TrackRecord] = {
            if !store.playQueue.isEmpty { return store.playQueue }
            if !albumTracksFallback.isEmpty { return albumTracksFallback }
            return Array(store.tracks.prefix(15))
        }()
        return VStack(alignment: .leading, spacing: 3 * s) {
            HStack {
                Text("ALBUM QUEUE")
                Spacer()
                Text("\(items.count) TRK · [B]")
            }
            .font(.system(size: max(7, 8.3 * s), weight: .black, design: .monospaced))
            .foregroundColor(GBDMGPalette.ink)
            .padding(.bottom, 2 * s)
            .overlay(alignment: .bottom) {
                Rectangle().fill(GBDMGPalette.ink).frame(height: 1.4)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2 * s) {
                    ForEach(Array(items.prefix(24).enumerated()), id: \.element.id) { idx, track in
                        let isCur = track.id == store.currentTrack?.id
                        Button(action: {
                            store.playTrack(track, inQueue: items, triggerTapeSwap: false)
                        }) {
                            HStack(spacing: 4 * s) {
                                Text(isCur ? "▶" : String(format: "%02d", idx + 1))
                                    .foregroundColor(isCur ? GBDMGPalette.bg : GBDMGPalette.mid2)
                                Text(track.title)
                                    .foregroundColor(isCur ? GBDMGPalette.bg : GBDMGPalette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: max(7.2, 8.8 * s), weight: isCur ? .black : .bold, design: .monospaced))
                            .padding(.horizontal, 4 * s)
                            .padding(.vertical, 2 * s)
                            .background(isCur ? GBDMGPalette.ink : Color.clear)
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
                Text("DOT MATRIX LYRICS")
                Spacer()
                Text("[B:切屏]")
            }
            .font(.system(size: max(7, 8.3 * s), weight: .black, design: .monospaced))
            .foregroundColor(GBDMGPalette.ink)
            .padding(.bottom, 2 * s)
            .overlay(alignment: .bottom) {
                Rectangle().fill(GBDMGPalette.ink).frame(height: 1.4)
            }

            if lines.isEmpty {
                Spacer()
                Text("当前曲目暂无同步歌词")
                    .font(.system(size: max(7.5, 9.2 * s), weight: .heavy, design: .monospaced))
                    .foregroundColor(GBDMGPalette.mid2)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                let start = max(0, activeIdx - 1)
                let end = min(lines.count - 1, start + 5)
                VStack(alignment: .leading, spacing: 3.5 * s) {
                    ForEach(start...end, id: \.self) { i in
                        let isAct = i == activeIdx
                        Text(lines[i].text)
                            .font(.system(size: max(7.2, (isAct ? 9.8 : 8.4) * s), weight: isAct ? .black : .bold, design: .monospaced))
                            .foregroundColor(isAct ? GBDMGPalette.bg : (abs(i - activeIdx) == 1 ? GBDMGPalette.ink : GBDMGPalette.mid2))
                            .padding(.horizontal, 4 * s)
                            .padding(.vertical, 2 * s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isAct ? GBDMGPalette.ink : Color.clear)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(6 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func formatDMGClock(_ sec: Double) -> String {
        let total = max(0, Int(sec.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// 8-Bar Olive-Green Stepped Pixel Spectrum (strictly 0 Hz idle baseline when not animating).
private struct GBDMGSpectrumBarsCanvas: View {
    let bands: [Float]
    let isPlaying: Bool

    var body: some View {
        Canvas { ctx, size in
            let count = 8
            let gap: CGFloat = 2.0
            let stepH: CGFloat = 3.0
            let barW = max(2, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let totalRows = max(2, Int(size.height / stepH))

            for i in 0..<count {
                let level: CGFloat
                if isPlaying && !bands.isEmpty {
                    let srcIdx = min(bands.count - 1, (i * bands.count) / count)
                    level = CGFloat(max(0.14, min(1.0, bands[srcIdx] * 1.18)))
                } else {
                    level = 0.16
                }

                let activeRows = max(1, min(totalRows, Int((CGFloat(totalRows) * level).rounded())))
                let x = CGFloat(i) * (barW + gap)

                for row in 0..<totalRows {
                    let y = size.height - CGFloat(row + 1) * stepH
                    let block = CGRect(x: x, y: y + 0.6, width: barW, height: stepH - 1.0)
                    if row < activeRows {
                        // Top segment uses mid2 olive, solid body uses deepest forest ink
                        let col = (row == activeRows - 1 && activeRows > 2) ? GBDMGPalette.mid2 : GBDMGPalette.ink
                        ctx.fill(Path(block), with: .color(col))
                    } else {
                        // Faint passive LCD unlit pixel grid ghost
                        ctx.fill(Path(block), with: .color(GBDMGPalette.mid1.opacity(0.75)))
                    }
                }
            }
        }
    }
}

private struct GBDMGPowerLEDIndicator: View {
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
                                Color(hex: "#ff3b30").opacity(isPlaying ? 0.96 : 0.68),
                                Color(hex: "#dc2626").opacity(isPlaying ? 0.45 : 0.20),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: diameter * 1.75
                        )
                    )
                    .frame(width: diameter * 3.5, height: diameter * 3.5)
            }
            Circle()
                .fill(isPoweredOn ? Color(hex: "#ff3b30") : Color(hex: "#3d1212"))
                .overlay(
                    Circle()
                        .fill(Color.white.opacity(isPoweredOn ? 0.72 : 0.14))
                        .frame(width: diameter * 0.34, height: diameter * 0.34)
                        .offset(x: -diameter * 0.16, y: -diameter * 0.16)
                )
                .frame(width: diameter, height: diameter)
        }
    }
}

// ============================================================================
// 4. Layer 3 Glass Fusion (DMG-01 Dot-Matrix Pixel Grid + Inset Shadow + Glare)
// ============================================================================

private struct GBDMGScreenGlassFusionLayer: View {
    var body: some View {
        ZStack {
            // Authentic 1989 160×144 passive STN dot-matrix subpixel grid
            Canvas { ctx, size in
                let step: CGFloat = 3.0
                for y in stride(from: 0.0, to: size.height, by: step) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(GBDMGPalette.ink.opacity(0.085)), lineWidth: 0.65)
                }
                for x in stride(from: 0.0, to: size.width, by: step) {
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(line, with: .color(GBDMGPalette.ink.opacity(0.065)), lineWidth: 0.55)
                }
            }

            // Soft diagonal acrylic screen lens reflection
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.14), location: 0.0),
                    .init(color: Color.white.opacity(0.03), location: 0.26),
                    .init(color: Color.clear, location: 0.45),
                    .init(color: Color.white.opacity(0.05), location: 0.78),
                    .init(color: Color.clear, location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Signature DMG-01 deep recessed bezel cast shadow along top & left rim
            Rectangle()
                .strokeBorder(Color(hex: "#0f380f").opacity(0.45), lineWidth: 2.2)
                .shadow(color: .black.opacity(0.68), radius: 3.5, x: 1.5, y: 2.5)
        }
    }
}

// ============================================================================
// 5. Layer 0 Protruding Classic 1989 Gray Game Pak Cartridge (zIndex -1)
// ============================================================================

private struct GBDMGTopCartridgeView: View {
    let artwork: NSImage?
    let albumTitle: String

    var body: some View {
        ZStack {
            // Classic matte cool-gray 1989 DMG-01 cartridge shell
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#b5b4ac"), Color(hex: "#9b9a92"), Color(hex: "#84837b")],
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
                        .font(.system(size: 8.8, weight: .black, design: .monospaced))
                        .foregroundColor(GBDMGPalette.bg)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .frame(maxWidth: .infinity)
                .background(Color(hex: "#1c241b"))
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5)
                        .stroke(Color(hex: "#4b4e48"), lineWidth: 0.8)
                )
                .cornerRadius(3.5)
                cartridgeGrip
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 9)
        }
        .shadow(color: .black.opacity(0.38), radius: 8, y: -2)
    }

    private var cartridgeGrip: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<4, id: \.self) { _ in
                Capsule().fill(Color.black.opacity(0.28)).frame(width: 14, height: 2)
            }
        }
    }
}

// ============================================================================
// 6. Lightweight Cached Fallback Plate (Used ONLY when HD PNG isn't provided yet)
// ============================================================================

private struct GBDMG01FallbackPlateView: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Iconic 1989 DMG-01 warm-gray brick shell with sweeping bottom-right chamfer
                UnevenRoundedRectangle(
                    topLeadingRadius: w * 0.036,
                    bottomLeadingRadius: w * 0.036,
                    bottomTrailingRadius: w * 0.19,
                    topTrailingRadius: w * 0.036,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#dcdad1"), Color(hex: "#cbc9bf"), Color(hex: "#b9b7ac")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

                // Top molded seam grooves & bottom-right 6-slot diagonal speaker grille
                Canvas { ctx, size in
                    // Horizontal top groove
                    var hGroove = Path()
                    hGroove.move(to: CGPoint(x: 0, y: size.height * 0.048))
                    hGroove.addLine(to: CGPoint(x: size.width, y: size.height * 0.048))
                    ctx.stroke(hGroove, with: .color(Color.black.opacity(0.16)), lineWidth: 2)

                    // Left & right top vertical grooves
                    for xFrac: CGFloat in [0.082, 0.918] {
                        var vGroove = Path()
                        vGroove.move(to: CGPoint(x: size.width * xFrac, y: 0))
                        vGroove.addLine(to: CGPoint(x: size.width * xFrac, y: size.height * 0.048))
                        ctx.stroke(vGroove, with: .color(Color.black.opacity(0.16)), lineWidth: 2)
                    }

                    // 6 Diagonal speaker vents in bottom-right corner
                    let baseX = size.width * 0.68
                    let baseY = size.height * 0.87
                    for i in 0..<6 {
                        let ox = CGFloat(i) * size.width * 0.042
                        let oy = CGFloat(i) * size.height * 0.012
                        var slot = Path()
                        slot.move(to: CGPoint(x: baseX + ox, y: baseY + oy))
                        slot.addLine(to: CGPoint(x: baseX + ox + size.width * 0.045, y: baseY + oy - size.height * 0.055))
                        ctx.stroke(slot, with: .color(Color.black.opacity(0.32)), style: StrokeStyle(lineWidth: max(2.2, size.width * 0.011), lineCap: .round))
                    }
                }

                // Classic Slate-Gray Screen Lens Bezel with bottom-right chamfer
                UnevenRoundedRectangle(
                    topLeadingRadius: w * 0.025,
                    bottomLeadingRadius: w * 0.025,
                    bottomTrailingRadius: w * 0.11,
                    topTrailingRadius: w * 0.025,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#70747e"), Color(hex: "#585c66")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.84, height: h * 0.405)
                .position(x: w * 0.50, y: h * 0.278)

                // Iconic Magenta & Navy Bezel Top Stripes + DOT MATRIX caption
                VStack(spacing: 2.5) {
                    Rectangle().fill(Color(hex: "#8b2458")).frame(width: w * 0.76, height: 2.2)
                    Rectangle().fill(Color(hex: "#26366d")).frame(width: w * 0.76, height: 2.2)
                }
                .position(x: w * 0.50, y: h * 0.102)

                Text("DOT MATRIX WITH STEREO SOUND")
                    .font(.system(size: max(5.5, w * 0.021), weight: .bold, design: .rounded))
                    .foregroundColor(Color.white.opacity(0.74))
                    .padding(.horizontal, 6)
                    .background(Color(hex: "#676b75"))
                    .position(x: w * 0.52, y: h * 0.102)

                // Recessed LCD Opening aligned to GBDMG01Layout.screenRect
                Rectangle()
                    .fill(GBDMGPalette.bg)
                    .frame(width: w * 0.546, height: h * 0.296)
                    .position(x: w * 0.501, y: h * 0.280)

                // Classic Navy Embossed Brand Stamp beneath bezel
                Text("TAPE BOY™")
                    .font(.system(size: max(9, w * 0.044), weight: .black, design: .rounded))
                    .italic()
                    .foregroundColor(Color(hex: "#253470").opacity(0.85))
                    .position(x: w * 0.30, y: h * 0.522)

                // Matte Dark-Charcoal Cross D-Pad aligned to GBDMG01Layout
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: "#23252a"))
                        .frame(width: w * 0.088, height: h * 0.154)
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: "#23252a"))
                        .frame(width: w * 0.252, height: h * 0.054)
                    Circle().fill(Color.black.opacity(0.45)).frame(width: w * 0.052, height: w * 0.052)
                }
                .position(x: w * 0.216, y: h * 0.683)

                // Signature Burgundy-Magenta B & A Round Buttons aligned to GBDMG01Layout
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#b52562"), Color(hex: "#821844")],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: w * 0.12
                        )
                    )
                    .frame(width: w * 0.128, height: w * 0.128)
                    .position(x: w * 0.702, y: h * 0.696)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#b52562"), Color(hex: "#821844")],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: w * 0.12
                        )
                    )
                    .frame(width: w * 0.128, height: w * 0.128)
                    .position(x: w * 0.860, y: h * 0.648)

                // Angled Gray Rubber SELECT & START Pills aligned to GBDMG01Layout
                Capsule()
                    .fill(Color(hex: "#6e717a"))
                    .frame(width: w * 0.124, height: h * 0.022)
                    .rotationEffect(.degrees(-25))
                    .position(x: w * 0.374, y: h * 0.820)

                Capsule()
                    .fill(Color(hex: "#6e717a"))
                    .frame(width: w * 0.124, height: h * 0.022)
                    .rotationEffect(.degrees(-25))
                    .position(x: w * 0.546, y: h * 0.820)

                // Crisp molded plastic shell rim highlight
                UnevenRoundedRectangle(
                    topLeadingRadius: w * 0.036,
                    bottomLeadingRadius: w * 0.036,
                    bottomTrailingRadius: w * 0.19,
                    topTrailingRadius: w * 0.036,
                    style: .continuous
                )
                .strokeBorder(Color.white.opacity(0.45), lineWidth: 1.2)
            }
        }
    }
}

// ============================================================================
// 7. Compact Desktop Mini Handheld Mode (Exact Same Sandwich Coordinates!)
// ============================================================================

public struct GBDMGMiniHandheldView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = GBDMG01Layout()
    @State private var plateImage: NSImage?
    @State private var screenMode: GBDMGScreenMode = .nowPlaying
    @State private var isVolumeOSDVisible: Bool = false
    @State private var volumeOSDTask: Task<Void, Never>?
    @State private var loadedAlbumTracks: [TrackRecord] = []
    @State private var isHovered: Bool = false
    @State private var selectedCalID: String?
    @State private var cursorNorm: CGPoint?

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.082, green: 0.085, blue: 0.096).ignoresSafeArea()

            GBDMG01SandwichPlate(
                store: store,
                plateImage: plateImage,
                layout: $layout,
                screenMode: $screenMode,
                isVolumeOSDVisible: isVolumeOSDVisible,
                isBootSplashVisible: false,
                cartridgeOffsetRatio: 0,
                cartridgeOpacity: 1,
                albumTracksFallback: loadedAlbumTracks,
                isCalibrationMode: false,
                selectedCalibrationID: $selectedCalID,
                cursorNormalized: $cursorNorm,
                isMiniMode: true,
                onAdjustVolume: { delta in
                    store.stepVolume(delta)
                    isVolumeOSDVisible = true
                    volumeOSDTask?.cancel()
                    volumeOSDTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled else { return }
                        isVolumeOSDVisible = false
                    }
                },
                onPreviousTrack: {
                    if let cur = store.currentTrack,
                       loadedAlbumTracks.count > 1,
                       let idx = loadedAlbumTracks.firstIndex(where: { $0.id == cur.id }) {
                        let queueMatchesAlbum = !store.playQueue.isEmpty && store.playQueue.allSatisfy { $0.album == cur.album }
                        if queueMatchesAlbum {
                            store.playPreviousTrack()
                        } else if store.clock.currentTime > 4.0 {
                            store.seek(to: 0)
                        } else {
                            let prevIdx = (idx - 1 + loadedAlbumTracks.count) % loadedAlbumTracks.count
                            store.playTrack(loadedAlbumTracks[prevIdx], inQueue: loadedAlbumTracks, triggerTapeSwap: false)
                        }
                    } else {
                        store.playPreviousTrack()
                    }
                },
                onNextTrack: {
                    if let cur = store.currentTrack,
                       loadedAlbumTracks.count > 1,
                       let idx = loadedAlbumTracks.firstIndex(where: { $0.id == cur.id }) {
                        let queueMatchesAlbum = !store.playQueue.isEmpty && store.playQueue.allSatisfy { $0.album == cur.album }
                        if queueMatchesAlbum {
                            store.playNextTrack()
                        } else {
                            let nextIdx = (idx + 1) % loadedAlbumTracks.count
                            store.playTrack(loadedAlbumTracks[nextIdx], inQueue: loadedAlbumTracks, triggerTapeSwap: false)
                        }
                    } else {
                        store.playNextTrack()
                    }
                },
                onToggleEQ: { store.showAudioSettingsSheet = true },
                onToggleDesktopLyrics: { store.showDesktopLyrics.toggle() }
            )
            .padding(.top, 24)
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
            plateImage = SkinPlateAssetLoader.shared.loadPlate(named: GBDMG01View.plateAssetName)?.image
        }
        .onDisappear {
            volumeOSDTask?.cancel()
            volumeOSDTask = nil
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
}

// ============================================================================
// 8. 4×4 Bayer Ordered-Dithering 4-Shade Spinach-Green Processor (<0.4 ms!)
// ============================================================================

private enum GBDMGBayerDitherFilter {
    /// Bounded per-track in-memory cache (~720 KB max for 24× 88×88 covers) shared by Main & Mini views.
    @MainActor
    private static let coverCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 24
        return c
    }()

    @MainActor
    static func cachedImage(forKey key: String) -> NSImage? {
        coverCache.object(forKey: key as NSString)
    }

    @MainActor
    static func storeCachedImage(_ image: NSImage, forKey key: String) {
        coverCache.setObject(image, forKey: key as NSString)
    }

    /// Classic 4×4 Bayer ordered dithering threshold matrix normalized to (-0.5 ... +0.5).
    private static let bayer4x4Normalized: [Float] = {
        let matrix: [Float] = [
             0,  8,  2, 10,
            12,  4, 14,  6,
             3, 11,  1,  9,
            15,  7, 13,  5
        ]
        return matrix.map { ($0 + 0.5) / 16.0 - 0.5 }
    }()

    /// 1989 DMG-01 4-shade olive-green RGB LUT (darkest ink -> lightest spinach background):
    /// 0: #0f380f, 1: #306230, 2: #8bac0f, 3: #9bbc0f
    private static let paletteR: [UInt8] = [15, 48, 139, 155]
    private static let paletteG: [UInt8] = [56, 98, 172, 188]
    private static let paletteB: [UInt8] = [15, 48,  15,  15]

    static func render4ShadeBayerCover(from cg: CGImage, pixelSize: Int = 88) -> CGImage? {
        let w = pixelSize
        let h = pixelSize
        let bytesPerRow = w * 4
        var buf = [UInt8](repeating: 0, count: h * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        return buf.withUnsafeMutableBytes { rawBuf -> CGImage? in
            guard let baseAddr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: baseAddr,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return nil
            }

            // Aspect-fill center crop so non-square artwork renders cleanly at 88×88 without stretching
            let srcW = CGFloat(cg.width)
            let srcH = CGFloat(cg.height)
            let drawRect: CGRect
            if srcW > 0 && srcH > 0 {
                let scale = max(CGFloat(w) / srcW, CGFloat(h) / srcH)
                let scaledW = srcW * scale
                let scaledH = srcH * scale
                drawRect = CGRect(
                    x: (CGFloat(w) - scaledW) * 0.5,
                    y: (CGFloat(h) - scaledH) * 0.5,
                    width: scaledW,
                    height: scaledH
                )
            } else {
                drawRect = CGRect(x: 0, y: 0, width: w, height: h)
            }

            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: drawRect)

            // Single-pass zero-allocation 4×4 Bayer ordered dithering into 4 authentic DMG-01 shades
            let pixels = baseAddr.assumingMemoryBound(to: UInt8.self)
            let spread: Float = 1.0 / 3.0
            for y in 0..<h {
                let rowOffset = y * bytesPerRow
                let bayerRow = (y & 3) << 2
                for x in 0..<w {
                    let idx = rowOffset + (x << 2)
                    let r = Float(pixels[idx])
                    let g = Float(pixels[idx + 1])
                    let b = Float(pixels[idx + 2])

                    // Rec.709 perceptual luminance + crisp DMG contrast curve
                    let rawLuma = (0.2126 * r + 0.7152 * g + 0.0722 * b) * (1.0 / 255.0)
                    let contrasted = max(0.0, min(1.0, (rawLuma - 0.5) * 1.16 + 0.5))

                    let threshold = bayer4x4Normalized[bayerRow | (x & 3)]
                    let dithered = contrasted + threshold * spread
                    let level = max(0, min(3, Int((dithered * 3.0).rounded())))

                    pixels[idx]     = paletteR[level]
                    pixels[idx + 1] = paletteG[level]
                    pixels[idx + 2] = paletteB[level]
                    pixels[idx + 3] = 255
                }
            }

            return ctx.makeImage()
        }
    }
}
