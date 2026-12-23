import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Hardware Skin: Portable Discman Clamshell CD
// - Static Studio PNG Plate: `skin_cd_discman_shell` (703 × 849, aspect = 0.8280)
// - 3D `-106°` frosted polycarbonate flip-up lid (fades cleanly past -88° so 0% of
//   the cover art & blue laser pickup lens are obstructed when opened!)
// - Crisp single-line non-wrapping dark-on-sage monochrome LCD (isolated clock leaf!)
// - Open-lid disc swap animation driven by Stage 1 `MediaSwapCoordinator`
// - Physical edge OPEN latch + 5 sculpted crescent key hotspots
// - Stage 1 `HardwarePlateCanvas`, `PlateCalibrationController`, `.plateCalibrationSupport`,
//   `ProgressControlSlot`, `VolumeControlSlot`, `DeckCommandBus`, `.deckContextMenu`
// - ZERO family-switcher UI (pure standalone portable Discman clamshell!)
// ============================================================================

// MARK: - 1. Calibrated Normalized Hardware Layout (0.0 ... 1.0)

public struct CDDiscmanPlateLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.8280 // 703 × 849
    public var discCenter = CGPoint(x: 0.495, y: 0.431)
    public var discDiameterRatio: CGFloat = 0.768    // relative to plate width
    public var lidDiameterRatio: CGFloat = 0.802     // circular frosted flip-up lid (seats flush in 0.804 machined bevel)
    public var lcdRect = CGRect(x: 0.318, y: 0.799, width: 0.364, height: 0.060)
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
            "// Calibrated CDDiscmanPlateLayout (skin_cd_discman_shell, 703×849, aspect = 0.8280)",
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

// MARK: - 2. Standalone Discman Clamshell Full Deck View

public struct CDDiscmanDeckView: View {
    @ObservedObject public var store: TapeAmpStore

    @State private var layout = CDDiscmanPlateLayout()
    @StateObject private var calibration = PlateCalibrationController(
        plateAssetName: "skin_cd_discman_shell",
        defaultSelectedID: "discBounds"
    )
    @StateObject private var swapCoordinator = MediaSwapCoordinator()

    // 3D -106° Frosted Hinged Lid State
    @State private var isLidOpen: Bool = false
    @State private var lidWasPinnedOpenBeforeSwap: Bool = false

    // Disc Swap Transform State (driven purely by `swapCoordinator.phase`)
    @State private var discOffsetXRatio: CGFloat = 0.0
    @State private var discOffsetYRatio: CGFloat = 0.0
    @State private var discLiftScale: CGFloat = 1.0
    @State private var discOpacity: Double = 1.0
    @State private var discShadowBoost: CGFloat = 0.0
    @State private var displayedArtwork: NSImage?

    private static let ejectDuration: Double = 0.46
    private static let insertDuration: Double = 0.36
    private static let seatedDuration: Double = 0.34

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var material: HardwareMaterialProfile {
        HardwareMaterialProfile.resolve(skin: .cdDiscman)
    }

    private var accentColor: Color {
        Color(hex: "#38bdf8")
    }

    private var effectiveAspectRatio: CGFloat {
        if let img = calibration.plateImage, img.size.height > 1 {
            return img.size.width / img.size.height
        }
        return layout.fallbackAspectRatio
    }

    private var shouldSpinCD: Bool {
        store.shouldAnimateVisuals && !swapCoordinator.isSwapping
    }

    private var calibrationRectItems: [CalibrationRectItem] {
        let aspect = effectiveAspectRatio
        return [
            CalibrationRectItem(
                id: "discBounds",
                label: "DISC",
                kind: .cartridge,
                getRect: {
                    cdNormalizedDiscRect(
                        center: layout.discCenter,
                        diameterRatioW: layout.discDiameterRatio,
                        aspectRatio: aspect
                    )
                },
                setRect: { r in
                    layout.discCenter = CGPoint(x: r.midX, y: r.midY)
                    layout.discDiameterRatio = max(0.20, min(0.95, r.width))
                }
            ),
            CalibrationRectItem(id: "lcdRect", label: "LCD", kind: .screen, getRect: { layout.lcdRect }, setRect: { layout.lcdRect = $0 }),
            CalibrationRectItem(id: "openLatchRect", label: "OPEN", kind: .button, getRect: { layout.openLatchRect }, setRect: { layout.openLatchRect = $0 }),
            CalibrationRectItem(id: "btnPrev", label: "PREV", kind: .button, getRect: { layout.btnPrev }, setRect: { layout.btnPrev = $0 }),
            CalibrationRectItem(id: "btnPlayPause", label: "PLAY", kind: .button, getRect: { layout.btnPlayPause }, setRect: { layout.btnPlayPause = $0 }),
            CalibrationRectItem(id: "btnStop", label: "STOP", kind: .button, getRect: { layout.btnStop }, setRect: { layout.btnStop = $0 }),
            CalibrationRectItem(id: "btnNext", label: "NEXT", kind: .button, getRect: { layout.btnNext }, setRect: { layout.btnNext = $0 }),
            CalibrationRectItem(id: "btnEject", label: "EJECT", kind: .button, getRect: { layout.btnEject }, setRect: { layout.btnEject = $0 })
        ]
    }

    private var calibrationPointItems: [CalibrationPointItem] {
        [
            CalibrationPointItem(
                id: "discCenter",
                label: "HUB",
                getPoint: { layout.discCenter },
                setPoint: { layout.discCenter = $0 }
            )
        ]
    }

    public var body: some View {
        let bus = store.commandBus
        let rectItems = calibrationRectItems
        let pointItems = calibrationPointItems

        VStack(spacing: 0) {
            // Hardware Clamshell Stage
            HardwarePlateCanvas(
                plateImage: calibration.plateImage,
                fallbackAspectRatio: layout.fallbackAspectRatio,
                mode: .overlay,
                calibration: calibration,
                calibrationRects: rectItems,
                calibrationPoints: pointItems,
                fallbackPlate: { _ in
                    CDDiscmanFallbackPlateView()
                        .drawingGroup()
                },
                dynamicLayer: { plateSize in
                    discmanDynamicLayer(plateSize: plateSize)
                },
                overlayLayer: { plateSize in
                    discmanOverlayLayer(plateSize: plateSize, bus: bus)
                }
            )
            .aspectRatio(effectiveAspectRatio, contentMode: .fit)
            .background(
                CDHardwareChassisShadowBackdrop(
                    plateImage: calibration.plateImage,
                    isDarkDesk: true
                ) {
                    CDDiscmanFallbackPlateView()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .padding(.horizontal, 10)
            .overlay(alignment: .top) {
                CDVolumeOSDBadge(
                    coordinator: swapCoordinator,
                    accentColor: accentColor,
                    isDark: true
                )
                .padding(.top, 10)
                .animation(.easeOut(duration: 0.18), value: swapCoordinator.volumeOSDVisible)
            }
            .zIndex(10)

            // Bottom Hardware-Matched Micro Control Dock (ZERO family switcher!)
            CDDeckMicroControlDock(
                store: store,
                material: material,
                accentColor: accentColor,
                isDarkDesk: true,
                onVolumeChanged: { vol in
                    swapCoordinator.showVolumeOSD(vol)
                }
            )
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
            .zIndex(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .preferredColorScheme(.dark)
        .plateCalibrationSupport(
            controller: calibration,
            store: store,
            accentColor: accentColor,
            rectItems: rectItems,
            pointItems: pointItems,
            exportLabel: "Discman D-50",
            onReset: { layout = CDDiscmanPlateLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .deckContextMenu(store: store) {
            Button(isLidOpen ? "合上磨砂顶盖" : "翻开磨砂顶盖") {
                toggleLid()
            }
            Button("换碟演示") {
                triggerDiscSwapDemo()
            }
            PlateCalibrationMenuItems(controller: calibration, store: store)
        }
        .onAppear {
            displayedArtwork = store.currentArtworkImage
            swapCoordinator.seedAlbum(store.currentTrack?.album)
        }
        .onDisappear {
            swapCoordinator.cancelAll()
        }
        .onChange(of: store.currentArtworkImage) { _, newImg in
            if !swapCoordinator.isEjecting {
                displayedArtwork = newImg
            }
        }
        .onChange(of: store.currentTrack?.album) { _, newAlbum in
            swapCoordinator.observeTrackAlbumChange(
                newAlbum,
                ejectDuration: Self.ejectDuration,
                insertDuration: Self.insertDuration,
                seatedHoldDuration: Self.seatedDuration
            )
        }
        .onChange(of: store.hardwareSwapTrigger) { _, _ in
            if store.activeSkin == .cdDiscman {
                triggerDiscSwapDemo()
            }
        }
        .onChange(of: swapCoordinator.phase) { _, phase in
            applySwapPhase(phase)
        }
    }

    // MARK: - Dynamic & Interactive Plate Layers

    @ViewBuilder
    private func discmanDynamicLayer(plateSize: CGSize) -> some View {
        let discCenterPx = layout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * layout.discDiameterRatio
        let lcdFrame = layout.lcdRect.denormalized(in: plateSize)

        ZStack {
            // 2A) Optical Pickup Blue Laser Lens Detail (visible under clear ring & during open-lid swap!)
            CDOpticalLaserBayHint(
                diameter: discDiameter,
                isActive: store.playbackState == .playing || isLidOpen
            )
            .position(discCenterPx)
            .allowsHitTesting(false)
            .zIndex(1)

            // 2B) Spinning Album CD (softly diffused through frosted polycarbonate when closed; 100% HD crystal-clear when open!)
            CDSpinningAlbumDiscView(
                artwork: displayedArtwork ?? store.currentArtworkImage,
                albumTitle: store.currentTrack?.album ?? "DISCMAN",
                diameter: discDiameter,
                shouldSpin: shouldSpinCD,
                angularSpeedDegPerSec: 54.0,
                isLidOpen: isLidOpen,
                holeRatio: 0.145
            )
            .blur(radius: isLidOpen ? 0.0 : 3.2)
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
            .zIndex(swapCoordinator.isSwapping ? 4 : 2)

            // 2C) Dark Machined Center Spindle Cap
            CDCompactSpindleHub(diameter: discDiameter * 0.145, darkMetal: true)
                .position(discCenterPx)
                .allowsHitTesting(false)
                .zIndex(3)

            // 2D) Isolated Dark-on-Sage Monochrome LCD Display (ONLY this leaf observes clock!)
            CDDiscmanLiveLCDView(store: store, clock: store.clock)
                .frame(width: max(32, lcdFrame.width), height: max(12, lcdFrame.height))
                .clipShape(RoundedRectangle(cornerRadius: max(2, lcdFrame.height * 0.14), style: .continuous))
                .position(lcdFrame.centerPoint)
                .allowsHitTesting(false)
                .zIndex(5)
        }
    }

    @ViewBuilder
    private func discmanOverlayLayer(plateSize: CGSize, bus: DeckCommandBus) -> some View {
        let discCenterPx = layout.discCenter.denormalized(in: plateSize)
        let lidDiameter = plateSize.width * layout.lidDiameterRatio

        ZStack {
            // 3A) Authentic Translucent Frosted Polycarbonate Flip-Up Lid (-106° anchored at top hinge!)
            CDDiscmanFrostedFlipLid(diameter: lidDiameter)
                .modifier(CDFlipLid3DEffect(openProgress: isLidOpen ? 1.0 : 0.0))
                .position(discCenterPx)
                .allowsHitTesting(false)
                .zIndex(8)

            // 3B) Clickable Circular Disc-Bay Window + OPEN Latch + 5 Crescent Key Hotspots
            if !calibration.isActive {
                CDLidInteractiveTarget(
                    tooltip: isLidOpen ? "单击合上顶盖 · 双击切换曲库" : "单击翻开顶盖 · 双击切换曲库",
                    isCircle: true,
                    onSingleTap: { toggleLid() },
                    onDoubleTap: {
                        let nextExpanded = !bus.isLibraryVisible
                        withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                            isLidOpen = nextExpanded
                        }
                        bus.toggleLibrary()
                    }
                )
                .frame(width: lidDiameter, height: lidDiameter)
                .position(discCenterPx)
                .zIndex(9)

                Group {
                    NormalizedHotspotButton(
                        normalizedRect: layout.openLatchRect,
                        plateSize: plateSize,
                        tooltip: isLidOpen ? "OPEN · 合上顶盖" : "OPEN · 翻开顶盖",
                        shape: .roundedRect(5)
                    ) { toggleLid() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnPrev,
                        plateSize: plateSize,
                        tooltip: "上一曲",
                        shape: .capsule
                    ) { bus.previousTrack() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnPlayPause,
                        plateSize: plateSize,
                        tooltip: bus.isPlaying ? "暂停" : "播放",
                        shape: .capsule
                    ) { bus.playPause() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnStop,
                        plateSize: plateSize,
                        tooltip: "停止",
                        shape: .capsule
                    ) { bus.store.audioEngine.stop() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnNext,
                        plateSize: plateSize,
                        tooltip: "下一曲",
                        shape: .capsule
                    ) { bus.nextTrack() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnEject,
                        plateSize: plateSize,
                        tooltip: isLidOpen ? "合上磨砂顶盖" : "翻开磨砂顶盖",
                        shape: .capsule
                    ) { toggleLid() }
                }
                .zIndex(12)
            }
        }
    }

    // MARK: - Lid & MediaSwapCoordinator Choreography

    private func toggleLid() {
        withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
            isLidOpen.toggle()
        }
    }

    private func triggerDiscSwapDemo() {
        let target = store.currentTrack?.album ?? "DISCMAN"
        swapCoordinator.triggerSwap(
            to: target,
            from: swapCoordinator.lastObservedAlbumKey,
            ejectDuration: Self.ejectDuration,
            insertDuration: Self.insertDuration,
            seatedHoldDuration: Self.seatedDuration
        )
    }

    private func applySwapPhase(_ phase: MediaSwapPhase) {
        switch phase {
        case .ejecting:
            lidWasPinnedOpenBeforeSwap = isLidOpen
            // Phase 1A: Flip frosted polycarbonate lid open (-106°)
            withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                isLidOpen = true
            }
            // Phase 1B: Lift current CD smoothly up & out once lid clears optical bay
            withAnimation(.easeIn(duration: 0.24).delay(0.18)) {
                discLiftScale = 1.09
                discShadowBoost = 1.0
                discOffsetYRatio = -0.24
                discOpacity = 0.0
            }

        case .inserting:
            // Phase 2: Swap album artwork while off-stage above spindle, then drop new CD down
            displayedArtwork = store.currentArtworkImage
            withAnimation(.spring(response: 0.36, dampingFraction: 0.76)) {
                discOffsetXRatio = 0.0
                discOffsetYRatio = 0.0
                discLiftScale = 1.0
                discShadowBoost = 0.0
                discOpacity = 1.0
            }

        case .seated:
            // Phase 3: Close frosted lid smoothly (unless user had pinned it open)
            if !lidWasPinnedOpenBeforeSwap {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
                    isLidOpen = false
                }
            }

        case .idle:
            discOffsetXRatio = 0.0
            discOffsetYRatio = 0.0
            discLiftScale = 1.0
            discShadowBoost = 0.0
            discOpacity = 1.0
            displayedArtwork = store.currentArtworkImage
        }
    }
}

// MARK: - 3. Standalone Discman Mini Capsule View

public struct CDDiscmanMiniView: View {
    @ObservedObject public var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        CDMiniCapsuleShell(
            store: store,
            modelTitle: "Discman 随身 CD",
            fallbackDiscLabel: "DISCMAN",
            accentColor: Color(hex: "#38bdf8"),
            bgSurface: Color(red: 0.076, green: 0.086, blue: 0.118),
            isDark: true
        )
    }
}

// MARK: - 4. Discman Frosted Polycarbonate Flip-Up Lid

private struct CDDiscmanFrostedFlipLid: View {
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

            // Outer brushed metallic bezel ring + recessed perimeter seam (seats flush in Discman circular bevel)
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.78),
                            Color(hex: "#cbd5e1").opacity(0.54),
                            Color(hex: "#475569").opacity(0.62),
                            Color.white.opacity(0.42)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.8, d * 0.012)
                )
                .padding(0.7)

            Circle()
                .strokeBorder(Color.black.opacity(0.44), lineWidth: 0.9)
        }
        .frame(width: d, height: d)
        .shadow(color: Color.black.opacity(0.22), radius: 2.5, x: 0, y: 1.2)
    }
}

// MARK: - 5. Isolated Dark-on-Sage Monochrome LCD Display (Clock-Observing Leaf!)

private struct CDDiscmanLiveLCDView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let fontSize = max(7.0, min(13.5, min(h * 0.38, w * 0.072)))
            let smallFont = max(5.8, min(9.5, min(h * 0.27, w * 0.054)))
            let trkNum = store.queueIndex >= 0 ? (store.queueIndex + 1) : max(1, store.currentTrack?.trackNumber ?? 1)
            let stateSymbol: String = {
                switch store.playbackState {
                case .playing: return "▶"
                case .paused: return "❚❚"
                case .buffering: return "◌"
                case .stopped: return "■"
                }
            }()
            let specStr = cdCompactSpecLabel(track: store.currentTrack, format: store.currentStreamFormat)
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

                HStack(spacing: max(2.5, w * 0.02)) {
                    HStack(spacing: 2) {
                        Text(stateSymbol)
                            .font(.system(size: smallFont, weight: .black))
                            .lineLimit(1)
                            .fixedSize()
                        Text(String(format: "TRK %02d", min(99, trkNum)))
                            .font(.system(size: fontSize, weight: .heavy, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .foregroundColor(ink)
                    .layoutPriority(1)

                    Spacer(minLength: 1)

                    Text(cdFormatClock(clock.currentTime))
                        .font(.system(size: fontSize * 1.04, weight: .black, design: .monospaced))
                        .foregroundColor(ink)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .layoutPriority(2)

                    Spacer(minLength: 1)

                    VStack(alignment: .trailing, spacing: 0.5) {
                        Text(specStr)
                            .font(.system(size: smallFont, weight: .heavy, design: .monospaced))
                            .foregroundColor(ink.opacity(0.90))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                        if store.isShuffled || store.repeatMode != .off {
                            HStack(spacing: 2.5) {
                                if store.isShuffled {
                                    Text("SHF")
                                }
                                if store.repeatMode != .off {
                                    Text(store.repeatMode == .one ? "REP1" : "REP")
                                }
                            }
                            .font(.system(size: max(5.0, smallFont * 0.74), weight: .bold, design: .monospaced))
                            .foregroundColor(ink.opacity(0.75))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                        }
                    }
                    .layoutPriority(1)
                }
                .padding(.horizontal, max(4.5, w * 0.036))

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

// MARK: - 6. Cached Vector Fallback Plate (Used ONLY if HD PNG is not present)

private struct CDDiscmanFallbackPlateView: View {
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
                    .frame(width: w * 0.802, height: w * 0.802)
                    .position(x: w * 0.495, y: h * 0.431)

                // Right-edge OPEN slide latch
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: "#94a3b8"))
                    .frame(width: w * 0.056, height: h * 0.082)
                    .position(x: w * 0.962, y: h * 0.191)

                // Lower LCD housing frame
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(hex: "#11161f"))
                    .frame(width: w * 0.39, height: h * 0.076)
                    .position(x: w * 0.500, y: h * 0.829)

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
