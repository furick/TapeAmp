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

    public static func calibrationRectItems(for binding: Binding<GBCAtomicPurpleLayout>) -> [CalibrationRectItem] {
        [
            CalibrationRectItem(id: "screenRect", label: "SCREEN", kind: .screen, getRect: { binding.wrappedValue.screenRect }, setRect: { binding.wrappedValue.screenRect = $0 }),
            CalibrationRectItem(id: "cartridgeRect", label: "CART", kind: .cartridge, getRect: { binding.wrappedValue.cartridgeRect }, setRect: { binding.wrappedValue.cartridgeRect = $0 }),
            CalibrationRectItem(id: "dpadUp", label: "VOL+", kind: .button, getRect: { binding.wrappedValue.dpadUp }, setRect: { binding.wrappedValue.dpadUp = $0 }),
            CalibrationRectItem(id: "dpadDown", label: "VOL-", kind: .button, getRect: { binding.wrappedValue.dpadDown }, setRect: { binding.wrappedValue.dpadDown = $0 }),
            CalibrationRectItem(id: "dpadLeft", label: "PREV", kind: .button, getRect: { binding.wrappedValue.dpadLeft }, setRect: { binding.wrappedValue.dpadLeft = $0 }),
            CalibrationRectItem(id: "dpadRight", label: "NEXT", kind: .button, getRect: { binding.wrappedValue.dpadRight }, setRect: { binding.wrappedValue.dpadRight = $0 }),
            CalibrationRectItem(id: "buttonB", label: "BTN_B", kind: .button, getRect: { binding.wrappedValue.buttonB }, setRect: { binding.wrappedValue.buttonB = $0 }),
            CalibrationRectItem(id: "buttonA", label: "BTN_A", kind: .button, getRect: { binding.wrappedValue.buttonA }, setRect: { binding.wrappedValue.buttonA = $0 }),
            CalibrationRectItem(id: "selectButton", label: "SELECT", kind: .button, getRect: { binding.wrappedValue.selectButton }, setRect: { binding.wrappedValue.selectButton = $0 }),
            CalibrationRectItem(id: "startButton", label: "START", kind: .button, getRect: { binding.wrappedValue.startButton }, setRect: { binding.wrappedValue.startButton = $0 })
        ]
    }

    public static func calibrationPointItems(for binding: Binding<GBCAtomicPurpleLayout>) -> [CalibrationPointItem] {
        [
            CalibrationPointItem(
                id: "powerLEDCenter",
                label: "LED",
                getPoint: { binding.wrappedValue.powerLEDCenter },
                setPoint: { binding.wrappedValue.powerLEDCenter = $0 }
            )
        ]
    }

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
// 1. Borderless Bare-Hardware GBC Atomic Purple View (312 × 544 Chassis)
// ============================================================================

public struct GBCAtomicPurpleView: View {
    @ObservedObject var store: TapeAmpStore

    public static let plateAssetName = "skin_gbc_atomic_purple_shell"

    @State private var layout = GBCAtomicPurpleLayout()
    @State private var screenMode: GBCScreenMode = .nowPlaying

    @StateObject private var calibration: PlateCalibrationController
    @StateObject private var swapCoordinator: MediaSwapCoordinator

    @MainActor
    public init(store: TapeAmpStore) {
        self.store = store
        self._calibration = StateObject(
            wrappedValue: PlateCalibrationController(
                plateAssetName: Self.plateAssetName,
                defaultSelectedID: "screenRect"
            )
        )
        self._swapCoordinator = StateObject(wrappedValue: MediaSwapCoordinator())
    }

    @MainActor
    private var cartridgeOffsetRatio: CGFloat {
        swapCoordinator.isEjecting ? -0.78 : 0.0
    }

    @MainActor
    private var cartridgeOpacity: Double {
        swapCoordinator.isEjecting ? 0.0 : 1.0
    }

    @MainActor
    private var isBootSplashVisible: Bool {
        swapCoordinator.isInserting || swapCoordinator.isSeated
    }

    public var body: some View {
        // Core 3-Layer Sandwich Hardware Plate (Pure Borderless 312 × 544 Chassis)
        GBCAtomicPurpleSandwichPlate(
            store: store,
            plateImage: calibration.plateImage,
            layout: $layout,
            screenMode: $screenMode,
            isVolumeOSDVisible: swapCoordinator.volumeOSDVisible,
            volumeOSDValue: swapCoordinator.volumeOSDValue,
            isBootSplashVisible: isBootSplashVisible,
            cartridgeOffsetRatio: cartridgeOffsetRatio,
            cartridgeOpacity: cartridgeOpacity,
            calibration: calibration,
            isCalibrationMode: calibration.isActive,
            onAdjustVolume: { delta in adjustVolume(delta) },
            onPreviousTrack: { store.commandBus.previousTrack() },
            onNextTrack: { store.commandBus.nextTrack() },
            onToggleEQ: { store.commandBus.openEQ() },
            onCyclePlaybackMode: { store.commandBus.cycleCombinedPlaybackMode() }
        )
        .padding(.top, 24)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckContextMenu(store: store) {
            PlateCalibrationMenuItems(controller: calibration, store: store)
        }
        .background(Color.clear)
        .background(dpadKeyboardShortcuts)
        .plateCalibrationSupport(
            controller: calibration,
            store: store,
            accentColor: Color(hex: "#7c3aed"),
            rectItems: GBCAtomicPurpleLayout.calibrationRectItems(for: $layout),
            pointItems: GBCAtomicPurpleLayout.calibrationPointItems(for: $layout),
            exportLabel: "GBCAtomicPurpleLayout",
            onReset: { layout = GBCAtomicPurpleLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .onAppear {
            swapCoordinator.seedAlbum(store.currentTrack?.album)
        }
        .onDisappear {
            swapCoordinator.cancelAll()
        }
        .onChange(of: store.currentTrack?.album) { _, newAlbum in
            swapCoordinator.observeTrackAlbumChange(
                newAlbum,
                ejectDuration: 0.25,
                insertDuration: 0.34,
                seatedHoldDuration: 0.38
            )
        }
        .onChange(of: store.hardwareSwapTrigger) { _, _ in
            if store.activeSkin == .gbcAtomicPurple {
                swapCoordinator.triggerSwap(
                    to: store.currentTrack?.album ?? "",
                    from: swapCoordinator.lastObservedAlbumKey,
                    ejectDuration: 0.25,
                    insertDuration: 0.34,
                    seatedHoldDuration: 0.38
                )
            }
        }
    }

    // MARK: - D-Pad Keyboard Shortcuts (Active when Library Collapsed & Not Calibrating)

    @MainActor
    private var dpadKeyboardShortcuts: some View {
        Group {
            if !store.commandBus.isLibraryVisible && !calibration.isActive {
                Button("") { adjustVolume(0.08) }
                    .keyboardShortcut(.upArrow, modifiers: [])
                Button("") { adjustVolume(-0.08) }
                    .keyboardShortcut(.downArrow, modifiers: [])
                Button("") { store.commandBus.previousTrack() }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { store.commandBus.nextTrack() }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    @MainActor
    private func adjustVolume(_ delta: Float) {
        let bus = store.commandBus
        bus.adjustVolume(delta: delta)
        swapCoordinator.showVolumeOSD(bus.volume)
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
    public let isVolumeOSDVisible: Bool
    public let volumeOSDValue: Float?
    public let isBootSplashVisible: Bool
    public let cartridgeOffsetRatio: CGFloat
    public let cartridgeOpacity: Double
    public var calibration: PlateCalibrationController?
    public let isCalibrationMode: Bool
    public var isMiniMode: Bool
    public let onAdjustVolume: (Float) -> Void
    public let onPreviousTrack: () -> Void
    public let onNextTrack: () -> Void
    public let onToggleEQ: () -> Void
    public let onCyclePlaybackMode: () -> Void

    public init(
        store: TapeAmpStore,
        plateImage: NSImage?,
        layout: Binding<GBCAtomicPurpleLayout>,
        screenMode: Binding<GBCScreenMode>,
        isVolumeOSDVisible: Bool,
        volumeOSDValue: Float? = nil,
        isBootSplashVisible: Bool,
        cartridgeOffsetRatio: CGFloat,
        cartridgeOpacity: Double,
        calibration: PlateCalibrationController? = nil,
        isCalibrationMode: Bool = false,
        isMiniMode: Bool = false,
        onAdjustVolume: @escaping (Float) -> Void,
        onPreviousTrack: @escaping () -> Void,
        onNextTrack: @escaping () -> Void,
        onToggleEQ: @escaping () -> Void,
        onCyclePlaybackMode: @escaping () -> Void
    ) {
        self.store = store
        self.plateImage = plateImage
        self._layout = layout
        self._screenMode = screenMode
        self.isVolumeOSDVisible = isVolumeOSDVisible
        self.volumeOSDValue = volumeOSDValue
        self.isBootSplashVisible = isBootSplashVisible
        self.cartridgeOffsetRatio = cartridgeOffsetRatio
        self.cartridgeOpacity = cartridgeOpacity
        self.calibration = calibration
        self.isCalibrationMode = isCalibrationMode
        self.isMiniMode = isMiniMode
        self.onAdjustVolume = onAdjustVolume
        self.onPreviousTrack = onPreviousTrack
        self.onNextTrack = onNextTrack
        self.onToggleEQ = onToggleEQ
        self.onCyclePlaybackMode = onCyclePlaybackMode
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
                        // LAYER 0 (zIndex -1): Interactive Protruding Top Album Cartridge
                        // ====================================================
                        GBCTopCartridgeView(
                            artwork: store.currentArtworkImage,
                            albumTitle: store.currentTrack?.album ?? "TAPEAMP",
                            accent: store.ambientPrimaryColor,
                            secondary: store.ambientAccentColor,
                            isInteractive: !isCalibrationMode && !isMiniMode,
                            onTap: {
                                store.commandBus.toggleLibrary()
                            }
                        )
                        .frame(width: cartFrame.width, height: cartFrame.height)
                        .position(
                            x: cartFrame.midX,
                            y: cartFrame.midY + cartFrame.height * cartridgeOffsetRatio
                        )
                        .opacity(cartridgeOpacity)
                        .animation(
                            cartridgeOffsetRatio < 0
                                ? .easeIn(duration: 0.22)
                                : .spring(response: 0.34, dampingFraction: 0.72),
                            value: cartridgeOffsetRatio
                        )
                        .animation(
                            cartridgeOpacity < 0.5
                                ? .easeIn(duration: 0.22)
                                : .spring(response: 0.34, dampingFraction: 0.72),
                            value: cartridgeOpacity
                        )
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
                        .contentShape(RoundedRectangle(cornerRadius: plateSize.width * 0.055, style: .continuous))
                        .shadow(
                            color: .black.opacity(isMiniMode ? 0.42 : 0.34),
                            radius: isMiniMode ? 12 : 16,
                            x: 0,
                            y: isMiniMode ? 6 : 10
                        )
                        .zIndex(0)

                        // ====================================================
                        // LAYER 2 (Middle): Localized Dynamic Views ONLY
                        // ====================================================
                        // 2A) Isolated Full-Color 15-bit TFT Screen (ONLY this leaf observes PlaybackClockStore!)
                        GBCLiveTFTDisplay(
                            store: store,
                            clock: store.clock,
                            screenMode: screenMode,
                            isVolumeOSDVisible: isVolumeOSDVisible,
                            volumeOSDValue: volumeOSDValue,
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
                                    tooltip: store.commandBus.isPlaying ? "A · 暂停" : "A · 播放",
                                    shape: .circle
                                ) {
                                    store.commandBus.playPause()
                                }

                                NormalizedHotspotButton(
                                    normalizedRect: layout.selectButton,
                                    plateSize: plateSize,
                                    tooltip: "SELECT · 切换播放模式（\(store.combinedPlaybackModeLabel)）",
                                    shape: .capsule
                                ) { onCyclePlaybackMode() }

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
                        if isCalibrationMode, let calibration {
                            SkinCalibrationOverlay(
                                plateSize: plateSize,
                                controller: calibration,
                                rectItems: GBCAtomicPurpleLayout.calibrationRectItems(for: $layout),
                                pointItems: GBCAtomicPurpleLayout.calibrationPointItems(for: $layout)
                            )
                            .zIndex(50)
                        }
                    }
                    .frame(width: plateSize.width, height: plateSize.height)
                }
            }
    }
}

// ============================================================================
// 3. Isolated Leaf Dynamic Views (ONLY these tick during playback!)
// ============================================================================

private struct GBCLiveTFTDisplay: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let screenMode: GBCScreenMode
    let isVolumeOSDVisible: Bool
    let volumeOSDValue: Float?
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
                            Text(store.playbackState == .playing ? "▶" : (store.playbackState == .paused ? "❚❚" : "■"))
                                .foregroundColor(Color(hex: "#fde047"))
                            Text(store.playbackState == .playing ? "PLAY" : (store.playbackState == .paused ? "PAUSE" : "STOP"))
                                .foregroundColor(.white)
                        }
                        Spacer(minLength: 2)
                        if isVolumeOSDVisible {
                            let vol = volumeOSDValue ?? store.volume
                            let blocks = max(0, min(10, Int((vol * 10).rounded())))
                            Text("VOL " + String(repeating: "█", count: blocks) + String(repeating: "░", count: 10 - blocks))
                                .foregroundColor(Color(hex: "#fde047"))
                        } else {
                            let volPercent = max(0, min(100, Int((store.volume * 100).rounded())))
                            HStack(spacing: 3 * s) {
                                if store.currentTrack?.isFavorite == true {
                                    Text("♥").foregroundColor(Color(hex: "#fb7185"))
                                }
                                Text("VOL \(volPercent)%")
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
            .animation(.easeOut(duration: isBootSplashVisible ? 0.24 : 0.20), value: isBootSplashVisible)
            .animation(.easeOut(duration: 0.16), value: isVolumeOSDVisible)
        }
        .task(id: artworkTaskKey) {
            let key = artworkTaskKey
            guard let src = store.currentArtworkImage else {
                cachedTFTCover = nil
                cachedCoverTrackID = key
                return
            }
            if cachedCoverTrackID == key, cachedTFTCover != nil { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                GBCColorTFTFilter.renderVintageColorCover(from: src, pixelSize: 136)
            }.value
            if self.artworkTaskKey == key {
                cachedTFTCover = rendered
                cachedCoverTrackID = key
            }
        }
    }

    private var artworkTaskKey: String {
        let tid = store.currentTrack?.id ?? ""
        let token = store.currentArtworkImage.map { ObjectIdentifier($0).hashValue } ?? 0
        return "\(tid)-\(token)"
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

                    Text(store.currentTrack?.artist ?? "拖入音频或打开曲库换带")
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
                                store.commandBus.seek(to: Double(ratio) * clock.duration)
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
                            store.commandBus.playTrack(track, inQueue: items, triggerSwap: false)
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
            // Ultra-fine RGB TFT subpixel dot-matrix grid (cached statically at 0 Hz)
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
            .drawingGroup(opaque: false)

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
    let isInteractive: Bool
    let onTap: () -> Void

    @State private var isHovered: Bool = false
    @State private var isCursorPushed: Bool = false

    var body: some View {
        Button(action: onTap) {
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
                            .stroke(Color.white.opacity(isHovered && isInteractive ? 0.52 : 0.32), lineWidth: 1)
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
            .offset(y: (isHovered && isInteractive) ? -4 : 0)
            .animation(.easeOut(duration: 0.16), value: isHovered)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .allowsHitTesting(isInteractive)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
            if hovering && isInteractive && !isCursorPushed {
                NSCursor.pointingHand.push()
                isCursorPushed = true
            } else if (!hovering || !isInteractive) && isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .onChange(of: isInteractive) { _, interactive in
            if !interactive {
                isHovered = false
                if isCursorPushed {
                    NSCursor.pop()
                    isCursorPushed = false
                }
            }
        }
        .onDisappear {
            if isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .help("点击更换卡带 / 打开曲库 (⌘L)")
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
    @State private var isHovered: Bool = false

    @StateObject private var swapCoordinator: MediaSwapCoordinator

    @MainActor
    public init(store: TapeAmpStore) {
        self.store = store
        self._swapCoordinator = StateObject(wrappedValue: MediaSwapCoordinator())
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.075, green: 0.068, blue: 0.112).ignoresSafeArea()

            GBCAtomicPurpleSandwichPlate(
                store: store,
                plateImage: plateImage,
                layout: $layout,
                screenMode: $screenMode,
                isVolumeOSDVisible: swapCoordinator.volumeOSDVisible,
                volumeOSDValue: swapCoordinator.volumeOSDValue,
                isBootSplashVisible: false,
                cartridgeOffsetRatio: 0,
                cartridgeOpacity: 1,
                isCalibrationMode: false,
                isMiniMode: true,
                onAdjustVolume: { delta in
                    let bus = store.commandBus
                    bus.adjustVolume(delta: delta)
                    swapCoordinator.showVolumeOSD(bus.volume)
                },
                onPreviousTrack: { store.commandBus.previousTrack() },
                onNextTrack: { store.commandBus.nextTrack() },
                onToggleEQ: { store.commandBus.openEQ() },
                onCyclePlaybackMode: { store.commandBus.cycleCombinedPlaybackMode() }
            )
            .padding(.top, 26)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            if isHovered {
                Button(action: { store.commandBus.toggleMiniPlayer() }) {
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
        .onDisappear {
            swapCoordinator.cancelAll()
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

