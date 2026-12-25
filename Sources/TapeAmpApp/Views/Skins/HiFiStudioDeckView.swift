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
        guard let track = store.commandBus.currentTrack else {
            return "点击左侧封面或按 ⌘L 展开曲库"
        }
        return track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)"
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
        .deckContextMenu(store: store)
    }

    // MARK: - 1. Upper Faceplate Strip (36pt)

    private var hifiUpperFaceplateStrip: some View {
        let bus = store.commandBus
        let isPlaying = bus.isPlaying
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

            Button(action: { bus.openEQ() }) {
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
            SkinSwitcherPopoverView(store: store, palette: hifiPalette) {
                store.showSkinPopover = false
            }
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
        let bus = store.commandBus

        return HStack(alignment: .center, spacing: 18) {
            // Left: Clickable 138 × 138 Album Artwork in Recessed CNC Frame
            Button(action: {
                if bus.currentTrack != nil {
                    bus.openImmersiveLyrics()
                } else {
                    bus.openLibrary()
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
                        Image(systemName: bus.currentTrack != nil ? "arrow.up.left.and.arrow.down.right" : "books.vertical")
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
            .help(bus.currentTrack != nil ? "展开歌词面板" : "展开曲库选歌 (⌘L)")

            // Right: Track Title, Artist · Album & Machined Switches
            VStack(alignment: .leading, spacing: 7) {
                Text(bus.currentTrack?.title ?? "等待无损信号输入")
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

                    Button(action: { bus.openEQ() }) {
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

                if bus.currentTrack == nil {
                    Button(action: { bus.openLibrary() }) {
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
        let bus = store.commandBus
        let eqActive = bus.isEQEnabled || abs(store.channelBalance) >= 0.01

        return VStack(spacing: 0) {
            HiFiDockScrubberBar(
                store: store,
                accent: mcIntoshBlue,
                border: Color.white.opacity(0.12)
            )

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
                    Button(action: { bus.toggleShuffle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(bus.isShuffled ? mcIntoshBlue : Color(hex: "#94a3b8"))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("随机播放")

                    Button(action: { bus.previousTrack() }) {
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

                    Button(action: { bus.playPause() }) {
                        Image(systemName: bus.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(mcIntoshBlue)
                            .shadow(color: mcIntoshBlue.opacity(0.36), radius: 6)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { bus.nextTrack() }) {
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

                    Button(action: { bus.cycleRepeatMode() }) {
                        Image(systemName: bus.repeatMode.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(bus.repeatMode == .off ? Color(hex: "#94a3b8") : mcIntoshBlue)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("循环模式：\(bus.repeatMode.rawValue)")
                }

                Spacer(minLength: 6)

                // Right: Compact Icon-Only EQ Pill + Full-Travel Volume Slider (122pt <= 124pt)
                HStack(spacing: 7) {
                    Button(action: { bus.openEQ() }) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(eqActive ? mcIntoshBlue : Color.white.opacity(0.67))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4.5)
                            .background(eqActive ? mcIntoshBlue.opacity(0.16) : Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .stroke(eqActive ? mcIntoshBlue.opacity(0.52) : Color.white.opacity(0.16), lineWidth: 1)
                            )
                            .cornerRadius(13)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开均衡器 (EQ)、声道平衡与输出设备设置 (⌘,)")

                    HiFiDockVolumeControl(
                        store: store,
                        accent: mcIntoshBlue,
                        secondaryText: Color(hex: "#cbd5e1"),
                        sliderWidth: 66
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
            Button(action: { store.commandBus.openEQ() }) {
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

// ============================================================================
// Headless Slot-Backed Machined Scrubber & Volume Primitives
// - Uses `ProgressControlSlot` (0 Hz isolated clock + drag-debounce + hover preview)
// - Uses `VolumeControlSlot` + `VolumeTrackInteractionOverlay` (1:1 CoreAudio HAL
//   parity, scroll-wheel fine-tuning, and anti-window-drag protection)
// ============================================================================

private struct HiFiDockScrubberBar: View {
    let store: TapeAmpStore
    let accent: Color
    let border: Color
    var height: CGFloat = 8
    var restingThickness: CGFloat = 2.5
    var hoveredThickness: CGFloat = 5.0

    var body: some View {
        ProgressControlSlot(
            clock: store.clock,
            commandBus: store.commandBus,
            inset: 0,
            seekDuringDrag: false
        ) { state in
            GeometryReader { geo in
                let barH = (state.isHovered || state.isDragging) ? hoveredThickness : restingThickness
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(border.opacity(1.2))
                        .frame(height: barH)

                    if let hoverFrac = state.hoverProgress, !state.isDragging {
                        Rectangle()
                            .fill(accent.opacity(0.28))
                            .frame(width: max(0, geo.size.width * hoverFrac), height: barH)
                    }

                    Rectangle()
                        .fill(accent)
                        .frame(width: max(0, geo.size.width * state.progress), height: barH)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(height: height)
        }
    }
}

private struct HiFiDockVolumeControl: View {
    let store: TapeAmpStore
    let accent: Color
    let secondaryText: Color
    var sliderWidth: CGFloat = 66

    @State private var isHovered: Bool = false
    @State private var isDragging: Bool = false

    var body: some View {
        VolumeControlSlot(
            commandBus: store.commandBus,
            interactiveTrack: false
        ) { state in
            HStack(spacing: 6) {
                Button(action: state.toggleMute) {
                    Image(systemName: state.speakerSymbolName)
                        .font(.system(size: 11))
                        .foregroundColor(state.isMuted ? Color(hex: "#f87171") : secondaryText)
                        .frame(width: 14, alignment: .center)
                }
                .buttonStyle(.plain)
                .help("音量 \(state.percentage)%（点击静音/恢复）")

                GeometryReader { geo in
                    let clamped = max(0, min(1, Double(state.volume)))
                    let w = max(1, geo.size.width)
                    let knobD: CGFloat = (isHovered || isDragging) ? 11 : 9
                    let travel = max(1, w - knobD)
                    let knobX = clamped * travel
                    let fillW: CGFloat = clamped <= 0.001 ? 0 : (clamped >= 0.999 ? w : knobX + knobD * 0.5)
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
                            .offset(x: knobX)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(
                        VolumeTrackInteractionOverlay(
                            store: store,
                            inset: knobD * 0.5,
                            enableScrollWheel: true,
                            onHoverChanged: { isHovered = $0 },
                            onDraggingChanged: { isDragging = $0 }
                        )
                    )
                }
                .frame(width: sliderWidth, height: 18)
                .help("系统音量 \(state.percentage)%（支持滚轮微调）")
            }
        }
    }
}

// ============================================================================
// Matched Compact Mini Pre-Amp Strip: HiFiMiniDeckView (`468 × 82`)
// - Dark CNC titanium brushed aluminum faceplate with McIntosh-Blue dual VU ticks
// - Strict 0 Hz energy guard: `HiFiMiniLiveVUTicksView` observes `PlaybackClockStore`
//   ONLY when `store.shouldAnimateVisuals == true`; otherwise `HiFiMiniStaticVUTicksView`
// - Headless `ProgressControlSlot` hairline scrubber + `DeckCommandBus` controls
// ============================================================================

public struct HiFiMiniDeckView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var isCoverHovered: Bool = false

    private let mcIntoshBlue = Color(hex: "#38bdf8")
    private let warmGold = Color(hex: "#f59e0b")

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var mat: HardwareMaterialProfile {
        HardwareMaterialProfile.resolve(skin: .hifiStudio)
    }

    public var body: some View {
        let bus = store.commandBus
        let ledColor = store.signalPath.purity == .bitPerfect ? warmGold : mcIntoshBlue

        ZStack {
            HardwareSurfaceBackdrop(material: mat, cornerRadius: 0)

            // Static 0 Hz anodized CNC titanium sheen matching full HiFi pre-amp enclosure
            LinearGradient(
                colors: [
                    Color.white.opacity(0.042),
                    Color.clear,
                    Color.white.opacity(0.015),
                    Color.black.opacity(0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Top-edge interactive progress hairline via `ProgressControlSlot`
                HiFiDockScrubberBar(
                    store: store,
                    accent: mcIntoshBlue,
                    border: Color.white.opacity(0.14),
                    height: 6,
                    restingThickness: 2.5,
                    hoveredThickness: 4.5
                )

                Rectangle()
                    .fill(Color.black.opacity(0.45))
                    .frame(height: 0.75)

                HStack(spacing: 9) {
                    // Left: Recessed CNC Album Artwork (`50 × 50` inside `53 × 53` bezel)
                    Button(action: { bus.playPause() }) {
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
                                    .font(.system(size: 20, weight: .ultraLight))
                                    .foregroundColor(mcIntoshBlue.opacity(0.50))
                            }

                            if isCoverHovered {
                                Color.black.opacity(0.42)
                                Image(systemName: bus.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .frame(width: 50, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                        )
                        .padding(1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(mat.bezelDarkFrame.opacity(0.88))
                        )
                        .shadow(color: .black.opacity(0.40), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                    .onHover { isCoverHovered = $0 }
                    .help(bus.isPlaying ? "暂停播放" : "开始播放")

                    // Center-Left: Track Info + Isolated Clock + Live/Static Mini McIntosh-Blue VU Ticks
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(bus.isPlaying ? ledColor : ledColor.opacity(0.50))
                                .frame(width: 5, height: 5)
                                .shadow(color: bus.isPlaying ? ledColor.opacity(0.85) : .clear, radius: 3)

                            Text(bus.currentTrack?.title ?? "HiFi Dual-VU Pre-Amp")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(bus.currentTrack?.artist ?? "等待无损信号输入")
                                .font(.system(size: 10))
                                .foregroundColor(Color(hex: "#94a3b8"))
                                .lineLimit(1)

                            Spacer(minLength: 2)

                            DockTimeReadout(clock: store.clock, showDuration: false, color: mcIntoshBlue)
                                .fixedSize()
                        }

                        // Strict 0 Hz VU energy guard: detach PlaybackClockStore when `!shouldAnimateVisuals`
                        Group {
                            if store.shouldAnimateVisuals {
                                HiFiMiniLiveVUTicksView(clock: store.clock)
                            } else {
                                HiFiMiniStaticVUTicksView()
                            }
                        }
                        .padding(.top, 0.5)
                    }
                    .frame(minWidth: 118, maxWidth: .infinity, alignment: .leading)

                    // Right: Machined Mini Pre-Amp Controls (All routed via `DeckCommandBus`)
                    HStack(spacing: 5.5) {
                        Button(action: { bus.toggleFavorite() }) {
                            Image(systemName: bus.isCurrentTrackFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(bus.isCurrentTrackFavorite ? Color(hex: "#f43f5e") : Color(hex: "#94a3b8"))
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(bus.currentTrack == nil)
                        .opacity(bus.currentTrack == nil ? 0.38 : 1.0)
                        .help(bus.isCurrentTrackFavorite ? "取消红心收藏" : "红心收藏")

                        HStack(spacing: 4.5) {
                            Button(action: { bus.previousTrack() }) {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Color.white.opacity(0.075))
                                    .overlay(Circle().stroke(Color.white.opacity(0.11), lineWidth: 0.7))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("上一曲")

                            Button(action: { bus.playPause() }) {
                                Image(systemName: bus.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundColor(mcIntoshBlue)
                                    .shadow(color: mcIntoshBlue.opacity(0.38), radius: 5)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .help(bus.isPlaying ? "暂停" : "播放")

                            Button(action: { bus.nextTrack() }) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Color.white.opacity(0.075))
                                    .overlay(Circle().stroke(Color.white.opacity(0.11), lineWidth: 0.7))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("下一曲")
                        }

                        Button(action: { bus.toggleDesktopLyrics() }) {
                            Text("词")
                                .font(.system(size: 10.5, weight: bus.showDesktopLyrics ? .bold : .medium))
                                .foregroundColor(bus.showDesktopLyrics ? mcIntoshBlue : Color(hex: "#94a3b8"))
                                .frame(width: 21, height: 20)
                                .background(bus.showDesktopLyrics ? mcIntoshBlue.opacity(0.16) : Color.black.opacity(0.32))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                        .stroke(bus.showDesktopLyrics ? mcIntoshBlue.opacity(0.65) : Color.white.opacity(0.18), lineWidth: 0.9)
                                )
                                .cornerRadius(4.5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(bus.showDesktopLyrics ? "关闭桌面悬浮歌词" : "开启桌面悬浮歌词")

                        VolumeControlSlot(commandBus: bus, interactiveTrack: false) { volState in
                            Button(action: volState.toggleMute) {
                                Image(systemName: volState.speakerSymbolName)
                                    .font(.system(size: 11))
                                    .foregroundColor(volState.isMuted ? Color(hex: "#f87171") : Color(hex: "#cbd5e1"))
                                    .frame(width: 20, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("音量 \(volState.percentage)%（点击静音/恢复）")
                        }

                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 1, height: 18)

                        Button(action: { bus.toggleMiniPlayer() }) {
                            Image(systemName: "pip.exit")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.86))
                                .frame(width: 25, height: 25)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(mat.keycapBg.opacity(0.85))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(mat.keycapBorder, lineWidth: 0.85)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("还原主窗口 (⌘⇧M)")
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        .deckContextMenu(store: store)
    }
}

private struct HiFiMiniLiveVUTicksView: View {
    @ObservedObject var clock: PlaybackClockStore

    var body: some View {
        let snap = clock.meterSnapshot
        HiFiMiniVUTicksContent(
            leftRMS: snap.leftRMS,
            rightRMS: snap.rightRMS,
            leftPeak: snap.leftPeak,
            rightPeak: snap.rightPeak
        )
    }
}

private struct HiFiMiniStaticVUTicksView: View {
    var body: some View {
        HiFiMiniVUTicksContent(leftRMS: 0, rightRMS: 0, leftPeak: 0, rightPeak: 0)
    }
}

private struct HiFiMiniVUTicksContent: View {
    let leftRMS: Float
    let rightRMS: Float
    let leftPeak: Float
    let rightPeak: Float

    private let tickCount = 14
    private let mcIntoshBlue = Color(hex: "#38bdf8")
    private let warmGold = Color(hex: "#f59e0b")
    private let peakRed = Color(hex: "#ef4444")

    private func litTicks(rms: Float, peak: Float) -> Int {
        guard rms > 0.001 || peak > 0.005 else { return 0 }
        let effective = max(Double(rms), Double(peak) * 0.65)
        let db = 20.0 * log10(max(0.0001, effective))
        let normalized = max(0.0, min(1.0, (db + 42.0) / 42.0))
        return max(0, min(tickCount, Int((normalized * Double(tickCount)).rounded(.up))))
    }

    var body: some View {
        let leftLit = litTicks(rms: leftRMS, peak: leftPeak)
        let rightLit = litTicks(rms: rightRMS, peak: rightPeak)

        VStack(spacing: 1.5) {
            channelBar(label: "L", litCount: leftLit, isPeaking: leftPeak >= 0.82)
            channelBar(label: "R", litCount: rightLit, isPeaking: rightPeak >= 0.82)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .frame(height: 20)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(red: 0.020, green: 0.032, blue: 0.052))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(mcIntoshBlue.opacity(0.28), lineWidth: 0.75)
        )
    }

    private func channelBar(label: String, litCount: Int, isPeaking: Bool) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 6, weight: .heavy, design: .monospaced))
                .foregroundColor(mcIntoshBlue.opacity(0.76))
                .frame(width: 7, height: 6.5, alignment: .leading)

            HStack(spacing: 2) {
                ForEach(0..<tickCount, id: \.self) { idx in
                    let isLit = idx < litCount || (isPeaking && idx == tickCount - 1)
                    let baseColor: Color = idx >= 12 ? peakRed : (idx >= 10 ? warmGold : mcIntoshBlue)
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(isLit ? baseColor : baseColor.opacity(0.15))
                        .frame(maxWidth: .infinity)
                        .frame(height: 4)
                }
            }
        }
        .frame(height: 6.5)
    }
}
