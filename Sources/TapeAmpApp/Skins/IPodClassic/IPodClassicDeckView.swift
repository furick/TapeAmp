import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Hardware Skin: iPod Classic
// - Pixel-locked Anodized Silver (Day) & Obsidian Black (Night) HD plates
// - Authentic 2007 Split-Screen OS:
//     1) Now Playing (3D tilted reflective cover + blue-crystal bar + diamond scrub)
//     2) Split Menu (Aqua highlighted list + real-time right-pane preview)
//     3) 3D Cover Flow (Click Wheel flips real library albums with reflections)
//     4) Play Queue & Synced Lyrics screens
// - True Polar Click Wheel: circular drag + trackpad scroll + 5 physical clicks
// - Strict 0 Hz idle energy guard (clock observed only inside tiny leaf views)
// ============================================================================

private enum IPodClassicScreen: Equatable {
    case nowPlaying
    case splitMenu
    case coverFlow
    case queue
    case lyrics
}

private enum IPodClassicMenuItem: Int, CaseIterable, Identifiable {
    case nowPlaying = 0
    case coverFlow
    case queue
    case lyrics
    case library
    case equalizer
    case shuffle
    case repeatMode
    case volumeLimit

    var id: Int { rawValue }

    func title(isShuffled: Bool, repeatMode: RepeatMode, queueCount: Int, volumeLimit: IPodVolumeLimitOption) -> String {
        switch self {
        case .nowPlaying: return "正在播放"
        case .coverFlow: return "封面流"
        case .queue: return "播放队列 (\(queueCount))"
        case .lyrics: return "同步歌词"
        case .library: return "展开曲库"
        case .equalizer: return "均衡器"
        case .shuffle: return isShuffled ? "随机播放：开" : "随机播放：关"
        case .repeatMode: return "循环：\(repeatMode.rawValue)"
        case .volumeLimit: return "音量上限：\(volumeLimit.shortStatusLabel)"
        }
    }
}

public struct IPodClassicDeckView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = IPodClassicPlateLayout()
    @StateObject private var silverCalibration = PlateCalibrationController(
        plateAssetName: IPodClassicPlateLayout.silverPlateAssetName,
        defaultSelectedID: "screenRect"
    )
    @StateObject private var blackCalibration = PlateCalibrationController(
        plateAssetName: IPodClassicPlateLayout.blackPlateAssetName,
        defaultSelectedID: "screenRect"
    )

    @State private var screen: IPodClassicScreen = .nowPlaying
    @State private var menuIndex: Int = 0
    @State private var queueSelectionIndex: Int = 0
    @State private var coverFlowIndex: Int = 0
    @State private var isScrubMode: Bool = false
    @State private var showVolumeBar: Bool = false
    @State private var volumeLimitAlertPercent: Int? = nil
    @StateObject private var wheelMotion = IPodWheelMotionController()
    @State private var transientToast: String? = nil

    @State private var volumeHideTask: Task<Void, Never>?
    @State private var limitAlertTask: Task<Void, Never>?
    @State private var scrubResetTask: Task<Void, Never>?
    @State private var toastTask: Task<Void, Never>?

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var isDay: Bool {
        store.ipodClassicFinish.isDay
    }

    private var activeCalibration: PlateCalibrationController {
        isDay ? silverCalibration : blackCalibration
    }

    private var accentColor: Color {
        isDay ? Color(hex: "#1d72e8") : Color(hex: "#38bdf8")
    }

    public var body: some View {
        let calibration = activeCalibration
        let rects = calibrationRectItems

        HardwarePlateCanvas(
            plateImage: calibration.plateImage,
            fallbackAspectRatio: layout.plateAspectRatio,
            mode: .overlay,
            calibration: calibration,
            calibrationRects: rects,
            calibrationPoints: [],
            fallbackPlate: { size in
                IPodClassicFallbackPlate(isDay: isDay, size: size)
            },
            dynamicLayer: { plateSize in
                let screenFrame = layout.screenRect.denormalized(in: plateSize)
                classicLCDScreen(size: screenFrame.size)
                    .frame(width: screenFrame.width, height: screenFrame.height)
                    .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                    .overlay(IPodLCDGlassFinishOverlay(cornerRadius: 2.5))
                    .position(screenFrame.centerPoint)
            },
            overlayLayer: { plateSize in
                let wheelFrame = layout.wheelRect.denormalized(in: plateSize)
                ZStack {
                    // Whole-chassis hover scroll monitor (mouse wheel + trackpad anywhere over the iPod!)
                    IPodChassisScrollCatcher(isEnabled: !calibration.isActive) { out in
                        if out.isDiscreteNotch {
                            wheelMotion.applyDiscreteNotch(steps: out.steps)
                        } else if let deg = out.continuousAngleDeltaDeg {
                            wheelMotion.applyTrackpadScroll(angleDeltaDeg: deg, emittedSteps: out.steps)
                        }
                        if out.steps != 0 {
                            handleWheelRotate(out.steps)
                        }
                    }
                    .frame(width: plateSize.width, height: plateSize.height)

                    IPodClickWheelMotionOverlay(
                        motion: wheelMotion,
                        innerRatio: layout.wheelInnerRatio,
                        isDarkWheel: !isDay,
                        accentColor: accentColor
                    )
                    .frame(width: wheelFrame.width, height: wheelFrame.height)
                    .position(wheelFrame.centerPoint)

                    if !calibration.isActive {
                        IPodClickWheelSurface(
                            innerRadiusRatio: layout.wheelInnerRatio,
                            degreesPerStep: 14.0,
                            onRotateStep: { step in handleWheelRotate(step) },
                            onDirectDragUpdate: { angle, delta, steps in
                                wheelMotion.applyDirectDrag(angleRadians: angle, deltaRadians: delta, emittedSteps: steps)
                            },
                            onTopClick: { wheelMotion.fireButtonHaptic(); handleMenuPress() },
                            onBottomClick: { wheelMotion.fireButtonHaptic(); store.commandBus.playPause() },
                            onLeftClick: { wheelMotion.fireButtonHaptic(); store.commandBus.previousTrack() },
                            onRightClick: { wheelMotion.fireButtonHaptic(); store.commandBus.nextTrack() },
                            onCenterClick: { wheelMotion.fireButtonHaptic(); handleCenterPress() },
                            onCenterDoubleClick: { wheelMotion.fireButtonHaptic(); handleCenterDoublePress() },
                            onActiveZoneChanged: { wheelMotion.activeZone = $0 }
                        )
                        .frame(width: wheelFrame.width, height: wheelFrame.height)
                        .position(wheelFrame.centerPoint)
                    }
                }
                .frame(width: plateSize.width, height: plateSize.height)
            }
        )
        .shadow(color: .black.opacity(isDay ? 0.24 : 0.48), radius: 14, x: 0, y: 7)
        .shadow(color: .black.opacity(isDay ? 0.12 : 0.24), radius: 3.5, x: 0, y: 2)
        .deckContextMenu(store: store) {
            Button {
                store.ipodClassicFinish = .silverDay
            } label: {
                if isDay {
                    Label("阳极银外观", systemImage: "checkmark")
                } else {
                    Text("阳极银外观")
                }
            }

            Button {
                store.ipodClassicFinish = .obsidianNight
            } label: {
                if !isDay {
                    Label("曜石黑外观", systemImage: "checkmark")
                } else {
                    Text("曜石黑外观")
                }
            }

            Divider()

            Button("封面流 (Cover Flow)") {
                enterCoverFlow()
            }
            Button("经典分屏菜单") {
                withAnimation(.easeInOut(duration: 0.16)) { screen = .splitMenu }
            }

            Divider()

            IPodVolumeLimitContextMenu(store: store) { opt in
                clearLimitAlert()
                flashToast("音量保护：\(opt.rawValue)")
            }

            Divider()

            PlateCalibrationMenuItems(controller: calibration, store: store)
        }
        .plateCalibrationSupport(
            controller: calibration,
            store: store,
            accentColor: accentColor,
            rectItems: rects,
            pointItems: [],
            exportLabel: isDay ? "iPod Classic Silver" : "iPod Classic Obsidian",
            onReset: { layout = IPodClassicPlateLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .onAppear {
            silverCalibration.reloadPlate(force: false)
            blackCalibration.reloadPlate(force: false)
            store.ensureAlbumsLoadedForRackSkinIfNeeded()
            syncQueueSelection()
        }
        .onChange(of: store.ipodClassicFinish) { _, _ in
            activeCalibration.reloadPlate(force: false)
        }
        .onChange(of: store.ipodVolumeLimit) { _, _ in
            clearLimitAlert()
        }
        .onChange(of: store.currentTrack?.id) { _, _ in
            syncQueueSelection()
        }
        .onDisappear {
            volumeHideTask?.cancel()
            limitAlertTask?.cancel()
            scrubResetTask?.cancel()
            toastTask?.cancel()
            wheelMotion.cancelAll()
        }
    }

    // MARK: - Click Wheel Actions

    private func handleMenuPress() {
        isScrubMode = false
        clearLimitAlert()
        withAnimation(.easeInOut(duration: 0.16)) {
            switch screen {
            case .nowPlaying:
                screen = .splitMenu
            case .splitMenu:
                screen = .nowPlaying
            case .coverFlow, .queue, .lyrics:
                screen = .splitMenu
            }
        }
    }

    private func handleCenterPress() {
        switch screen {
        case .nowPlaying:
            isScrubMode.toggle()
            showVolumeBar = false
            clearLimitAlert()
            if isScrubMode {
                armScrubReset()
            } else {
                scrubResetTask?.cancel()
            }
        case .splitMenu:
            guard let item = IPodClassicMenuItem(rawValue: menuIndex) else { return }
            switch item {
            case .nowPlaying:
                withAnimation(.easeInOut(duration: 0.16)) { screen = .nowPlaying }
            case .coverFlow:
                enterCoverFlow()
            case .queue:
                syncQueueSelection()
                withAnimation(.easeInOut(duration: 0.16)) { screen = .queue }
            case .lyrics:
                withAnimation(.easeInOut(duration: 0.16)) { screen = .lyrics }
            case .library:
                store.commandBus.toggleLibrary()
            case .equalizer:
                store.commandBus.openEQ()
            case .shuffle:
                store.commandBus.toggleShuffle()
                flashToast(store.isShuffled ? "随机播放：开" : "随机播放：关")
            case .repeatMode:
                store.commandBus.cycleRepeatMode()
                flashToast("循环：\(store.repeatMode.rawValue)")
            case .volumeLimit:
                store.ipodVolumeLimit = store.ipodVolumeLimit.nextOption
                clearLimitAlert()
                flashToast("音量保护：\(store.ipodVolumeLimit.rawValue)")
            }
        case .coverFlow:
            let albums = store.albums
            if !albums.isEmpty {
                let idx = max(0, min(albums.count - 1, coverFlowIndex))
                store.commandBus.playAlbum(albums[idx], triggerSwap: false)
                withAnimation(.easeInOut(duration: 0.18)) { screen = .nowPlaying }
            } else {
                store.commandBus.playPause()
            }
        case .queue:
            if !store.playQueue.isEmpty {
                let idx = max(0, min(store.playQueue.count - 1, queueSelectionIndex))
                store.commandBus.playTrack(store.playQueue[idx], inQueue: store.playQueue)
                withAnimation(.easeInOut(duration: 0.16)) { screen = .nowPlaying }
            }
        case .lyrics:
            withAnimation(.easeInOut(duration: 0.16)) { screen = .nowPlaying }
        }
    }

    private func handleCenterDoublePress() {
        guard screen == .nowPlaying else { return }
        isScrubMode = false
        scrubResetTask?.cancel()
        if store.currentTrack != nil {
            store.commandBus.toggleFavorite()
            flashToast(store.currentTrack?.isFavorite == true ? "♥ 已收藏" : "已取消收藏")
        }
    }

    private func adjustVolumeWithLimit(delta: Float) {
        let res = applyIPodVolumeLimit(currentVolume: store.volume, delta: delta, option: store.ipodVolumeLimit)
        if abs(res.targetVolume - store.volume) > 0.0005 {
            store.commandBus.setVolume(res.targetVolume, commit: true)
        }
        triggerVolumeBar()
        if res.hitLimit, let pct = res.limitPercent {
            triggerLimitAlert(pct)
        } else if delta < 0 {
            clearLimitAlert()
        }
    }

    private func handleWheelRotate(_ step: Int) {
        guard step != 0 else { return }
        switch screen {
        case .nowPlaying:
            if isScrubMode {
                let dur = max(1.0, store.clock.duration)
                let nextTime = max(0, min(dur, store.clock.currentTime + Double(step) * 3.0))
                store.commandBus.seek(to: nextTime)
                armScrubReset()
            } else {
                adjustVolumeWithLimit(delta: Float(step) * 0.03)
            }
        case .splitMenu:
            let count = IPodClassicMenuItem.allCases.count
            menuIndex = max(0, min(count - 1, menuIndex + step))
        case .coverFlow:
            let count = max(1, store.albums.count)
            withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.84)) {
                coverFlowIndex = max(0, min(count - 1, coverFlowIndex + step))
            }
        case .queue:
            let count = max(1, store.playQueue.count)
            queueSelectionIndex = max(0, min(count - 1, queueSelectionIndex + step))
        case .lyrics:
            adjustVolumeWithLimit(delta: Float(step) * 0.03)
        }
    }

    private func enterCoverFlow() {
        store.ensureAlbumsLoadedForRackSkinIfNeeded()
        if let curAlbum = store.currentTrack?.album,
           let idx = store.albums.firstIndex(where: { $0.album == curAlbum }) {
            coverFlowIndex = idx
        } else {
            coverFlowIndex = min(coverFlowIndex, max(0, store.albums.count - 1))
        }
        withAnimation(.easeInOut(duration: 0.18)) {
            screen = .coverFlow
        }
    }

    private func syncQueueSelection() {
        if let curID = store.currentTrack?.id,
           let idx = store.playQueue.firstIndex(where: { $0.id == curID }) {
            queueSelectionIndex = idx
        } else {
            queueSelectionIndex = 0
        }
    }

    private func triggerVolumeBar() {
        showVolumeBar = true
        volumeHideTask?.cancel()
        volumeHideTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) { showVolumeBar = false }
            }
        }
    }

    private func triggerLimitAlert(_ pct: Int) {
        if volumeLimitAlertPercent != pct {
            withAnimation(.easeOut(duration: 0.12)) { volumeLimitAlertPercent = pct }
        }
        limitAlertTask?.cancel()
        limitAlertTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) { volumeLimitAlertPercent = nil }
            }
        }
    }

    private func clearLimitAlert() {
        limitAlertTask?.cancel()
        if volumeLimitAlertPercent != nil {
            withAnimation(.easeOut(duration: 0.14)) { volumeLimitAlertPercent = nil }
        }
    }

    private func armScrubReset() {
        scrubResetTask?.cancel()
        scrubResetTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { isScrubMode = false }
        }
    }

    private func flashToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.12)) { transientToast = text }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) { transientToast = nil }
            }
        }
    }

    // MARK: - 4:3 Classic LCD Screen

    private var screenHeaderTitle: String {
        switch screen {
        case .nowPlaying: return "正在播放"
        case .splitMenu: return "TapeAmp"
        case .coverFlow: return "封面流"
        case .queue: return "播放队列"
        case .lyrics: return "歌词"
        }
    }

    @ViewBuilder
    private func classicLCDScreen(size: CGSize) -> some View {
        let darkUI = !isDay
        ZStack {
            (screen == .coverFlow
                ? Color(hex: "#080A0F")
                : (darkUI ? Color(hex: "#121620") : Color(hex: "#f8fafc")))

            VStack(spacing: 0) {
                IPodOSStatusBar(
                    title: screenHeaderTitle,
                    isPlaying: store.playbackState == .playing,
                    isDark: darkUI || screen == .coverFlow,
                    specTag: store.currentTrack?.specBadge
                )

                Group {
                    switch screen {
                    case .nowPlaying:
                        nowPlayingBody(darkUI: darkUI, size: size)
                    case .splitMenu:
                        splitMenuBody(darkUI: darkUI, size: size)
                    case .coverFlow:
                        coverFlowBody(size: size)
                    case .queue:
                        queueBody(darkUI: darkUI)
                    case .lyrics:
                        IPodClassicSyncedLyricsLeaf(
                            store: store,
                            clock: store.clock,
                            darkUI: darkUI,
                            showVolumeBar: showVolumeBar,
                            isLimitHit: volumeLimitAlertPercent != nil
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let limitPct = volumeLimitAlertPercent {
                VStack {
                    Spacer()
                    IPodVolumeLimitBanner(limitPercent: limitPct, compact: false)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 32)
                }
                .transition(.opacity)
            } else if let toast = transientToast {
                Text(toast)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.76))
                    .cornerRadius(7)
                    .transition(.opacity)
            }
        }
    }

    private func nowPlayingBody(darkUI: Bool, size: CGSize) -> some View {
        let track = store.currentTrack
        let queuePos = store.playQueue.isEmpty ? "0 / 0" : "\(min(store.queueIndex + 1, store.playQueue.count)) / \(store.playQueue.count)"
        let artDim = min(84, size.height * 0.44)

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                IPodReflectiveCoverView(
                    artwork: store.currentArtworkImage,
                    size: artDim,
                    reflectionHeight: 16,
                    tilted3D: true,
                    isDark: darkUI
                )
                .padding(.leading, 4)

                VStack(alignment: .leading, spacing: 3) {
                    Text(track?.title ?? "未在播放")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(darkUI ? .white : Color(hex: "#0f172a"))
                        .lineLimit(2)

                    Text(track?.artist ?? "拖入音频或从曲库选歌")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(darkUI ? Color(hex: "#cbd5e1") : Color(hex: "#334155"))
                        .lineLimit(1)

                    if let album = track?.album, !album.isEmpty {
                        Text(album)
                            .font(.system(size: 9.5))
                            .foregroundColor(darkUI ? Color(hex: "#94a3b8") : Color(hex: "#64748b"))
                            .lineLimit(1)
                    }

                    let inactiveModeColor = darkUI ? Color(hex: "#64748b").opacity(0.60) : Color(hex: "#94a3b8").opacity(0.65)
                    HStack(spacing: 3) {
                        Text(queuePos)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundColor(darkUI ? Color(hex: "#94a3b8") : Color(hex: "#64748b"))

                        if track?.isFavorite == true {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 8.5))
                                .foregroundColor(Color(hex: "#ef4444"))
                        }

                        Spacer(minLength: 2)

                        Button {
                            guard !store.isSkinTransitionInputGuarded else { return }
                            wheelMotion.fireButtonHaptic()
                            store.commandBus.toggleShuffle()
                            flashToast(store.isShuffled ? "随机播放：开" : "随机播放：关")
                        } label: {
                            Image(systemName: "shuffle")
                                .font(.system(size: 9, weight: store.isShuffled ? .bold : .medium))
                                .foregroundColor(store.isShuffled ? accentColor : inactiveModeColor)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(store.isShuffled ? "随机播放：开" : "随机播放：关")

                        Button {
                            guard !store.isSkinTransitionInputGuarded else { return }
                            wheelMotion.fireButtonHaptic()
                            store.commandBus.cycleRepeatMode()
                            flashToast("循环：\(store.repeatMode.rawValue)")
                        } label: {
                            Image(systemName: store.repeatMode == .one ? "repeat.1" : "repeat")
                                .font(.system(size: 9, weight: store.repeatMode != .off ? .bold : .medium))
                                .foregroundColor(store.repeatMode != .off ? accentColor : inactiveModeColor)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("循环：\(store.repeatMode.rawValue)")
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .frame(maxHeight: .infinity)

            IPodClassicProgressOrVolumeLeaf(
                store: store,
                clock: store.clock,
                darkUI: darkUI,
                showVolumeBar: showVolumeBar,
                isScrubMode: isScrubMode,
                isLimitHit: volumeLimitAlertPercent != nil
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private func splitMenuBody(darkUI: Bool, size: CGSize) -> some View {
        let items = IPodClassicMenuItem.allCases
        let selectedItem = IPodClassicMenuItem(rawValue: menuIndex) ?? .nowPlaying

        return HStack(spacing: 0) {
            // Left half: authentic 2007 Aqua list
            VStack(spacing: 0) {
                ForEach(items) { item in
                    let selected = item.rawValue == menuIndex
                    Button {
                        menuIndex = item.rawValue
                        handleCenterPress()
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.title(isShuffled: store.isShuffled, repeatMode: store.repeatMode, queueCount: store.playQueue.count, volumeLimit: store.ipodVolumeLimit))
                                .font(.system(size: 10, weight: selected ? .bold : .medium))
                                .foregroundColor(selected ? .white : (darkUI ? Color(hex: "#e2e8f0") : Color(hex: "#111827")))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if selected {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundColor(.white.opacity(0.92))
                            }
                        }
                        .padding(.horizontal, 7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(
                            Group {
                                if selected {
                                    LinearGradient(
                                        colors: [Color(hex: "#58a8ff"), Color(hex: "#1d72e8"), Color(hex: "#1557b8")],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                } else {
                                    Color.clear
                                }
                            }
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: size.width * 0.52)

            Rectangle()
                .fill(darkUI ? Color.white.opacity(0.10) : Color.black.opacity(0.12))
                .frame(width: 0.75)

            // Right half: iconic Classic live album preview pane
            ZStack {
                LinearGradient(
                    colors: darkUI
                        ? [Color(hex: "#1a2234"), Color(hex: "#0b0f18")]
                        : [Color(hex: "#dbe4f0"), Color(hex: "#eef3f9")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                VStack(spacing: 6) {
                    IPodReflectiveCoverView(
                        artwork: store.currentArtworkImage,
                        size: min(74, size.width * 0.30),
                        reflectionHeight: 14,
                        tilted3D: selectedItem == .coverFlow,
                        isDark: darkUI
                    )
                    Text(selectedItem == .coverFlow
                         ? "\(store.albums.count) 张专辑"
                         : (store.currentTrack?.title ?? "TapeAmp"))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundColor(darkUI ? Color(hex: "#cbd5e1") : Color(hex: "#334155"))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func coverFlowBody(size: CGSize) -> some View {
        let albums = store.albums
        let count = albums.count
        let clampedCenter = count > 0 ? max(0, min(count - 1, coverFlowIndex)) : 0
        let coverDim = min(84, size.height * 0.48)

        return VStack(spacing: 0) {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: "#161b26"), Color(hex: "#05070b")],
                    startPoint: .top,
                    endPoint: .bottom
                )

                if count == 0 {
                    IPodReflectiveCoverView(
                        artwork: store.currentArtworkImage,
                        size: coverDim,
                        reflectionHeight: 16,
                        tilted3D: false,
                        isDark: true
                    )
                } else {
                    let lo = max(0, clampedCenter - 2)
                    let hi = min(count - 1, clampedCenter + 2)
                    ForEach(lo...hi, id: \.self) { idx in
                        let delta = idx - clampedCenter
                        let album = albums[idx]
                        let xOff: CGFloat = delta == 0 ? 0 : CGFloat(delta) * (coverDim * 0.44) + (delta > 0 ? coverDim * 0.34 : -coverDim * 0.34)
                        let angle: Double = delta == 0 ? 0 : (delta > 0 ? -56 : 56)
                        let scale: CGFloat = delta == 0 ? 1.0 : 0.78

                        IPodCoverFlowCard(album: album, size: coverDim)
                            .scaleEffect(scale)
                            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
                            .offset(x: xOff)
                            .zIndex(Double(10 - abs(delta)))
                            .opacity(abs(delta) > 1 ? 0.62 : 1.0)
                            .onTapGesture {
                                if delta == 0 {
                                    store.commandBus.playAlbum(album, triggerSwap: false)
                                    withAnimation(.easeInOut(duration: 0.18)) { screen = .nowPlaying }
                                } else {
                                    withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.84)) {
                                        coverFlowIndex = idx
                                    }
                                }
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // Selected album caption footer
            VStack(spacing: 1) {
                if count > 0 {
                    let cur = albums[clampedCenter]
                    Text(cur.album.isEmpty ? "未知专辑" : cur.album)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("\(cur.albumArtist) · \(clampedCenter + 1)/\(count)")
                        .font(.system(size: 8.5))
                        .foregroundColor(Color(hex: "#94a3b8"))
                        .lineLimit(1)
                } else {
                    Text(store.currentTrack?.album ?? "曲库暂无专辑")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.8))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(Color.black)
        }
    }

    private func queueBody(darkUI: Bool) -> some View {
        let queue = store.playQueue
        return Group {
            if queue.isEmpty {
                VStack(spacing: 4) {
                    Text("播放队列为空")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(darkUI ? .white.opacity(0.7) : .secondary)
                    Text("按 MENU 返回，或按 ⌘L 打开曲库")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }
            } else {
                let windowSize = 7
                let startIdx = max(0, min(max(0, queue.count - windowSize), queueSelectionIndex - windowSize / 2))
                let endIdx = min(queue.count - 1, startIdx + windowSize - 1)
                VStack(spacing: 0) {
                    ForEach(startIdx...endIdx, id: \.self) { idx in
                        let track = queue[idx]
                        let selected = idx == queueSelectionIndex
                        let playing = track.id == store.currentTrack?.id
                        Button {
                            queueSelectionIndex = idx
                            store.commandBus.playTrack(track, inQueue: queue)
                            withAnimation(.easeInOut(duration: 0.16)) { screen = .nowPlaying }
                        } label: {
                            HStack(spacing: 5) {
                                Text("\(idx + 1).")
                                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                    .foregroundColor(selected ? .white.opacity(0.85) : .secondary)
                                    .frame(width: 20, alignment: .trailing)
                                Text(track.title)
                                    .font(.system(size: 9.5, weight: selected || playing ? .bold : .regular))
                                    .foregroundColor(selected ? .white : (darkUI ? Color(hex: "#f1f5f9") : Color(hex: "#0f172a")))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if playing {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.system(size: 8))
                                        .foregroundColor(selected ? .white : accentColor)
                                }
                            }
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(
                                selected
                                    ? LinearGradient(
                                        colors: [Color(hex: "#58a8ff"), Color(hex: "#1d72e8")],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    : LinearGradient(colors: [.clear, .clear], startPoint: .top, endPoint: .bottom)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Calibration Items

    private var calibrationRectItems: [CalibrationRectItem] {
        [
            CalibrationRectItem(
                id: "screenRect",
                label: "LCD 屏幕",
                kind: .screen,
                getRect: { layout.screenRect },
                setRect: { layout.screenRect = $0 }
            ),
            CalibrationRectItem(
                id: "wheelRect",
                label: "Click Wheel",
                kind: .button,
                getRect: { layout.wheelRect },
                setRect: { layout.wheelRect = $0 }
            )
        ]
    }
}

// MARK: - Isolated Clock Leaf Views (Zero Re-Render Impact on Classic Chassis)

private struct IPodClassicProgressOrVolumeLeaf: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let darkUI: Bool
    let showVolumeBar: Bool
    let isScrubMode: Bool
    var isLimitHit: Bool = false

    var body: some View {
        if showVolumeBar {
            let muted = store.commandBus.isMuted
            let vol = Double(muted ? 0 : store.volume)
            let pct = Int((vol * 100.0).rounded())
            HStack(spacing: 5) {
                Image(systemName: isLimitHit ? "ear.trianglebadge.exclamationmark" : (muted ? "speaker.slash.fill" : "speaker.fill"))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(isLimitHit ? Color(hex: "#f59e0b") : (darkUI ? Color(hex: "#94a3b8") : Color(hex: "#475569")))
                IPodCrystalMeterBar(
                    value: vol,
                    showScrubDiamond: false,
                    isDark: darkUI,
                    height: 8,
                    warningTint: isLimitHit,
                    limitMark: store.ipodVolumeLimit.maxVolume.map(Double.init)
                )
                Text("\(pct)%")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(isLimitHit ? Color(hex: "#f59e0b") : (darkUI ? Color(hex: "#7dd3fc") : Color(hex: "#1d72e8")))
                    .frame(minWidth: 26, alignment: .trailing)
            }
            .frame(height: 22)
        } else {
            let dur = max(0, clock.duration)
            let cur = max(0, min(dur, clock.currentTime))
            let rem = max(0, dur - cur)
            VStack(spacing: 3) {
                ProgressControlSlot(clock: clock, commandBus: store.commandBus, toolTip: "拖动或转动转盘调节进度") { state in
                    IPodCrystalMeterBar(
                        value: state.progress,
                        showScrubDiamond: isScrubMode || state.isDragging,
                        isDark: darkUI,
                        height: 7.5
                    )
                }
                HStack {
                    Text(ipodFormatClock(cur))
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(darkUI ? Color(hex: "#cbd5e1") : Color(hex: "#334155"))
                    Spacer()
                    if isScrubMode {
                        Text("转盘拉进度")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(Color(hex: "#1d72e8"))
                        Spacer()
                    }
                    Text("-\(ipodFormatClock(rem))")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(darkUI ? Color(hex: "#cbd5e1") : Color(hex: "#334155"))
                }
            }
            .frame(height: 22)
        }
    }
}

private struct IPodClassicSyncedLyricsLeaf: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let darkUI: Bool
    let showVolumeBar: Bool
    var isLimitHit: Bool = false

    var body: some View {
        let lines = store.parsedLyrics.lines
        let activeIdx = clock.activeLyricIndex ?? 0
        VStack(spacing: 4) {
            if lines.isEmpty {
                Spacer()
                Text("暂无同步歌词")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(darkUI ? Color(hex: "#94a3b8") : Color(hex: "#64748b"))
                Spacer()
            } else {
                let lo = max(0, activeIdx - 2)
                let hi = min(lines.count - 1, activeIdx + 3)
                VStack(spacing: 5) {
                    ForEach(lo...hi, id: \.self) { idx in
                        let isCur = idx == activeIdx
                        Text(lines[idx].text)
                            .font(.system(size: isCur ? 11 : 9.5, weight: isCur ? .bold : .regular))
                            .foregroundColor(
                                isCur
                                    ? (darkUI ? Color(hex: "#38bdf8") : Color(hex: "#1d72e8"))
                                    : (darkUI ? Color(hex: "#94a3b8") : Color(hex: "#64748b"))
                            )
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showVolumeBar {
                IPodCrystalMeterBar(
                    value: Double(store.commandBus.isMuted ? 0 : store.volume),
                    isDark: darkUI,
                    height: 6.5,
                    warningTint: isLimitHit,
                    limitMark: store.ipodVolumeLimit.maxVolume.map(Double.init)
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
        }
    }
}

private struct IPodCoverFlowCard: View {
    let album: AlbumSummary
    let size: CGFloat

    var body: some View {
        VStack(spacing: 1) {
            AsyncArtworkView(
                artworkKey: album.sampleArtworkKey,
                localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                size: size,
                cornerRadius: 1
            )
            .overlay(Rectangle().stroke(Color.white.opacity(0.18), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.65), radius: 5, y: 2)

            AsyncArtworkView(
                artworkKey: album.sampleArtworkKey,
                localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                size: size,
                cornerRadius: 1
            )
            .scaleEffect(x: 1, y: -1)
            .frame(width: size, height: 15, alignment: .top)
            .clipped()
            .opacity(0.24)
            .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
        }
    }
}

// MARK: - Fallback Plate (Shown only if PNG missing)

private struct IPodClassicFallbackPlate: View {
    let isDay: Bool
    let size: CGSize

    var body: some View {
        RoundedRectangle(cornerRadius: size.width * 0.08, style: .continuous)
            .fill(
                LinearGradient(
                    colors: isDay
                        ? [Color(hex: "#e2e5ea"), Color(hex: "#c4c9d2")]
                        : [Color(hex: "#272a30"), Color(hex: "#15171b")],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: size.width * 0.08, style: .continuous)
                    .stroke(Color.white.opacity(isDay ? 0.65 : 0.14), lineWidth: 1.5)
            )
    }
}

// MARK: - Matched Compact Mini Player (`IPodClassicMiniView`)

public struct IPodClassicMiniView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var plateImage: NSImage? = nil
    @StateObject private var wheelMotion = IPodWheelMotionController()
    @State private var showVol: Bool = false
    @State private var limitAlertPct: Int? = nil
    @State private var volTask: Task<Void, Never>?
    @State private var limitTask: Task<Void, Never>?

    private let layout = IPodClassicPlateLayout()

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var isDay: Bool {
        store.ipodClassicFinish.isDay
    }

    private func handleMiniRotate(_ step: Int) {
        guard step != 0 else { return }
        let delta = Float(step) * 0.035
        let res = applyIPodVolumeLimit(currentVolume: store.volume, delta: delta, option: store.ipodVolumeLimit)
        if abs(res.targetVolume - store.volume) > 0.0005 {
            store.commandBus.setVolume(res.targetVolume, commit: true)
        }
        showVol = true
        volTask?.cancel()
        volTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { showVol = false }
        }
        if res.hitLimit, let pct = res.limitPercent {
            if limitAlertPct != pct {
                withAnimation(.easeOut(duration: 0.12)) { limitAlertPct = pct }
            }
            limitTask?.cancel()
            limitTask = Task {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.2)) { limitAlertPct = nil }
                }
            }
        } else if delta < 0 {
            limitTask?.cancel()
            limitAlertPct = nil
        }
    }

    public var body: some View {
        HardwarePlateCanvas(
            plateImage: plateImage,
            fallbackAspectRatio: layout.plateAspectRatio,
            mode: .overlay,
            fallbackPlate: { size in IPodClassicFallbackPlate(isDay: isDay, size: size) },
            dynamicLayer: { plateSize in
                let screenFrame = layout.screenRect.denormalized(in: plateSize)
                miniScreen(size: screenFrame.size)
                    .frame(width: screenFrame.width, height: screenFrame.height)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .overlay(IPodLCDGlassFinishOverlay(cornerRadius: 2))
                    .position(screenFrame.centerPoint)
            },
            overlayLayer: { plateSize in
                let wheelFrame = layout.wheelRect.denormalized(in: plateSize)
                ZStack {
                    IPodChassisScrollCatcher(isEnabled: true) { out in
                        if out.isDiscreteNotch {
                            wheelMotion.applyDiscreteNotch(steps: out.steps)
                        } else if let deg = out.continuousAngleDeltaDeg {
                            wheelMotion.applyTrackpadScroll(angleDeltaDeg: deg, emittedSteps: out.steps)
                        }
                        if out.steps != 0 {
                            handleMiniRotate(out.steps)
                        }
                    }
                    .frame(width: plateSize.width, height: plateSize.height)

                    IPodClickWheelMotionOverlay(
                        motion: wheelMotion,
                        innerRatio: layout.wheelInnerRatio,
                        isDarkWheel: !isDay,
                        accentColor: isDay ? Color(hex: "#1d72e8") : Color(hex: "#38bdf8")
                    )
                    .frame(width: wheelFrame.width, height: wheelFrame.height)
                    .position(wheelFrame.centerPoint)

                    IPodClickWheelSurface(
                        innerRadiusRatio: layout.wheelInnerRatio,
                        degreesPerStep: 14.0,
                        onRotateStep: { handleMiniRotate($0) },
                        onDirectDragUpdate: { angle, delta, steps in
                            wheelMotion.applyDirectDrag(angleRadians: angle, deltaRadians: delta, emittedSteps: steps)
                        },
                        onTopClick: { wheelMotion.fireButtonHaptic(); store.commandBus.toggleMiniPlayer() },
                        onBottomClick: { wheelMotion.fireButtonHaptic(); store.commandBus.playPause() },
                        onLeftClick: { wheelMotion.fireButtonHaptic(); store.commandBus.previousTrack() },
                        onRightClick: { wheelMotion.fireButtonHaptic(); store.commandBus.nextTrack() },
                        onCenterClick: { wheelMotion.fireButtonHaptic(); store.commandBus.playPause() },
                        onCenterDoubleClick: { wheelMotion.fireButtonHaptic(); store.commandBus.toggleFavorite() },
                        onActiveZoneChanged: { wheelMotion.activeZone = $0 }
                    )
                    .frame(width: wheelFrame.width, height: wheelFrame.height)
                    .position(wheelFrame.centerPoint)
                }
                .frame(width: plateSize.width, height: plateSize.height)
            }
        )
        .padding(8)
        .shadow(color: .black.opacity(0.32), radius: 10, y: 5)
        .deckContextMenu(store: store) {
            IPodVolumeLimitContextMenu(store: store) { _ in
                limitTask?.cancel()
                limitAlertPct = nil
            }
        }
        .onAppear { reload() }
        .onChange(of: store.ipodClassicFinish) { _, _ in reload() }
        .onChange(of: store.ipodVolumeLimit) { _, _ in
            limitTask?.cancel()
            limitAlertPct = nil
        }
        .onDisappear {
            volTask?.cancel()
            limitTask?.cancel()
            wheelMotion.cancelAll()
        }
    }

    private func reload() {
        let name = isDay ? IPodClassicPlateLayout.silverPlateAssetName : IPodClassicPlateLayout.blackPlateAssetName
        plateImage = SkinPlateAssetLoader.shared.loadPlate(named: name)?.image
    }

    private func miniScreen(size: CGSize) -> some View {
        let darkUI = !isDay
        return ZStack {
            VStack(spacing: 0) {
                IPodOSStatusBar(title: "正在播放", isPlaying: store.playbackState == .playing, isDark: darkUI, compact: true)
                HStack(spacing: 7) {
                    IPodReflectiveCoverView(artwork: store.currentArtworkImage, size: min(56, size.height * 0.48), reflectionHeight: 8, tilted3D: true, isDark: darkUI)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.currentTrack?.title ?? "TapeAmp")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(darkUI ? .white : Color(hex: "#0f172a"))
                            .lineLimit(2)
                        Text(store.currentTrack?.artist ?? "未在播放")
                            .font(.system(size: 8.5))
                            .foregroundColor(darkUI ? Color(hex: "#94a3b8") : Color(hex: "#475569"))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity)

                IPodClassicProgressOrVolumeLeaf(
                    store: store,
                    clock: store.clock,
                    darkUI: darkUI,
                    showVolumeBar: showVol,
                    isScrubMode: false,
                    isLimitHit: limitAlertPct != nil
                )
                .padding(.horizontal, 6)
                .padding(.bottom, 5)
            }
            .background(darkUI ? Color(hex: "#121620") : Color(hex: "#f8fafc"))

            if let pct = limitAlertPct {
                VStack {
                    Spacer()
                    IPodVolumeLimitBanner(limitPercent: pct, compact: true)
                        .padding(.horizontal, 5)
                        .padding(.bottom, 26)
                }
                .transition(.opacity)
            }
        }
    }
}
