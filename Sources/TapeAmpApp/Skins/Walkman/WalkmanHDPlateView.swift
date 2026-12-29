import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// Walkman HD Plate Deck View (`WalkmanHDPlateDeckView`) &
// Matched Palm Mini Player (`WalkmanHDMiniPlayerView`)
// - Sandwich `.cutoutWindow` architecture via `HardwarePlateCanvas`:
//     Rear  : Recessed mechanical bay + realistic smoked cassette + 0 Hz twin reels
//     Middle: Pixel-locked Day (`skin_walkman_day_shell`) / Night (`skin_walkman_night_shell`) PNG
//     Top   : Clipped acrylic glass glare, power LED, invisible hotspots, volume rocker,
//             and lower recessed brushed-metal hairline scrubber + micro readout / Volume OSD
// - Unified `DeckCommandBus`, `MediaSwapCoordinator`, `.deckContextMenu`, `.plateCalibrationSupport`
// ============================================================================

private enum WalkmanDoorState: Equatable {
    case closedEmpty
    case closedLoaded
    case ejecting
    case openEmpty
    case inserting
    case swapping
}

public struct WalkmanHDPlateDeckView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = WalkmanHDPlateLayout()
    @StateObject private var swapCoordinator = MediaSwapCoordinator()
    @StateObject private var dayCalibration = PlateCalibrationController(
        plateAssetName: WalkmanHDPlateLayout.dayPlateAssetName,
        defaultSelectedID: "cassetteWindowRect"
    )
    @StateObject private var nightCalibration = PlateCalibrationController(
        plateAssetName: WalkmanHDPlateLayout.nightPlateAssetName,
        defaultSelectedID: "cassetteWindowRect"
    )

    @State private var displayedCassette: WalkmanCassetteDisplayInfo = .empty
    @State private var doorState: WalkmanDoorState = .closedEmpty
    @State private var isDoorDetached: Bool = false
    @State private var headEngaged: Bool = false
    @State private var doorAngleDeg: Double = 0.0
    @State private var cassetteSlideYRatio: CGFloat = 0.0
    @State private var cassetteOpacity: Double = 1.0
    @State private var doorChoreographyTask: Task<Void, Never>?
    @State private var choreographyGeneration: UInt64 = 0
    @State private var lastWindowTapTime: CFAbsoluteTime = 0
    /// Cumulative virtual angle (in knurl ridge pitches) driving the 0-Hz right-edge thumbwheel.
    @State private var thumbwheelPhase: Double = 0
    @State private var lastThumbwheelHapticStep: Int = -1
    @State private var lastObservedVolume: Float = -1
    @State private var isThumbwheelHovered: Bool = false

    public init(store: TapeAmpStore) {
        self.store = store
    }

    @MainActor
    public static func clearPlateSliceCache() {
        WalkmanPlateSliceCache.shared.clearCache()
    }

    private var isDoorVisiblyOpen: Bool {
        doorState == .openEmpty || doorState == .ejecting
    }

    private var isChoreographyBusy: Bool {
        doorState == .ejecting || doorState == .inserting || doorState == .swapping
    }

    private var isDay: Bool {
        store.walkmanColorway.isDay
    }

    private var activeCalibration: PlateCalibrationController {
        isDay ? dayCalibration : nightCalibration
    }

    private var accentColor: Color {
        isDay ? Color(hex: "#2563eb") : Color(hex: "#d4af37")
    }

    public var body: some View {
        let calibration = activeCalibration
        let rects = calibrationRectItems
        let points = calibrationPointItems
        let rawPlate = calibration.plateImage
        // Punch out ONLY the protruding top-right orange EQ button above the roof seam when not calibrating
        // so pressing it literally plunges the real orange keycap into the chassis with zero ghosting!
        let displayPlate: NSImage? = {
            guard !calibration.isActive, let rawPlate else { return rawPlate }
            return WalkmanPlateSliceCache.shared.plateWithCutout(
                from: rawPlate,
                cutoutID: "eqTopPlunger",
                normalizedRect: layout.eqButton
            ) ?? rawPlate
        }()

        HardwarePlateCanvas(
            plateImage: displayPlate,
            fallbackAspectRatio: layout.plateAspectRatio,
            mode: .cutoutWindow,
            calibration: calibration,
            calibrationRects: rects,
            calibrationPoints: points,
            fallbackPlate: { _ in
                WalkmanFallbackCutoutPlateView(
                    isDay: isDay,
                    cassetteWindowRect: layout.cassetteWindowRect
                )
            },
            dynamicLayer: { plateSize in
                let windowFrame = layout.cassetteWindowRect.denormalized(in: plateSize)
                WalkmanCassetteBayView(
                    clock: store.clock,
                    displayInfo: displayedCassette,
                    isDay: isDay,
                    isPlaying: store.playbackState == .playing,
                    shouldAnimate: store.shouldAnimateVisuals,
                    isSwapping: isChoreographyBusy,
                    isDoorDetached: isDoorDetached,
                    headEngaged: headEngaged
                )
                .frame(width: windowFrame.width, height: windowFrame.height)
                .position(windowFrame.centerPoint)
            },
            overlayLayer: { plateSize in
                topInteractiveAndGlassLayer(plateSize: plateSize, rawPlateImage: rawPlate)
            }
        )
        .shadow(color: .black.opacity(isDay ? 0.24 : 0.48), radius: 14, x: 0, y: 7)
        .shadow(color: .black.opacity(isDay ? 0.12 : 0.24), radius: 3.5, x: 0, y: 2)
        .deckContextMenu(store: store) {
            Button(isDoorVisiblyOpen ? "合上磁带仓门 (⏏)" : "弹出磁带 (⏏)") {
                handleEjectAction()
            }

            Button("开盖换带演示") {
                beginAlbumSwap(forceDemo: true)
            }

            Divider()

            Button {
                store.walkmanColorway = .dayBlueSilver
            } label: {
                if isDay {
                    Label("银蓝日间外观", systemImage: "checkmark")
                } else {
                    Text("银蓝日间外观")
                }
            }

            Button {
                store.walkmanColorway = .nightBlackGold
            } label: {
                if !isDay {
                    Label("黑金夜间外观", systemImage: "checkmark")
                } else {
                    Text("黑金夜间外观")
                }
            }

            Divider()

            PlateCalibrationMenuItems(controller: calibration, store: store)
        }
        .plateCalibrationSupport(
            controller: calibration,
            store: store,
            accentColor: accentColor,
            rectItems: rects,
            pointItems: points,
            exportLabel: isDay ? "Walkman Day" : "Walkman Night",
            onReset: {
                layout = WalkmanHDPlateLayout()
            },
            exportSwiftCode: {
                layout.exportSwiftCode()
            }
        )
        .onAppear {
            activeCalibration.reloadPlate(force: false)
            resetDoorStateFromStore()
            swapCoordinator.seedAlbum(store.currentTrack?.album)
            lastObservedVolume = store.volume
            thumbwheelPhase = Double(store.volume) * 16.0
            lastThumbwheelHapticStep = Int((Double(store.volume) * 25.0).rounded())
        }
        .onChange(of: store.volume) { _, newVol in
            syncThumbwheelToVolume(newVol, animated: true, fireHaptic: false)
        }
        .onDisappear {
            _ = cancelChoreography()
            swapCoordinator.cancelAll()
            if store.isWalkmanDoorOpen {
                store.isWalkmanDoorOpen = false
            }
        }
        .onChange(of: isDay) { _, nowDay in
            let prevController = nowDay ? nightCalibration : dayCalibration
            let nextController = nowDay ? dayCalibration : nightCalibration
            if nextController.isActive != prevController.isActive {
                nextController.isActive = prevController.isActive
            }
            if let sel = prevController.selectedID {
                nextController.selectedID = sel
            }
            nextController.reloadPlate(force: false)
        }
        .onChange(of: store.playbackState) { _, newState in
            // Invariant 1: audio can never play or buffer while the cassette door is open or ejecting.
            if newState == .playing || newState == .buffering {
                if doorState == .openEmpty || doorState == .ejecting || doorState == .closedEmpty {
                    beginInsertCassette(fromStore: true)
                }
            }
        }
        .onChange(of: store.currentTrack?.id) { _, newID in
            // Invariant 2: converge door state whenever active track appears or clears.
            guard let newID, !newID.isEmpty else {
                if doorState == .closedLoaded {
                    displayedCassette = .empty
                    headEngaged = false
                    doorState = .closedEmpty
                } else if doorState == .closedEmpty {
                    displayedCassette = .empty
                }
                return
            }

            switch doorState {
            case .openEmpty, .ejecting, .closedEmpty:
                beginInsertCassette(fromStore: true)
            case .closedLoaded:
                let newAlbum = store.currentTrack?.album ?? ""
                if !newAlbum.isEmpty && !displayedCassette.albumKey.isEmpty && displayedCassette.albumKey != newAlbum {
                    beginAlbumSwap(forceDemo: false)
                } else {
                    displayedCassette = .from(store: store)
                    headEngaged = true
                }
            case .inserting:
                displayedCassette = .from(store: store)
            case .swapping:
                break
            }
        }
        .onChange(of: store.currentTrack?.album) { _, newAlbum in
            // Invariant 3: if already openEmpty/ejecting, short-circuit straight to inserting instead of double-ejecting.
            guard let newAlbum, !newAlbum.isEmpty else {
                if store.currentTrack == nil {
                    displayedCassette = .empty
                    if doorState == .closedLoaded {
                        headEngaged = false
                        doorState = .closedEmpty
                    }
                }
                return
            }

            switch doorState {
            case .openEmpty, .ejecting, .closedEmpty:
                beginInsertCassette(fromStore: true)
            case .closedLoaded:
                if !displayedCassette.albumKey.isEmpty && displayedCassette.albumKey != newAlbum {
                    beginAlbumSwap(forceDemo: false)
                } else {
                    displayedCassette = .from(store: store)
                }
            case .inserting:
                displayedCassette = .from(store: store)
            case .swapping:
                break
            }
        }
        .onChange(of: store.hardwareSwapTrigger) { _, _ in
            if doorState != .swapping && doorState != .inserting {
                beginAlbumSwap(forceDemo: false)
            }
        }
        .onChange(of: store.currentArtworkImage) { _, _ in
            if doorState == .closedLoaded {
                displayedCassette = .from(store: store)
            }
        }
        .onChange(of: store.ambientPrimaryColor) { _, _ in
            if doorState == .closedLoaded {
                displayedCassette = .from(store: store)
            }
        }
    }

    // MARK: - Top Layer (3D Flip-Open Door & Glass, LED, Invisible Hotspots, Recessed Scrubber)

    @ViewBuilder
    private func topInteractiveAndGlassLayer(plateSize: CGSize, rawPlateImage: NSImage?) -> some View {
        let bus = store.commandBus
        let glassFrame = layout.glassWindowRect.denormalized(in: plateSize)
        let ledPos = layout.ledPoint.denormalized(in: plateSize)
        let scrubberFrame = layout.scrubberBayRect.denormalized(in: plateSize)
        let rockerFullFrame = layout.volumeRockerFull.denormalized(in: plateSize)
        let wheelFrame = layout.volumeWheelRect.denormalized(in: plateSize)
        let calibrating = activeCalibration.isActive

        ZStack {
            // 1. Interactive 3D Bottom-Hinged Translucent Cassette Door (pivots outward to -38° on eject/swap!)
            WalkmanCassetteGlassOverlay(
                clock: store.clock,
                displayInfo: displayedCassette,
                isDay: isDay,
                isPlaying: store.playbackState == .playing,
                shouldAnimate: store.shouldAnimateVisuals,
                isSwapping: isChoreographyBusy,
                isDoorDetached: isDoorDetached,
                doorAngleDeg: doorAngleDeg,
                cassetteSlideYRatio: cassetteSlideYRatio,
                cassetteOpacity: cassetteOpacity
            )
            .frame(width: glassFrame.width, height: glassFrame.height)
            .position(glassFrame.centerPoint)
            .zIndex(isDoorDetached ? 12 : 1)

            // Double-click closed window to eject tape (or single-click open lid to snap shut)
            if !calibrating {
                Color.clear
                    .frame(width: glassFrame.width, height: glassFrame.height)
                    .contentShape(Rectangle())
                    .position(glassFrame.centerPoint)
                    .onTapGesture {
                        guard !store.isSkinTransitionInputGuarded else { return }
                        let now = CFAbsoluteTimeGetCurrent()
                        if doorState == .openEmpty || doorState == .ejecting {
                            lastWindowTapTime = 0
                            handleCloseDoorAction()
                        } else if now - lastWindowTapTime <= NSEvent.doubleClickInterval {
                            lastWindowTapTime = 0
                            handleEjectAction()
                        } else {
                            lastWindowTapTime = now
                        }
                    }
                    .help(isDoorVisiblyOpen ? "点击合上磁带仓门" : "双击弹出磁带")
                    .zIndex(2)
            }

            // 2. Upper-left power/operation LED dot (subtle 1979 ruby power-on warm-up)
            WalkmanStatusLEDView(
                playbackState: store.playbackState,
                isDay: isDay,
                diameter: plateSize.width * 0.0185
            )
            .position(ledPos)
            .zIndex(3)

            // 3. Lower brushed-metal recessed scrubber + micro time / transient Volume OSD readout
            WalkmanRecessedScrubberBay(
                store: store,
                swapCoordinator: swapCoordinator,
                isDay: isDay
            )
            .frame(width: scrubberFrame.width, height: scrubberFrame.height)
            .position(scrubberFrame.centerPoint)
            .allowsHitTesting(!calibrating)
            .zIndex(4)

            // 4. Tactile Mechanical Keys (Live Cropped Metal Keycaps + Press Travel + TPS-L2 Latching!)
            if !calibrating {
                // 5 Physical Mechanical Piano Keys
                WalkmanTactileKeyButton(
                    keyID: "previous",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.previous,
                    plateSize: plateSize,
                    tooltip: "上一曲",
                    style: .pianoKey(cornerRadius: 4.5, pressDepth: 2.8, latchDepth: 0),
                    isLatched: false
                ) {
                    bus.previousTrack()
                }
                .zIndex(5)

                // Classic 1979 TPS-L2 Latching Play/Pause Key: stays physically semi-depressed while playing!
                WalkmanTactileKeyButton(
                    keyID: "playPause",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.playPause,
                    plateSize: plateSize,
                    tooltip: bus.isPlaying ? "暂停" : "播放",
                    style: .pianoKey(cornerRadius: 4.5, pressDepth: 3.2, latchDepth: 1.8),
                    isLatched: store.playbackState == .playing,
                    latchAccentColor: Color(hex: "#f97316")
                ) {
                    guard !store.isSkinTransitionInputGuarded else { return }
                    if (doorState == .openEmpty || doorState == .ejecting || doorState == .closedEmpty),
                       (store.currentTrack != nil || !store.playQueue.isEmpty) {
                        beginInsertCassette(fromStore: true)
                    }
                    bus.playPause()
                }
                .zIndex(5.2)

                WalkmanTactileKeyButton(
                    keyID: "stop",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.stop,
                    plateSize: plateSize,
                    tooltip: "停止",
                    style: .pianoKey(cornerRadius: 4.5, pressDepth: 2.8, latchDepth: 0),
                    isLatched: false
                ) {
                    bus.stop()
                }
                .zIndex(5)

                WalkmanTactileKeyButton(
                    keyID: "next",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.next,
                    plateSize: plateSize,
                    tooltip: "下一曲",
                    style: .pianoKey(cornerRadius: 4.5, pressDepth: 2.8, latchDepth: 0),
                    isLatched: false
                ) {
                    bus.nextTrack()
                }
                .zIndex(5)

                WalkmanTactileKeyButton(
                    keyID: "eject",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.eject,
                    plateSize: plateSize,
                    tooltip: isDoorVisiblyOpen ? "合上磁带仓门 (⏏)" : "弹出磁带 (⏏)",
                    style: .pianoKey(cornerRadius: 4.5, pressDepth: 3.0, latchDepth: 1.5),
                    isLatched: isDoorVisiblyOpen
                ) {
                    handleEjectAction()
                }
                .zIndex(5)

                // Iconic Top-Right Protruding Vermilion-Orange Hot-Key (EQ): physically plunges into the top roof!
                WalkmanTactileKeyButton(
                    keyID: "eqTopPlunger",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.eqButton,
                    plateSize: plateSize,
                    tooltip: store.isEQEnabled ? "均衡器 · \(store.activeEQShortLabel)" : "均衡器",
                    style: .topPlunger(cornerRadius: 4, pressDepth: 4.2, latchDepth: 1.8),
                    isLatched: store.isEQEnabled,
                    latchAccentColor: Color(hex: "#fb923c")
                ) {
                    bus.openEQ()
                }
                .zIndex(5.3)

                // Bottom-Right Circular Mode Button
                WalkmanTactileKeyButton(
                    keyID: "modeButton",
                    rawPlateImage: rawPlateImage,
                    normalizedRect: layout.modeButton,
                    plateSize: plateSize,
                    tooltip: store.combinedPlaybackModeLabel,
                    style: .circular(pressDepth: 1.7),
                    isLatched: false
                ) {
                    bus.cycleCombinedPlaybackMode()
                }
                .zIndex(5)

                // 5. Right-Side Knurled Rotating Metallic Volume Thumbwheel (0 Hz idle, rotates on scroll / +/- / system volume!)
                WalkmanKnurledThumbwheelView(
                    phase: thumbwheelPhase,
                    isDay: isDay,
                    isActive: isThumbwheelHovered || swapCoordinator.volumeOSDVisible
                )
                .frame(width: wheelFrame.width, height: wheelFrame.height)
                .position(wheelFrame.centerPoint)
                .allowsHitTesting(false)
                .zIndex(4.8)

                // Right-Side Metallic Volume Rocker Click Targets (+ / -)
                NormalizedHotspotButton(
                    normalizedRect: layout.volumeUp,
                    plateSize: plateSize,
                    tooltip: "音量 +（支持滚轮）",
                    shape: .roundedRect(4)
                ) {
                    nudgeVolumeWithWheel(delta: 0.06, phaseKick: 1.4, bus: bus)
                }
                .onHover { hovering in
                    if hovering { isThumbwheelHovered = true }
                    else { isThumbwheelHovered = false }
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.volumeDown,
                    plateSize: plateSize,
                    tooltip: "音量 -（支持滚轮）",
                    shape: .roundedRect(4)
                ) {
                    nudgeVolumeWithWheel(delta: -0.06, phaseKick: -1.4, bus: bus)
                }
                .onHover { hovering in
                    if hovering { isThumbwheelHovered = true }
                    else { isThumbwheelHovered = false }
                }
                .zIndex(5)

                // Passive scroll-wheel region across the full rocker (hitTest == nil, never blocks clicks!)
                WalkmanScrollWheelRegionOverlay(
                    isEnabled: true,
                    onScrollDelta: { delta in
                        nudgeVolumeWithWheel(delta: Float(delta), phaseKick: delta * 18.0, bus: bus)
                    }
                )
                .frame(width: rockerFullFrame.width, height: rockerFullFrame.height)
                .position(rockerFullFrame.centerPoint)
                .zIndex(6)
            }
        }
        .frame(width: plateSize.width, height: plateSize.height)
    }

    private func nudgeVolumeWithWheel(delta: Float, phaseKick: Double, bus: DeckCommandBus) {
        let prev = bus.volume
        bus.adjustVolume(delta: delta)
        let updated = bus.volume
        swapCoordinator.showVolumeOSD(updated)
        let actualDelta = Double(updated - prev)
        // Even at 0%/100% hard stops give subtle physical detent nudge so user feels the wheel resistance
        let effectiveKick = abs(actualDelta) > 0.0005 ? (actualDelta * 16.0) : (phaseKick * 0.18)
        lastObservedVolume = updated
        withAnimation(.interactiveSpring(response: 0.14, dampingFraction: 0.84)) {
            thumbwheelPhase += effectiveKick
        }
        let step = Int((Double(updated) * 25.0).rounded())
        if step != lastThumbwheelHapticStep {
            lastThumbwheelHapticStep = step
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    private func syncThumbwheelToVolume(_ newVol: Float, animated: Bool, fireHaptic: Bool) {
        guard abs(newVol - lastObservedVolume) > 0.001 else { return }
        let delta = Double(newVol - (lastObservedVolume < 0 ? newVol : lastObservedVolume))
        lastObservedVolume = newVol
        if animated {
            withAnimation(.easeOut(duration: 0.12)) {
                thumbwheelPhase += delta * 16.0
            }
        } else {
            thumbwheelPhase += delta * 16.0
        }
        if fireHaptic {
            let step = Int((Double(newVol) * 25.0).rounded())
            if step != lastThumbwheelHapticStep {
                lastThumbwheelHapticStep = step
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }

    // MARK: - Walkman Pure Local Eject & Insert Finite State Machine (Option A)

    private func fireDoorHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    @discardableResult
    private func cancelChoreography() -> UInt64 {
        doorChoreographyTask?.cancel()
        doorChoreographyTask = nil
        choreographyGeneration &+= 1
        return choreographyGeneration
    }

    /// Invariant 5: deterministic initial state synchronized cleanly with `store.currentTrack`.
    private func resetDoorStateFromStore() {
        _ = cancelChoreography()
        let hasTrack = (store.currentTrack != nil)
        displayedCassette = hasTrack ? .from(store: store) : .empty
        doorState = hasTrack ? .closedLoaded : .closedEmpty
        headEngaged = hasTrack
        isDoorDetached = false
        doorAngleDeg = 0.0
        cassetteSlideYRatio = 0.0
        cassetteOpacity = hasTrack ? 1.0 : 0.0
        if store.isWalkmanDoorOpen {
            store.isWalkmanDoorOpen = false
        }
    }

    /// Closes an open cassette bay consistently: if the deck still has an active track, smoothly slides
    /// that cassette back in and seats the door (`.closedLoaded`); otherwise snaps shut empty (`.closedEmpty`)
    /// with bare reel spindles and no phantom placeholder shell.
    private func handleCloseDoorAction() {
        if store.currentTrack != nil {
            beginInsertCassette(fromStore: true)
        } else {
            beginCloseToEmpty()
        }
    }

    /// Option A pure local `⏏` action: stops playback and ejects cleanly in place (never opens Library),
    /// or re-inserts the track / snaps the door shut if already `.openEmpty` / `.ejecting`.
    private func handleEjectAction() {
        guard !store.isSkinTransitionInputGuarded else { return }
        switch doorState {
        case .openEmpty, .ejecting:
            handleCloseDoorAction()
        case .closedLoaded:
            store.commandBus.stop()
            beginEjectToOpenEmpty(hasTapeToSlideOut: true)
        case .closedEmpty:
            if store.playbackState == .playing || store.playbackState == .buffering {
                store.commandBus.stop()
            }
            beginEjectToOpenEmpty(hasTapeToSlideOut: false)
        case .inserting, .swapping:
            store.commandBus.stop()
            beginEjectToOpenEmpty(hasTapeToSlideOut: cassetteOpacity > 0.2)
        }
    }

    private func beginEjectToOpenEmpty(hasTapeToSlideOut: Bool) {
        let gen = cancelChoreography()
        doorState = .ejecting
        headEngaged = false
        isDoorDetached = true
        store.isWalkmanDoorOpen = true

        if !hasTapeToSlideOut {
            displayedCassette = .empty
            cassetteSlideYRatio = -0.56
            cassetteOpacity = 0.0
        }

        doorChoreographyTask = Task { @MainActor in
            fireDoorHaptic()
            if hasTapeToSlideOut {
                // Step 1: Retract Permalloy magnetic head before swinging the door open
                try? await Task.sleep(nanoseconds: 85_000_000)
                guard !Task.isCancelled && choreographyGeneration == gen else { return }

                // Step 2: Swing bottom-hinged 3D acrylic door outward (-38°)
                withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                    doorAngleDeg = -38.0
                    cassetteSlideYRatio = -0.10
                    cassetteOpacity = 1.0
                }
                try? await Task.sleep(nanoseconds: 220_000_000)
                guard !Task.isCancelled && choreographyGeneration == gen else { return }

                // Step 3: Slide tape cleanly up & out of the tilted door pocket
                withAnimation(.easeIn(duration: 0.24)) {
                    cassetteSlideYRatio = -0.56
                    cassetteOpacity = 0.0
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled && choreographyGeneration == gen else { return }
            } else {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                    doorAngleDeg = -38.0
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled && choreographyGeneration == gen else { return }
            }

            displayedCassette = .empty
            doorState = .openEmpty
            doorChoreographyTask = nil
        }
    }

    private func beginCloseToEmpty() {
        let gen = cancelChoreography()
        fireDoorHaptic()
        headEngaged = false
        isDoorDetached = true
        store.isWalkmanDoorOpen = false
        cassetteOpacity = 0.0
        cassetteSlideYRatio = -0.56

        withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
            doorAngleDeg = 0.0
        }

        doorChoreographyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }
            displayedCassette = .empty
            cassetteSlideYRatio = 0.0
            cassetteOpacity = 0.0
            isDoorDetached = false
            doorState = .closedEmpty
            doorChoreographyTask = nil
        }
    }

    private func beginInsertCassette(fromStore: Bool) {
        let wasAlreadyOpen = (doorAngleDeg < -10.0)
        let gen = cancelChoreography()
        doorState = .inserting
        headEngaged = false
        isDoorDetached = true
        store.isWalkmanDoorOpen = true
        if fromStore {
            displayedCassette = .from(store: store)
        }

        doorChoreographyTask = Task { @MainActor in
            if !wasAlreadyOpen {
                cassetteSlideYRatio = -0.56
                cassetteOpacity = 0.0
                fireDoorHaptic()
                withAnimation(.spring(response: 0.26, dampingFraction: 0.80)) {
                    doorAngleDeg = -38.0
                }
                try? await Task.sleep(nanoseconds: 210_000_000)
                guard !Task.isCancelled && choreographyGeneration == gen else { return }
            }

            // Slide incoming cassette down into the tilted door pocket
            cassetteSlideYRatio = -0.56
            cassetteOpacity = 0.0
            fireDoorHaptic()
            withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                cassetteSlideYRatio = -0.06
                cassetteOpacity = 1.0
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }

            // Close hinged 3D door cleanly to 0°
            fireDoorHaptic()
            store.isWalkmanDoorOpen = false
            withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                doorAngleDeg = 0.0
                cassetteSlideYRatio = 0.0
                cassetteOpacity = 1.0
            }
            try? await Task.sleep(nanoseconds: 290_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }

            let hasTrack = (store.currentTrack != nil)
            if fromStore {
                displayedCassette = hasTrack ? .from(store: store) : .empty
            }
            headEngaged = hasTrack
            isDoorDetached = false
            doorState = hasTrack ? .closedLoaded : .closedEmpty
            doorChoreographyTask = nil
        }
    }

    /// 4-Stage Mechanical Ritual: Retract Head & Open 3D Hinged Door -> Eject Outgoing Tape Upward ->
    /// Drop Incoming Album Tape Into Tilted Pocket -> Snap Door Shut & Engage Magnetic Head!
    /// Short-circuits directly to `.inserting` if already `.openEmpty`, `.ejecting`, or `.closedEmpty`.
    private func beginAlbumSwap(forceDemo: Bool) {
        if !forceDemo && (doorState == .openEmpty || doorState == .ejecting || doorState == .closedEmpty) {
            beginInsertCassette(fromStore: true)
            return
        }
        if forceDemo && (doorState == .openEmpty || doorState == .ejecting) {
            beginInsertCassette(fromStore: false)
            return
        }

        let gen = cancelChoreography()
        doorState = .swapping
        headEngaged = false
        isDoorDetached = true
        store.isWalkmanDoorOpen = true

        doorChoreographyTask = Task { @MainActor in
            // Stage 1: Flip open the bottom-hinged 3D acrylic door (-38°), unlocking cassette from head
            fireDoorHaptic()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                doorAngleDeg = -38.0
                cassetteSlideYRatio = -0.10
                cassetteOpacity = 1.0
            }
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }

            // Stage 2: Slide outgoing cassette cleanly UP & OUT of the tilted open door pocket
            //          (calibrated to -0.56h so it glides right to the top Walkman rim with zero NSWindow clipping!)
            withAnimation(.easeIn(duration: 0.24)) {
                cassetteSlideYRatio = -0.56
                cassetteOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }

            // Stage 3: Swap cassette label/artwork while chamber spindles & Permalloy head gleam exposed,
            //          then glide incoming cassette smoothly DOWN from above into the angled pocket
            if !forceDemo {
                displayedCassette = .from(store: store)
            }
            cassetteSlideYRatio = -0.56
            cassetteOpacity = 0.0
            fireDoorHaptic()
            withAnimation(.spring(response: 0.36, dampingFraction: 0.76)) {
                cassetteSlideYRatio = -0.06
                cassetteOpacity = 1.0
            }
            try? await Task.sleep(nanoseconds: 340_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }

            // Stage 4: Snap hinged 3D acrylic door shut (0°), seating cassette & engaging Permalloy head
            fireDoorHaptic()
            store.isWalkmanDoorOpen = false
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                doorAngleDeg = 0.0
                cassetteSlideYRatio = 0.0
                cassetteOpacity = 1.0
            }
            try? await Task.sleep(nanoseconds: 310_000_000)
            guard !Task.isCancelled && choreographyGeneration == gen else { return }

            let hasTrack = (store.currentTrack != nil)
            if !forceDemo {
                displayedCassette = hasTrack ? .from(store: store) : .empty
            }
            headEngaged = hasTrack
            isDoorDetached = false
            doorState = hasTrack ? .closedLoaded : .closedEmpty
            doorChoreographyTask = nil
        }
    }

    // MARK: - Calibration Descriptor Items (⌥⌘D)

    private var calibrationRectItems: [CalibrationRectItem] {
        [
            CalibrationRectItem(id: "cassetteWindowRect", label: "WINDOW", kind: .screen, getRect: { layout.cassetteWindowRect }, setRect: { layout.cassetteWindowRect = $0 }),
            CalibrationRectItem(id: "scrubberBayRect", label: "SCRUB", kind: .cartridge, getRect: { layout.scrubberBayRect }, setRect: { layout.scrubberBayRect = $0 }),
            CalibrationRectItem(id: "previous", label: "PREV", kind: .button, getRect: { layout.previous }, setRect: { layout.previous = $0 }),
            CalibrationRectItem(id: "playPause", label: "PLAY", kind: .button, getRect: { layout.playPause }, setRect: { layout.playPause = $0 }),
            CalibrationRectItem(id: "stop", label: "STOP", kind: .button, getRect: { layout.stop }, setRect: { layout.stop = $0 }),
            CalibrationRectItem(id: "next", label: "NEXT", kind: .button, getRect: { layout.next }, setRect: { layout.next = $0 }),
            CalibrationRectItem(id: "eject", label: "EJECT", kind: .button, getRect: { layout.eject }, setRect: { layout.eject = $0 }),
            CalibrationRectItem(id: "eqButton", label: "EQ", kind: .button, getRect: { layout.eqButton }, setRect: { layout.eqButton = $0 }),
            CalibrationRectItem(id: "modeButton", label: "MODE", kind: .button, getRect: { layout.modeButton }, setRect: { layout.modeButton = $0 }),
            CalibrationRectItem(id: "volumeUp", label: "VOL+", kind: .button, getRect: { layout.volumeUp }, setRect: { layout.volumeUp = $0 }),
            CalibrationRectItem(id: "volumeDown", label: "VOL-", kind: .button, getRect: { layout.volumeDown }, setRect: { layout.volumeDown = $0 })
        ]
    }

    private var calibrationPointItems: [CalibrationPointItem] {
        [
            CalibrationPointItem(id: "ledPoint", label: "LED", getPoint: { layout.ledPoint }, setPoint: { layout.ledPoint = $0 })
        ]
    }
}

// MARK: - 2. Lower Brushed-Metal Recessed Scrubber & Micro Readout Bay

private struct WalkmanRecessedScrubberBay: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var swapCoordinator: MediaSwapCoordinator
    let isDay: Bool

    var body: some View {
        // Both Day (Cobalt Blue) and Night (Obsidian) plates feature a dark gunmetal recessed trough,
        // so use crisp high-contrast luminous micro-OLED typography on both finishes.
        let accent = isDay ? Color(hex: "#60a5fa") : Color(hex: "#eab308")
        let primaryInk = isDay ? Color(hex: "#eef4ff") : Color(hex: "#f3ede0")
        let mutedInk = isDay ? Color(hex: "#cbd5e1").opacity(0.76) : Color.white.opacity(0.58)
        let grooveBg = Color.white.opacity(isDay ? 0.16 : 0.14)
        let trayFillTop = Color.black.opacity(isDay ? 0.32 : 0.42)
        let trayFillBottom = Color.black.opacity(isDay ? 0.16 : 0.24)

        ProgressControlSlot(
            clock: store.clock,
            commandBus: store.commandBus,
            inset: 8,
            toolTip: "拖动定位进度"
        ) { state in
            ZStack {
                // Machined recessed metal channel
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [trayFillTop, trayFillBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(isDay ? 0.24 : 0.72),
                                        Color.white.opacity(isDay ? 0.62 : 0.14)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.85
                            )
                    )

                VStack(spacing: 2) {
                    // Top micro readout row: switches smoothly into transient Volume OSD when rocker moves
                    if swapCoordinator.volumeOSDVisible, let osdVol = swapCoordinator.volumeOSDValue {
                        let pct = Int((Double(max(0, min(1, osdVol))) * 100.0).rounded())
                        HStack(spacing: 6) {
                            Image(systemName: osdVol <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(accent)

                            Text("VOL \(pct)%")
                                .font(.system(size: 8.8, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundColor(primaryInk)

                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(grooveBg)
                                        .frame(height: 2.5)
                                    Capsule()
                                        .fill(accent)
                                        .frame(width: barGeo.size.width * CGFloat(max(0, min(1, osdVol))), height: 2.5)
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 8)
                        }
                        .transition(.opacity)
                    } else {
                        HStack(spacing: 5) {
                            Text(walkmanFormatClock(state.previewTime ?? state.currentTime))
                                .font(.system(size: 8.8, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundColor((state.isDragging || state.isHovered) ? accent : primaryInk)

                            Spacer(minLength: 4)

                            Text(store.combinedPlaybackModeShortBadge)
                                .font(.system(size: 7.4, weight: .semibold, design: .monospaced))
                                .foregroundColor(mutedInk.opacity(0.85))

                            if store.isEQEnabled {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 4, height: 4)
                            }

                            Spacer(minLength: 4)

                            Text(walkmanFormatClock(state.duration))
                                .font(.system(size: 8.8, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundColor(mutedInk)
                        }
                        .transition(.opacity)
                    }

                    // Bottom recessed hairline progress groove
                    GeometryReader { trackGeo in
                        let trackW = max(1, trackGeo.size.width)
                        let clamped = max(0, min(1, state.progress))
                        let barH: CGFloat = (state.isHovered || state.isDragging) ? 3.4 : 2.4
                        let thumbD: CGFloat = state.isDragging ? 7.5 : (state.isHovered ? 6.0 : 0.0)

                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(grooveBg)
                                .frame(height: barH)

                            if let hp = state.hoverProgress, !state.isDragging {
                                Capsule()
                                    .fill(accent.opacity(0.28))
                                    .frame(width: trackW * CGFloat(max(0, min(1, hp))), height: barH)
                            }

                            Capsule()
                                .fill(accent)
                                .frame(width: trackW * CGFloat(clamped), height: barH)
                                .shadow(color: accent.opacity(isDay ? 0.30 : 0.45), radius: 2)

                            if thumbD > 0 {
                                Circle()
                                    .fill(isDay ? Color.white : Color(hex: "#fef3c7"))
                                    .overlay(Circle().stroke(accent, lineWidth: 1.2))
                                    .frame(width: thumbD, height: thumbD)
                                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
                                    .offset(x: max(0, min(trackW - thumbD, trackW * CGFloat(clamped) - thumbD * 0.5)))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(height: 6.5)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .animation(.easeOut(duration: 0.14), value: swapCoordinator.volumeOSDVisible)
            }
        }
    }
}

// MARK: - 3. Non-Blocking Scroll-Wheel Region Overlay (Volume Rocker)

private struct WalkmanScrollWheelRegionOverlay: NSViewRepresentable {
    var isEnabled: Bool
    var onScrollDelta: (Double) -> Void

    func makeNSView(context: Context) -> WalkmanScrollWheelRegionNSView {
        let view = WalkmanScrollWheelRegionNSView()
        view.isEnabled = isEnabled
        view.onScrollDelta = onScrollDelta
        return view
    }

    func updateNSView(_ nsView: WalkmanScrollWheelRegionNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onScrollDelta = onScrollDelta
    }

    static func dismantleNSView(_ nsView: WalkmanScrollWheelRegionNSView, coordinator: ()) {
        nsView.uninstallMonitor()
    }
}

private final class WalkmanScrollWheelRegionNSView: NSView {
    var isEnabled: Bool = true
    var onScrollDelta: ((Double) -> Void)?
    private var monitor: Any?

    override var isOpaque: Bool { false }

    /// Never intercepts mouse clicks, hovers, or tooltips on sibling `NormalizedHotspotButton`s.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            uninstallMonitor()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            uninstallMonitor()
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self,
                  self.isEnabled,
                  let win = self.window,
                  event.window === win else {
                return event
            }
            let pt = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(pt) else {
                return event
            }
            let rawDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                ? event.scrollingDeltaY
                : -event.scrollingDeltaX
            guard abs(rawDelta) > 0.001 else { return nil }
            let normalizedStep = event.hasPreciseScrollingDeltas
                ? (Double(rawDelta) / 220.0)
                : (Double(rawDelta) * 0.03)
            self.onScrollDelta?(normalizedStep)
            return nil
        }
    }

    func uninstallMonitor() {
        if let token = monitor {
            NSEvent.removeMonitor(token)
            monitor = nil
        }
    }
}

// MARK: - 4. Cutout Fallback Plate (Renders Only if PNG Asset Is Unavailable)

private struct WalkmanFallbackCutoutPlateView: View {
    let isDay: Bool
    let cassetteWindowRect: CGRect

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let cutout = cassetteWindowRect.denormalized(in: size)
            let shellShape = WalkmanCutoutShellPath(
                outerCornerRadius: min(size.width, size.height) * 0.055,
                cutoutRect: cutout,
                cutoutCornerRadius: min(cutout.width, cutout.height) * 0.04
            )

            ZStack {
                shellShape
                    .fill(
                        LinearGradient(
                            colors: isDay
                                ? [Color(hex: "#e2e6ec"), Color(hex: "#c7ced8"), Color(hex: "#b5beca")]
                                : [Color(hex: "#272a30"), Color(hex: "#191b20"), Color(hex: "#121317")],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        style: FillStyle(eoFill: true)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: min(size.width, size.height) * 0.055, style: .continuous)
                            .strokeBorder(
                                isDay ? Color(hex: "#2563eb").opacity(0.65) : Color(hex: "#d4af37").opacity(0.65),
                                lineWidth: 2.0
                            )
                    )

                RoundedRectangle(cornerRadius: min(cutout.width, cutout.height) * 0.04, style: .continuous)
                    .strokeBorder(
                        isDay ? Color(hex: "#475569") : Color(hex: "#c4a35a"),
                        lineWidth: 3.5
                    )
                    .frame(width: cutout.width, height: cutout.height)
                    .position(cutout.centerPoint)
            }
        }
        .drawingGroup()
    }
}

private struct WalkmanCutoutShellPath: Shape {
    let outerCornerRadius: CGFloat
    let cutoutRect: CGRect
    let cutoutCornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: outerCornerRadius, height: outerCornerRadius))
        path.addRoundedRect(in: cutoutRect, cornerSize: CGSize(width: cutoutCornerRadius, height: cutoutCornerRadius))
        return path
    }
}

// MARK: - 5. Matched Palm Mini Player (`WalkmanHDMiniPlayerView`, 344 × 192)

public struct WalkmanHDMiniPlayerView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var isDay: Bool {
        store.walkmanColorway.isDay
    }

    private var accentColor: Color {
        isDay ? Color(hex: "#2563eb") : Color(hex: "#d4af37")
    }

    private var primaryText: Color {
        isDay ? Color(hex: "#1e293b") : Color(hex: "#f1f5f9")
    }

    private var secondaryText: Color {
        isDay ? Color(hex: "#475569") : Color.white.opacity(0.62)
    }

    public var body: some View {
        let bus = store.commandBus
        let shellTop = isDay ? Color(hex: "#e6eaef") : Color(hex: "#262930")
        let shellBottom = isDay ? Color(hex: "#cfd6df") : Color(hex: "#14161b")
        let keyFill = isDay ? Color.black.opacity(0.075) : Color.white.opacity(0.08)
        let keyBorder = isDay ? Color.black.opacity(0.14) : Color(hex: "#d4af37").opacity(0.28)

        VStack(spacing: 7) {
            // Top Accent Bar + Engraved Micro Header
            HStack(spacing: 6) {
                WalkmanStatusLEDView(
                    playbackState: store.playbackState,
                    isDay: isDay,
                    diameter: 6.5
                )
                .frame(width: 10, height: 10)

                Text("TAPEAMP")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(primaryText.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(store.currentTrack.map { WalkmanCassetteDisplayInfo.makeSpecTag(for: $0) } ?? "SIDE A")
                    .font(.system(size: 8.2, weight: .semibold, design: .monospaced))
                    .foregroundColor(accentColor)
                    .lineLimit(1)

                Button {
                    bus.toggleLibrary()
                } label: {
                    Image(systemName: bus.isLibraryVisible ? "books.vertical.fill" : "books.vertical")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(bus.isLibraryVisible ? accentColor : secondaryText)
                        .frame(width: 20, height: 19)
                        .background(keyFill)
                        .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).stroke(keyBorder, lineWidth: 0.7))
                        .cornerRadius(4.5)
                }
                .buttonStyle(.plain)
                .help("展开或收起曲库 (⌘L)")

                Button {
                    bus.toggleMiniPlayer()
                } label: {
                    Image(systemName: "pip.exit")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(primaryText.opacity(0.82))
                        .frame(width: 20, height: 19)
                        .background(keyFill)
                        .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).stroke(keyBorder, lineWidth: 0.7))
                        .cornerRadius(4.5)
                }
                .buttonStyle(.plain)
                .help("展开主播放器 (⌘⇧M)")
            }

            // Center Recessed Mini Cassette Window (Cover + Metadata + Spinning Twin Spools)
            HStack(spacing: 9) {
                Group {
                    if let art = store.currentArtworkImage {
                        Image(nsImage: art)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: [store.ambientPrimaryColor.opacity(0.85), Color(hex: "#0f172a")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Image(systemName: "recordingtape")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white.opacity(0.72))
                        }
                    }
                }
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.currentTrack?.title ?? "未装入磁带")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(store.currentTrack?.artist ?? "拖入音频或打开曲库")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.66))
                        .lineLimit(1)

                    // Compact 0 Hz-Guarded Spinning Twin Cassette Spools
                    WalkmanMiniTwinSpoolsView(
                        clock: store.clock,
                        isDay: isDay,
                        isPlaying: store.playbackState == .playing,
                        shouldAnimate: store.shouldAnimateVisuals
                    )
                    .frame(height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
                    )
                }
            }
            .padding(8)
            .background(
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: "#151921"), Color(hex: "#0c0f15")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    store.ambientPrimaryColor.opacity(0.16)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isDay ? Color.black.opacity(0.35) : Color(hex: "#c4a35a").opacity(0.45),
                        lineWidth: 1.0
                    )
            )

            // Isolated Progress Hairline Scrubber (38pt inset matches 32pt timestamps + 6pt spacing on each side)
            ProgressControlSlot(
                clock: store.clock,
                commandBus: bus,
                inset: 38,
                toolTip: "拖动定位进度"
            ) { state in
                HStack(spacing: 6) {
                    Text(walkmanFormatClock(state.previewTime ?? state.currentTime))
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor((state.isDragging || state.isHovered) ? accentColor : secondaryText)
                        .frame(width: 32, alignment: .leading)

                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        let clamped = max(0, min(1, state.progress))
                        let barH: CGFloat = (state.isHovered || state.isDragging) ? 3.5 : 2.5
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isDay ? Color.black.opacity(0.16) : Color.white.opacity(0.15))
                                .frame(height: barH)
                            Capsule()
                                .fill(accentColor)
                                .frame(width: w * CGFloat(clamped), height: barH)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 10)

                    Text(walkmanFormatClock(state.duration))
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(secondaryText)
                        .frame(width: 32, alignment: .trailing)
                }
            }

            // Bottom Metallic Transport & Compact Volume Strip
            HStack(spacing: 8) {
                Button {
                    bus.toggleFavorite()
                } label: {
                    Image(systemName: bus.isCurrentTrackFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(bus.isCurrentTrackFavorite ? Color(hex: "#f43f5e") : secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(bus.currentTrack == nil)
                .help(bus.isCurrentTrackFavorite ? "取消收藏" : "收藏")

                HStack(spacing: 5) {
                    miniKeyButton(symbol: "backward.fill", help: "上一曲") {
                        bus.previousTrack()
                    }

                    Button {
                        bus.playPause()
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(accentColor)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(Color.white.opacity(0.28), lineWidth: 0.7)
                                )
                            Image(systemName: bus.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(isDay ? .white : Color(hex: "#111317"))
                        }
                        .frame(width: 34, height: 23)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(bus.isPlaying ? "暂停" : "播放")

                    miniKeyButton(symbol: "forward.fill", help: "下一曲") {
                        bus.nextTrack()
                    }
                }

                Spacer(minLength: 4)

                // Compact CoreAudio-parity VolumeControlSlot
                VolumeControlSlot(
                    commandBus: bus,
                    inset: 4,
                    interactiveTrack: false
                ) { volState in
                    HStack(spacing: 5) {
                        Button(action: volState.toggleMute) {
                            Image(systemName: volState.speakerSymbolName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(secondaryText)
                                .frame(width: 15, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help("系统音量 \(volState.percentage)%")

                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            let frac = CGFloat(max(0, min(1, volState.volume)))
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(isDay ? Color.black.opacity(0.16) : Color.white.opacity(0.15))
                                    .frame(height: 3)
                                Capsule()
                                    .fill(accentColor)
                                    .frame(width: w * frac, height: 3)
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .frame(width: 58, height: 16)
                        .overlay(VolumeTrackInteractionOverlay(store: store, inset: 2))
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 344, height: 192)
        .background(
            ZStack(alignment: .top) {
                LinearGradient(colors: [shellTop, shellBottom], startPoint: .top, endPoint: .bottom)
                Rectangle()
                    .fill(accentColor)
                    .frame(height: 3)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDay ? Color.black.opacity(0.18) : Color(hex: "#d4af37").opacity(0.32),
                    lineWidth: 1.0
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .deckContextMenu(store: store) {
            Button {
                store.walkmanColorway = .dayBlueSilver
            } label: {
                if isDay {
                    Label("银蓝日间外观", systemImage: "checkmark")
                } else {
                    Text("银蓝日间外观")
                }
            }

            Button {
                store.walkmanColorway = .nightBlackGold
            } label: {
                if !isDay {
                    Label("黑金夜间外观", systemImage: "checkmark")
                } else {
                    Text("黑金夜间外观")
                }
            }
        }
    }

    private func miniKeyButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        let keyBg = isDay ? Color.black.opacity(0.08) : Color.white.opacity(0.09)
        let keyBorder = isDay ? Color.black.opacity(0.15) : Color.white.opacity(0.15)
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(primaryText)
                .frame(width: 26, height: 22)
                .background(keyBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .stroke(keyBorder, lineWidth: 0.7)
                )
                .cornerRadius(5.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// ============================================================================
// 5. Tactile Hardware Micro-Interactions (0 Hz Idle!)
// - `WalkmanPlateSliceCache`: crops crisp keycap sprites & masks the top
//   protruding orange EQ plunger directly from the loaded HD Day/Night plate.
// - `WalkmanTactileKeyButton`: real mechanical travel, TPS-L2 latching Play/EQ
//   depressed hold, recessed dark key well, inner cast shadow & haptic feedback.
// - `WalkmanKnurledThumbwheelView`: Animatable 3D-shaded rotating metal knurl
//   drum synced to scroll wheel, +/- clicks & system volume (strictly 0 Hz idle).
// ============================================================================

@MainActor
private final class WalkmanPlateSliceCache {
    static let shared = WalkmanPlateSliceCache()

    private var lastSourceID: ObjectIdentifier?
    private var keySlices: [String: NSImage] = [:]
    private var maskedPlates: [String: NSImage] = [:]

    func clearCache() {
        lastSourceID = nil
        keySlices.removeAll(keepingCapacity: false)
        maskedPlates.removeAll(keepingCapacity: false)
    }

    private func resetIfSourceChanged(_ plate: NSImage) {
        let oid = ObjectIdentifier(plate)
        if lastSourceID != oid {
            lastSourceID = oid
            keySlices.removeAll(keepingCapacity: true)
            maskedPlates.removeAll(keepingCapacity: true)
        }
    }

    func keySlice(from plate: NSImage, keyID: String, normalizedRect: CGRect) -> NSImage? {
        resetIfSourceChanged(plate)
        if let cached = keySlices[keyID] { return cached }
        guard let cg = plate.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let pw = CGFloat(cg.width)
        let ph = CGFloat(cg.height)
        let cropRect = CGRect(
            x: max(0, (normalizedRect.minX * pw).rounded(.down)),
            y: max(0, (normalizedRect.minY * ph).rounded(.down)),
            width: min(pw, max(1, (normalizedRect.width * pw).rounded(.up))),
            height: min(ph, max(1, (normalizedRect.height * ph).rounded(.up)))
        ).intersection(CGRect(x: 0, y: 0, width: pw, height: ph))
        guard !cropRect.isEmpty, let cropped = cg.cropping(to: cropRect) else { return nil }
        let out = NSImage(cgImage: cropped, size: NSSize(width: cropRect.width, height: cropRect.height))
        keySlices[keyID] = out
        return out
    }

    /// Returns a copy of `plate` with the protruding top button area above the roof seam cleared to alpha = 0,
    /// allowing `WalkmanTactileKeyButton(.topPlunger)` to plunge downward into the Walkman chassis with zero ghosting.
    func plateWithCutout(from plate: NSImage, cutoutID: String, normalizedRect: CGRect) -> NSImage? {
        resetIfSourceChanged(plate)
        if let cached = maskedPlates[cutoutID] { return cached }
        guard let cg = plate.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = cg.width
        let h = cg.height
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        // CGContext origin is bottom-left: clear slightly wider horizontally and all the way to the top edge,
        // while keeping the bottom seam 1px intact so the metallic roof bevel stays razor-sharp.
        let pw = CGFloat(w)
        let ph = CGFloat(h)
        let clearX = max(0, floor(normalizedRect.minX * pw) - 2)
        let clearW = min(pw - clearX, ceil(normalizedRect.width * pw) + 4)
        let bottomFromTop = max(1, floor(normalizedRect.maxY * ph) - 1)
        let clearY = ph - bottomFromTop
        let clearH = bottomFromTop
        ctx.clear(CGRect(x: clearX, y: clearY, width: clearW, height: clearH))

        guard let maskedCG = ctx.makeImage() else { return nil }
        let out = NSImage(cgImage: maskedCG, size: plate.size)
        maskedPlates[cutoutID] = out
        return out
    }
}

private enum WalkmanTactileKeyStyle {
    case pianoKey(cornerRadius: CGFloat, pressDepth: CGFloat, latchDepth: CGFloat)
    case topPlunger(cornerRadius: CGFloat, pressDepth: CGFloat, latchDepth: CGFloat)
    case circular(pressDepth: CGFloat)
}

private struct WalkmanTactileKeyButton: View {
    let keyID: String
    let rawPlateImage: NSImage?
    let normalizedRect: CGRect
    let plateSize: CGSize
    let tooltip: String
    let style: WalkmanTactileKeyStyle
    let isLatched: Bool
    var latchAccentColor: Color? = nil
    let action: () -> Void

    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false
    @State private var pushedCursor: Bool = false
    @State private var pressBeganAt: CFAbsoluteTime = 0
    @State private var releaseHoldTask: Task<Void, Never>? = nil

    private var travelY: CGFloat {
        switch style {
        case .pianoKey(_, let pressDepth, let latchDepth):
            return isPressed ? pressDepth : (isLatched ? latchDepth : 0)
        case .topPlunger(_, let pressDepth, let latchDepth):
            return isPressed ? pressDepth : (isLatched ? latchDepth : 0)
        case .circular(let pressDepth):
            return isPressed ? pressDepth : 0
        }
    }

    private var isTopPlunger: Bool {
        if case .topPlunger = style { return true }
        return false
    }

    private var isCircular: Bool {
        if case .circular = style { return true }
        return false
    }

    private var cornerRadius: CGFloat {
        switch style {
        case .pianoKey(let cr, _, _): return cr
        case .topPlunger(let cr, _, _): return cr
        case .circular: return 999
        }
    }

    var body: some View {
        let frame = normalizedRect.denormalized(in: plateSize)
        let slice = rawPlateImage.flatMap {
            WalkmanPlateSliceCache.shared.keySlice(from: $0, keyID: keyID, normalizedRect: normalizedRect)
        }
        let travel = travelY
        let isEngaged = isPressed || isLatched
        let pressAnimation: Animation = isPressed
            ? .easeOut(duration: 0.055)
            : .spring(response: 0.16, dampingFraction: 0.72)

        ZStack {
            if isTopPlunger {
                // Top orange plunger: clipped at the chassis roof seam (bottom of frame) so pressing
                // sinks the real orange cap directly into the metallic roof with transparent sky above!
                ZStack {
                    if let slice {
                        Image(nsImage: slice)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: frame.width, height: frame.height)
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color(hex: "#e85420"))
                    }

                    // Subtle hover gleam & pressed/latched inner roof shadow
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isHovered && !isPressed ? 0.16 : 0.0),
                                    Color.black.opacity(isPressed ? 0.24 : (isLatched ? 0.10 : 0.0))
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .allowsHitTesting(false)

                    if isLatched, let accent = latchAccentColor {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(accent.opacity(0.65), lineWidth: 1.0)
                            .allowsHitTesting(false)
                    }
                }
                .offset(y: travel)
                .brightness(isPressed ? -0.06 : (isHovered ? 0.04 : 0))
                .animation(pressAnimation, value: isPressed)
                .animation(.spring(response: 0.20, dampingFraction: 0.76), value: isLatched)
                .clipped()
            } else if isCircular {
                // Bottom-right circular mode button: dark recessed circular socket + moving cropped cap
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(isEngaged ? 0.62 : 0.0))
                        .animation(pressAnimation, value: isPressed)

                    if let slice {
                        Image(nsImage: slice)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: frame.width, height: frame.height)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color.black.opacity(isPressed ? 0.26 : 0),
                                                Color.white.opacity(isHovered && !isPressed ? 0.12 : 0)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                            )
                            .scaleEffect(isPressed ? 0.94 : 1.0)
                            .offset(y: travel)
                            .brightness(isPressed ? -0.08 : (isHovered ? 0.04 : 0))
                            .animation(pressAnimation, value: isPressed)
                    }
                }
                .clipShape(Circle())
            } else {
                // Mechanical piano key inside metallic trough:
                // Dark machined key well sits underneath; real cropped keycap moves down into the trough
                // exposing a physical recessed top shadow gap & cast bezel shadow!
                ZStack {
                    // Recessed dark key-well backing (revealed as the keycap travels downward)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.black.opacity(isEngaged ? 0.84 : 0.0),
                                    Color.black.opacity(isEngaged ? 0.56 : 0.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .animation(pressAnimation, value: isPressed)
                        .animation(.spring(response: 0.20, dampingFraction: 0.76), value: isLatched)

                    if let slice {
                        Image(nsImage: slice)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: frame.width, height: frame.height)
                            .overlay(
                                // Cast shadow from the upper metallic trough lip onto the sunken keycap
                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(isPressed ? 0.44 : (isLatched ? 0.26 : 0.0)),
                                        Color.black.opacity(isPressed ? 0.14 : (isLatched ? 0.06 : 0.0)),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .stroke(
                                        isHovered && !isPressed
                                            ? Color.white.opacity(0.28)
                                            : (isLatched ? (latchAccentColor ?? Color.white).opacity(0.32) : Color.clear),
                                        lineWidth: 0.9
                                    )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                            .scaleEffect(
                                x: isPressed ? 0.988 : (isLatched ? 0.994 : 1.0),
                                y: isPressed ? 0.968 : (isLatched ? 0.982 : 1.0),
                                anchor: .bottom
                            )
                            .offset(y: travel)
                            .brightness(isPressed ? -0.09 : (isLatched ? -0.035 : (isHovered ? 0.035 : 0)))
                            .animation(pressAnimation, value: isPressed)
                            .animation(.spring(response: 0.20, dampingFraction: 0.76), value: isLatched)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
        .frame(width: max(8, frame.width), height: max(8, frame.height))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let inside = CGRect(origin: .zero, size: frame.size).insetBy(dx: -8, dy: -8).contains(value.location)
                    if inside {
                        releaseHoldTask?.cancel()
                        releaseHoldTask = nil
                    }
                    if isPressed != inside {
                        isPressed = inside
                        if inside {
                            pressBeganAt = CFAbsoluteTimeGetCurrent()
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                    }
                }
                .onEnded { value in
                    let wasPressed = isPressed
                    let inside = CGRect(origin: .zero, size: frame.size).insetBy(dx: -8, dy: -8).contains(value.location)
                    guard wasPressed else {
                        isPressed = false
                        return
                    }
                    let elapsed = CFAbsoluteTimeGetCurrent() - pressBeganAt
                    let minVisualHold: Double = isTopPlunger ? 0.11 : 0.08
                    let remainingHold = max(0.0, minVisualHold - elapsed)
                    if remainingHold > 0.005 {
                        releaseHoldTask?.cancel()
                        releaseHoldTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: UInt64(remainingHold * 1_000_000_000))
                            guard !Task.isCancelled else { return }
                            isPressed = false
                            releaseHoldTask = nil
                        }
                    } else {
                        isPressed = false
                    }
                    if inside {
                        if isTopPlunger && remainingHold > 0.01 {
                            // Let the protruding red/orange cap visibly plunge into the roof before opening the EQ sheet.
                            let fireDelay = min(0.065, remainingHold)
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: UInt64(fireDelay * 1_000_000_000))
                                action()
                            }
                        } else {
                            action()
                        }
                    }
                }
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
            if hovering && !pushedCursor {
                pushedCursor = true
                NSCursor.pointingHand.push()
            } else if !hovering && pushedCursor {
                pushedCursor = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            releaseHoldTask?.cancel()
            releaseHoldTask = nil
            if pushedCursor {
                pushedCursor = false
                NSCursor.pop()
            }
        }
        .overlay(alignment: isTopPlunger ? .bottom : .top) {
            if isHovered && !tooltip.isEmpty {
                Text(tooltip)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.84))
                            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.7))
                    )
                    .shadow(color: .black.opacity(0.42), radius: 5, y: 2)
                    .offset(y: isTopPlunger ? 26 : -26)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .position(frame.centerPoint)
    }
}

/// 0-Hz Animatable 3D-shaded rotating knurled volume thumbwheel overlay.
/// Interpolates `phase` smoothly during scroll / +/- / system volume changes and drops to 0% CPU at rest.
private struct WalkmanKnurledThumbwheelView: View, Animatable {
    var phase: Double
    let isDay: Bool
    let isActive: Bool

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(6, geo.size.width)
            let h = max(16, geo.size.height)
            let pitch: CGFloat = 4.2
            // Normalize phase fraction into [0, 1) — rolling volume UP moves ridges UP visually
            let frac = ((-phase).truncatingRemainder(dividingBy: 1.0) + 1.0).truncatingRemainder(dividingBy: 1.0)
            let ridgeCount = Int(ceil(h / pitch)) + 2

            let baseTop = isDay ? Color(hex: "#b2b8c2") : Color(hex: "#8e826e")
            let baseMid = isDay ? Color(hex: "#e2e6ec") : Color(hex: "#d6cab2")
            let baseBot = isDay ? Color(hex: "#8a919c") : Color(hex: "#665c4b")
            let ridgeLight = isDay ? Color.white.opacity(0.72) : Color(hex: "#fff4dc").opacity(0.58)
            let ridgeDark = Color.black.opacity(isDay ? 0.56 : 0.66)

            ZStack(alignment: .topLeading) {
                // Curved brushed-metal cylinder core
                LinearGradient(
                    colors: [baseTop, baseMid, baseMid.opacity(0.92), baseBot],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Moving horizontal knurl grooves & machined highlights
                ForEach(0..<ridgeCount, id: \.self) { idx in
                    let yPos = (CGFloat(idx) + CGFloat(frac) - 1.0) * pitch
                    let normY = (yPos / h) * 2.0 - 1.0 // -1 (top pole) .. +1 (bottom pole)
                    let curveWeight = max(0.0, cos(normY * .pi * 0.46))

                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(ridgeDark.opacity(0.35 + 0.65 * curveWeight))
                            .frame(height: 1.45)
                        Rectangle()
                            .fill(ridgeLight.opacity(0.25 + 0.75 * curveWeight))
                            .frame(height: 1.15)
                    }
                    .frame(width: w)
                    .offset(y: yPos)
                }

                // Horizontal cylindrical cross-lighting (dark recessed slot on left, bright metallic rim on right)
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.55),
                        Color.clear,
                        Color.white.opacity(isActive ? 0.24 : 0.14),
                        Color.black.opacity(0.32)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )

                // Vertical pole shading (simulates top/bottom drum curvature disappearing into housing)
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.62),
                        Color.black.opacity(0.10),
                        Color.clear,
                        Color.black.opacity(0.14),
                        Color.black.opacity(0.66)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 3.0, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 3.0, style: .continuous)
                    .stroke(
                        isActive
                            ? (isDay ? Color.white.opacity(0.45) : Color(hex: "#f5d08a").opacity(0.45))
                            : Color.black.opacity(0.38),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: .black.opacity(0.25), radius: 1.5, x: 1, y: 0)
        }
    }
}
