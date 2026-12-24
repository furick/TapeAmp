import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Hardware Skin: MUJI CPD-4 Wall-Mounted Pull-Cord CD
// - Static Studio PNG Plate: `skin_cd_muji_shell` (718 × 738, aspect = 0.9729)
// - Exposed 60fps spinning circular album CD on 3-ball stainless spindle (0 Hz idle guard!)
// - Lift-and-slide album disc swap driven by Stage 1 `MediaSwapCoordinator`
// - Dedicated AppKit pull-cord (`CDMujiElasticPullCordView` / `CDMujiPullCordMouseCatcher`)
//   supporting both downward drag (>= 14pt) and single-click tug to play/pause
// - Stage 1 `HardwarePlateCanvas`, `PlateCalibrationController`, `.plateCalibrationSupport`,
//   `ProgressControlSlot`, `VolumeControlSlot`, `DeckCommandBus`, `.deckContextMenu`
// - ZERO family-switcher UI (pure standalone Naoto Fukasawa wall-mounted CD deck!)
// ============================================================================

// MARK: - 1. Calibrated Normalized Hardware Layout (0.0 ... 1.0)

public struct CDMujiPlateLayout: Equatable, Codable, Sendable {
    public var fallbackAspectRatio: CGFloat = 0.9729 // 718 × 738
    public var discCenter = CGPoint(x: 0.500, y: 0.494)
    public var discDiameterRatio: CGFloat = 0.628    // relative to plate width
    public var statusLEDCenter = CGPoint(x: 0.936, y: 0.058)
    public var statusLEDRadius: CGFloat = 0.0085

    public init() {}

    public func exportSwiftCode() -> String {
        [
            "// Calibrated CDMujiPlateLayout (skin_cd_muji_shell, 718×738, aspect = 0.9729)",
            String(format: "    public var discCenter        = CGPoint(x: %.3f, y: %.3f)", discCenter.x, discCenter.y),
            String(format: "    public var discDiameterRatio: CGFloat = %.3f", discDiameterRatio),
            String(format: "    public var statusLEDCenter   = CGPoint(x: %.3f, y: %.3f)", statusLEDCenter.x, statusLEDCenter.y)
        ].joined(separator: "\n")
    }
}

// MARK: - 2. Standalone MUJI CPD-4 Full Deck View

public struct CDMujiDeckView: View {
    @ObservedObject public var store: TapeAmpStore

    @State private var layout = CDMujiPlateLayout()
    @StateObject private var calibration = PlateCalibrationController(
        plateAssetName: "skin_cd_muji_shell",
        defaultSelectedID: "discBounds"
    )
    @StateObject private var swapCoordinator = MediaSwapCoordinator()

    // 3-Phase Lift-and-Slide Disc Swap Transform State (driven by `swapCoordinator.phase`)
    @State private var discOffsetXRatio: CGFloat = 0.0
    @State private var discOffsetYRatio: CGFloat = 0.0
    @State private var discLiftScale: CGFloat = 1.0
    @State private var discOpacity: Double = 1.0
    @State private var discShadowBoost: CGFloat = 0.0
    @State private var displayedArtwork: NSImage?

    private static let ejectDuration: Double = 0.30
    private static let insertDuration: Double = 0.28
    private static let seatedDuration: Double = 0.22

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var material: HardwareMaterialProfile {
        HardwareMaterialProfile.resolve(skin: .cdMuji)
    }

    private var accentColor: Color {
        Color(hex: "#d97706")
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
                    layout.discDiameterRatio = max(0.15, min(0.96, r.width))
                }
            )
        ]
    }

    private var calibrationPointItems: [CalibrationPointItem] {
        [
            CalibrationPointItem(
                id: "discCenter",
                label: "HUB",
                getPoint: { layout.discCenter },
                setPoint: { layout.discCenter = $0 }
            ),
            CalibrationPointItem(
                id: "statusLEDCenter",
                label: "LED",
                getPoint: { layout.statusLEDCenter },
                setPoint: { layout.statusLEDCenter = $0 }
            )
        ]
    }

    public var body: some View {
        let bus = store.commandBus
        let rectItems = calibrationRectItems
        let pointItems = calibrationPointItems

        VStack(spacing: 0) {
            // Hardware Stage: Wall-Mounted MUJI Chassis + Flush Hanging Elastic Pull-Cord
            VStack(spacing: 0) {
                HardwarePlateCanvas(
                    plateImage: calibration.plateImage,
                    fallbackAspectRatio: layout.fallbackAspectRatio,
                    mode: .overlay,
                    calibration: calibration,
                    calibrationRects: rectItems,
                    calibrationPoints: pointItems,
                    fallbackPlate: { _ in
                        CDMujiFallbackPlateView()
                            .drawingGroup()
                    },
                    dynamicLayer: { plateSize in
                        mujiDynamicLayer(plateSize: plateSize)
                    },
                    overlayLayer: { plateSize in
                        mujiOverlayLayer(plateSize: plateSize, bus: bus)
                    }
                )
                .aspectRatio(effectiveAspectRatio, contentMode: .fit)
                .background(
                    CDHardwareChassisShadowBackdrop(
                        plateImage: calibration.plateImage,
                        isDarkDesk: false
                    ) {
                        CDMujiFallbackPlateView()
                    }
                )
                .zIndex(1)

                if calibration.isActive {
                    Color.clear
                        .frame(height: 70)
                        .allowsHitTesting(false)
                } else {
                    CDMujiElasticPullCordView(
                        cordRestLength: 44,
                        zoneHeight: 72,
                        isPlaying: bus.isPlaying
                    ) {
                        bus.playPause()
                    }
                    .padding(.top, -2)
                    .zIndex(20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.top, 4)
            .padding(.bottom, 4)
            .padding(.horizontal, 10)
            .overlay(alignment: .top) {
                CDVolumeOSDBadge(
                    coordinator: swapCoordinator,
                    accentColor: accentColor,
                    isDark: false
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
            exportLabel: "MUJI CPD-4",
            onReset: { layout = CDMujiPlateLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .deckContextMenu(store: store) {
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
            if store.activeSkin == .cdMuji {
                triggerDiscSwapDemo()
            }
        }
        .onChange(of: swapCoordinator.phase) { _, phase in
            applySwapPhase(phase)
        }
    }

    // MARK: - Dynamic & Interactive Plate Layers

    @ViewBuilder
    private func mujiDynamicLayer(plateSize: CGSize) -> some View {
        let discCenterPx = layout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * layout.discDiameterRatio
        let ledPx = layout.statusLEDCenter.denormalized(in: plateSize)
        let ledDiameter = max(4.5, plateSize.width * layout.statusLEDRadius * 2.0)

        ZStack {
            // 2A) Exposed Spinning Album CD with 3-Phase Lift-Slide Swap (elevates above spindle while lifted!)
            CDSpinningAlbumDiscView(
                artwork: displayedArtwork ?? store.currentArtworkImage,
                albumTitle: store.currentTrack?.album ?? "MUJI CD",
                diameter: discDiameter,
                shouldSpin: shouldSpinCD,
                angularSpeedDegPerSec: 42.0,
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
            .zIndex(swapCoordinator.isSwapping ? 4 : 2)

            // 2B) Authentic 3-Ball Stainless Steel Clamping Spindle Hub (sits inside CD center!)
            CDMujiThreeBallSpindleView(diameter: discDiameter * 0.155)
                .position(discCenterPx)
                .allowsHitTesting(false)
                .zIndex(3)

            // 2C) Minimalist Status Power LED at top-right (0.936, 0.058)
            CDStatusIndicatorLED(
                isActive: store.playbackState == .playing,
                isStandby: store.currentTrack != nil,
                activeColor: Color(hex: "#22c55e"),
                diameter: ledDiameter
            )
            .position(ledPx)
            .allowsHitTesting(false)
            .zIndex(5)
        }
    }

    @ViewBuilder
    private func mujiOverlayLayer(plateSize: CGSize, bus: DeckCommandBus) -> some View {
        let discCenterPx = layout.discCenter.denormalized(in: plateSize)
        let discDiameter = plateSize.width * layout.discDiameterRatio

        ZStack {
            // Double-click exposed CD disc to unfold/collapse the attached Library bay
            if !calibration.isActive {
                CDLidInteractiveTarget(
                    tooltip: bus.isLibraryVisible ? "双击碟面 · 收起曲库" : "双击碟面 · 展开曲库选碟",
                    isCircle: true,
                    onSingleTap: nil,
                    onDoubleTap: { bus.toggleLibrary() }
                )
                .frame(width: discDiameter, height: discDiameter)
                .position(discCenterPx)
                .zIndex(9)
            }
        }
    }

    // MARK: - MediaSwapCoordinator Choreography (Lift -> Slide Right -> Glide In -> Lock Down)

    private func triggerDiscSwapDemo() {
        let target = store.currentTrack?.album ?? "MUJI CD"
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
            // Phase 1: Lift slightly off 3-ball spindle & slide right with drop shadow
            withAnimation(.easeIn(duration: 0.28)) {
                discLiftScale = 1.07
                discShadowBoost = 1.0
                discOffsetXRatio = 0.56
                discOffsetYRatio = -0.04
                discOpacity = 0.0
            }

        case .inserting:
            // Phase 2: Swap artwork off-stage right, then glide new CD onto spindle
            displayedArtwork = store.currentArtworkImage
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                discOffsetXRatio = 0.0
                discOffsetYRatio = 0.0
                discOpacity = 1.0
            }

        case .seated:
            // Phase 3: Lock down onto 3-ball stainless steel spindle
            withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                discLiftScale = 1.0
                discShadowBoost = 0.0
                discOffsetXRatio = 0.0
                discOffsetYRatio = 0.0
                discOpacity = 1.0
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

// MARK: - 3. Standalone MUJI Mini Capsule View

public struct CDMujiMiniView: View {
    @ObservedObject public var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        CDMiniCapsuleShell(
            store: store,
            modelTitle: "MUJI 壁挂 CD",
            fallbackDiscLabel: "MUJI CD",
            accentColor: Color(hex: "#d97706"),
            bgSurface: Color(red: 0.955, green: 0.949, blue: 0.935),
            isDark: false
        )
    }
}

// MARK: - 4. Cached Vector Fallback Plate (Used ONLY if HD PNG is not present)

private struct CDMujiFallbackPlateView: View {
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
