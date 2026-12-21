import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1. Independent Skinned Desktop Player Window Root View
//    Routes all 11 skins + Mini Mode + Immersive Lyrics + Global Modals & Shortcuts
// ============================================================================

public struct PlayerDeckRootView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var palette: SkinPalette {
        SkinPalette.resolve(
            skin: store.activeSkin,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    private var preferredScheme: ColorScheme {
        switch store.activeSkin {
        case .cassetteDeck:
            return store.walkmanColorway.isDay ? .light : .dark
        case .cdPlayer:
            return store.cdPlayerStyle.isDarkDesk ? .dark : .light
        default:
            return store.activeSkin.isDarkPreferred ? .dark : .light
        }
    }

    public var body: some View {
        ZStack {
            if store.isMiniPlayerVisible {
                MiniPlayerContentView(store: store)
            } else if store.showImmersiveView {
                ImmersiveNowPlayingView(store: store, palette: palette)
                    .transition(.opacity)
            } else {
                activeSkinRootView
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(playerKeyboardShortcuts)
        .preferredColorScheme(preferredScheme)
        .modifier(TapeAmpGlobalModalsModifier(store: store))
    }

    @ViewBuilder
    private var activeSkinRootView: some View {
        switch store.activeSkin {
        case .cassetteDeck:
            WalkmanFullWindowView(store: store)
        case .cdPlayer:
            CDPlayerSkinView(store: store)
        case .gbcAtomicPurple:
            GBCAtomicPurpleView(store: store)
        case .gbPocketGreen:
            GBPocketGreenView(store: store)
        case .gbDMG01:
            GBDMG01View(store: store)
        case .hifiStudio:
            HiFiStudioDeckView(store: store)
        case .liquidLight, .liquidDark, .ambientGlow, .minimalPure:
            ModernSkinnedPlayerView(store: store, palette: palette)
        case .winampClassic:
            WinampDeckView(store: store, shadeMode: false)
                .padding(14)
                .background(Color(red: 0.09, green: 0.10, blue: 0.14).ignoresSafeArea())
        }
    }

    private var playerKeyboardShortcuts: some View {
        Group {
            Button("") {
                store.onToggleLibraryWindow?()
            }
            .keyboardShortcut("l", modifiers: [.command])

            Button("") {
                store.showSkinPopover.toggle()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("") {
                store.onToggleMiniPlayer?()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Button("") {
                if store.showSkinPopover {
                    store.showSkinPopover = false
                } else if store.activeRightPanel != nil {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.closeRightPanel()
                    }
                } else if store.showImmersiveView {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        store.showImmersiveView = false
                    }
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }
}

// ============================================================================
// 2. Modern 4 Skinned Standalone Desktop Player
//    (Liquid Glass Light / Liquid Glass Dark / Ambient Glow / Minimal Pure)
// ============================================================================

public struct ModernSkinnedPlayerView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    @State private var showSideDrawer: Bool = true
    @State private var isArtworkHovered: Bool = false

    public init(store: TapeAmpStore, palette: SkinPalette) {
        self.store = store
        self.palette = palette
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompactWidth = geo.size.width < 660
            let showRightDrawer = showSideDrawer && geo.size.width >= 600

            ZStack {
                skinBackdrop

                VStack(spacing: 0) {
                    modernTopBar(isCompact: isCompactWidth)

                    HStack(spacing: 0) {
                        modernCenterStage(availableWidth: showRightDrawer ? geo.size.width - 318 : geo.size.width)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

                        if showRightDrawer {
                            Rectangle()
                                .fill(palette.border)
                                .frame(width: 1)
                            PlayerSideTabDrawer(store: store, palette: palette)
                                .frame(width: 318)
                                .transition(.move(edge: .trailing))
                        }
                    }

                    modernPrecisionDock(isCompact: isCompactWidth)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var skinBackdrop: some View {
        if palette.useVibrancy {
            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        } else if store.activeSkin == .ambientGlow {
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
        } else {
            palette.windowBackground.ignoresSafeArea()
        }
    }

    private func modernTopBar(isCompact: Bool) -> some View {
        HStack(spacing: 8) {
            Spacer().frame(width: 68) // macOS traffic lights clearance

            LibraryWindowToggleButton(
                store: store,
                accent: palette.accent,
                secondaryText: palette.secondaryText,
                compact: isCompact
            )

            if !isCompact {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.activeSkin.swatchColor)
                        .frame(width: 6.5, height: 6.5)
                    Text(store.activeSkin.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(palette.cardSurface)
                .cornerRadius(7)
            }

            Spacer()

            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSideDrawer.toggle()
                }
            }) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13))
                    .foregroundColor(showSideDrawer ? palette.accent : palette.secondaryText)
                    .frame(width: 28, height: 26)
                    .background(showSideDrawer ? palette.accent.opacity(0.15) : palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showSideDrawer ? "收起右侧歌词与队列面板" : "展开右侧歌词与队列面板")

            Button(action: { store.showSkinPopover.toggle() }) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 13))
                    .foregroundColor(store.showSkinPopover ? palette.accent : palette.secondaryText)
                    .frame(width: 28, height: 26)
                    .background(store.showSkinPopover ? palette.accent.opacity(0.15) : palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换皮肤外观 (⌘⇧T)")
            .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(store: store, palette: palette)
            }

            Button(action: { store.onToggleMiniPlayer?() }) {
                Image(systemName: "pip")
                    .font(.system(size: 13))
                    .foregroundColor(store.isMiniPlayerVisible ? palette.accent : palette.secondaryText)
                    .frame(width: 28, height: 26)
                    .background(palette.cardSurface)
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换极简迷你模式 (⌘⇧M)")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .overlay(Rectangle().fill(palette.border).frame(height: 1), alignment: .bottom)
    }

    private func modernCenterStage(availableWidth: CGFloat) -> some View {
        let coverSide = max(170, min(252, availableWidth * 0.56))

        return VStack(spacing: 16) {
            Spacer(minLength: 10)

            // Large Clickable Album Artwork -> Immersive Full Lyrics Page
            Button(action: {
                guard store.currentTrack != nil else {
                    store.onOpenLibraryWindow?()
                    return
                }
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.showImmersiveView = true
                }
            }) {
                ZStack {
                    if let img = store.currentArtworkImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        LinearGradient(
                            colors: [palette.cardSurface, palette.accent.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        VStack(spacing: 8) {
                            Image(systemName: "music.note")
                                .font(.system(size: 46, weight: .ultraLight))
                                .foregroundColor(palette.secondaryText.opacity(0.65))
                            if store.currentTrack == nil {
                                Text("从曲库选择歌曲")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(palette.secondaryText)
                            }
                        }
                    }

                    if isArtworkHovered && store.currentTrack != nil {
                        Color.black.opacity(0.42)
                        VStack(spacing: 5) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(.white)
                            Text("展开沉浸歌词页")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.92))
                        }
                    }
                }
                .frame(width: coverSide, height: coverSide)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )
                .shadow(color: .black.opacity(palette.isLight ? 0.16 : 0.45), radius: 22, y: 10)
            }
            .buttonStyle(.plain)
            .onHover { isArtworkHovered = $0 }
            .help(store.currentTrack != nil ? "点击进入沉浸式大图歌词页" : "打开曲库选择歌曲 (⌘L)")

            // Track Metadata + Hi-Res / Signal Path Pill
            VStack(spacing: 5) {
                Text(store.currentTrack?.title ?? "TapeAmp 无损播放端")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(trackSubtitle)
                    .font(.system(size: 13))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 8) {
                    if let track = store.currentTrack {
                        Button(action: { store.showAudioSettingsSheet = true }) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(signalPurityColor)
                                    .frame(width: 6, height: 6)
                                Text(track.specBadge)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(track.isHiRes ? Color(hex: "#f59e0b") : palette.secondaryText)
                                Text("·")
                                    .foregroundColor(palette.secondaryText.opacity(0.5))
                                Text(store.signalPath.purity.rawValue)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(palette.secondaryText)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.cardSurface)
                            .overlay(Capsule().stroke(palette.border, lineWidth: 0.9))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("查看音频信号链路与均衡器设置 (⌘,)")
                    } else {
                        Button(action: { store.onOpenLibraryWindow?() }) {
                            Label("打开曲库选歌 (⌘L)", systemImage: "books.vertical")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .controlSize(.small)

                        Button(action: { store.pickAndImportLocalFolder() }) {
                            Label("导入目录", systemImage: "folder.badge.plus")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 10)
        }
    }

    private var trackSubtitle: String {
        guard let t = store.currentTrack else { return "支持原生无损 FLAC / ALAC / WAV / DSD 与多音源串流" }
        if t.album.isEmpty || t.album == "未知专辑" {
            return t.artist
        }
        return "\(t.artist) · \(t.album)"
    }

    private var signalPurityColor: Color {
        switch store.signalPath.purity {
        case .bitPerfect: return Color(hex: "#f59e0b")
        case .highQuality: return Color(hex: "#38bdf8")
        case .resampled: return Color(hex: "#fb923c")
        }
    }

    private func modernPrecisionDock(isCompact: Bool) -> some View {
        VStack(spacing: 0) {
            DockScrubberBar(
                clock: store.clock,
                accent: palette.accent,
                border: palette.border
            ) { targetSec in
                store.seek(to: targetSec)
            }

            HStack(spacing: isCompact ? 8 : 14) {
                // Left: Heart + Elapsed / Duration + Immersive Expand
                HStack(spacing: 8) {
                    if let track = store.currentTrack {
                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 13.5))
                                .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                    }

                    HStack(spacing: 3) {
                        DockTimeReadout(clock: store.clock, showDuration: false, color: palette.primaryText.opacity(0.82))
                        Text("/")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(palette.secondaryText.opacity(0.6))
                        DockTimeReadout(clock: store.clock, showDuration: true, color: palette.secondaryText)
                    }
                }

                Spacer(minLength: 4)

                // Center: Shuffle + Prev / Play-Pause / Next + Repeat 3-State
                HStack(spacing: isCompact ? 8 : 12) {
                    Button(action: { store.isShuffled.toggle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12))
                            .foregroundColor(store.isShuffled ? palette.accent : palette.secondaryText)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.isShuffled ? "关闭随机播放" : "开启随机播放")

                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 14.5))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(palette.accent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 14.5))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    Button(action: { store.cycleRepeatMode() }) {
                        Image(systemName: store.repeatMode.icon)
                            .font(.system(size: 12))
                            .foregroundColor(store.repeatMode == .off ? palette.secondaryText : palette.accent)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("循环模式：\(store.repeatMode.rawValue)")
                }

                Spacer(minLength: 4)

                // Right: EQ Pill + Volume + [词] Desktop Lyrics + Immersive Button
                HStack(spacing: isCompact ? 6 : 9) {
                    CompactEQPillButton(store: store, accent: palette.accent, isLight: palette.isLight)

                    DockVolumeControlView(
                        volume: Binding(get: { store.volume }, set: { store.setVolume($0) }),
                        accent: palette.accent,
                        secondaryText: palette.secondaryText,
                        sliderWidth: isCompact ? 56 : 78
                    )

                    DesktopLyricsBadgeButton(
                        store: store,
                        accent: palette.accent,
                        secondaryText: palette.secondaryText
                    )

                    if store.currentTrack != nil && !isCompact {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                store.showImmersiveView = true
                            }
                        }) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(palette.secondaryText)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("沉浸式歌曲详情与大字歌词")
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 62)
        }
        .background(palette.dockBackground)
    }
}

// ============================================================================
// 3. Dedicated Standalone Brushed-Aluminum Hi-Fi Dual-VU Pre-Amp Deck
//    Upper Stage: Oversized McIntosh-Blue Dual Analog VU Meters + Center OLED Signal Path
//    Lower Stage: Crisp Album Art & Controls + Collapsible PlayerSideTabDrawer
//    Bottom Dock: Machined Aluminum 10-Control Parity Bar
// ============================================================================

public struct HiFiStudioDeckView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var showSideDrawer: Bool = true
    @State private var isCoverHovered: Bool = false

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var hifiPalette: SkinPalette {
        SkinPalette.resolve(
            skin: .hifiStudio,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    private let mcIntoshBlue = Color(hex: "#38bdf8")
    private let warmGold = Color(hex: "#f59e0b")

    public var body: some View {
        GeometryReader { geo in
            let showRightDrawer = showSideDrawer && geo.size.width >= 720
            let useFlagshipVU = geo.size.width >= 760

            ZStack {
                brushedAluminumBackdrop

                VStack(spacing: 0) {
                    // Top Machined Faceplate Bar
                    hifiTopBar

                    // Upper Stage: Oversized McIntosh-Blue Backlit Dual VU Meters + Center OLED Signal Path
                    HiFiPreAmpVUStageView(
                        store: store,
                        clock: store.clock,
                        flagshipSize: useFlagshipVU
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 1)

                    // Lower Stage: Left Album Art + Hardware Switches | Right Collapsible Side Drawer
                    HStack(spacing: 0) {
                        hifiLowerLeftDeck
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

                        if showRightDrawer {
                            Rectangle()
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 1)
                            PlayerSideTabDrawer(store: store, palette: hifiPalette)
                                .frame(width: 318)
                                .transition(.move(edge: .trailing))
                        }
                    }

                    // Bottom Machined Aluminum 10-Control Dock
                    hifiBottomDock
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var brushedAluminumBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.135, green: 0.145, blue: 0.172),
                    Color(red: 0.088, green: 0.096, blue: 0.118),
                    Color(red: 0.068, green: 0.074, blue: 0.092)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Subtle static horizontal brushed aluminum grain
            Canvas { ctx, size in
                for y in stride(from: 2.0, to: size.height, by: 3.0) {
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(p, with: .color(Color.white.opacity(Int(y) % 6 == 0 ? 0.026 : 0.012)), lineWidth: 0.7)
                }
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    private var hifiTopBar: some View {
        HStack(spacing: 10) {
            Spacer().frame(width: 68) // macOS traffic lights breathing room

            HStack(spacing: 7) {
                Circle()
                    .fill(store.signalPath.purity == .bitPerfect ? warmGold : mcIntoshBlue)
                    .frame(width: 7, height: 7)
                    .shadow(color: (store.signalPath.purity == .bitPerfect ? warmGold : mcIntoshBlue).opacity(0.75), radius: 4)
                Text("TAPEAMP · REFERENCE DUAL-VU PRE-AMP")
                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                    .tracking(0.8)
                    .foregroundColor(Color(hex: "#e2e8f0"))
                    .lineLimit(1)
            }

            Spacer()

            LibraryWindowToggleButton(
                store: store,
                accent: mcIntoshBlue,
                secondaryText: Color(hex: "#cbd5e1")
            )

            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSideDrawer.toggle()
                }
            }) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13))
                    .foregroundColor(showSideDrawer ? mcIntoshBlue : Color(hex: "#94a3b8"))
                    .frame(width: 28, height: 26)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showSideDrawer ? "收起右侧面板" : "展开右侧歌词 / 队列 / 热评")

            Button(action: { store.showSkinPopover.toggle() }) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 13))
                    .foregroundColor(store.showSkinPopover ? mcIntoshBlue : Color(hex: "#cbd5e1"))
                    .frame(width: 28, height: 26)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换皮肤外观 (⌘⇧T)")
            .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(store: store, palette: hifiPalette)
            }

            Button(action: { store.onToggleMiniPlayer?() }) {
                Image(systemName: "pip")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#cbd5e1"))
                    .frame(width: 28, height: 26)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("极简迷你模式 (⌘⇧M)")
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color.black.opacity(0.24))
        .overlay(Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1), alignment: .bottom)
    }

    private var hifiLowerLeftDeck: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 6)

            HStack(alignment: .center, spacing: 20) {
                // Crisp Clickable Album Art -> Immersive Lyrics
                Button(action: {
                    if store.currentTrack != nil {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            store.showImmersiveView = true
                        }
                    } else {
                        store.onOpenLibraryWindow?()
                    }
                }) {
                    ZStack {
                        if let img = store.currentArtworkImage {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.05)
                            Image(systemName: "opticaldisc")
                                .font(.system(size: 42, weight: .ultraLight))
                                .foregroundColor(mcIntoshBlue.opacity(0.45))
                        }

                        if isCoverHovered && store.currentTrack != nil {
                            Color.black.opacity(0.45)
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white)
                        }
                    }
                    .frame(width: 158, height: 158)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                }
                .buttonStyle(.plain)
                .onHover { isCoverHovered = $0 }
                .help(store.currentTrack != nil ? "展开沉浸歌词详情页" : "打开曲库选歌 (⌘L)")

                // Metadata + Hardware Direct/EQ Toggle & Balance Readout
                VStack(alignment: .leading, spacing: 7) {
                    Text(store.currentTrack?.title ?? "等待无损信号输入")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    Text(store.currentTrack.map { "\($0.artist) · \($0.album)" } ?? "按 ⌘L 打开曲库选择 FLAC / DSD 曲目")
                        .font(.system(size: 12.5))
                        .foregroundColor(Color(hex: "#94a3b8"))
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        Button(action: { store.togglePureDirectBypass() }) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(store.dspConfig.isPureDirectBypass ? warmGold : mcIntoshBlue)
                                    .frame(width: 6, height: 6)
                                Text(store.dspConfig.isPureDirectBypass ? "PURE DIRECT" : "PEQ · \(store.activeEQShortLabel)")
                                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.42))
                            .foregroundColor(store.dspConfig.isPureDirectBypass ? warmGold : mcIntoshBlue)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke((store.dspConfig.isPureDirectBypass ? warmGold : mcIntoshBlue).opacity(0.55), lineWidth: 1)
                            )
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .help("切换 Pure Direct 纯直出 / 10 段均衡器")

                        Button(action: { store.showAudioSettingsSheet = true }) {
                            Text(balanceBadgeText)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.06))
                                .foregroundColor(abs(store.channelBalance) < 0.01 ? Color(hex: "#94a3b8") : mcIntoshBlue)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.14), lineWidth: 0.9))
                                .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .help("点击调整声道平衡与 DAC 输出设置")
                    }
                    .padding(.top, 4)

                    if store.currentTrack == nil {
                        Button(action: { store.onOpenLibraryWindow?() }) {
                            Label("打开曲库选歌 (⌘L)", systemImage: "books.vertical")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(mcIntoshBlue)
                        .controlSize(.small)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)

            Spacer(minLength: 6)
        }
    }

    private var balanceBadgeText: String {
        let b = store.channelBalance
        if abs(b) < 0.01 { return "BAL · CENTER" }
        let pct = Int((abs(b) * 100).rounded())
        return b < 0 ? "BAL · L\(pct)%" : "BAL · R\(pct)%"
    }

    private var hifiBottomDock: some View {
        VStack(spacing: 0) {
            DockScrubberBar(
                clock: store.clock,
                accent: mcIntoshBlue,
                border: Color.white.opacity(0.12)
            ) { targetSec in
                store.seek(to: targetSec)
            }

            HStack(spacing: 12) {
                // Left: Heart + Digital Clock
                HStack(spacing: 9) {
                    if let track = store.currentTrack {
                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 13.5))
                                .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : Color(hex: "#94a3b8"))
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                    }

                    HStack(spacing: 4) {
                        DockTimeReadout(clock: store.clock, showDuration: false, color: mcIntoshBlue)
                        Text("/")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.white.opacity(0.4))
                        DockTimeReadout(clock: store.clock, showDuration: true, color: Color(hex: "#94a3b8"))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.45))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                    .cornerRadius(5)
                }

                Spacer(minLength: 6)

                // Center: Machined Hardware Transport Cluster
                HStack(spacing: 11) {
                    Button(action: { store.isShuffled.toggle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12))
                            .foregroundColor(store.isShuffled ? mcIntoshBlue : Color(hex: "#94a3b8"))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("随机播放")

                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 36))
                            .foregroundColor(mcIntoshBlue)
                            .shadow(color: mcIntoshBlue.opacity(0.35), radius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    Button(action: { store.cycleRepeatMode() }) {
                        Image(systemName: store.repeatMode.icon)
                            .font(.system(size: 12))
                            .foregroundColor(store.repeatMode == .off ? Color(hex: "#94a3b8") : mcIntoshBlue)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("循环模式：\(store.repeatMode.rawValue)")
                }

                Spacer(minLength: 6)

                // Right: EQ Pill + Volume + [词] Desktop Lyrics
                HStack(spacing: 9) {
                    CompactEQPillButton(store: store, accent: mcIntoshBlue, isLight: false)

                    DockVolumeControlView(
                        volume: Binding(get: { store.volume }, set: { store.setVolume($0) }),
                        accent: mcIntoshBlue,
                        secondaryText: Color(hex: "#cbd5e1"),
                        sliderWidth: 80
                    )

                    DesktopLyricsBadgeButton(
                        store: store,
                        accent: mcIntoshBlue,
                        secondaryText: Color(hex: "#cbd5e1")
                    )
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 64)
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.11, green: 0.12, blue: 0.15), Color(red: 0.065, green: 0.072, blue: 0.092)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

/// Isolated 30 Hz Dual-VU Pre-Amp Faceplate Stage (keeps album info & side drawer at 0 Hz!).
private struct HiFiPreAmpVUStageView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let flagshipSize: Bool

    private var purityColor: Color {
        switch store.signalPath.purity {
        case .bitPerfect: return Color(hex: "#f59e0b")
        case .highQuality: return Color(hex: "#38bdf8")
        case .resampled: return Color(hex: "#fb923c")
        }
    }

    private func dbReadout(for rms: Float) -> String {
        if rms <= 0.001 { return "-∞ dB" }
        let db = max(-60.0, 20.0 * log10(Double(rms)))
        return String(format: "%+.1f dB", db)
    }

    var body: some View {
        let dialStyle: AnalogVUDialStyle = flagshipSize ? .flagship : .standard

        HStack(spacing: flagshipSize ? 16 : 12) {
            SingleAnalogVUDialView(
                channelLabel: "L · CH1",
                level: clock.meterSnapshot.leftRMS,
                style: dialStyle
            )

            // Center OLED Signal Path & Output Readout (clickable -> Audio Settings)
            Button(action: { store.showAudioSettingsSheet = true }) {
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(purityColor)
                            .frame(width: 6, height: 6)
                            .shadow(color: purityColor.opacity(0.8), radius: 3)
                        Text(store.signalPath.purity.rawValue.uppercased())
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .foregroundColor(purityColor)
                            .lineLimit(1)
                    }

                    Text(store.currentStreamFormat?.displayBadge ?? store.currentTrack?.specBadge ?? "STANDBY · 24-BIT READY")
                        .font(.system(size: flagshipSize ? 12.5 : 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#e0f2fe"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(store.signalPath.deviceName)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Color(hex: "#7dd3fc").opacity(0.78))
                        .lineLimit(1)

                    Divider().background(Color.white.opacity(0.12))

                    HStack(spacing: 10) {
                        Text("L \(dbReadout(for: clock.meterSnapshot.leftRMS))")
                        Text("·").opacity(0.45)
                        Text("R \(dbReadout(for: clock.meterSnapshot.rightRMS))")
                    }
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(hex: "#38bdf8").opacity(0.85))
                    .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, flagshipSize ? 10 : 6)
                .frame(maxWidth: .infinity)
                .frame(height: flagshipSize ? 112 : 62)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.025, green: 0.042, blue: 0.068), Color(red: 0.015, green: 0.022, blue: 0.036)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(hex: "#38bdf8").opacity(0.28), lineWidth: 1)
                )
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .help("点击查看详细信号链路与输出设备设置")

            SingleAnalogVUDialView(
                channelLabel: "R · CH2",
                level: clock.meterSnapshot.rightRMS,
                style: dialStyle
            )
        }
        .padding(12)
        .background(
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.068, blue: 0.088), Color(red: 0.035, green: 0.040, blue: 0.055)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.black.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
    }
}
