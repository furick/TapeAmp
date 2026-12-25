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
    @State private var isDoorOpen: Bool = false
    @State private var isDoorDetached: Bool = false
    @State private var doorAngleDeg: Double = 0.0
    @State private var cassetteSlideYRatio: CGFloat = 0.0
    @State private var cassetteOpacity: Double = 1.0
    @State private var isRunningSwapRitual: Bool = false
    @State private var doorChoreographyTask: Task<Void, Never>?
    @State private var lastWindowTapTime: CFAbsoluteTime = 0

    public init(store: TapeAmpStore) {
        self.store = store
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

        HardwarePlateCanvas(
            plateImage: calibration.plateImage,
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
                    isSwapping: isRunningSwapRitual,
                    isDoorDetached: isDoorDetached,
                    headEngaged: !isDoorOpen && !isRunningSwapRitual
                )
                .frame(width: windowFrame.width, height: windowFrame.height)
                .position(windowFrame.centerPoint)
            },
            overlayLayer: { plateSize in
                topInteractiveAndGlassLayer(plateSize: plateSize)
            }
        )
        .shadow(color: .black.opacity(isDay ? 0.24 : 0.48), radius: 14, x: 0, y: 7)
        .shadow(color: .black.opacity(isDay ? 0.12 : 0.24), radius: 3.5, x: 0, y: 2)
        .deckContextMenu(store: store) {
            Button(isDoorOpen ? "合上磁带仓门 (⏏)" : "打开磁带仓门 (⏏)") {
                toggleCassetteDoor(toggleLibraryIfOpening: false)
            }

            Button("开盖换带演示") {
                runFullOpenDoorCassetteSwap(forceDemo: true)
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
            displayedCassette = .from(store: store)
            swapCoordinator.seedAlbum(store.currentTrack?.album)
        }
        .onDisappear {
            doorChoreographyTask?.cancel()
            doorChoreographyTask = nil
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
        .onChange(of: store.currentTrack?.album) { _, newAlbum in
            guard let newAlbum, !newAlbum.isEmpty else {
                displayedCassette = .from(store: store)
                return
            }
            if !displayedCassette.albumKey.isEmpty && displayedCassette.albumKey != newAlbum {
                runFullOpenDoorCassetteSwap(forceDemo: false)
            } else {
                displayedCassette = .from(store: store)
            }
        }
        .onChange(of: store.hardwareSwapTrigger) { _, _ in
            runFullOpenDoorCassetteSwap(forceDemo: false)
        }
        .onChange(of: store.currentTrack?.id) { _, _ in
            if !isRunningSwapRitual {
                displayedCassette = .from(store: store)
                if isDoorOpen {
                    closeCassetteDoor()
                }
            }
        }
        .onChange(of: store.currentArtworkImage) { _, _ in
            if !isRunningSwapRitual {
                displayedCassette = .from(store: store)
            }
        }
        .onChange(of: store.ambientPrimaryColor) { _, _ in
            if !isRunningSwapRitual {
                displayedCassette = .from(store: store)
            }
        }
    }

    // MARK: - Top Layer (3D Flip-Open Door & Glass, LED, Invisible Hotspots, Recessed Scrubber)

    @ViewBuilder
    private func topInteractiveAndGlassLayer(plateSize: CGSize) -> some View {
        let bus = store.commandBus
        let glassFrame = layout.glassWindowRect.denormalized(in: plateSize)
        let ledPos = layout.ledPoint.denormalized(in: plateSize)
        let scrubberFrame = layout.scrubberBayRect.denormalized(in: plateSize)
        let rockerFullFrame = layout.volumeRockerFull.denormalized(in: plateSize)
        let calibrating = activeCalibration.isActive

        ZStack {
            // 1. Interactive 3D Bottom-Hinged Translucent Cassette Door (pivots outward to -38° on eject/swap!)
            WalkmanCassetteGlassOverlay(
                clock: store.clock,
                displayInfo: displayedCassette,
                isDay: isDay,
                isPlaying: store.playbackState == .playing,
                shouldAnimate: store.shouldAnimateVisuals,
                isSwapping: isRunningSwapRitual,
                isDoorDetached: isDoorDetached,
                doorAngleDeg: doorAngleDeg,
                cassetteSlideYRatio: cassetteSlideYRatio,
                cassetteOpacity: cassetteOpacity
            )
            .frame(width: glassFrame.width, height: glassFrame.height)
            .position(glassFrame.centerPoint)
            .zIndex(isDoorDetached ? 12 : 1)

            // Double-click closed window to flip door open (or single-click open lid to snap shut)
            if !calibrating {
                Color.clear
                    .frame(width: glassFrame.width, height: glassFrame.height)
                    .contentShape(Rectangle())
                    .position(glassFrame.centerPoint)
                    .onTapGesture {
                        guard !store.isSkinTransitionInputGuarded else { return }
                        let now = CFAbsoluteTimeGetCurrent()
                        if isDoorOpen && !isRunningSwapRitual {
                            lastWindowTapTime = 0
                            closeCassetteDoor()
                        } else if now - lastWindowTapTime <= NSEvent.doubleClickInterval {
                            lastWindowTapTime = 0
                            toggleCassetteDoor(toggleLibraryIfOpening: true)
                        } else {
                            lastWindowTapTime = now
                        }
                    }
                    .help(isDoorOpen ? "点击合上磁带仓门" : "双击开盖换带并展开磁带库")
                    .zIndex(2)
            }

            // 2. Upper-left power/operation LED dot
            WalkmanStatusLEDView(
                playbackState: store.playbackState,
                isDay: isDay,
                diameter: plateSize.width * 0.017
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

            // 4. Invisible tactile metallic hardware button hotspots (ZERO printed labels!)
            if !calibrating {
                // 5 Physical Transport Buttons
                NormalizedHotspotButton(
                    normalizedRect: layout.previous,
                    plateSize: plateSize,
                    tooltip: "上一曲",
                    shape: .roundedRect(6)
                ) {
                    bus.previousTrack()
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.playPause,
                    plateSize: plateSize,
                    tooltip: bus.isPlaying ? "暂停" : "播放",
                    shape: .roundedRect(5)
                ) {
                    if isDoorOpen && !isRunningSwapRitual {
                        closeCassetteDoor()
                    }
                    bus.playPause()
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.stop,
                    plateSize: plateSize,
                    tooltip: "停止",
                    shape: .roundedRect(5)
                ) {
                    bus.stop()
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.next,
                    plateSize: plateSize,
                    tooltip: "下一曲",
                    shape: .roundedRect(5)
                ) {
                    bus.nextTrack()
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.eject,
                    plateSize: plateSize,
                    tooltip: isDoorOpen ? "合上磁带仓门" : "弹出开盖 · 展开磁带库",
                    shape: .roundedRect(6)
                ) {
                    toggleCassetteDoor(toggleLibraryIfOpening: true)
                }
                .zIndex(5)

                // 2 Lower Circular Utility Buttons
                NormalizedHotspotButton(
                    normalizedRect: layout.eqButton,
                    plateSize: plateSize,
                    tooltip: store.isEQEnabled ? "均衡器 · \(store.activeEQShortLabel)" : "均衡器",
                    shape: .circle
                ) {
                    bus.openEQ()
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.modeButton,
                    plateSize: plateSize,
                    tooltip: store.combinedPlaybackModeLabel,
                    shape: .circle
                ) {
                    bus.cycleCombinedPlaybackMode()
                }
                .zIndex(5)

                // Right-Side Metallic Volume Rocker (+ / -)
                NormalizedHotspotButton(
                    normalizedRect: layout.volumeUp,
                    plateSize: plateSize,
                    tooltip: "音量 +",
                    shape: .roundedRect(4)
                ) {
                    bus.adjustVolume(delta: 0.06)
                    swapCoordinator.showVolumeOSD(bus.volume)
                }
                .zIndex(5)

                NormalizedHotspotButton(
                    normalizedRect: layout.volumeDown,
                    plateSize: plateSize,
                    tooltip: "音量 -",
                    shape: .roundedRect(4)
                ) {
                    bus.adjustVolume(delta: -0.06)
                    swapCoordinator.showVolumeOSD(bus.volume)
                }
                .zIndex(5)

                // Passive scroll-wheel region across the full rocker (hitTest == nil, never blocks clicks!)
                WalkmanScrollWheelRegionOverlay(
                    isEnabled: true,
                    onScrollDelta: { delta in
                        bus.adjustVolume(delta: Float(delta))
                        swapCoordinator.showVolumeOSD(bus.volume)
                    }
                )
                .frame(width: rockerFullFrame.width, height: rockerFullFrame.height)
                .position(rockerFullFrame.centerPoint)
                .zIndex(6)
            }
        }
        .frame(width: plateSize.width, height: plateSize.height)
    }

    // MARK: - Iconic 3D Flip-Open Door & Physical Cassette Eject / Insert Choreography

    private func fireDoorHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func toggleCassetteDoor(toggleLibraryIfOpening: Bool) {
        guard !store.isSkinTransitionInputGuarded else { return }
        doorChoreographyTask?.cancel()
        doorChoreographyTask = nil
        isRunningSwapRitual = false

        if isDoorOpen {
            closeCassetteDoor()
        } else {
            fireDoorHaptic()
            isDoorDetached = true
            isDoorOpen = true
            store.isWalkmanDoorOpen = true
            withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                doorAngleDeg = -38.0
                cassetteSlideYRatio = -0.14
                cassetteOpacity = 1.0
            }
            if toggleLibraryIfOpening {
                if !store.commandBus.isLibraryVisible {
                    store.destination = .albums
                    store.commandBus.openLibrary()
                }
            }
        }
    }

    private func closeCassetteDoor() {
        doorChoreographyTask?.cancel()
        isRunningSwapRitual = false
        fireDoorHaptic()
        isDoorOpen = false
        store.isWalkmanDoorOpen = false
        withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
            doorAngleDeg = 0.0
            cassetteSlideYRatio = 0.0
            cassetteOpacity = 1.0
        }
        doorChoreographyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 310_000_000)
            guard !Task.isCancelled else { return }
            if !isDoorOpen && !isRunningSwapRitual {
                isDoorDetached = false
            }
            doorChoreographyTask = nil
        }
    }

    /// 4-Stage Mechanical Ritual: Open 3D Hinged Door -> Eject Outgoing Tape Upward ->
    /// Drop Incoming Album Tape Into Tilted Pocket -> Snap Door Shut & Engage Magnetic Head!
    private func runFullOpenDoorCassetteSwap(forceDemo: Bool) {
        doorChoreographyTask?.cancel()
        isRunningSwapRitual = true
        isDoorDetached = true

        let wasAlreadyOpen = isDoorOpen
        doorChoreographyTask = Task { @MainActor in
            // Stage 1: Flip open the bottom-hinged 3D acrylic door (-38°), unlocking cassette from head
            if !wasAlreadyOpen {
                fireDoorHaptic()
                isDoorOpen = true
                store.isWalkmanDoorOpen = true
                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                    doorAngleDeg = -38.0
                    cassetteSlideYRatio = -0.10
                    cassetteOpacity = 1.0
                }
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled else { return }
            }

            // Stage 2: Slide outgoing cassette cleanly UP & OUT of the tilted open door pocket
            //          (calibrated to -0.56h so it glides right to the top Walkman rim with zero NSWindow clipping!)
            withAnimation(.easeIn(duration: 0.24)) {
                cassetteSlideYRatio = -0.56
                cassetteOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled else { return }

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
            guard !Task.isCancelled else { return }

            // Stage 4: Snap hinged 3D acrylic door shut (0°), seating cassette & engaging Permalloy head
            fireDoorHaptic()
            isDoorOpen = false
            store.isWalkmanDoorOpen = false
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                doorAngleDeg = 0.0
                cassetteSlideYRatio = 0.0
                cassetteOpacity = 1.0
            }
            try? await Task.sleep(nanoseconds: 310_000_000)
            guard !Task.isCancelled else { return }

            isRunningSwapRitual = false
            isDoorDetached = false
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
        let accent = isDay ? Color(hex: "#2563eb") : Color(hex: "#d4af37")
        let primaryInk = isDay ? Color(hex: "#1e293b") : Color(hex: "#e5e7eb")
        let mutedInk = isDay ? Color(hex: "#475569") : Color.white.opacity(0.54)
        let grooveBg = isDay ? Color.black.opacity(0.16) : Color.white.opacity(0.12)
        let trayFillTop = isDay ? Color.black.opacity(0.085) : Color.black.opacity(0.56)
        let trayFillBottom = isDay ? Color.black.opacity(0.035) : Color.black.opacity(0.36)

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

                VStack(spacing: 4) {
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
                    .frame(height: 8)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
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

                    Text(store.currentTrack?.artist ?? "点击展开曲库")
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
