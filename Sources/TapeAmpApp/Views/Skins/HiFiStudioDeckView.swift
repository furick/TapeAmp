import Foundation
import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Option 2A Bare Hardware Skin: HiFi Studio Dual-VU Pre-Amp (`492 × 472`)
// - Pure Borderless Precision CNC Titanium Brushed-Aluminum Enclosure (`cornerRadius: 15`)
// - Isolated 30 Hz Dual McIntosh-Blue Analog VU + Center Recessed OLED Stage
//   with Strict 0 Hz Static Fallback when `!store.shouldAnimateVisuals`
// - 0 Hz Album Artwork, Track Metadata & Machined Pure Direct / Balance Switches
// - Strictly Symmetric 492pt Machined Transport, Scrubber & Full-Travel Volume Dock
// ============================================================================

public struct HiFiStudioDeckView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var isCoverHovered: Bool = false

    private let mcIntoshBlue = Color(hex: "#38bdf8")
    private let warmGold = Color(hex: "#f59e0b")
    private let chassisWidth: CGFloat = 492
    private let chassisHeight: CGFloat = 472
    private let chassisCornerRadius: CGFloat = 15

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var mat: HardwareMaterialProfile {
        HardwareMaterialProfile.resolve(skin: .hifiStudio)
    }

    private var hifiPalette: SkinPalette {
        SkinPalette.resolve(
            skin: .hifiStudio,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    private var purityColor: Color {
        switch store.signalPath.purity {
        case .bitPerfect: return warmGold
        case .highQuality: return mcIntoshBlue
        case .resampled: return Color(hex: "#fb923c")
        }
    }

    private var balanceBadgeText: String {
        let b = store.channelBalance
        if abs(b) < 0.01 { return "BAL · CENTER" }
        let pct = Int((abs(b) * 100).rounded())
        return b < 0 ? "BAL · L\(pct)%" : "BAL · R\(pct)%"
    }

    private var subtitleText: String {
        guard let track = store.currentTrack else {
            return "点击左侧封面或按 ⌘L 展开曲库"
        }
        return track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)"
    }

    private var isLibraryEffectivelyOpen: Bool {
        !store.isHardwarePeripheralHidden && store.isHardwareLibraryExpanded
    }

    /// Safely restores Solo mode (`isHardwarePeripheralHidden = false`) before expanding the companion library.
    private func openHardwareLibrary() {
        withAnimation(.easeInOut(duration: 0.22)) {
            if store.isHardwarePeripheralHidden {
                store.isHardwarePeripheralHidden = false
            }
            store.isHardwareLibraryExpanded = true
        }
    }

    /// Safely toggles the companion library, restoring Solo mode first when opening.
    private func toggleHardwareLibrary() {
        withAnimation(.easeInOut(duration: 0.22)) {
            if isLibraryEffectivelyOpen {
                store.isHardwareLibraryExpanded = false
            } else {
                if store.isHardwarePeripheralHidden {
                    store.isHardwarePeripheralHidden = false
                }
                store.isHardwareLibraryExpanded = true
            }
        }
    }

    public var body: some View {
        ZStack {
            HardwareSurfaceBackdrop(material: mat, cornerRadius: chassisCornerRadius)

            // Static 0 Hz anodized CNC titanium top-sheen layer harmonizing with companion brushed aluminum
            LinearGradient(
                colors: [
                    Color.white.opacity(0.042),
                    Color.clear,
                    Color.white.opacity(0.016),
                    Color.black.opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .clipShape(RoundedRectangle(cornerRadius: chassisCornerRadius, style: .continuous))
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // 1. Upper CNC Faceplate Strip (36pt)
                hifiUpperFaceplateStrip

                cncGrooveDivider

                // 2. Dual-VU & Recessed Center OLED Stage
                // Strict 0 Hz energy guard: detach PlaybackClockStore observer completely when `!shouldAnimateVisuals`!
                Group {
                    if store.shouldAnimateVisuals {
                        HiFiPreAmpLiveVUStageView(store: store, clock: store.clock)
                    } else {
                        HiFiPreAmpStaticVUStageView(store: store)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 12)

                cncGrooveDivider

                // 3. Middle Deck Stage (0 Hz Artwork + Metadata + Machined Switches)
                hifiMiddleDeckStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // 4. Bottom Machined Transport & Volume Dock (8pt scrubber + 58pt controls)
                hifiBottomDock
            }
            .clipShape(RoundedRectangle(cornerRadius: chassisCornerRadius, style: .continuous))

            // Outer CNC anodized chamfer rim over clipped sublayers (matches Option 2A companion console bevel)
            RoundedRectangle(cornerRadius: chassisCornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [mat.shellTopBevel, Color.white.opacity(0.05), mat.shellBottomShadow],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
                .allowsHitTesting(false)

            // 4 precision recessed anodized corner hex/screw accents (4px)
            cornerHexScrewsOverlay
        }
        .frame(width: chassisWidth, height: chassisHeight)
        // Matched to Option 2A companion console elevation and safely inside 16pt hardwareShadowMargin
        .shadow(color: .black.opacity(0.42), radius: 15, x: 0, y: 8)
        .shadow(color: .black.opacity(0.14), radius: 4, x: 0, y: 2)
        .contextMenu {
            Button(isLibraryEffectivelyOpen ? "收起曲库 (⌘L)" : "打开曲库 (⌘L)") {
                toggleHardwareLibrary()
            }

            Button(store.isHardwarePeripheralHidden ? "展开右侧外设" : "收起右侧外设") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.isHardwarePeripheralHidden.toggle()
                }
            }

            Divider()

            Button("音频输出与均衡器 (⌘,)") {
                store.showAudioSettingsSheet = true
            }

            Button("切换皮肤外观 (⌘⇧T)") {
                DispatchQueue.main.async {
                    store.showSkinPopover = true
                }
            }

            Button("极简迷你模式 (⌘⇧M)") {
                store.onToggleMiniPlayer?()
            }

            Divider()

            Button("关闭窗口") {
                store.onCloseMainWindow?()
            }
        }
    }

    // MARK: - 1. Upper Faceplate Strip (36pt)

    private var hifiUpperFaceplateStrip: some View {
        let isPlaying = store.playbackState == .playing
        let ledColor = store.signalPath.purity == .bitPerfect ? warmGold : mcIntoshBlue

        return HStack(spacing: 8) {
            HStack(spacing: 7) {
                Circle()
                    .fill(isPlaying ? ledColor : ledColor.opacity(0.55))
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: isPlaying ? ledColor.opacity(0.88) : ledColor.opacity(0.25), radius: isPlaying ? 4 : 2)

                Text("TAPEAMP · DUAL-VU PRE-AMP")
                    .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                    .tracking(0.85)
                    .foregroundColor(Color(hex: "#e2e8f0"))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button(action: { store.showAudioSettingsSheet = true }) {
                Text(store.signalPath.purity.rawValue)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(purityColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2.5)
                    .background(Color.black.opacity(0.40))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .stroke(purityColor.opacity(0.40), lineWidth: 0.85)
                    )
                    .cornerRadius(4.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("查看音频信号链路与输出设备设置 (⌘,)")
        }
        .padding(.horizontal, 20)
        .frame(height: 36)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.20), Color.black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
            SkinSwitcherPopoverView(store: store, palette: hifiPalette)
        }
    }

    private var cncGrooveDivider: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.black.opacity(0.52)).frame(height: 1)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }
    }

    // MARK: - 2. Middle Deck Stage (0 Hz Artwork + Metadata + Hardware Switches)

    private var hifiMiddleDeckStage: some View {
        HStack(alignment: .center, spacing: 18) {
            // Left: Clickable 138 × 138 Album Artwork in Recessed CNC Frame
            Button(action: {
                if store.currentTrack != nil {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        store.showImmersiveView = true
                    }
                } else {
                    openHardwareLibrary()
                }
            }) {
                ZStack {
                    if let img = store.currentArtworkImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        LinearGradient(
                            colors: [Color(hex: "#151a24"), Color(hex: "#0c1017")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 38, weight: .ultraLight))
                            .foregroundColor(mcIntoshBlue.opacity(0.45))
                    }

                    if isCoverHovered {
                        Color.black.opacity(0.46)
                        Image(systemName: store.currentTrack != nil ? "arrow.up.left.and.arrow.down.right" : "books.vertical")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 138, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.22), Color.white.opacity(0.07)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(mat.bezelDarkFrame.opacity(0.85))
                )
                .shadow(color: .black.opacity(0.44), radius: 12, y: 6)
            }
            .buttonStyle(.plain)
            .onHover { isCoverHovered = $0 }
            .help(store.currentTrack != nil ? "展开沉浸歌词详情页" : "展开曲库选歌 (⌘L)")

            // Right: Track Title, Artist · Album & Machined Switches
            VStack(alignment: .leading, spacing: 7) {
                Text(store.currentTrack?.title ?? "等待无损信号输入")
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(subtitleText)
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#94a3b8"))
                    .lineLimit(2)

                HStack(spacing: 8) {
                    let isDirect = store.dspConfig.isPureDirectBypass
                    let switchAccent = isDirect ? warmGold : mcIntoshBlue

                    Button(action: { store.togglePureDirectBypass() }) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(switchAccent)
                                .frame(width: 5.5, height: 5.5)
                                .shadow(color: switchAccent.opacity(0.8), radius: 3)
                            Text(isDirect ? "PURE DIRECT" : "PEQ · \(store.activeEQShortLabel)")
                                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.black.opacity(0.46))
                        )
                        .foregroundColor(switchAccent)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(switchAccent.opacity(0.55), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("切换 Pure Direct 纯直出 / 10 段均衡器")

                    Button(action: { store.showAudioSettingsSheet = true }) {
                        let isCentered = abs(store.channelBalance) < 0.01
                        Text(balanceBadgeText)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(mat.keycapBg.opacity(0.72))
                            )
                            .foregroundColor(isCentered ? Color(hex: "#cbd5e1").opacity(0.86) : mcIntoshBlue)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isCentered ? mat.keycapBorder : mcIntoshBlue.opacity(0.50), lineWidth: 0.9)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("调整声道平衡与 DAC 输出设置 (⌘,)")
                }
                .padding(.top, 4)

                if store.currentTrack == nil {
                    Button(action: openHardwareLibrary) {
                        HStack(spacing: 5) {
                            Image(systemName: "books.vertical")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("展开曲库选歌 (⌘L)")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(mcIntoshBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(mcIntoshBlue.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(mcIntoshBlue.opacity(0.45), lineWidth: 0.9)
                        )
                        .cornerRadius(6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
    }

    // MARK: - 3. Bottom Machined Transport & Volume Dock (Strictly fits 492pt)

    private var hifiBottomDock: some View {
        VStack(spacing: 0) {
            DockScrubberBar(
                clock: store.clock,
                accent: mcIntoshBlue,
                border: Color.white.opacity(0.12)
            ) { targetSec in
                store.seek(to: targetSec)
            }

            HStack(spacing: 0) {
                // Left: Compact recessed digital clock (equal width balance to keep transport dead-center)
                HStack(spacing: 3) {
                    DockTimeReadout(clock: store.clock, showDuration: false, color: mcIntoshBlue)
                    Text("/")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.white.opacity(0.38))
                    DockTimeReadout(clock: store.clock, showDuration: true, color: Color(hex: "#94a3b8"))
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.46))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                )
                .cornerRadius(5)
                .frame(minWidth: 124, alignment: .leading)

                Spacer(minLength: 6)

                // Center: Machined Hardware Transport Cluster (162pt symmetric)
                HStack(spacing: 8) {
                    Button(action: { store.isShuffled.toggle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(store.isShuffled ? mcIntoshBlue : Color(hex: "#94a3b8"))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("随机播放")

                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 12.5))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.075))
                            .overlay(Circle().stroke(Color.white.opacity(0.10), lineWidth: 0.7))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(mcIntoshBlue)
                            .shadow(color: mcIntoshBlue.opacity(0.36), radius: 6)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12.5))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.075))
                            .overlay(Circle().stroke(Color.white.opacity(0.10), lineWidth: 0.7))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    Button(action: { store.cycleRepeatMode() }) {
                        Image(systemName: store.repeatMode.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(store.repeatMode == .off ? Color(hex: "#94a3b8") : mcIntoshBlue)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("循环模式：\(store.repeatMode.rawValue)")
                }

                Spacer(minLength: 6)

                // Right: Compact Icon-Only EQ Pill + Full-Travel Volume Slider (122pt <= 124pt)
                HStack(spacing: 7) {
                    CompactEQPillButton(store: store, accent: mcIntoshBlue, isLight: false, iconOnly: true)

                    DockVolumeControlView(
                        volume: Binding(get: { store.volume }, set: { store.setVolume($0) }),
                        accent: mcIntoshBlue,
                        secondaryText: Color(hex: "#cbd5e1"),
                        sliderWidth: 66,
                        onToggleMute: { store.toggleMute() }
                    )
                }
                .frame(minWidth: 124, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.105, green: 0.116, blue: 0.148), Color(red: 0.066, green: 0.074, blue: 0.095)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - 4. Machined Corner Hex/Screw Accents (4px)

    private var cornerHexScrewsOverlay: some View {
        VStack {
            HStack {
                machinedCornerScrew
                Spacer()
                machinedCornerScrew
            }
            Spacer()
            HStack {
                machinedCornerScrew
                Spacer()
                machinedCornerScrew
            }
        }
        .padding(8)
        .allowsHitTesting(false)
    }

    private var machinedCornerScrew: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [Color.black.opacity(0.76), Color(hex: "#272d38")],
                    center: .topLeading,
                    startRadius: 0.2,
                    endRadius: 3.0
                )
            )
            .frame(width: 4, height: 4)
            .overlay(
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [Color.black.opacity(0.72), Color.white.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.65
                    )
            )
    }
}

// ============================================================================
// Isolated 30 Hz Dual McIntosh-Blue VU + Recessed Center OLED Signal Path Stage
// - `HiFiPreAmpLiveVUStageView` observes `PlaybackClockStore` ONLY while
//   `store.shouldAnimateVisuals == true` (keeps middle deck & artwork at 0 Hz).
// - `HiFiPreAmpStaticVUStageView` holds ZERO `clock` subscription so paused,
//   minimized, hidden, or occluded windows stay at a strict 0 Hz with needles
//   resting cleanly at `-∞ dB`.
// ============================================================================

private struct HiFiPreAmpLiveVUStageView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore

    var body: some View {
        let active = store.shouldAnimateVisuals
        let snap = active ? clock.meterSnapshot : .silent
        HiFiPreAmpVUStageContent(
            store: store,
            leftRMS: snap.leftRMS,
            rightRMS: snap.rightRMS,
            leftPeak: snap.leftPeak,
            rightPeak: snap.rightPeak
        )
    }
}

private struct HiFiPreAmpStaticVUStageView: View {
    @ObservedObject var store: TapeAmpStore

    var body: some View {
        HiFiPreAmpVUStageContent(
            store: store,
            leftRMS: 0,
            rightRMS: 0,
            leftPeak: 0,
            rightPeak: 0
        )
    }
}

private struct HiFiPreAmpVUStageContent: View {
    @ObservedObject var store: TapeAmpStore
    let leftRMS: Float
    let rightRMS: Float
    let leftPeak: Float
    let rightPeak: Float

    private var purityColor: Color {
        switch store.signalPath.purity {
        case .bitPerfect: return Color(hex: "#f59e0b")
        case .highQuality: return Color(hex: "#38bdf8")
        case .resampled: return Color(hex: "#fb923c")
        }
    }

    private var deviceDisplayName: String {
        let name = store.signalPath.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "CoreAudio Output" : name
    }

    private func dbReadout(for rms: Float) -> String {
        if rms <= 0.001 { return "-∞ dB" }
        let db = max(-60.0, 20.0 * log10(Double(rms)))
        return String(format: "%+.1f dB", db)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            // Left Channel Illuminated VU Bay (115 × 82pt recessed housing)
            vuMeterWell(
                channelLabel: "L · CH1",
                subLabel: "LEFT",
                rms: leftRMS,
                peak: leftPeak
            )

            // Center Recessed OLED Signal Path & dB Readout (200 × 82pt inside 464pt bay)
            Button(action: { store.showAudioSettingsSheet = true }) {
                VStack(spacing: 3.5) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(purityColor)
                            .frame(width: 5.5, height: 5.5)
                            .shadow(color: purityColor.opacity(0.85), radius: 3)
                        Text(store.signalPath.purity.rawValue)
                            .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                            .foregroundColor(purityColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Text(store.currentStreamFormat?.displayBadge ?? store.currentTrack?.specBadge ?? "STANDBY · 24-BIT READY")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#e0f2fe"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)

                    Text(deviceDisplayName)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(Color(hex: "#7dd3fc").opacity(0.78))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(height: 0.8)
                        .padding(.vertical, 0.5)

                    HStack(spacing: 4) {
                        Text("L \(dbReadout(for: leftRMS))")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text("·")
                            .opacity(0.45)
                        Text("R \(dbReadout(for: rightRMS))")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(hex: "#38bdf8").opacity(0.90))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .frame(height: 82)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.025, green: 0.042, blue: 0.068), Color(red: 0.015, green: 0.022, blue: 0.036)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color(hex: "#38bdf8").opacity(0.30), lineWidth: 1)
                )
                .cornerRadius(7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击查看详细信号链路与输出设备设置 (⌘,)")

            // Right Channel Illuminated VU Bay (115 × 82pt recessed housing)
            vuMeterWell(
                channelLabel: "R · CH2",
                subLabel: "RIGHT",
                rms: rightRMS,
                peak: rightPeak
            )
        }
        .padding(9)
        .background(
            LinearGradient(
                colors: [Color(red: 0.056, green: 0.064, blue: 0.084), Color(red: 0.034, green: 0.040, blue: 0.054)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.black.opacity(0.68), Color.white.opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
        )
        .cornerRadius(11)
    }

    private func vuMeterWell(channelLabel: String, subLabel: String, rms: Float, peak: Float) -> some View {
        VStack(spacing: 6) {
            SingleAnalogVUDialView(
                channelLabel: channelLabel,
                level: rms,
                style: .compact
            )
            channelSubStrip(label: subLabel, peak: peak)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 8)
        .frame(width: 115, height: 82)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(hex: "#0A0D13").opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.black.opacity(0.62), Color.white.opacity(0.11)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
        )
    }

    private func channelSubStrip(label: String, peak: Float) -> some View {
        let isPeaking = peak >= 0.82
        return HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: "#94a3b8").opacity(0.82))
            Spacer(minLength: 2)
            Text("PEAK")
                .font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundColor(isPeaking ? Color(hex: "#f87171") : Color.white.opacity(0.32))
            Circle()
                .fill(isPeaking ? Color(hex: "#ef4444") : Color.red.opacity(0.20))
                .frame(width: 5, height: 5)
                .shadow(color: isPeaking ? Color(hex: "#ef4444").opacity(0.85) : .clear, radius: 3)
        }
        .padding(.horizontal, 2)
        .frame(height: 12)
    }
}
