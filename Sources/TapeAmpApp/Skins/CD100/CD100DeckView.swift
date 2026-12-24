import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Hardware Skin: 1982 Philips CD100 Hi-Fi Top-Loader
// - Static Studio PNG Plate: `skin_cd_100_shell` (870 × 654, aspect = 1.3303)
// - Champagne brushed-aluminum chassis with 3D `-106°` frosted smoked-acrylic top lid
// - Interactive clickable 15-LED emerald green track matrix (isolated clock observer!)
// - Open-lid disc swap animation driven by Stage 1 `MediaSwapCoordinator`
// - Mechanical OPEN/CLOSE + 5 bottom metallic key hotspots
// - Stage 1 `HardwarePlateCanvas`, `PlateCalibrationController`, `.plateCalibrationSupport`,
//   `ProgressControlSlot`, `VolumeControlSlot`, `DeckCommandBus`, `.deckContextMenu`
// - ZERO family-switcher UI (pure standalone 1982 Hi-Fi console!)
// ============================================================================

// MARK: - 1. Calibrated Normalized Hardware Layout (0.0 ... 1.0)

public struct CD100PlateLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 1.3303 // 870 × 654
    public var bayRect = CGRect(x: 0.067, y: 0.052, width: 0.432, height: 0.564)
    public var discCenter = CGPoint(x: 0.284, y: 0.337)
    public var discDiameterRatio: CGFloat = 0.382    // relative to plate width
    public var openCloseButton = CGRect(x: 0.810, y: 0.480, width: 0.121, height: 0.064)
    public var ledMatrixRect = CGRect(x: 0.067, y: 0.677, width: 0.865, height: 0.133)

    // 5 Invisible Bottom Mechanical Key Hotspots
    public var btnPlayPause = CGRect(x: 0.066, y: 0.878, width: 0.159, height: 0.064)
    public var btnPrev = CGRect(x: 0.314, y: 0.878, width: 0.159, height: 0.064)
    public var btnNext = CGRect(x: 0.505, y: 0.878, width: 0.120, height: 0.064)
    public var btnFav = CGRect(x: 0.658, y: 0.878, width: 0.120, height: 0.064)
    public var btnRepeat = CGRect(x: 0.811, y: 0.878, width: 0.120, height: 0.064)

    public init() {}

    public func exportSwiftCode() -> String {
        func fmtRect(_ name: String, _ r: CGRect) -> String {
            String(
                format: "    public var %-16@ = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)",
                (name as NSString),
                r.origin.x,
                r.origin.y,
                r.size.width,
                r.size.height
            )
        }
        return [
            "// Calibrated CD100PlateLayout (skin_cd_100_shell, 870×654, aspect = 1.3303)",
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

// MARK: - 2. Standalone 1982 CD100 Hi-Fi Full Deck View

public struct CD100DeckView: View {
    @ObservedObject public var store: TapeAmpStore

    @State private var layout = CD100PlateLayout()
    @StateObject private var calibration = PlateCalibrationController(
        plateAssetName: "skin_cd_100_shell",
        defaultSelectedID: "discBounds"
    )
    @StateObject private var swapCoordinator = MediaSwapCoordinator()

    // 3D -106° Smoked Acrylic Top Lid State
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
        HardwareMaterialProfile.resolve(skin: .cd100)
    }

    private var accentColor: Color {
        Color(hex: "#16a34a")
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
            CalibrationRectItem(id: "bayRect", label: "BAY", kind: .cartridge, getRect: { layout.bayRect }, setRect: { layout.bayRect = $0 }),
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
                    layout.discDiameterRatio = max(0.15, min(0.70, r.width))
                }
            ),
            CalibrationRectItem(id: "ledMatrixRect", label: "LED15", kind: .screen, getRect: { layout.ledMatrixRect }, setRect: { layout.ledMatrixRect = $0 }),
            CalibrationRectItem(id: "openCloseButton", label: "LID", kind: .button, getRect: { layout.openCloseButton }, setRect: { layout.openCloseButton = $0 }),
            CalibrationRectItem(id: "btnPlayPause", label: "PLAY", kind: .button, getRect: { layout.btnPlayPause }, setRect: { layout.btnPlayPause = $0 }),
            CalibrationRectItem(id: "btnPrev", label: "PREV", kind: .button, getRect: { layout.btnPrev }, setRect: { layout.btnPrev = $0 }),
            CalibrationRectItem(id: "btnNext", label: "NEXT", kind: .button, getRect: { layout.btnNext }, setRect: { layout.btnNext = $0 }),
            CalibrationRectItem(id: "btnFav", label: "FAV", kind: .button, getRect: { layout.btnFav }, setRect: { layout.btnFav = $0 }),
            CalibrationRectItem(id: "btnRepeat", label: "REP", kind: .button, getRect: { layout.btnRepeat }, setRect: { layout.btnRepeat = $0 })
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
            // Hardware Top-Loader Console Stage
            HardwarePlateCanvas(
                plateImage: calibration.plateImage,
                fallbackAspectRatio: layout.fallbackAspectRatio,
                mode: .overlay,
                calibration: calibration,
                calibrationRects: rectItems,
                calibrationPoints: pointItems,
                fallbackPlate: { _ in
                    CD100FallbackPlateView()
                        .drawingGroup()
                },
                dynamicLayer: { plateSize in
                    cd100DynamicLayer(plateSize: plateSize)
                },
                overlayLayer: { plateSize in
                    cd100OverlayLayer(plateSize: plateSize, bus: bus)
                }
            )
            .aspectRatio(effectiveAspectRatio, contentMode: .fit)
            .background(
                CDHardwareChassisShadowBackdrop(
                    plateImage: calibration.plateImage,
                    isDarkDesk: false
                ) {
                    CD100FallbackPlateView()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 48)
            .padding(.bottom, 14)
            .padding(.horizontal, 4)
            .overlay(alignment: .top) {
                CDVolumeOSDBadge(
                    coordinator: swapCoordinator,
                    accentColor: accentColor,
                    isDark: false
                )
                .padding(.top, 12)
                .animation(.easeOut(duration: 0.18), value: swapCoordinator.volumeOSDVisible)
            }
            .zIndex(10)

            // Bottom Hardware-Matched Micro Control Dock (ZERO family switcher!)
            CDDeckMicroControlDock(
                store: store,
                material: material,
                accentColor: accentColor,
                isDarkDesk: false,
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
        .preferredColorScheme(.light)
        .plateCalibrationSupport(
            controller: calibration,
            store: store,
            accentColor: accentColor,
            rectItems: rectItems,
            pointItems: pointItems,
            exportLabel: "CD100 1982",
            onReset: { layout = CD100PlateLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .deckContextMenu(store: store) {
            Button(isLidOpen ? "合上烟熏顶盖" : "翻开烟熏顶盖") {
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
            if store.activeSkin == .cd100 {
                triggerDiscSwapDemo()
            }
        }
        .onChange(of: swapCoordinator.phase) { _, phase in
            applySwapPhase(phase)
        }
    }

    // MARK: - Dynamic & Interactive Plate Layers

    @ViewBuilder
    private func cd100DynamicLayer(plateSize: CGSize) -> some View {
        let discCenterPx = layout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * layout.discDiameterRatio
        let ledMatrixFrame = layout.ledMatrixRect.denormalized(in: plateSize)

        ZStack {
            // 2A) Under-disc optical bay hint
            CDOpticalLaserBayHint(
                diameter: discDiameter,
                isActive: store.playbackState == .playing || isLidOpen
            )
            .position(discCenterPx)
            .allowsHitTesting(false)
            .zIndex(1)

            // 2B) Spinning Album CD inside left top-loading bay (subtle smoked-acrylic diffusion when closed, HD when open!)
            CDSpinningAlbumDiscView(
                artwork: displayedArtwork ?? store.currentArtworkImage,
                albumTitle: store.currentTrack?.album ?? "CD100",
                diameter: discDiameter,
                shouldSpin: shouldSpinCD,
                angularSpeedDegPerSec: 48.0,
                isLidOpen: isLidOpen,
                holeRatio: 0.148
            )
            .blur(radius: isLidOpen ? 0.0 : 1.5)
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
            .zIndex(swapCoordinator.isSwapping ? 4 : 2)

            // 2C) Machined Silver Center Spindle
            CDCompactSpindleHub(diameter: discDiameter * 0.148, darkMetal: false)
                .position(discCenterPx)
                .allowsHitTesting(false)
                .zIndex(3)

            // 2D) Iconic Clickable 15-Bar Glowing Emerald LED Track Matrix (Isolated clock observer!)
            CD100LEDMatrixDisplayView(store: store, clock: store.clock)
                .frame(width: max(80, ledMatrixFrame.width), height: max(22, ledMatrixFrame.height))
                .clipShape(RoundedRectangle(cornerRadius: max(3, ledMatrixFrame.height * 0.08), style: .continuous))
                .position(ledMatrixFrame.centerPoint)
                .allowsHitTesting(!calibration.isActive)
                .zIndex(6)
        }
    }

    @ViewBuilder
    private func cd100OverlayLayer(plateSize: CGSize, bus: DeckCommandBus) -> some View {
        let bayFrame = layout.bayRect.denormalized(in: plateSize)
        let discCenterPx = layout.discCenter.denormalized(in: plateSize)

        ZStack {
            // 3A) Translucent Frosted Smoked Acrylic Flip-Up Lid over bayRect (-106° top hinge!)
            CD100SmokedAcrylicLid(
                size: bayFrame.size,
                discRelativeCenter: CGPoint(
                    x: (discCenterPx.x - bayFrame.minX) / max(1, bayFrame.width),
                    y: (discCenterPx.y - bayFrame.minY) / max(1, bayFrame.height)
                )
            )
            .frame(width: bayFrame.width, height: bayFrame.height)
            .modifier(CDFlipLid3DEffect(openProgress: isLidOpen ? 1.0 : 0.0))
            .position(bayFrame.centerPoint)
            .allowsHitTesting(false)
            .zIndex(8)

            // 3B) Clickable Smoked Lid Bay + OPEN/CLOSE + 5 Bottom Mechanical Keys
            if !calibration.isActive {
                CDLidInteractiveTarget(
                    tooltip: isLidOpen ? "单击合上顶盖 · 双击切换曲库" : "单击翻开顶盖 · 双击切换曲库",
                    isCircle: false,
                    onSingleTap: { toggleLid() },
                    onDoubleTap: {
                        let nextExpanded = !bus.isLibraryVisible
                        withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) {
                            isLidOpen = nextExpanded
                        }
                        bus.toggleLibrary()
                    }
                )
                .frame(width: bayFrame.width, height: bayFrame.height)
                .position(bayFrame.centerPoint)
                .zIndex(9)

                Group {
                    NormalizedHotspotButton(
                        normalizedRect: layout.openCloseButton,
                        plateSize: plateSize,
                        tooltip: isLidOpen ? "合上顶盖" : "翻开顶盖",
                        shape: .roundedRect(5)
                    ) { toggleLid() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnPlayPause,
                        plateSize: plateSize,
                        tooltip: bus.isPlaying ? "暂停" : "播放",
                        shape: .roundedRect(5)
                    ) { bus.playPause() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnPrev,
                        plateSize: plateSize,
                        tooltip: "上一曲",
                        shape: .roundedRect(5)
                    ) { bus.previousTrack() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnNext,
                        plateSize: plateSize,
                        tooltip: "下一曲",
                        shape: .roundedRect(5)
                    ) { bus.nextTrack() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnFav,
                        plateSize: plateSize,
                        tooltip: bus.isCurrentTrackFavorite ? "取消红心收藏" : "红心收藏",
                        shape: .roundedRect(5)
                    ) { bus.toggleFavorite() }

                    NormalizedHotspotButton(
                        normalizedRect: layout.btnRepeat,
                        plateSize: plateSize,
                        tooltip: "循环模式：\(bus.repeatMode.rawValue)",
                        shape: .roundedRect(5)
                    ) { bus.cycleRepeatMode() }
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
        let target = store.currentTrack?.album ?? "CD100"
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
            // Phase 1A: Flip smoked acrylic lid smoothly open (-106°)
            withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                isLidOpen = true
            }
            // Phase 1B: Lift current CD smoothly out of top-loading optical bay
            withAnimation(.easeIn(duration: 0.24).delay(0.18)) {
                discLiftScale = 1.09
                discShadowBoost = 1.0
                discOffsetYRatio = -0.24
                discOpacity = 0.0
            }

        case .inserting:
            // Phase 2: Swap album artwork while off-stage above spindle, then drop new CD onto hub
            displayedArtwork = store.currentArtworkImage
            withAnimation(.spring(response: 0.36, dampingFraction: 0.76)) {
                discOffsetXRatio = 0.0
                discOffsetYRatio = 0.0
                discLiftScale = 1.0
                discShadowBoost = 0.0
                discOpacity = 1.0
            }

        case .seated:
            // Phase 3: Close smoked acrylic lid smoothly (unless user had pinned it open)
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

// MARK: - 3. Standalone CD100 Mini Capsule View

public struct CD100MiniView: View {
    @ObservedObject public var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        CDMiniCapsuleShell(
            store: store,
            modelTitle: "CD100 1982 台机",
            fallbackDiscLabel: "CD100",
            accentColor: Color(hex: "#16a34a"),
            bgSurface: Color(red: 0.895, green: 0.908, blue: 0.928),
            isDark: false
        )
    }
}

// MARK: - 4. 1982 Smoked Acrylic Top-Loader Flip Lid

private struct CD100SmokedAcrylicLid: View {
    let size: CGSize
    let discRelativeCenter: CGPoint

    var body: some View {
        let cr = max(2.5, min(size.width, size.height) * 0.018)
        let shape = RoundedRectangle(cornerRadius: cr, style: .continuous)
        let puckD = min(size.width, size.height) * 0.24

        ZStack {
            // Translucent frosted smoked acrylic glass
            shape
                .fill(.ultraThinMaterial)
                .opacity(0.54)

            shape
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.09, blue: 0.11).opacity(0.48),
                            Color(red: 0.12, green: 0.14, blue: 0.17).opacity(0.36),
                            Color(red: 0.05, green: 0.07, blue: 0.09).opacity(0.52)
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

            // Top metallic hinge catch hairline aligned with the 1982 aluminum lid bar
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.white.opacity(0.52), Color(hex: "#cbd5e1").opacity(0.28), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 2.2)
                Spacer(minLength: 0)
            }
            .clipShape(shape)

            // Brushed aluminum chamfered perimeter lid trim + crisp outer gasket seam
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.68),
                            Color(hex: "#cbd5e1").opacity(0.46),
                            Color(hex: "#475569").opacity(0.54)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
                .padding(0.75)

            shape
                .strokeBorder(Color.black.opacity(0.46), lineWidth: 0.85)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 2.5, x: 0, y: 1.2)
    }
}

// MARK: - 5. Iconic Interactive Clickable 15-LED Emerald Track Matrix (Isolated Clock Leaf!)

private struct CD100LEDMatrixDisplayView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore

    @State private var hoveredTrackIndex: Int?
    @State private var isCursorPushed: Bool = false

    var body: some View {
        let bus = store.commandBus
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

                            if bus.isCurrentTrackFavorite {
                                Text("♥")
                                    .font(.system(size: headerFont, weight: .bold))
                                    .foregroundColor(Color(hex: "#fb7185"))
                            }

                            if bus.repeatMode != .off {
                                Text(bus.repeatMode == .one ? "REP·1" : "REP·ALL")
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

                        Text("\(cdFormatClock(clock.currentTime)) / \(cdFormatClock(clock.duration))")
                            .font(.system(size: headerFont * 1.05, weight: .black, design: .monospaced))
                            .foregroundColor(Color(hex: "#4ade80"))
                            .shadow(color: Color(hex: "#22c55e").opacity(0.65), radius: 3.5)
                            .monospacedDigit()
                            .fixedSize()
                    }

                    // 15 Clickable Glowing Emerald LED Track Bars (1 ... 15)
                    HStack(spacing: max(3, w * 0.009)) {
                        ForEach(0..<15, id: \.self) { idx in
                            let isAvailable = idx < queueTracks.count
                            let isCurrent = idx == activeIdx
                            let isHovered = hoveredTrackIndex == idx

                            Button(action: {
                                guard isAvailable else { return }
                                bus.playTrack(queueTracks[idx], inQueue: queueTracks)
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
                                if hovering && isAvailable && !isCursorPushed {
                                    NSCursor.pointingHand.push()
                                    isCursorPushed = true
                                } else if !hovering && isCursorPushed {
                                    NSCursor.pop()
                                    isCursorPushed = false
                                }
                            }
                            .help(isAvailable ? String(format: "跳至第 %02d 首：%@", idx + 1, queueTracks[idx].title) : "空轨位 \(idx + 1)")
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .onDisappear {
                        if isCursorPushed {
                            NSCursor.pop()
                            isCursorPushed = false
                        }
                    }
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

// MARK: - 6. Cached Vector Fallback Plate (Used ONLY if HD PNG is not present)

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
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: "#161920"))
                    .frame(width: w * 0.432, height: h * 0.564)
                    .position(x: w * 0.283, y: h * 0.334)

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
                    .frame(width: w * 0.121, height: h * 0.064)
                    .position(x: w * 0.8705, y: h * 0.512)

                // Middle recessed 15-LED black bezel strip
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: "#090c0a"))
                    .frame(width: w * 0.865, height: h * 0.133)
                    .position(x: w * 0.4995, y: h * 0.7435)

                // 5 Bottom silver mechanical buttons
                let keys: [(String, CGRect)] = [
                    ("PLAY / PAUSE", CGRect(x: 0.066, y: 0.878, width: 0.159, height: 0.064)),
                    ("PREV", CGRect(x: 0.314, y: 0.878, width: 0.159, height: 0.064)),
                    ("NEXT", CGRect(x: 0.505, y: 0.878, width: 0.120, height: 0.064)),
                    ("FAV", CGRect(x: 0.658, y: 0.878, width: 0.120, height: 0.064)),
                    ("REPEAT", CGRect(x: 0.811, y: 0.878, width: 0.120, height: 0.064))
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
