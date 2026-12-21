import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Classic CD Player Independent Hardware Skin (3 Studio Plates)
// - Model 1: MUJI CPD-4 Wall-Mounted Pull-Cord ("skin_cd_muji_shell")
// - Model 2: Portable Discman Clamshell ("skin_cd_discman_shell")
// - Model 3: 1982 Philips CD100 Hi-Fi Console ("skin_cd_100_shell")
// Architecture:
//   Layer 1 (Bottom · 0 Hz): Static High-Res Studio PNG Plate (or cached fallback)
//   Layer 2 (Middle): Localized Dynamic Views ONLY (60fps Spinning CD w/ 0 Hz
//                     Occlusion Guard, Discman Sage LCD, CD100 15-Bar LED Matrix)
//   Layer 3 (Top): Frosted 3D Flip-Up Lid (-106° hinge), Elastic MUJI Pull-Cord,
//                  Invisible Tactile Hotspots (Hover Tooltip + 1pt Press)
//   Layer 4 (Debug · ⌥⌘D): SkinCalibrationDebugOverlay + Hot PNG Import/Export
// ============================================================================

// MARK: - 1. Pre-Calibrated Normalized Hardware Layouts (0.0 ... 1.0)

public struct CDMujiLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.9729 // 718 × 738
    public var discCenter = CGPoint(x: 0.500, y: 0.494)
    public var discDiameterRatio: CGFloat = 0.628    // relative to plate width
    public var statusLEDCenter = CGPoint(x: 0.939, y: 0.055)
    public var statusLEDRadius: CGFloat = 0.0085

    public init() {}

    public func exportSwiftCode() -> String {
        [
            "// Calibrated CDMujiLayout (skin_cd_muji_shell, 718×738, aspect = 0.9729)",
            String(format: "    public var discCenter        = CGPoint(x: %.3f, y: %.3f)", discCenter.x, discCenter.y),
            String(format: "    public var discDiameterRatio: CGFloat = %.3f", discDiameterRatio),
            String(format: "    public var statusLEDCenter   = CGPoint(x: %.3f, y: %.3f)", statusLEDCenter.x, statusLEDCenter.y)
        ].joined(separator: "\n")
    }
}

public struct CDDiscmanLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.8280 // 703 × 849
    public var discCenter = CGPoint(x: 0.498, y: 0.438)
    public var discDiameterRatio: CGFloat = 0.768    // relative to plate width
    public var lidDiameterRatio: CGFloat = 0.808     // circular frosted flip-up lid
    public var lcdRect = CGRect(x: 0.326, y: 0.792, width: 0.348, height: 0.064)
    public var openLatchRect = CGRect(x: 0.935, y: 0.145, width: 0.065, height: 0.092)

    // 5 Invisible Sculpted Crescent Key Hotspots
    public var btnPrev = CGRect(x: 0.280, y: 0.886, width: 0.090, height: 0.044)
    public var btnPlayPause = CGRect(x: 0.368, y: 0.902, width: 0.088, height: 0.044)
    public var btnStop = CGRect(x: 0.456, y: 0.908, width: 0.088, height: 0.044)
    public var btnNext = CGRect(x: 0.544, y: 0.902, width: 0.088, height: 0.044)
    public var btnEject = CGRect(x: 0.632, y: 0.886, width: 0.088, height: 0.044)

    public init() {}

    public func exportSwiftCode() -> String {
        func fmtRect(_ name: String, _ r: CGRect) -> String {
            String(format: "    public var %-14@ = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", (name as NSString), r.origin.x, r.origin.y, r.size.width, r.size.height)
        }
        return [
            "// Calibrated CDDiscmanLayout (skin_cd_discman_shell, 703×849, aspect = 0.8280)",
            String(format: "    public var discCenter        = CGPoint(x: %.3f, y: %.3f)", discCenter.x, discCenter.y),
            String(format: "    public var discDiameterRatio: CGFloat = %.3f", discDiameterRatio),
            String(format: "    public var lidDiameterRatio:  CGFloat = %.3f", lidDiameterRatio),
            fmtRect("lcdRect", lcdRect),
            fmtRect("openLatchRect", openLatchRect),
            fmtRect("btnPrev", btnPrev),
            fmtRect("btnPlayPause", btnPlayPause),
            fmtRect("btnStop", btnStop),
            fmtRect("btnNext", btnNext),
            fmtRect("btnEject", btnEject)
        ].joined(separator: "\n")
    }
}

public struct CD100Layout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 1.3303 // 870 × 654
    public var bayRect = CGRect(x: 0.064, y: 0.056, width: 0.436, height: 0.562)
    public var discCenter = CGPoint(x: 0.285, y: 0.342)
    public var discDiameterRatio: CGFloat = 0.382    // relative to plate width
    public var openCloseButton = CGRect(x: 0.812, y: 0.482, width: 0.122, height: 0.066)
    public var ledMatrixRect = CGRect(x: 0.066, y: 0.678, width: 0.870, height: 0.138)

    // 5 Invisible Bottom Mechanical Key Hotspots
    public var btnPlayPause = CGRect(x: 0.064, y: 0.876, width: 0.160, height: 0.068)
    public var btnPrev = CGRect(x: 0.314, y: 0.876, width: 0.158, height: 0.068)
    public var btnNext = CGRect(x: 0.506, y: 0.876, width: 0.120, height: 0.068)
    public var btnFav = CGRect(x: 0.660, y: 0.876, width: 0.120, height: 0.068)
    public var btnRepeat = CGRect(x: 0.814, y: 0.876, width: 0.120, height: 0.068)

    public init() {}

    public func exportSwiftCode() -> String {
        func fmtRect(_ name: String, _ r: CGRect) -> String {
            String(format: "    public var %-16@ = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", (name as NSString), r.origin.x, r.origin.y, r.size.width, r.size.height)
        }
        return [
            "// Calibrated CD100Layout (skin_cd_100_shell, 870×654, aspect = 1.3303)",
            fmtRect("bayRect", bayRect),
            String(format: "    public var discCenter        = CGPoint(x: %.3f, y: %.3f)", discCenter.x, discCenter.y),
            String(format: "    public var discDiameterRatio: CGFloat = %.3f", discDiameterRatio),
            fmtRect("openCloseButton", openCloseButton),
            fmtRect("ledMatrixRect", ledMatrixRect),
            fmtRect("btnPlayPause", btnPlayPause),
            fmtRect("btnPrev", btnPrev),
            fmtRect("btnNext", btnNext),
            fmtRect("btnFav", btnFav),
            fmtRect("btnRepeat", btnRepeat)
        ].joined(separator: "\n")
    }
}

// MARK: - 2. Full-Window Classic CD Player View

public struct CDPlayerSkinView: View {
    @ObservedObject var store: TapeAmpStore

    private enum RightTab: Int, CaseIterable {
        case cdRack = 0
        case queue = 1
        case lyrics = 2
        case comments = 3
    }

    private enum DiscSwapPhase {
        case idle
        case ejecting
        case loading
    }

    @State private var mujiLayout = CDMujiLayout()
    @State private var discmanLayout = CDDiscmanLayout()
    @State private var cd100Layout = CD100Layout()

    @State private var plateImage: NSImage?
    @State private var plateSourceLabel: String = "内置底图"

    // Lid states for clamshell models (0.0 = closed, 1.0 = flipped -106° open)
    @State private var isDiscmanLidOpen: Bool = false
    @State private var isCD100LidOpen: Bool = false

    // 3-Phase Album Disc Swap Animation State
    @State private var swapPhase: DiscSwapPhase = .idle
    @State private var discOffsetXRatio: CGFloat = 0.0
    @State private var discOffsetYRatio: CGFloat = 0.0
    @State private var discLiftScale: CGFloat = 1.0
    @State private var discOpacity: Double = 1.0
    @State private var discShadowBoost: CGFloat = 0.0
    @State private var displayedArtwork: NSImage?
    @State private var lastAlbumKey: String = ""
    @State private var lastSwapTimestamp: CFAbsoluteTime = 0
    @State private var swapTask: Task<Void, Never>?

    // Calibration Debug Mode (⌥⌘D)
    @State private var isCalibrationMode: Bool = false
    @State private var selectedCalibrationID: String? = "discBounds"
    @State private var cursorNormalized: CGPoint?

    // Collapsible Right CD Rack / Queue / Lyrics / Comments Pane
    @State private var showRightPane: Bool = true
    @State private var rightTab: RightTab = .cdRack
    @State private var rackSearchQuery: String = ""
    @FocusState private var isRackSearchFocused: Bool

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var style: CDPlayerStyle { store.cdPlayerStyle }
    private var isDarkDesk: Bool { style.isDarkDesk }

    private var accentColor: Color {
        switch style {
        case .muji: return Color(hex: "#d97706")
        case .discman: return Color(hex: "#38bdf8")
        case .cd100: return Color(hex: "#16a34a")
        }
    }

    private var deskPrimaryText: Color {
        isDarkDesk ? Color(hex: "#f1f5f9") : Color(hex: "#1e293b")
    }

    private var deskSecondaryText: Color {
        isDarkDesk ? Color(hex: "#94a3b8") : Color(hex: "#64748b")
    }

    private var deskControlSurface: Color {
        isDarkDesk ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private var deskBorderColor: Color {
        isDarkDesk ? Color.white.opacity(0.10) : Color.black.opacity(0.09)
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
            // LEFT: Studio Desk Stage (Top Bar + Hardware Plate + Calibration + Quiet Bottom Controls)
            VStack(spacing: 0) {
                topDeskToolbar

                Spacer(minLength: 4)

                CDHardwareSandwichStage(
                    store: store,
                    style: style,
                    plateImage: plateImage,
                    mujiLayout: $mujiLayout,
                    discmanLayout: $discmanLayout,
                    cd100Layout: $cd100Layout,
                    isDiscmanLidOpen: $isDiscmanLidOpen,
                    isCD100LidOpen: $isCD100LidOpen,
                    displayedArtwork: displayedArtwork ?? store.currentArtworkImage,
                    isSwappingDisc: swapPhase != .idle,
                    discOffsetXRatio: discOffsetXRatio,
                    discOffsetYRatio: discOffsetYRatio,
                    discLiftScale: discLiftScale,
                    discOpacity: discOpacity,
                    discShadowBoost: discShadowBoost,
                    isCalibrationMode: isCalibrationMode,
                    selectedCalibrationID: $selectedCalibrationID,
                    cursorNormalized: $cursorNormalized
                )
                .padding(.top, style == .muji ? 12 : 10)
                .padding(.bottom, style == .muji ? 72 : 10)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isCalibrationMode {
                    calibrationInspectorBar
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                Spacer(minLength: 2)

                bottomControlBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(deskBackdrop.ignoresSafeArea())

            // RIGHT: Collapsible CD Rack / Queue / Lyrics / Comments Pane
            if showRightPane {
                Rectangle()
                    .fill(deskBorderColor)
                    .frame(width: 1)

                rightCollectorPane
                    .frame(width: 332)
                    .transition(.move(edge: .trailing))
            }
        }
        .preferredColorScheme(isDarkDesk ? .dark : .light)
        .background(hiddenKeyboardBridge)
        .onAppear {
            reloadPlate(force: false)
            displayedArtwork = store.currentArtworkImage
            lastAlbumKey = store.currentTrack?.album ?? ""
        }
        .onDisappear {
            swapTask?.cancel()
            swapTask = nil
        }
        .onChange(of: store.cdPlayerStyle) { _, _ in
            reloadPlate(force: false)
            selectedCalibrationID = "discBounds"
        }
        .onChange(of: store.currentArtworkImage) { _, newImg in
            if swapPhase != .ejecting {
                displayedArtwork = newImg
            }
        }
        .onChange(of: store.currentTrack?.album) { _, newAlbum in
            let nextKey = newAlbum ?? ""
            guard !nextKey.isEmpty, !lastAlbumKey.isEmpty, nextKey != lastAlbumKey else {
                lastAlbumKey = nextKey
                return
            }
            lastAlbumKey = nextKey
            triggerAlbumDiscSwap()
        }
        .onChange(of: store.hardwareSwapTrigger) { _, _ in
            if store.activeSkin == .cdPlayer {
                triggerAlbumDiscSwap()
            }
        }
    }

    // MARK: - Studio Desk Backdrop

    @ViewBuilder
    private var deskBackdrop: some View {
        switch style {
        case .muji:
            // Sunlit warm matte architectural gallery wall for wall-mounted MUJI CPD-4
            LinearGradient(
                colors: [
                    Color(red: 0.955, green: 0.949, blue: 0.933),
                    Color(red: 0.910, green: 0.902, blue: 0.882)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .discman:
            // Sleek nocturnal obsidian-slate studio desk with subtle ambient album halo
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.088, green: 0.098, blue: 0.132),
                        Color(red: 0.048, green: 0.054, blue: 0.076)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [
                        store.ambientPrimaryColor.opacity(0.22),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 30,
                    endRadius: 380
                )
            }
        case .cd100:
            // Bright minimalist 1982 European audio studio table
            LinearGradient(
                colors: [
                    Color(red: 0.912, green: 0.922, blue: 0.938),
                    Color(red: 0.842, green: 0.858, blue: 0.882)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    // MARK: - Top Desk Toolbar (3-Model Pill + 校准 + ◫ Rack + 换肤)

    private var topDeskToolbar: some View {
        HStack(spacing: 8) {
            Spacer().frame(width: 72) // macOS traffic lights breathing room

            // 3-Model Classic CD Player Switcher Pill
            HStack(spacing: 2) {
                ForEach(CDPlayerStyle.allCases) { candidate in
                    let active = store.cdPlayerStyle == candidate
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            store.cdPlayerStyle = candidate
                        }
                    }) {
                        Text(candidate.shortLabel)
                            .font(.system(size: 11, weight: active ? .bold : .medium))
                            .foregroundColor(active ? .white : deskSecondaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule()
                                    .fill(active ? accentColor : Color.clear)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(
                Capsule()
                    .fill(deskControlSurface)
                    .overlay(Capsule().stroke(deskBorderColor, lineWidth: 0.8))
            )

            Spacer(minLength: 4)

            // 校准 (⌥⌘D)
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
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(
                    isCalibrationMode
                        ? Color(hex: "#22c55e").opacity(isDarkDesk ? 0.26 : 0.18)
                        : deskControlSurface
                )
                .foregroundColor(
                    isCalibrationMode
                        ? (isDarkDesk ? Color(hex: "#86efac") : Color(hex: "#15803d"))
                        : deskPrimaryText.opacity(0.84)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isCalibrationMode ? Color(hex: "#22c55e").opacity(0.65) : deskBorderColor, lineWidth: 0.9)
                )
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .help("开启/关闭归一化坐标校准 Debug 模式 (⌥⌘D)")

            // ◫ Right CD Rack Toggle
            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showRightPane.toggle()
                }
            }) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 12.5))
                    .foregroundColor(showRightPane ? accentColor : deskSecondaryText)
                    .frame(width: 28, height: 26)
                    .background(deskControlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(deskBorderColor, lineWidth: 0.8))
                    .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .help(showRightPane ? "收起右侧 CD 碟架" : "展开右侧 CD 碟架")

            // 换肤 (⌘⇧T)
            Button(action: { store.showSkinPopover.toggle() }) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 12))
                    .foregroundColor(deskPrimaryText.opacity(0.86))
                    .frame(width: 28, height: 26)
                    .background(deskControlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(deskBorderColor, lineWidth: 0.8))
                    .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .help("切换皮肤外观 (⌘⇧T)")
            .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(
                    store: store,
                    palette: SkinPalette.resolve(
                        skin: isDarkDesk ? .cdPlayer : .liquidLight,
                        ambientPrimary: store.ambientPrimaryColor,
                        ambientAccent: accentColor,
                        custom: store.customTheme
                    )
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    // MARK: - Quiet Bottom Control Bar (Full 10-Slot Control Parity!)

    private var bottomControlBar: some View {
        VStack(spacing: 7) {
            // Row 1: Now Playing Metadata + Isolated Live Draggable Scrubber
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Text(store.currentTrack?.title ?? "等待放入 CD 专辑")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(deskPrimaryText)
                        .lineLimit(1)

                    if let track = store.currentTrack {
                        Text("· \(track.artist)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(deskSecondaryText)
                            .lineLimit(1)

                        Text(track.specBadge)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(accentColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(isDarkDesk ? 0.16 : 0.12))
                            .cornerRadius(4)
                            .fixedSize()
                    }
                }
                .layoutPriority(1)

                CDLiveScrubberView(
                    clock: store.clock,
                    accent: accentColor,
                    trackBg: isDarkDesk ? Color.white.opacity(0.14) : Color.black.opacity(0.12),
                    textColor: deskSecondaryText
                ) { targetSec in
                    store.seek(to: targetSec)
                }
                .frame(minWidth: 145, maxWidth: 280)
            }

            // Row 2: Full 10-Slot Controls (Library, Heart, Shuffle, Repeat, Transport, EQ/DAC, Volume+Mute, [词], Mini CD)
            HStack(spacing: 6) {
                // 🗂 曲库 ⌘L
                Button(action: { store.onToggleLibraryWindow?() }) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "books.vertical")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("曲库")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("⌘L")
                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                            .foregroundColor(deskSecondaryText)
                    }
                    .foregroundColor(deskPrimaryText.opacity(0.9))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 4)
                    .background(deskControlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(deskBorderColor, lineWidth: 0.8))
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("打开 / 收起独立曲库窗口 (⌘L)")

                // Heart
                if let track = store.currentTrack {
                    Button(action: { store.toggleFavorite(for: track) }) {
                        Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 12))
                            .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : deskSecondaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                } else {
                    Image(systemName: "heart")
                        .font(.system(size: 12))
                        .foregroundColor(deskSecondaryText.opacity(0.4))
                        .frame(width: 20, height: 22)
                }

                // Shuffle
                Button(action: { store.isShuffled.toggle() }) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(store.isShuffled ? accentColor : deskSecondaryText)
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(store.isShuffled ? "随机播放：开启" : "随机播放：关闭")

                // Repeat 3-State
                Button(action: { store.cycleRepeatMode() }) {
                    Image(systemName: store.repeatMode.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(store.repeatMode == .off ? deskSecondaryText : accentColor)
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("循环模式：\(store.repeatMode.rawValue)")

                // Subtle inline transport (handy for MUJI Prev/Next as well as quick reach)
                HStack(spacing: 3) {
                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 10))
                            .foregroundColor(deskPrimaryText.opacity(0.8))
                            .frame(width: 18, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(accentColor)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.playbackState == .playing ? "暂停" : "播放")

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 10))
                            .foregroundColor(deskPrimaryText.opacity(0.8))
                            .frame(width: 18, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(deskControlSurface)
                .cornerRadius(6)

                Spacer(minLength: 2)

                // EQ / DAC
                Button(action: { store.showAudioSettingsSheet = true }) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10, weight: .semibold))
                        Text(store.isEQEnabled ? "EQ·\(store.activeEQShortLabel)" : "EQ/DAC")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(store.isEQEnabled ? accentColor : deskPrimaryText.opacity(0.82))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 4)
                    .background(store.isEQEnabled ? accentColor.opacity(isDarkDesk ? 0.18 : 0.12) : deskControlSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(store.isEQEnabled ? accentColor.opacity(0.5) : deskBorderColor, lineWidth: 0.8)
                    )
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("均衡器与高解析 DAC 信号路径设置")

                // Volume Slider + Mute
                CDCompactVolumeControl(
                    volume: store.volume,
                    accent: accentColor,
                    secondaryText: deskSecondaryText,
                    onToggleMute: { store.toggleMute() },
                    onChangeVolume: { store.setVolume($0) }
                )

                // [词] Desktop Lyrics Toggle
                CDDesktopLyricsToggle(
                    store: store,
                    accent: accentColor,
                    secondaryText: deskSecondaryText
                )

                // 迷你 CD 机
                Button(action: { store.onToggleMiniPlayer?() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "pip.enter")
                            .font(.system(size: 10, weight: .semibold))
                        Text("迷你 CD 机")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(deskPrimaryText.opacity(0.86))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 4)
                    .background(deskControlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(deskBorderColor, lineWidth: 0.8))
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("切换迷你 CD 唱机模式 (⌘⇧M)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            (isDarkDesk ? Color.black.opacity(0.30) : Color.white.opacity(0.55))
                .overlay(alignment: .top) {
                    Rectangle().fill(deskBorderColor).frame(height: 1)
                }
        )
    }

    // MARK: - Interactive Calibration Inspector Bar (⌥⌘D)

    private var calibrationInspectorBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Label("坐标校准 · \(style.rawValue)", systemImage: "viewfinder.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(hex: "#86efac"))

                Text("(\(plateSourceLabel))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))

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
                    if let url = SkinPlateAssetLoader.shared.importPlateInteractive(targetBaseName: style.plateAssetName) {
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
                    store.showTemporaryBanner("已重新检测底图：\(plateSourceLabel)")
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("重置默认") {
                    resetActiveLayout()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("复制 Swift 坐标") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(exportActiveLayoutSwiftCode(), forType: .string)
                    store.showTemporaryBanner("已复制 \(style.rawValue) 归一化坐标代码")
                }
                .font(.system(size: 10.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#16a34a"))
                .controlSize(.small)
            }

            HStack {
                Text("拖动线框移动位置，拖动选中框右下角白点缩放；当前读取 `Assets/Skins/\(style.plateAssetName).png` 或用户皮肤目录。")
                    .font(.system(size: 9.8))
                    .foregroundColor(.white.opacity(0.68))
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.76))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(hex: "#22c55e").opacity(0.5), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    // MARK: - Collapsible Right Panel (CD 碟架 / 队列 / 歌词 / 热评)

    private var rightCollectorPane: some View {
        let panePalette = SkinPalette.resolve(
            skin: isDarkDesk ? .cdPlayer : .liquidLight,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: accentColor,
            custom: store.customTheme
        )
        let paneBg: Color = isDarkDesk
            ? Color(red: 0.062, green: 0.070, blue: 0.094).opacity(0.95)
            : Color.white.opacity(0.76)

        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                rightTabButton("CD 碟架", tab: .cdRack)
                rightTabButton("队列", tab: .queue)
                rightTabButton("歌词", tab: .lyrics)
                if commentsPluginID != nil {
                    rightTabButton("热评", tab: .comments)
                }
            }
            .padding(10)

            Rectangle()
                .fill(deskBorderColor)
                .frame(height: 1)

            switch rightTab {
            case .cdRack:
                cdAlbumRackContent
            case .queue:
                PlayQueueDrawerView(store: store, palette: panePalette)
            case .lyrics:
                SyncedLyricsView(store: store, palette: panePalette)
            case .comments:
                if let pid = commentsPluginID {
                    NetEaseCommentsPanelView(store: store, pluginId: pid, palette: panePalette)
                } else {
                    cdAlbumRackContent
                }
            }
        }
        .background(paneBg)
    }

    private func rightTabButton(_ title: String, tab: RightTab) -> some View {
        let active = rightTab == tab
        return Button(title) {
            rightTab = tab
            if tab == .comments, let pid = commentsPluginID {
                store.loadCommentsForCurrentTrack(pluginId: pid)
            }
        }
        .font(.system(size: 11.5, weight: active ? .bold : .medium))
        .foregroundColor(active ? .white : deskSecondaryText)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(active ? accentColor : Color.clear)
        .cornerRadius(7)
        .buttonStyle(.plain)
    }

    private var cdAlbumRackContent: some View {
        VStack(spacing: 8) {
            // Search Bar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(deskSecondaryText)
                TextField("搜索 CD 专辑、艺术家…", text: $rackSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(deskPrimaryText)
                    .focused($isRackSearchFocused)
                if !rackSearchQuery.isEmpty {
                    Button(action: { rackSearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(deskSecondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(deskControlSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(deskBorderColor, lineWidth: 0.7))
            .cornerRadius(8)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            HStack {
                Text("CD 收藏碟架（\(filteredAlbums.count)）")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(deskSecondaryText)
                Spacer()
                Button("换碟演示") {
                    triggerAlbumDiscSwap()
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(accentColor)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            if filteredAlbums.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "opticaldisc")
                        .font(.system(size: 32, weight: .light))
                        .foregroundColor(deskSecondaryText.opacity(0.45))
                    Text(store.albums.isEmpty ? "曲库尚无专辑" : "未找到匹配的 CD 专辑")
                        .font(.system(size: 12))
                        .foregroundColor(deskSecondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                        spacing: 12
                    ) {
                        ForEach(filteredAlbums) { album in
                            let isCurrent = store.currentTrack?.album == album.album
                            Button(action: {
                                store.playAlbum(album, triggerTapeSwap: true)
                            }) {
                                VStack(spacing: 7) {
                                    // Miniature Circular CD Disc Card
                                    ZStack {
                                        AsyncArtworkView(
                                            artworkKey: album.sampleArtworkKey,
                                            localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                                            size: 96,
                                            cornerRadius: 48
                                        )
                                        .clipShape(CDDiscAnnulusShape(holeRatio: 0.165))

                                        // Subtle iridescent sheen + clear acrylic clamping hub
                                        CDDiscAnnulusShape(holeRatio: 0.165)
                                            .fill(
                                                AngularGradient(
                                                    colors: [
                                                        Color.white.opacity(0.14),
                                                        Color.cyan.opacity(0.08),
                                                        Color.clear,
                                                        Color.pink.opacity(0.08),
                                                        Color.white.opacity(0.14)
                                                    ],
                                                    center: .center
                                                )
                                            )
                                            .frame(width: 96, height: 96)

                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.45), lineWidth: 5)
                                            .frame(width: 28, height: 28)

                                        Circle()
                                            .strokeBorder(isCurrent ? accentColor : Color.white.opacity(0.32), lineWidth: isCurrent ? 2.0 : 0.9)
                                            .frame(width: 96, height: 96)
                                    }
                                    .shadow(
                                        color: isCurrent ? accentColor.opacity(0.36) : Color.black.opacity(isDarkDesk ? 0.42 : 0.16),
                                        radius: isCurrent ? 9 : 6,
                                        y: 3
                                    )

                                    VStack(spacing: 2) {
                                        Text(album.album)
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundColor(deskPrimaryText)
                                            .lineLimit(1)
                                        Text(album.albumArtist)
                                            .font(.system(size: 10))
                                            .foregroundColor(deskSecondaryText)
                                            .lineLimit(1)
                                        HStack(spacing: 4) {
                                            Text("\(album.trackCount) 首")
                                                .font(.system(size: 9, design: .monospaced))
                                                .foregroundColor(deskSecondaryText.opacity(0.85))
                                            if let hr = album.hiResBadge {
                                                Text(hr)
                                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                    .foregroundColor(accentColor)
                                            }
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isCurrent ? accentColor.opacity(isDarkDesk ? 0.16 : 0.11) : deskControlSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(isCurrent ? accentColor.opacity(0.65) : deskBorderColor, lineWidth: isCurrent ? 1.2 : 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 14)
                }
            }
        }
    }

    // MARK: - Hidden Keyboard Shortcuts (⌥⌘D Calibration)

    private var hiddenKeyboardBridge: some View {
        Group {
            Button("") {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isCalibrationMode.toggle()
                }
            }
            .keyboardShortcut("d", modifiers: [.option, .command])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Plate Loading, Calibration Reset/Export & 3-Phase Album Disc Swap

    private func reloadPlate(force: Bool) {
        let asset = style.plateAssetName
        if let loaded = SkinPlateAssetLoader.shared.loadPlate(named: asset, forceReload: force) {
            plateImage = loaded.image
            if loaded.sourceURL.path.contains("Application Support") {
                plateSourceLabel = "热替换 PNG"
            } else {
                plateSourceLabel = "高清 PNG 底图"
            }
        } else {
            plateImage = nil
            plateSourceLabel = "矢量底图 · ⌥⌘D 导入 PNG"
        }
    }

    private func resetActiveLayout() {
        switch style {
        case .muji: mujiLayout = CDMujiLayout()
        case .discman: discmanLayout = CDDiscmanLayout()
        case .cd100: cd100Layout = CD100Layout()
        }
    }

    private func exportActiveLayoutSwiftCode() -> String {
        switch style {
        case .muji: return mujiLayout.exportSwiftCode()
        case .discman: return discmanLayout.exportSwiftCode()
        case .cd100: return cd100Layout.exportSwiftCode()
        }
    }

    /// Smooth physical 3-phase disc swap tailored to each hardware model:
    /// - MUJI: pauses -> lifts & slides right with drop shadow -> new CD glides in from right onto 3-ball spindle -> spins up
    /// - Discman & CD100: lid flips open (-106°) -> CD lifts out -> new CD drops onto spindle -> lid closes -> spins up
    private func triggerAlbumDiscSwap() {
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastSwapTimestamp < 0.14 { return }
        lastSwapTimestamp = now

        swapTask?.cancel()
        let activeStyle = style
        let wasDiscmanOpen = isDiscmanLidOpen
        let wasCD100Open = isCD100LidOpen

        swapTask = Task { @MainActor in
            swapPhase = .ejecting

            switch activeStyle {
            case .muji:
                // Phase 1: Lift slightly off spindle & slide right with drop shadow
                withAnimation(.easeIn(duration: 0.28)) {
                    discLiftScale = 1.07
                    discShadowBoost = 1.0
                    discOffsetXRatio = 0.56
                    discOffsetYRatio = -0.04
                    discOpacity = 0.0
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }

                // Phase 2: Swap artwork off-stage right
                swapPhase = .loading
                displayedArtwork = store.currentArtworkImage
                discOffsetXRatio = 0.58
                discOffsetYRatio = -0.04
                discLiftScale = 1.07
                discShadowBoost = 1.0
                discOpacity = 0.0

                try? await Task.sleep(nanoseconds: 35_000_000)
                guard !Task.isCancelled else { return }

                // Phase 3: New CD glides in from right & locks down onto 3-ball stainless spindle
                withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
                    discOffsetXRatio = 0.0
                    discOffsetYRatio = 0.0
                    discOpacity = 1.0
                }
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled else { return }

                withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                    discLiftScale = 1.0
                    discShadowBoost = 0.0
                }
                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled else { return }
                swapPhase = .idle

            case .discman, .cd100:
                // Phase 1A: Flip translucent lid smoothly open (-106°)
                withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
                    if activeStyle == .discman {
                        isDiscmanLidOpen = true
                    } else {
                        isCD100LidOpen = true
                    }
                }
                try? await Task.sleep(nanoseconds: 290_000_000)
                guard !Task.isCancelled else { return }

                // Phase 1B: Lift current CD up & out of optical bay
                withAnimation(.easeIn(duration: 0.24)) {
                    discLiftScale = 1.09
                    discShadowBoost = 1.0
                    discOffsetYRatio = -0.24
                    discOpacity = 0.0
                }
                try? await Task.sleep(nanoseconds: 260_000_000)
                guard !Task.isCancelled else { return }

                // Phase 2: Swap album cover & position new CD above spindle
                swapPhase = .loading
                displayedArtwork = store.currentArtworkImage
                discOffsetXRatio = 0.0
                discOffsetYRatio = -0.24
                discLiftScale = 1.09
                discShadowBoost = 1.0
                discOpacity = 0.0

                try? await Task.sleep(nanoseconds: 35_000_000)
                guard !Task.isCancelled else { return }

                // Phase 3A: Drop new album CD smoothly onto spindle
                withAnimation(.spring(response: 0.38, dampingFraction: 0.76)) {
                    discOffsetYRatio = 0.0
                    discLiftScale = 1.0
                    discShadowBoost = 0.0
                    discOpacity = 1.0
                }
                try? await Task.sleep(nanoseconds: 320_000_000)
                guard !Task.isCancelled else { return }

                // Phase 3B: Close frosted lid smoothly (unless user had pinned it open)
                withAnimation(.spring(response: 0.44, dampingFraction: 0.80)) {
                    if activeStyle == .discman && !wasDiscmanOpen {
                        isDiscmanLidOpen = false
                    } else if activeStyle == .cd100 && !wasCD100Open {
                        isCD100LidOpen = false
                    }
                }
                try? await Task.sleep(nanoseconds: 220_000_000)
                guard !Task.isCancelled else { return }
                swapPhase = .idle
            }
        }
    }
}

// MARK: - 3. Core 3-Model Hardware Sandwich Stage

private struct CDHardwareSandwichStage: View {
    @ObservedObject var store: TapeAmpStore
    let style: CDPlayerStyle
    let plateImage: NSImage?
    @Binding var mujiLayout: CDMujiLayout
    @Binding var discmanLayout: CDDiscmanLayout
    @Binding var cd100Layout: CD100Layout
    @Binding var isDiscmanLidOpen: Bool
    @Binding var isCD100LidOpen: Bool

    let displayedArtwork: NSImage?
    let isSwappingDisc: Bool
    let discOffsetXRatio: CGFloat
    let discOffsetYRatio: CGFloat
    let discLiftScale: CGFloat
    let discOpacity: Double
    let discShadowBoost: CGFloat

    let isCalibrationMode: Bool
    @Binding var selectedCalibrationID: String?
    @Binding var cursorNormalized: CGPoint?

    private var effectiveAspectRatio: CGFloat {
        if let img = plateImage, img.size.height > 1 {
            return img.size.width / img.size.height
        }
        switch style {
        case .muji: return mujiLayout.fallbackAspectRatio
        case .discman: return discmanLayout.fallbackAspectRatio
        case .cd100: return cd100Layout.fallbackAspectRatio
        }
    }

    private var shouldSpinCD: Bool {
        store.shouldAnimateVisuals && !isSwappingDisc
    }

    private var cdAngularSpeedDegPerSec: Double {
        switch style {
        case .muji: return 42.0
        case .discman: return 54.0
        case .cd100: return 48.0
        }
    }

    var body: some View {
        Color.clear
            .aspectRatio(effectiveAspectRatio, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let plateSize = geo.size
                    ZStack {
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
                                fallbackPlateView(for: style)
                                    .frame(width: plateSize.width, height: plateSize.height)
                                    .drawingGroup()
                            }
                        }
                        .shadow(
                            color: Color.black.opacity(style.isDarkDesk ? 0.58 : 0.24),
                            radius: style == .muji ? 22 : 26,
                            y: style == .muji ? 14 : 14
                        )
                        .allowsHitTesting(false)
                        .zIndex(0)

                        // ====================================================
                        // LAYER 2 & 3: Model-Specific Dynamic Layers + Lids + Hotspots
                        // ====================================================
                        switch style {
                        case .muji:
                            mujiDynamicAndInteractiveLayers(plateSize: plateSize)
                        case .discman:
                            discmanDynamicAndInteractiveLayers(plateSize: plateSize)
                        case .cd100:
                            cd100DynamicAndInteractiveLayers(plateSize: plateSize)
                        }

                        // ====================================================
                        // LAYER 4 (Debug · ⌥⌘D): Interactive Calibration Overlay
                        // ====================================================
                        if isCalibrationMode {
                            SkinCalibrationDebugOverlay(
                                plateSize: plateSize,
                                rectItems: calibrationRectItems(plateSize: plateSize),
                                pointItems: calibrationPointItems,
                                selectedID: $selectedCalibrationID,
                                cursorNormalized: $cursorNormalized
                            )
                            .zIndex(60)
                        }
                    }
                    .frame(width: plateSize.width, height: plateSize.height)
                }
            }
    }

    // MARK: - Model 1: MUJI CPD-4 Dynamic & Pull-Cord Layers

    @ViewBuilder
    private func mujiDynamicAndInteractiveLayers(plateSize: CGSize) -> some View {
        let discCenterPx = mujiLayout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * mujiLayout.discDiameterRatio
        let ledPx = mujiLayout.statusLEDCenter.denormalized(in: plateSize)
        let ledDiameter = max(4.5, plateSize.width * mujiLayout.statusLEDRadius * 2.0)

        let restLen = max(48, min(86, plateSize.height * 0.155))
        let cordCanvasH = restLen + MUJIElasticPullCordView.extraStretchAllowance

        // 2A) Exposed Spinning Album CD with 3-Phase Lift-Slide Swap (elevates above spindle while lifted!)
        SpinningAlbumCDView(
            artwork: displayedArtwork,
            albumTitle: store.currentTrack?.album ?? "MUJI CD",
            diameter: discDiameter,
            shouldSpin: shouldSpinCD,
            angularSpeedDegPerSec: cdAngularSpeedDegPerSec,
            isLidOpen: true, // Always bare open-air disc on MUJI!
            holeRatio: 0.148
        )
        .scaleEffect(discLiftScale)
        .shadow(
            color: Color.black.opacity(0.22 + Double(discShadowBoost) * 0.24),
            radius: 5 + discShadowBoost * 16,
            x: discShadowBoost * 5,
            y: 3 + discShadowBoost * 12
        )
        .opacity(discOpacity)
        .position(
            x: discCenterPx.x + plateSize.width * discOffsetXRatio,
            y: discCenterPx.y + plateSize.height * discOffsetYRatio
        )
        .allowsHitTesting(false)
        .zIndex(isSwappingDisc ? 4 : 2)

        // 2B) Authentic 3-Ball Stainless Steel Clamping Spindle Hub (sits inside CD center!)
        MUJIThreeBallSpindleView(diameter: discDiameter * 0.155)
            .position(discCenterPx)
            .allowsHitTesting(false)
            .zIndex(3)

        // 2C) Minimalist Status Power LED at top-right (0.939, 0.055)
        CDStatusLEDView(
            isActive: store.playbackState == .playing,
            isStandby: store.currentTrack != nil,
            activeColor: Color(hex: "#22c55e"),
            diameter: ledDiameter
        )
        .position(ledPx)
        .allowsHitTesting(false)
        .zIndex(5)

        // 3A) Dynamic Elastic Pull-Cord Hanging Directly Below Bottom-Center of MUJI Square Casing!
        if !isCalibrationMode {
            MUJIElasticPullCordView(
                cordRestLength: restLen,
                isPlaying: store.playbackState == .playing
            ) {
                store.togglePlayPause()
            }
            .position(
                x: plateSize.width * 0.500,
                y: (plateSize.height - 2) + cordCanvasH * 0.5
            )
            .zIndex(12)
        }
    }

    // MARK: - Model 2: Discman Clamshell Dynamic, Frosted Flip-Up Lid & Crescent Keys

    @ViewBuilder
    private func discmanDynamicAndInteractiveLayers(plateSize: CGSize) -> some View {
        let discCenterPx = discmanLayout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * discmanLayout.discDiameterRatio
        let lidDiameter = plateSize.width * discmanLayout.lidDiameterRatio
        let lcdFrame = discmanLayout.lcdRect.denormalized(in: plateSize)

        // 2A) Optical Pickup Laser Lens Detail (visible under clear ring & during open-lid swap!)
        CDLaserPickupBayHint(
            diameter: discDiameter,
            isActive: store.playbackState == .playing || isDiscmanLidOpen
        )
        .position(discCenterPx)
        .allowsHitTesting(false)
        .zIndex(1)

        // 2B) Spinning Album CD (softly diffused through frosted polycarbonate when closed; 100% HD crystal-clear when open!)
        SpinningAlbumCDView(
            artwork: displayedArtwork,
            albumTitle: store.currentTrack?.album ?? "DISCMAN",
            diameter: discDiameter,
            shouldSpin: shouldSpinCD,
            angularSpeedDegPerSec: cdAngularSpeedDegPerSec,
            isLidOpen: isDiscmanLidOpen,
            holeRatio: 0.145
        )
        .blur(radius: isDiscmanLidOpen ? 0.0 : 3.2)
        .scaleEffect(discLiftScale)
        .shadow(
            color: Color.black.opacity(0.28 + Double(discShadowBoost) * 0.25),
            radius: 4 + discShadowBoost * 16,
            y: 2 + discShadowBoost * 12
        )
        .opacity(discOpacity)
        .position(
            x: discCenterPx.x + plateSize.width * discOffsetXRatio,
            y: discCenterPx.y + plateSize.height * discOffsetYRatio
        )
        .allowsHitTesting(false)
        .zIndex(isSwappingDisc ? 4 : 2)

        // 2C) Center Spindle Cap
        CDCompactSpindleCap(diameter: discDiameter * 0.145, darkMetal: true)
            .position(discCenterPx)
            .allowsHitTesting(false)
            .zIndex(3)

        // 2D) Isolated Dark-on-Sage Monochrome LCD Display (ONLY this leaf observes clock!)
        DiscmanLiveLCDView(store: store, clock: store.clock)
            .frame(width: max(32, lcdFrame.width), height: max(12, lcdFrame.height))
            .clipShape(RoundedRectangle(cornerRadius: max(2, lcdFrame.height * 0.14), style: .continuous))
            .position(lcdFrame.centerPoint)
            .allowsHitTesting(false)
            .zIndex(4)

        // 3A) Authentic Translucent Frosted Polycarbonate Flip-Up Lid (-106° anchored at top hinge!)
        DiscmanFrostedFlipLid(diameter: lidDiameter)
            .modifier(CDFlipLidEffect(openProgress: isDiscmanLidOpen ? 1.0 : 0.0))
            .position(discCenterPx)
            .allowsHitTesting(false)
            .zIndex(8)

        // 3B) Clickable Circular Disc-Bay Window Toggle + Open Latch + 5 Crescent Key Hotspots
        if !isCalibrationMode {
            // Clicking frosted window (or exposed disc bay) smoothly flips the lid open/closed
            CDLidTapTarget(
                tooltip: isDiscmanLidOpen ? "合上磨砂顶盖" : "翻开磨砂顶盖 · 检视高清碟面",
                isCircle: true
            ) {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                    isDiscmanLidOpen.toggle()
                }
            }
            .frame(width: lidDiameter, height: lidDiameter)
            .position(discCenterPx)
            .zIndex(9)

            Group {
                NormalizedHotspotButton(
                    normalizedRect: discmanLayout.openLatchRect,
                    plateSize: plateSize,
                    tooltip: isDiscmanLidOpen ? "OPEN · 合上顶盖" : "OPEN · 翻开顶盖",
                    shape: .roundedRect(5)
                ) {
                    withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                        isDiscmanLidOpen.toggle()
                    }
                }

                NormalizedHotspotButton(
                    normalizedRect: discmanLayout.btnPrev,
                    plateSize: plateSize,
                    tooltip: "上一曲",
                    shape: .capsule
                ) { store.playPreviousTrack() }

                NormalizedHotspotButton(
                    normalizedRect: discmanLayout.btnPlayPause,
                    plateSize: plateSize,
                    tooltip: store.playbackState == .playing ? "暂停" : "播放",
                    shape: .capsule
                ) { store.togglePlayPause() }

                NormalizedHotspotButton(
                    normalizedRect: discmanLayout.btnStop,
                    plateSize: plateSize,
                    tooltip: "停止",
                    shape: .capsule
                ) { store.audioEngine.stop() }

                NormalizedHotspotButton(
                    normalizedRect: discmanLayout.btnNext,
                    plateSize: plateSize,
                    tooltip: "下一曲",
                    shape: .capsule
                ) { store.playNextTrack() }

                NormalizedHotspotButton(
                    normalizedRect: discmanLayout.btnEject,
                    plateSize: plateSize,
                    tooltip: isDiscmanLidOpen ? "合上磨砂顶盖" : "翻开磨砂顶盖",
                    shape: .capsule
                ) {
                    withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                        isDiscmanLidOpen.toggle()
                    }
                }
            }
            .zIndex(12)
        }
    }

    // MARK: - Model 3: 1982 Philips CD100 Hi-Fi Console Dynamic, Smoked Lid & 15-LED Matrix

    @ViewBuilder
    private func cd100DynamicAndInteractiveLayers(plateSize: CGSize) -> some View {
        let bayFrame = cd100Layout.bayRect.denormalized(in: plateSize)
        let discCenterPx = cd100Layout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * cd100Layout.discDiameterRatio
        let ledMatrixFrame = cd100Layout.ledMatrixRect.denormalized(in: plateSize)

        // 2A) Under-disc optical bay hint
        CDLaserPickupBayHint(
            diameter: discDiameter,
            isActive: store.playbackState == .playing || isCD100LidOpen
        )
        .position(discCenterPx)
        .allowsHitTesting(false)
        .zIndex(1)

        // 2B) Spinning Album CD inside left top-loading bay (subtle smoked-acrylic diffusion when closed, HD when open!)
        SpinningAlbumCDView(
            artwork: displayedArtwork,
            albumTitle: store.currentTrack?.album ?? "CD100",
            diameter: discDiameter,
            shouldSpin: shouldSpinCD,
            angularSpeedDegPerSec: cdAngularSpeedDegPerSec,
            isLidOpen: isCD100LidOpen,
            holeRatio: 0.148
        )
        .blur(radius: isCD100LidOpen ? 0.0 : 1.5)
        .scaleEffect(discLiftScale)
        .shadow(
            color: Color.black.opacity(0.28 + Double(discShadowBoost) * 0.28),
            radius: 4 + discShadowBoost * 16,
            y: 2 + discShadowBoost * 12
        )
        .opacity(discOpacity)
        .position(
            x: discCenterPx.x + plateSize.width * discOffsetXRatio,
            y: discCenterPx.y + plateSize.height * discOffsetYRatio
        )
        .allowsHitTesting(false)
        .zIndex(isSwappingDisc ? 4 : 2)

        // 2C) Machined Silver Center Spindle
        CDCompactSpindleCap(diameter: discDiameter * 0.148, darkMetal: false)
            .position(discCenterPx)
            .allowsHitTesting(false)
            .zIndex(3)

        // 2D) Iconic Clickable 15-Bar Glowing Green LED Track Matrix (Isolated clock observer!)
        CD100LEDMatrixDisplayView(store: store, clock: store.clock)
            .frame(width: max(80, ledMatrixFrame.width), height: max(22, ledMatrixFrame.height))
            .clipShape(RoundedRectangle(cornerRadius: max(3, ledMatrixFrame.height * 0.08), style: .continuous))
            .position(ledMatrixFrame.centerPoint)
            .allowsHitTesting(!isCalibrationMode)
            .zIndex(6)

        // 3A) Translucent Frosted Smoked Acrylic Flip-Up Lid over bayRect (-106° top hinge!)
        CD100SmokedAcrylicLid(size: bayFrame.size, discRelativeCenter: CGPoint(
            x: (discCenterPx.x - bayFrame.minX) / max(1, bayFrame.width),
            y: (discCenterPx.y - bayFrame.minY) / max(1, bayFrame.height)
        ))
        .frame(width: bayFrame.width, height: bayFrame.height)
        .modifier(CDFlipLidEffect(openProgress: isCD100LidOpen ? 1.0 : 0.0))
        .position(bayFrame.centerPoint)
        .allowsHitTesting(false)
        .zIndex(8)

        // 3B) Clickable Smoked Lid Bay + OPEN/CLOSE + 5 Bottom Mechanical Key Hotspots
        if !isCalibrationMode {
            CDLidTapTarget(
                tooltip: isCD100LidOpen ? "合上熏黑亚克力顶盖" : "翻开熏黑亚克力顶盖",
                isCircle: false
            ) {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                    isCD100LidOpen.toggle()
                }
            }
            .frame(width: bayFrame.width, height: bayFrame.height)
            .position(bayFrame.centerPoint)
            .zIndex(9)

            Group {
                NormalizedHotspotButton(
                    normalizedRect: cd100Layout.openCloseButton,
                    plateSize: plateSize,
                    tooltip: isCD100LidOpen ? "合上顶盖" : "翻开顶盖",
                    shape: .roundedRect(5)
                ) {
                    withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                        isCD100LidOpen.toggle()
                    }
                }

                NormalizedHotspotButton(
                    normalizedRect: cd100Layout.btnPlayPause,
                    plateSize: plateSize,
                    tooltip: store.playbackState == .playing ? "暂停" : "播放",
                    shape: .roundedRect(5)
                ) { store.togglePlayPause() }

                NormalizedHotspotButton(
                    normalizedRect: cd100Layout.btnPrev,
                    plateSize: plateSize,
                    tooltip: "上一曲",
                    shape: .roundedRect(5)
                ) { store.playPreviousTrack() }

                NormalizedHotspotButton(
                    normalizedRect: cd100Layout.btnNext,
                    plateSize: plateSize,
                    tooltip: "下一曲",
                    shape: .roundedRect(5)
                ) { store.playNextTrack() }

                NormalizedHotspotButton(
                    normalizedRect: cd100Layout.btnFav,
                    plateSize: plateSize,
                    tooltip: store.currentTrack?.isFavorite == true ? "取消红心收藏" : "红心收藏",
                    shape: .roundedRect(5)
                ) {
                    if let track = store.currentTrack {
                        store.toggleFavorite(for: track)
                    }
                }

                NormalizedHotspotButton(
                    normalizedRect: cd100Layout.btnRepeat,
                    plateSize: plateSize,
                    tooltip: "循环模式：\(store.repeatMode.rawValue)",
                    shape: .roundedRect(5)
                ) { store.cycleRepeatMode() }
            }
            .zIndex(12)
        }
    }

    // MARK: - Calibration Items (⌥⌘D)

    private func normalizedDiscRect(center: CGPoint, diameterRatioW: CGFloat, plateSize: CGSize) -> CGRect {
        let aspect = max(0.1, plateSize.width / max(1, plateSize.height))
        let w = diameterRatioW
        let h = diameterRatioW * aspect
        return CGRect(x: center.x - w * 0.5, y: center.y - h * 0.5, width: w, height: h)
    }

    private func calibrationRectItems(plateSize: CGSize) -> [CalibrationRectItem] {
        switch style {
        case .muji:
            return [
                CalibrationRectItem(
                    id: "discBounds",
                    label: "DISC",
                    kind: .cartridge,
                    getRect: { normalizedDiscRect(center: mujiLayout.discCenter, diameterRatioW: mujiLayout.discDiameterRatio, plateSize: plateSize) },
                    setRect: { r in
                        mujiLayout.discCenter = CGPoint(x: r.midX, y: r.midY)
                        mujiLayout.discDiameterRatio = max(0.15, min(0.96, r.width))
                    }
                )
            ]
        case .discman:
            return [
                CalibrationRectItem(
                    id: "discBounds",
                    label: "DISC",
                    kind: .cartridge,
                    getRect: { normalizedDiscRect(center: discmanLayout.discCenter, diameterRatioW: discmanLayout.discDiameterRatio, plateSize: plateSize) },
                    setRect: { r in
                        discmanLayout.discCenter = CGPoint(x: r.midX, y: r.midY)
                        discmanLayout.discDiameterRatio = max(0.20, min(0.95, r.width))
                    }
                ),
                CalibrationRectItem(id: "lcdRect", label: "LCD", kind: .screen, getRect: { discmanLayout.lcdRect }, setRect: { discmanLayout.lcdRect = $0 }),
                CalibrationRectItem(id: "openLatchRect", label: "OPEN", kind: .button, getRect: { discmanLayout.openLatchRect }, setRect: { discmanLayout.openLatchRect = $0 }),
                CalibrationRectItem(id: "btnPrev", label: "PREV", kind: .button, getRect: { discmanLayout.btnPrev }, setRect: { discmanLayout.btnPrev = $0 }),
                CalibrationRectItem(id: "btnPlayPause", label: "PLAY", kind: .button, getRect: { discmanLayout.btnPlayPause }, setRect: { discmanLayout.btnPlayPause = $0 }),
                CalibrationRectItem(id: "btnStop", label: "STOP", kind: .button, getRect: { discmanLayout.btnStop }, setRect: { discmanLayout.btnStop = $0 }),
                CalibrationRectItem(id: "btnNext", label: "NEXT", kind: .button, getRect: { discmanLayout.btnNext }, setRect: { discmanLayout.btnNext = $0 }),
                CalibrationRectItem(id: "btnEject", label: "EJECT", kind: .button, getRect: { discmanLayout.btnEject }, setRect: { discmanLayout.btnEject = $0 })
            ]
        case .cd100:
            return [
                CalibrationRectItem(id: "bayRect", label: "BAY", kind: .cartridge, getRect: { cd100Layout.bayRect }, setRect: { cd100Layout.bayRect = $0 }),
                CalibrationRectItem(
                    id: "discBounds",
                    label: "DISC",
                    kind: .cartridge,
                    getRect: { normalizedDiscRect(center: cd100Layout.discCenter, diameterRatioW: cd100Layout.discDiameterRatio, plateSize: plateSize) },
                    setRect: { r in
                        cd100Layout.discCenter = CGPoint(x: r.midX, y: r.midY)
                        cd100Layout.discDiameterRatio = max(0.15, min(0.70, r.width))
                    }
                ),
                CalibrationRectItem(id: "ledMatrixRect", label: "LED15", kind: .screen, getRect: { cd100Layout.ledMatrixRect }, setRect: { cd100Layout.ledMatrixRect = $0 }),
                CalibrationRectItem(id: "openCloseButton", label: "LID", kind: .button, getRect: { cd100Layout.openCloseButton }, setRect: { cd100Layout.openCloseButton = $0 }),
                CalibrationRectItem(id: "btnPlayPause", label: "PLAY", kind: .button, getRect: { cd100Layout.btnPlayPause }, setRect: { cd100Layout.btnPlayPause = $0 }),
                CalibrationRectItem(id: "btnPrev", label: "PREV", kind: .button, getRect: { cd100Layout.btnPrev }, setRect: { cd100Layout.btnPrev = $0 }),
                CalibrationRectItem(id: "btnNext", label: "NEXT", kind: .button, getRect: { cd100Layout.btnNext }, setRect: { cd100Layout.btnNext = $0 }),
                CalibrationRectItem(id: "btnFav", label: "FAV", kind: .button, getRect: { cd100Layout.btnFav }, setRect: { cd100Layout.btnFav = $0 }),
                CalibrationRectItem(id: "btnRepeat", label: "REP", kind: .button, getRect: { cd100Layout.btnRepeat }, setRect: { cd100Layout.btnRepeat = $0 })
            ]
        }
    }

    private var calibrationPointItems: [CalibrationPointItem] {
        switch style {
        case .muji:
            return [
                CalibrationPointItem(id: "discCenter", label: "HUB", getPoint: { mujiLayout.discCenter }, setPoint: { mujiLayout.discCenter = $0 }),
                CalibrationPointItem(id: "statusLEDCenter", label: "LED", getPoint: { mujiLayout.statusLEDCenter }, setPoint: { mujiLayout.statusLEDCenter = $0 })
            ]
        case .discman:
            return [
                CalibrationPointItem(id: "discCenter", label: "HUB", getPoint: { discmanLayout.discCenter }, setPoint: { discmanLayout.discCenter = $0 })
            ]
        case .cd100:
            return [
                CalibrationPointItem(id: "discCenter", label: "HUB", getPoint: { cd100Layout.discCenter }, setPoint: { cd100Layout.discCenter = $0 })
            ]
        }
    }

    @ViewBuilder
    private func fallbackPlateView(for style: CDPlayerStyle) -> some View {
        switch style {
        case .muji:
            MUJIFallbackPlateView()
        case .discman:
            DiscmanFallbackPlateView()
        case .cd100:
            CD100FallbackPlateView()
        }
    }
}

// MARK: - 4. Isolated 60fps Spinning Album CD Leaf View (STRICT 0 Hz Occlusion Guard!)

@MainActor
private final class CDRotationStateTracker {
    var accumulatedDegrees: Double = 0.0
    var lastFrameTimestamp: TimeInterval?

    func currentAngle(at date: Date, isSpinning: Bool, degreesPerSecond: Double) -> Double {
        guard isSpinning else {
            lastFrameTimestamp = nil
            return accumulatedDegrees
        }
        let now = date.timeIntervalSinceReferenceDate
        if let prev = lastFrameTimestamp {
            let dt = min(0.05, max(0.0, now - prev)) // Clamp dt so returning from sleep/occlusion never jumps!
            accumulatedDegrees = (accumulatedDegrees + degreesPerSecond * dt).truncatingRemainder(dividingBy: 360.0)
        }
        lastFrameTimestamp = now
        return accumulatedDegrees
    }

    func pauseWithoutJump() {
        lastFrameTimestamp = nil
    }
}

private struct CDDiscAnnulusShape: Shape {
    let holeRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let outer = min(rect.width, rect.height)
        let outerRect = CGRect(
            x: rect.midX - outer * 0.5,
            y: rect.midY - outer * 0.5,
            width: outer,
            height: outer
        )
        let inner = outer * holeRatio
        let innerRect = CGRect(
            x: rect.midX - inner * 0.5,
            y: rect.midY - inner * 0.5,
            width: inner,
            height: inner
        )
        path.addEllipse(in: outerRect)
        path.addEllipse(in: innerRect)
        return path
    }
}

private struct SpinningAlbumCDView: View {
    let artwork: NSImage?
    let albumTitle: String
    let diameter: CGFloat
    let shouldSpin: Bool
    let angularSpeedDegPerSec: Double
    let isLidOpen: Bool
    let holeRatio: CGFloat

    @State private var tracker = CDRotationStateTracker()

    var body: some View {
        let clampedDiameter = max(24, diameter)
        let ringShape = CDDiscAnnulusShape(holeRatio: holeRatio)

        ZStack {
            // Rotating printed disc surface — strictly 0 Hz when paused, occluded, hidden, or swapping!
            TimelineView(.animation(paused: !shouldSpin)) { timeline in
                let angle = tracker.currentAngle(
                    at: timeline.date,
                    isSpinning: shouldSpin,
                    degreesPerSecond: angularSpeedDegPerSec
                )

                ZStack {
                    if let img = artwork {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: clampedDiameter, height: clampedDiameter)
                    } else {
                        defaultSilverCDArt(diameter: clampedDiameter)
                    }

                    // Subtle concentric optical data-track micro-grooves rotating with disc
                    Circle()
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        .frame(width: clampedDiameter * 0.94, height: clampedDiameter * 0.94)
                    Circle()
                        .strokeBorder(Color.black.opacity(0.14), lineWidth: 0.7)
                        .frame(width: clampedDiameter * 0.42, height: clampedDiameter * 0.42)
                }
                .frame(width: clampedDiameter, height: clampedDiameter)
                .clipShape(ringShape, style: FillStyle(eoFill: true))
                .drawingGroup()
                .rotationEffect(.degrees(angle))
            }

            // Stationary Realistic Prismatic Rainbow Iridescence (reduced when lid is open for HD artwork clarity!)
            let sheenOpacity: Double = isLidOpen ? 0.14 : 0.25
            AngularGradient(
                stops: [
                    .init(color: Color.white.opacity(sheenOpacity * 1.15), location: 0.00),
                    .init(color: Color(hex: "#38bdf8").opacity(sheenOpacity * 0.85), location: 0.09),
                    .init(color: Color(hex: "#c084fc").opacity(sheenOpacity * 0.75), location: 0.16),
                    .init(color: Color.clear, location: 0.26),
                    .init(color: Color.clear, location: 0.46),
                    .init(color: Color(hex: "#fde047").opacity(sheenOpacity * 0.75), location: 0.54),
                    .init(color: Color(hex: "#34d399").opacity(sheenOpacity * 0.80), location: 0.61),
                    .init(color: Color.white.opacity(sheenOpacity * 1.10), location: 0.67),
                    .init(color: Color.clear, location: 0.78),
                    .init(color: Color.white.opacity(sheenOpacity * 1.15), location: 1.00)
                ],
                center: .center,
                angle: .degrees(-28)
            )
            .frame(width: clampedDiameter, height: clampedDiameter)
            .clipShape(ringShape, style: FillStyle(eoFill: true))
            .blendMode(.screen)

            // Outer chamfered polycarbonate rim sheen
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.68), Color.white.opacity(0.14), Color.black.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.0, clampedDiameter * 0.007)
                )
                .frame(width: clampedDiameter, height: clampedDiameter)

            // Clear acrylic inner clamping ring + silver mirror band + metallic center hole edge
            ZStack {
                // Mirror clamping band
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                Color.white.opacity(0.55),
                                Color(hex: "#94a3b8").opacity(0.45),
                                Color.white.opacity(0.68),
                                Color(hex: "#64748b").opacity(0.40),
                                Color.white.opacity(0.55)
                            ],
                            center: .center
                        ),
                        lineWidth: max(2.5, clampedDiameter * 0.048)
                    )
                    .frame(width: clampedDiameter * 0.345, height: clampedDiameter * 0.345)

                // Frosted clear acrylic inner stacking ring
                Circle()
                    .strokeBorder(Color.white.opacity(0.42), lineWidth: max(2.0, clampedDiameter * 0.056))
                    .frame(width: clampedDiameter * 0.256, height: clampedDiameter * 0.256)

                // Crisp metallic inner hole rim
                Circle()
                    .strokeBorder(Color.black.opacity(0.45), lineWidth: 1.0)
                    .frame(width: clampedDiameter * holeRatio + 1, height: clampedDiameter * holeRatio + 1)
            }
        }
        .frame(width: clampedDiameter, height: clampedDiameter)
        .onChange(of: shouldSpin) { _, spinning in
            if !spinning {
                tracker.pauseWithoutJump()
            }
        }
    }

    private func defaultSilverCDArt(diameter: CGFloat) -> some View {
        ZStack {
            AngularGradient(
                colors: [
                    Color(hex: "#e2e8f0"),
                    Color(hex: "#cbd5e1"),
                    Color(hex: "#f8fafc"),
                    Color(hex: "#94a3b8"),
                    Color(hex: "#e2e8f0")
                ],
                center: .center
            )
            Circle()
                .strokeBorder(Color.black.opacity(0.08), lineWidth: diameter * 0.08)
                .frame(width: diameter * 0.68, height: diameter * 0.68)

            VStack(spacing: 2) {
                Text("COMPACT DISC")
                    .font(.system(size: max(6.5, diameter * 0.036), weight: .black, design: .monospaced))
                    .foregroundColor(Color(hex: "#334155"))
                Text(albumTitle)
                    .font(.system(size: max(6.5, diameter * 0.038), weight: .semibold))
                    .foregroundColor(Color(hex: "#475569"))
                    .lineLimit(1)
                    .frame(maxWidth: diameter * 0.56)
            }
            .offset(y: -diameter * 0.24)

            Text("DIGITAL AUDIO · LOSSLESS")
                .font(.system(size: max(5.5, diameter * 0.028), weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: "#475569").opacity(0.8))
                .offset(y: diameter * 0.26)
        }
    }
}

// MARK: - 5. MUJI 3-Ball Stainless Spindle, Status LED & Elastic Pull-Cord

private struct MUJIThreeBallSpindleView: View {
    let diameter: CGFloat

    var body: some View {
        let d = max(14, diameter)
        ZStack {
            // Brushed machined aluminum cylindrical center spindle
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#94a3b8")],
                        center: .topLeading,
                        startRadius: 1,
                        endRadius: d * 0.65
                    )
                )
                .overlay(Circle().stroke(Color.black.opacity(0.28), lineWidth: 0.9))
                .frame(width: d, height: d)

            // Recessed center motor shaft dot
            Circle()
                .fill(Color(hex: "#475569"))
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 0.6))
                .frame(width: d * 0.34, height: d * 0.34)

            // 3 Iconic Stainless Steel Clamping Ball Bearings at 120° intervals
            ForEach(0..<3, id: \.self) { idx in
                let rad = Double(idx) * (2.0 * .pi / 3.0) - (.pi / 2.0)
                let dist = d * 0.37
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white, Color(hex: "#cbd5e1"), Color(hex: "#64748b")],
                            center: .topLeading,
                            startRadius: 0.3,
                            endRadius: d * 0.14
                        )
                    )
                    .frame(width: max(3.5, d * 0.22), height: max(3.5, d * 0.22))
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.6)
                    .offset(x: CGFloat(cos(rad)) * dist, y: CGFloat(sin(rad)) * dist)
            }
        }
        .shadow(color: .black.opacity(0.26), radius: 2.5, y: 1)
    }
}

private struct CDCompactSpindleCap: View {
    let diameter: CGFloat
    let darkMetal: Bool

    var body: some View {
        let d = max(12, diameter)
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: darkMetal
                            ? [Color(hex: "#475569"), Color(hex: "#1e293b"), Color(hex: "#0f172a")]
                            : [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#64748b")],
                        center: .topLeading,
                        startRadius: 1,
                        endRadius: d * 0.62
                    )
                )
                .overlay(Circle().stroke(Color.white.opacity(darkMetal ? 0.22 : 0.65), lineWidth: 0.8))
                .frame(width: d, height: d)

            Circle()
                .fill(Color.black.opacity(darkMetal ? 0.65 : 0.35))
                .frame(width: d * 0.34, height: d * 0.34)
        }
    }
}

private struct CDStatusLEDView: View {
    let isActive: Bool
    let isStandby: Bool
    let activeColor: Color
    let diameter: CGFloat

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [activeColor.opacity(0.85), activeColor.opacity(0.28), Color.clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: diameter * 1.75
                        )
                    )
                    .frame(width: diameter * 3.5, height: diameter * 3.5)
            }
            Circle()
                .fill(
                    isActive
                        ? activeColor
                        : (isStandby ? Color(hex: "#f59e0b").opacity(0.65) : Color(hex: "#94a3b8").opacity(0.45))
                )
                .overlay(
                    Circle()
                        .fill(Color.white.opacity(isActive ? 0.72 : 0.25))
                        .frame(width: diameter * 0.35, height: diameter * 0.35)
                        .offset(x: -diameter * 0.16, y: -diameter * 0.16)
                )
                .frame(width: diameter, height: diameter)
        }
    }
}

private struct MUJIElasticPullCordView: View {
    static let extraStretchAllowance: CGFloat = 66

    let cordRestLength: CGFloat
    let isPlaying: Bool
    let onPullToggle: () -> Void

    @State private var pullY: CGFloat = 0.0
    @State private var pullX: CGFloat = 0.0
    @State private var isHovered: Bool = false
    @State private var isCursorPushed: Bool = false
    @State private var crossedThreshold: Bool = false

    var body: some View {
        let totalLen = cordRestLength + max(0, pullY)
        let canvasW: CGFloat = 68
        let canvasH: CGFloat = cordRestLength + Self.extraStretchAllowance

        ZStack(alignment: .top) {
            // Flexible 3-layer shaded matte white MUJI power cord + wall shadow
            Canvas { ctx, size in
                let start = CGPoint(x: size.width * 0.5, y: 0)
                let end = CGPoint(x: size.width * 0.5 + pullX, y: totalLen)
                let ctrl = CGPoint(x: size.width * 0.5 + pullX * 0.28, y: totalLen * 0.52)

                var shadowPath = Path()
                shadowPath.move(to: CGPoint(x: start.x + 3.5, y: start.y + 1))
                shadowPath.addQuadCurve(
                    to: CGPoint(x: end.x + 4.5, y: end.y + 2),
                    control: CGPoint(x: ctrl.x + 4.0, y: ctrl.y + 1.5)
                )
                ctx.stroke(
                    shadowPath,
                    with: .color(Color.black.opacity(0.14)),
                    style: StrokeStyle(lineWidth: 5.2, lineCap: .round)
                )

                var cordPath = Path()
                cordPath.move(to: start)
                cordPath.addQuadCurve(to: end, control: ctrl)

                // Outer subtle matte contour
                ctx.stroke(
                    cordPath,
                    with: .color(Color(hex: "#c9c6be")),
                    style: StrokeStyle(lineWidth: 5.4, lineCap: .round)
                )
                // Core MUJI off-white matte power cord
                ctx.stroke(
                    cordPath,
                    with: .color(Color(hex: "#f7f6f2")),
                    style: StrokeStyle(lineWidth: 4.0, lineCap: .round)
                )
                // Subtle top-left specular thread highlight
                var hiPath = Path()
                hiPath.move(to: CGPoint(x: start.x - 0.8, y: start.y))
                hiPath.addQuadCurve(
                    to: CGPoint(x: end.x - 0.8, y: end.y),
                    control: CGPoint(x: ctrl.x - 0.8, y: ctrl.y)
                )
                ctx.stroke(
                    hiPath,
                    with: .color(Color.white.opacity(0.85)),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
                )
            }
            .frame(width: canvasW, height: canvasH)
            .allowsHitTesting(false)

            // Strain-relief grommet at exit from bottom of MUJI casing
            RoundedRectangle(cornerRadius: 2.5)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: "#e5e3dc"), Color(hex: "#f8f7f3"), Color(hex: "#d2cfc6")],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 9, height: 10)
                .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(Color.black.opacity(0.12), lineWidth: 0.6))
                .allowsHitTesting(false)

            // Tactile Cylindrical Pull Weight / Switch Handle at cord tip
            ZStack {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#ffffff"), Color(hex: "#f1efe9"), Color(hex: "#dcd9d0")],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay(
                        Capsule()
                            .stroke(isHovered ? Color(hex: "#d97706").opacity(0.75) : Color.black.opacity(0.14), lineWidth: isHovered ? 1.2 : 0.7)
                    )
                    .frame(width: 11, height: 22)
                    .shadow(color: .black.opacity(0.18), radius: 3, x: 1.5, y: 2)

                // Subtle micro indicator dot showing playing state
                Circle()
                    .fill(isPlaying ? Color(hex: "#22c55e") : Color(hex: "#94a3b8").opacity(0.55))
                    .frame(width: 3.5, height: 3.5)
            }
            .offset(x: pullX, y: totalLen - 6)
            .allowsHitTesting(false)

            // Crisp hover tooltip hugging the pull-cord tip
            if isHovered {
                Text(isPlaying ? "拉动电源线 · 暂停" : "拉动电源线 · 播放")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.84)))
                    .shadow(color: .black.opacity(0.32), radius: 4, y: 2)
                    .offset(x: pullX, y: totalLen + 22)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: canvasW, height: canvasH, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
            if hovering && !isCursorPushed {
                NSCursor.pointingHand.push()
                isCursorPushed = true
            } else if !hovering && isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .onDisappear {
            if isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    let dy = max(0, val.translation.height)
                    // Smooth rubber-band damping
                    let dampedY = min(54, dy * 0.65)
                    let dampedX = max(-18, min(18, val.translation.width * 0.28))
                    pullY = dampedY
                    pullX = dampedX
                    if !crossedThreshold && dampedY >= 15 {
                        crossedThreshold = true
                        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                    }
                }
                .onEnded { val in
                    let isQuickTap = hypot(val.translation.width, val.translation.height) < 10
                    let shouldToggle = isQuickTap || crossedThreshold
                    crossedThreshold = false

                    if isQuickTap {
                        // Crisp tug down then bouncy spring return!
                        withAnimation(.easeOut(duration: 0.09)) {
                            pullY = 22
                            pullX = 0
                        }
                        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                        onPullToggle()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.48)) {
                                pullY = 0
                                pullX = 0
                            }
                        }
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.48)) {
                            pullY = 0
                            pullX = 0
                        }
                        if shouldToggle {
                            onPullToggle()
                        }
                    }
                }
        )
    }
}

// MARK: - 6. 3D Hinged Translucent Flip-Up Lids (Discman Frosted & CD100 Smoked)

/// Animatable 3D hinge modifier (-106° around top hinge) that fades smoothly past -88°
/// so 0% of the spinning album cover is obstructed once opened!
private struct CDFlipLidEffect: ViewModifier, Animatable {
    var openProgress: Double // 0.0 = closed, 1.0 = flipped -106° open

    var animatableData: Double {
        get { openProgress }
        set { openProgress = newValue }
    }

    func body(content: Content) -> some View {
        let angle = -106.0 * openProgress
        let opacity: Double = {
            if angle >= -88.0 { return 1.0 }
            let past = (-88.0 - angle) / 16.0
            return max(0.0, 1.0 - past)
        }()

        return content
            .rotation3DEffect(
                .degrees(angle),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                anchorZ: 0,
                perspective: 0.45
            )
            .opacity(opacity)
    }
}

private struct DiscmanFrostedFlipLid: View {
    let diameter: CGFloat

    var body: some View {
        let d = max(24, diameter)
        ZStack {
            // Semi-transparent frosted polycarbonate diffuser (album cover glows softly through!)
            Circle()
                .fill(.ultraThinMaterial)
                .opacity(0.68)

            // Subtle white-lavender polycarbonate frosting tint
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.93, green: 0.94, blue: 0.98).opacity(0.24),
                            Color(red: 0.84, green: 0.86, blue: 0.94).opacity(0.18),
                            Color(red: 0.72, green: 0.75, blue: 0.86).opacity(0.32)
                        ],
                        center: .center,
                        startRadius: d * 0.08,
                        endRadius: d * 0.50
                    )
                )

            // Diagonal glass specular sheen
            Circle()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.36), location: 0.00),
                            .init(color: Color.white.opacity(0.08), location: 0.28),
                            .init(color: Color.clear, location: 0.48),
                            .init(color: Color.white.opacity(0.14), location: 0.74),
                            .init(color: Color.clear, location: 1.00)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Frosted circular inner clamping dome accent
            Circle()
                .strokeBorder(Color.white.opacity(0.30), lineWidth: max(1.0, d * 0.008))
                .frame(width: d * 0.29, height: d * 0.29)

            // Outer brushed metallic bezel ring + white-lavender frosted rim
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.76),
                            Color(hex: "#cbd5e1").opacity(0.55),
                            Color(hex: "#475569").opacity(0.60),
                            Color.white.opacity(0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(2.2, d * 0.014)
                )
        }
        .frame(width: d, height: d)
        .shadow(color: Color.black.opacity(0.28), radius: 6, y: 3)
    }
}

private struct CD100SmokedAcrylicLid: View {
    let size: CGSize
    let discRelativeCenter: CGPoint

    var body: some View {
        let cr = max(4, min(size.width, size.height) * 0.035)
        let shape = RoundedRectangle(cornerRadius: cr, style: .continuous)
        let puckD = min(size.width, size.height) * 0.24

        ZStack {
            // Translucent frosted smoked acrylic glass
            shape
                .fill(.ultraThinMaterial)
                .opacity(0.56)

            shape
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.09, blue: 0.11).opacity(0.50),
                            Color(red: 0.12, green: 0.14, blue: 0.17).opacity(0.38),
                            Color(red: 0.05, green: 0.07, blue: 0.09).opacity(0.54)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Crisp diagonal smoked-glass reflection band
            shape
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.26), location: 0.00),
                            .init(color: Color.white.opacity(0.05), location: 0.26),
                            .init(color: Color.clear, location: 0.45),
                            .init(color: Color.white.opacity(0.11), location: 0.72),
                            .init(color: Color.clear, location: 1.00)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Iconic CD100 circular overhead magnetic stabilizer puck etched in smoked acrylic
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.14),
                            Color.black.opacity(0.32)
                        ],
                        center: .topLeading,
                        startRadius: 2,
                        endRadius: puckD * 0.55
                    )
                )
                .overlay(Circle().stroke(Color.white.opacity(0.26), lineWidth: 1.0))
                .frame(width: puckD, height: puckD)
                .position(
                    x: size.width * discRelativeCenter.x,
                    y: size.height * discRelativeCenter.y
                )

            // Brushed aluminum perimeter lid trim
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.58), Color(hex: "#94a3b8").opacity(0.42), Color.black.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2.0
                )
        }
        .shadow(color: Color.black.opacity(0.28), radius: 5, y: 2)
    }
}

private struct CDLidTapTarget: View {
    let tooltip: String
    let isCircle: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false
    @State private var isCursorPushed: Bool = false

    var body: some View {
        Group {
            if isCircle {
                Circle()
                    .fill(Color.clear)
                    .contentShape(Circle())
            } else {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
            }
        }
        .onTapGesture { action() }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
            if hovering && !isCursorPushed {
                NSCursor.pointingHand.push()
                isCursorPushed = true
            } else if !hovering && isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .onDisappear {
            if isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .overlay(alignment: .top) {
            if isHovered {
                Text(tooltip)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .offset(y: -22)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

private struct CDLaserPickupBayHint: View {
    let diameter: CGFloat
    let isActive: Bool

    var body: some View {
        let d = max(24, diameter)
        ZStack {
            // Subtle optical sled slot beneath the lower-right disc radius
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.black.opacity(0.72))
                .frame(width: d * 0.11, height: d * 0.28)
                .rotationEffect(.degrees(-28))
                .offset(x: d * 0.14, y: d * 0.16)

            // Crisp optical blue laser lens dot (visible when disc lifts during swap or through clear inner ring!)
            ZStack {
                if isActive {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(hex: "#38bdf8").opacity(0.9), Color(hex: "#0284c7").opacity(0.25), Color.clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: max(6, d * 0.055)
                            )
                        )
                        .frame(width: max(12, d * 0.11), height: max(12, d * 0.11))
                }
                Circle()
                    .fill(isActive ? Color(hex: "#7dd3fc") : Color(hex: "#1e3a5f"))
                    .frame(width: max(4, d * 0.028), height: max(4, d * 0.028))
            }
            .offset(x: d * 0.13, y: d * 0.14)
        }
        .frame(width: d, height: d)
    }
}

// MARK: - 7. Isolated Dynamic Hardware Displays (Clock-Observing Leaf Views!)

/// Discman dark-on-sage monochrome LCD display (`TRK 01`, live `MM:SS`, `24/96` spec).
/// ONLY this tiny leaf observes `PlaybackClockStore`.
private struct DiscmanLiveLCDView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let fontSize = max(8.5, min(14.5, h * 0.44))
            let smallFont = max(6.5, min(10.5, h * 0.30))
            let trkNum = store.queueIndex >= 0 ? (store.queueIndex + 1) : max(1, store.currentTrack?.trackNumber ?? 1)
            let stateSymbol: String = {
                switch store.playbackState {
                case .playing: return "▶"
                case .paused: return "❚❚"
                case .buffering: return "◌"
                case .stopped: return "■"
                }
            }()
            let specStr = compactCDSpecLabel(track: store.currentTrack, format: store.currentStreamFormat)
            let ink = Color(red: 0.10, green: 0.14, blue: 0.09)

            ZStack {
                // Authentic reflective sage-olive monochrome LCD background
                LinearGradient(
                    colors: [
                        Color(red: 0.620, green: 0.682, blue: 0.592),
                        Color(red: 0.562, green: 0.624, blue: 0.538)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                HStack(spacing: max(4, geo.size.width * 0.025)) {
                    HStack(spacing: 3) {
                        Text(stateSymbol)
                            .font(.system(size: smallFont, weight: .black))
                        Text(String(format: "TRK %02d", min(99, trkNum)))
                            .font(.system(size: fontSize, weight: .heavy, design: .monospaced))
                    }
                    .foregroundColor(ink)

                    Spacer(minLength: 2)

                    Text(formatCDClock(clock.currentTime))
                        .font(.system(size: fontSize * 1.06, weight: .black, design: .monospaced))
                        .foregroundColor(ink)
                        .monospacedDigit()

                    Spacer(minLength: 2)

                    VStack(alignment: .trailing, spacing: 0.5) {
                        Text(specStr)
                            .font(.system(size: smallFont, weight: .heavy, design: .monospaced))
                            .foregroundColor(ink.opacity(0.90))
                        HStack(spacing: 3) {
                            if store.isShuffled {
                                Text("SHF")
                            }
                            if store.repeatMode != .off {
                                Text(store.repeatMode == .one ? "REP1" : "REP")
                            }
                        }
                        .font(.system(size: max(5.5, smallFont * 0.72), weight: .bold, design: .monospaced))
                        .foregroundColor(ink.opacity(0.75))
                    }
                }
                .padding(.horizontal, max(6, geo.size.width * 0.045))

                // Recessed LCD glass inset shadow & diagonal sheen
                LinearGradient(
                    colors: [Color.white.opacity(0.18), Color.clear, Color.black.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: max(2, h * 0.14), style: .continuous)
                    .strokeBorder(Color.black.opacity(0.42), lineWidth: 1.2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 1982 Philips CD100 iconic clickable 15-bar glowing green LED track matrix + live LED clock.
/// ONLY this leaf observes `PlaybackClockStore`.
private struct CD100LEDMatrixDisplayView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore

    @State private var hoveredTrackIndex: Int?

    var body: some View {
        let queueTracks = store.playQueue.isEmpty ? Array(store.tracks.prefix(15)) : store.playQueue
        let activeIdx: Int = {
            if store.queueIndex >= 0 && store.queueIndex < queueTracks.count {
                return store.queueIndex
            }
            if let curID = store.currentTrack?.id,
               let match = queueTracks.firstIndex(where: { $0.id == curID }) {
                return match
            }
            return -1
        }()
        let statusText: String = {
            switch store.playbackState {
            case .playing: return "PLAYING"
            case .paused: return "PAUSED"
            case .buffering: return "READING"
            case .stopped: return "STANDBY"
            }
        }()

        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let headerFont = max(7.0, min(10.0, h * 0.165))
            let numFont = max(6.5, min(9.5, h * 0.16))

            ZStack {
                // Deep obsidian acrylic LED window
                LinearGradient(
                    colors: [Color(hex: "#0a0e0c"), Color(hex: "#060908")],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(spacing: max(3, h * 0.07)) {
                    // Header row: TRACK MATRIX · STATUS + live green LED clock
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(store.playbackState == .playing ? Color(hex: "#4ade80") : Color(hex: "#166534"))
                                .frame(width: max(4.5, h * 0.085), height: max(4.5, h * 0.085))
                                .shadow(color: store.playbackState == .playing ? Color(hex: "#4ade80").opacity(0.9) : .clear, radius: 4)

                            Text("TRACK MATRIX · \(statusText)")
                                .font(.system(size: headerFont, weight: .heavy, design: .monospaced))
                                .foregroundColor(Color(hex: "#4ade80").opacity(0.92))
                                .shadow(color: Color(hex: "#22c55e").opacity(0.55), radius: 3)

                            if store.currentTrack?.isFavorite == true {
                                Text("♥")
                                    .font(.system(size: headerFont, weight: .bold))
                                    .foregroundColor(Color(hex: "#fb7185"))
                            }

                            if store.repeatMode != .off {
                                Text(store.repeatMode == .one ? "REP·1" : "REP·ALL")
                                    .font(.system(size: headerFont * 0.9, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#facc15").opacity(0.9))
                            }
                        }

                        Spacer(minLength: 4)

                        if let hoverIdx = hoveredTrackIndex, hoverIdx < queueTracks.count {
                            Text(String(format: "%02d · %@", hoverIdx + 1, queueTracks[hoverIdx].title))
                                .font(.system(size: headerFont * 0.92, weight: .semibold))
                                .foregroundColor(Color(hex: "#bbf7d0"))
                                .lineLimit(1)
                                .transition(.opacity)
                        }

                        Text("\(formatCDClock(clock.currentTime)) / \(formatCDClock(clock.duration))")
                            .font(.system(size: headerFont * 1.05, weight: .black, design: .monospaced))
                            .foregroundColor(Color(hex: "#4ade80"))
                            .shadow(color: Color(hex: "#22c55e").opacity(0.65), radius: 3.5)
                            .monospacedDigit()
                            .fixedSize()
                    }

                    // 15 Clickable Glowing Green LED Track Bars (1 ... 15)
                    HStack(spacing: max(3, w * 0.009)) {
                        ForEach(0..<15, id: \.self) { idx in
                            let isAvailable = idx < queueTracks.count
                            let isCurrent = idx == activeIdx
                            let isHovered = hoveredTrackIndex == idx

                            Button(action: {
                                guard isAvailable else { return }
                                store.playTrack(queueTracks[idx], inQueue: queueTracks)
                            }) {
                                VStack(spacing: max(2, h * 0.05)) {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(
                                            isCurrent
                                                ? LinearGradient(
                                                    colors: [Color(hex: "#dcfce7"), Color(hex: "#4ade80"), Color(hex: "#22c55e")],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                                : (isAvailable
                                                    ? LinearGradient(
                                                        colors: [
                                                            Color(hex: isHovered ? "#86efac" : "#22c55e").opacity(isHovered ? 0.95 : 0.72),
                                                            Color(hex: "#15803d").opacity(isHovered ? 0.95 : 0.65)
                                                        ],
                                                        startPoint: .top,
                                                        endPoint: .bottom
                                                    )
                                                    : LinearGradient(
                                                        colors: [Color(hex: "#132217"), Color(hex: "#0d1810")],
                                                        startPoint: .top,
                                                        endPoint: .bottom
                                                    ))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                .stroke(
                                                    isCurrent
                                                        ? Color(hex: "#bbf7d0").opacity(0.95)
                                                        : (isHovered && isAvailable ? Color(hex: "#86efac").opacity(0.8) : Color.white.opacity(0.05)),
                                                    lineWidth: isCurrent ? 1.1 : 0.6
                                                )
                                        )
                                        .shadow(
                                            color: isCurrent
                                                ? Color(hex: "#4ade80").opacity(0.92)
                                                : (isAvailable ? Color(hex: "#22c55e").opacity(isHovered ? 0.65 : 0.25) : .clear),
                                            radius: isCurrent ? 5.5 : 2.5
                                        )
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                                    Text("\(idx + 1)")
                                        .font(.system(size: numFont, weight: isCurrent ? .black : .bold, design: .monospaced))
                                        .foregroundColor(
                                            isCurrent
                                                ? Color(hex: "#bbf7d0")
                                                : (isAvailable ? Color(hex: "#4ade80").opacity(isHovered ? 1.0 : 0.76) : Color(hex: "#334155").opacity(0.65))
                                        )
                                        .fixedSize()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!isAvailable)
                            .onHover { hovering in
                                hoveredTrackIndex = hovering ? idx : (hoveredTrackIndex == idx ? nil : hoveredTrackIndex)
                                if isAvailable {
                                    if hovering {
                                        NSCursor.pointingHand.push()
                                    } else {
                                        NSCursor.pop()
                                    }
                                }
                            }
                            .help(isAvailable ? String(format: "跳至第 %02d 首：%@", idx + 1, queueTracks[idx].title) : "空轨位 \(idx + 1)")
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(.horizontal, max(8, w * 0.022))
                .padding(.vertical, max(5, h * 0.11))

                // Subtle smoked acrylic glass glare + recessed bezel
                LinearGradient(
                    colors: [Color.white.opacity(0.09), Color.clear, Color.white.opacity(0.03)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: max(3, h * 0.08), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - 8. Quiet Bottom Bar Leaf Controls (Isolated Clock Scrubber + Volume + [词])

private struct CDLiveScrubberView: View {
    @ObservedObject var clock: PlaybackClockStore
    let accent: Color
    let trackBg: Color
    let textColor: Color
    let onSeek: (Double) -> Void

    @State private var isHovered: Bool = false
    @State private var isDragging: Bool = false
    @State private var dragFraction: Double = 0.0

    var body: some View {
        let liveFrac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
        let displayFrac = isDragging ? dragFraction : liveFrac
        let displayTime = isDragging ? (dragFraction * clock.duration) : clock.currentTime

        HStack(spacing: 7) {
            Text(formatCDClock(displayTime))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(textColor)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let fillW = w * displayFrac
                let knobD: CGFloat = (isHovered || isDragging) ? 10.5 : 7.5

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(trackBg)
                        .frame(height: (isHovered || isDragging) ? 4.5 : 3.2)

                    Capsule()
                        .fill(accent)
                        .frame(width: max(0, fillW), height: (isHovered || isDragging) ? 4.5 : 3.2)

                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(accent.opacity(0.65), lineWidth: 0.8))
                        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                        .frame(width: knobD, height: knobD)
                        .offset(x: max(0, min(w - knobD, fillW - knobD * 0.5)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            guard clock.duration > 0 else { return }
                            isDragging = true
                            dragFraction = max(0, min(1, Double(val.location.x / w)))
                        }
                        .onEnded { val in
                            guard clock.duration > 0 else {
                                isDragging = false
                                return
                            }
                            let finalFrac = max(0, min(1, Double(val.location.x / w)))
                            isDragging = false
                            onSeek(finalFrac * clock.duration)
                        }
                )
            }
            .frame(height: 16)
            .onHover { isHovered = $0 }

            Text(formatCDClock(clock.duration))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(textColor.opacity(0.85))
                .monospacedDigit()
                .frame(width: 34, alignment: .leading)
        }
    }
}

private struct CDCompactVolumeControl: View {
    let volume: Float
    let accent: Color
    let secondaryText: Color
    let onToggleMute: () -> Void
    let onChangeVolume: (Float) -> Void

    @State private var isHovered: Bool = false

    private var speakerIcon: String {
        if volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.68 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        let clamped = max(0, min(1, Double(volume)))
        let pct = Int((clamped * 100).rounded())

        HStack(spacing: 5) {
            Button(action: onToggleMute) {
                Image(systemName: speakerIcon)
                    .font(.system(size: 11))
                    .foregroundColor(volume <= 0.001 ? Color(hex: "#f43f5e") : secondaryText)
                    .frame(width: 16, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("音量 \(pct)%（点击静音 / 恢复）")

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let fillW = w * clamped
                let knobD: CGFloat = isHovered ? 10 : 8

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(secondaryText.opacity(0.24))
                        .frame(height: 4)
                    Capsule()
                        .fill(accent)
                        .frame(width: max(0, fillW), height: 4)
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.3), radius: 1.8, y: 0.8)
                        .frame(width: knobD, height: knobD)
                        .offset(x: max(0, min(w - knobD, fillW - knobD * 0.5)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let ratio = max(0, min(1, val.location.x / w))
                            onChangeVolume(Float(ratio))
                        }
                )
            }
            .frame(width: 56, height: 18)
            .onHover { isHovered = $0 }
            .help("调节系统音量 \(pct)%")
        }
    }
}

private struct CDDesktopLyricsToggle: View {
    @ObservedObject var store: TapeAmpStore
    let accent: Color
    let secondaryText: Color

    var body: some View {
        let active = store.showDesktopLyrics
        Button(action: { store.showDesktopLyrics.toggle() }) {
            Text("词")
                .font(.system(size: 10.5, weight: active ? .bold : .medium))
                .foregroundColor(active ? accent : secondaryText)
                .frame(width: 22, height: 20)
                .background(active ? accent.opacity(0.15) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(active ? accent.opacity(0.75) : secondaryText.opacity(0.45), lineWidth: 1.0)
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

// MARK: - 9. High-Craft Cached Fallback Plates (Used ONLY if HD PNG not yet present)

private struct MUJIFallbackPlateView: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let cr = w * 0.052

            ZStack {
                // Iconic Naoto Fukasawa matte ivory-white wall-mounted square housing
                RoundedRectangle(cornerRadius: cr, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#fcfbf8"), Color(hex: "#f1efe9"), Color(hex: "#e6e3db")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Perforated circular speaker ventilation grille pattern
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.500, y: size.height * 0.494)
                    let innerR = size.width * 0.345
                    let outerR = size.width * 0.448
                    let step = max(6.0, size.width * 0.022)
                    let dotR = max(1.0, size.width * 0.0042)

                    for y in stride(from: size.height * 0.06, to: size.height * 0.94, by: step) {
                        for x in stride(from: size.width * 0.06, to: size.width * 0.94, by: step) {
                            let dx = x - center.x
                            let dy = y - center.y
                            let dist = hypot(dx, dy)
                            if dist > innerR && dist < outerR {
                                let rect = CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2)
                                ctx.fill(Path(ellipseIn: rect), with: .color(Color.black.opacity(0.14)))
                            }
                        }
                    }
                }

                // Softly recessed circular CD dish
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#eae8e1"), Color(hex: "#f6f5f0")],
                            center: .center,
                            startRadius: w * 0.04,
                            endRadius: w * 0.34
                        )
                    )
                    .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 1.5))
                    .frame(width: w * 0.665, height: w * 0.665)
                    .position(x: w * 0.500, y: h * 0.494)

                // Outer sculpted casing lip
                RoundedRectangle(cornerRadius: cr, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.4)
            }
        }
    }
}

private struct DiscmanFallbackPlateView: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Sculpted metallic clamshell body
                RoundedRectangle(cornerRadius: w * 0.44, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#475569"), Color(hex: "#27303f"), Color(hex: "#161c27")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: w * 0.44, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
                    )

                // Deep recessed circular optical bay
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#141821"), Color(hex: "#090b10")],
                            center: .center,
                            startRadius: 10,
                            endRadius: w * 0.42
                        )
                    )
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1.5))
                    .frame(width: w * 0.805, height: w * 0.805)
                    .position(x: w * 0.498, y: h * 0.438)

                // Right-edge OPEN slide latch
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: "#94a3b8"))
                    .frame(width: w * 0.056, height: h * 0.082)
                    .position(x: w * 0.962, y: h * 0.191)

                // Lower LCD housing frame
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(hex: "#11161f"))
                    .frame(width: w * 0.37, height: h * 0.076)
                    .position(x: w * 0.500, y: h * 0.824)

                // 5 Crescent key silhouettes
                ForEach(
                    [
                        CGPoint(x: 0.325, y: 0.908),
                        CGPoint(x: 0.412, y: 0.924),
                        CGPoint(x: 0.500, y: 0.930),
                        CGPoint(x: 0.588, y: 0.924),
                        CGPoint(x: 0.676, y: 0.908)
                    ],
                    id: \.x
                ) { pt in
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#64748b"), Color(hex: "#334155")],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.7))
                        .frame(width: w * 0.082, height: h * 0.036)
                        .position(x: w * pt.x, y: h * pt.y)
                }
            }
        }
    }
}

private struct CD100FallbackPlateView: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Iconic 1982 Philips champagne brushed-aluminum desktop console
                RoundedRectangle(cornerRadius: w * 0.022, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#e6e9ee"), Color(hex: "#cfd5de"), Color(hex: "#bcc4cf")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: w * 0.022, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5)
                    )

                // Left recessed top-loading optical bay
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(hex: "#161920"))
                    .frame(width: w * 0.436, height: h * 0.562)
                    .position(x: w * 0.282, y: h * 0.337)

                // Right engraved model plate & OPEN/CLOSE mechanical key
                VStack(alignment: .trailing, spacing: 4) {
                    Text("COMPACT DISC")
                        .font(.system(size: max(9, w * 0.017), weight: .black, design: .monospaced))
                        .foregroundColor(Color(hex: "#1e293b"))
                    Text("DIGITAL AUDIO · CD100")
                        .font(.system(size: max(7.5, w * 0.012), weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#475569"))
                }
                .position(x: w * 0.78, y: h * 0.16)

                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color(hex: "#f8fafc"), Color(hex: "#94a3b8")], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.28), lineWidth: 1))
                    .overlay(
                        Text("OPEN/CLOSE")
                            .font(.system(size: max(6.5, w * 0.011), weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#1e293b"))
                    )
                    .frame(width: w * 0.122, height: h * 0.066)
                    .position(x: w * 0.873, y: h * 0.515)

                // Middle recessed 15-LED black bezel strip
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: "#090c0a"))
                    .frame(width: w * 0.870, height: h * 0.138)
                    .position(x: w * 0.501, y: h * 0.747)

                // 5 Bottom silver mechanical buttons
                let keys: [(String, CGRect)] = [
                    ("PLAY / PAUSE", CGRect(x: 0.064, y: 0.876, width: 0.160, height: 0.068)),
                    ("PREV", CGRect(x: 0.314, y: 0.876, width: 0.158, height: 0.068)),
                    ("NEXT", CGRect(x: 0.506, y: 0.876, width: 0.120, height: 0.068)),
                    ("FAV", CGRect(x: 0.660, y: 0.876, width: 0.120, height: 0.068)),
                    ("REPEAT", CGRect(x: 0.814, y: 0.876, width: 0.120, height: 0.068))
                ]
                ForEach(keys, id: \.0) { label, norm in
                    let r = norm.denormalized(in: CGSize(width: w, height: h))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1")], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.26), lineWidth: 1))
                        .overlay(
                            Text(label)
                                .font(.system(size: max(6.5, w * 0.011), weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#1e293b"))
                        )
                        .frame(width: r.width, height: r.height)
                        .position(r.centerPoint)
                }
            }
        }
    }
}

// MARK: - 10. Sleek Compact Mini CD Player Capsule (`CDMiniPlayerView`)

public struct CDMiniPlayerView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var isDark: Bool { store.cdPlayerStyle.isDarkDesk }

    private var accentColor: Color {
        switch store.cdPlayerStyle {
        case .muji: return Color(hex: "#d97706")
        case .discman: return Color(hex: "#38bdf8")
        case .cd100: return Color(hex: "#16a34a")
        }
    }

    private var primaryText: Color {
        isDark ? Color(hex: "#f8fafc") : Color(hex: "#1e293b")
    }

    private var secondaryText: Color {
        isDark ? Color(hex: "#94a3b8") : Color(hex: "#64748b")
    }

    private var bgSurface: Color {
        switch store.cdPlayerStyle {
        case .muji: return Color(red: 0.955, green: 0.949, blue: 0.935)
        case .discman: return Color(red: 0.076, green: 0.086, blue: 0.118)
        case .cd100: return Color(red: 0.895, green: 0.908, blue: 0.928)
        }
    }

    private var borderLine: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top-Edge Interactive Draggable Progress Hairline (Isolated clock observer!)
            CDMiniProgressHairline(
                clock: store.clock,
                accent: accentColor,
                trackColor: borderLine
            ) { targetSec in
                store.seek(to: targetSec)
            }

            HStack(spacing: 10) {
                // Spinning Circular Album CD (Strict 0 Hz when paused/occluded!)
                Button(action: { store.togglePlayPause() }) {
                    ZStack {
                        SpinningAlbumCDView(
                            artwork: store.currentArtworkImage,
                            albumTitle: store.currentTrack?.album ?? "CD",
                            diameter: 54,
                            shouldSpin: store.shouldAnimateVisuals,
                            angularSpeedDegPerSec: 52.0,
                            isLidOpen: true,
                            holeRatio: 0.175
                        )
                        CDCompactSpindleCap(diameter: 10, darkMetal: isDark)
                    }
                    .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.18), radius: 5, y: 2)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(store.playbackState == .playing ? "暂停播放" : "开始播放")

                // Track Info + Live Clock
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.currentTrack?.title ?? "经典 CD 唱机")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(primaryText)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(store.currentTrack?.artist ?? store.cdPlayerStyle.rawValue)
                            .font(.system(size: 10.5))
                            .foregroundColor(secondaryText)
                            .lineLimit(1)

                        CDMiniTimeReadout(clock: store.clock, color: accentColor)
                    }
                }
                .frame(minWidth: 72, alignment: .leading)

                Spacer(minLength: 4)

                // Compact Capsule Controls: Heart, Prev/Play-Pause/Next, [词], Mute, Restore
                HStack(spacing: 6) {
                    // Heart
                    if let track = store.currentTrack {
                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 12))
                                .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : secondaryText)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                    }

                    // Prev
                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(primaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    // Play / Pause
                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 25))
                            .foregroundColor(accentColor)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(store.playbackState == .playing ? "暂停" : "播放")

                    // Next
                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(primaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    // [词]
                    CDDesktopLyricsToggle(
                        store: store,
                        accent: accentColor,
                        secondaryText: secondaryText
                    )

                    // Mute
                    Button(action: { store.toggleMute() }) {
                        Image(systemName: store.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundColor(store.volume <= 0.001 ? Color(hex: "#f43f5e") : secondaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.volume <= 0.001 ? "恢复音量" : "静音")

                    Rectangle()
                        .fill(borderLine)
                        .frame(width: 1, height: 18)

                    // Restore main window
                    Button(action: { store.onToggleMiniPlayer?() }) {
                        Image(systemName: "pip.exit")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(primaryText.opacity(0.82))
                            .frame(width: 24, height: 24)
                            .background(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("还原主窗口 (⌘⇧M)")
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(bgSurface)
        .preferredColorScheme(isDark ? .dark : .light)
        .ignoresSafeArea()
    }
}

private struct CDMiniProgressHairline: View {
    @ObservedObject var clock: PlaybackClockStore
    let accent: Color
    let trackColor: Color
    let onSeek: (Double) -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        GeometryReader { geo in
            let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
            let h: CGFloat = isHovered ? 5.0 : 2.8

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(trackColor)
                    .frame(height: h)
                Rectangle()
                    .fill(accent)
                    .frame(width: geo.size.width * frac, height: h)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        guard geo.size.width > 0, clock.duration > 0 else { return }
                        let ratio = max(0, min(1, Double(val.location.x / geo.size.width)))
                        onSeek(ratio * clock.duration)
                    }
            )
        }
        .frame(height: 6)
    }
}

private struct CDMiniTimeReadout: View {
    @ObservedObject var clock: PlaybackClockStore
    let color: Color

    var body: some View {
        Text(formatCDClock(clock.currentTime))
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundColor(color.opacity(0.9))
            .monospacedDigit()
            .fixedSize()
    }
}

// MARK: - 11. Private Formatting Helpers

private func formatCDClock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    return String(format: "%02d:%02d", total / 60, total % 60)
}

private func compactCDSpecLabel(track: TrackRecord?, format: AudioStreamFormat?) -> String {
    if let fmt = format {
        if fmt.isDSD && fmt.dsdMultiplier > 0 {
            return "DSD\(fmt.dsdMultiplier)"
        }
        let khz = fmt.sampleRate % 1000 == 0
            ? "\(fmt.sampleRate / 1000)"
            : String(format: "%.1f", Double(fmt.sampleRate) / 1000.0)
        return "\(fmt.bitsPerSample)/\(khz)"
    }
    if let trk = track {
        if trk.format == "DSF" || trk.format == "DFF" {
            let mult = max(64, Int((Double(trk.sampleRate) / 44100.0).rounded()))
            return "DSD\(mult)"
        }
        let khz = trk.sampleRate % 1000 == 0
            ? "\(trk.sampleRate / 1000)"
            : String(format: "%.1f", Double(trk.sampleRate) / 1000.0)
        return "\(trk.bitDepth)/\(khz)"
    }
    return "16/44.1"
}
