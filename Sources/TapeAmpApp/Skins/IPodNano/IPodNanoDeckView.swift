import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Hardware Skin: iPod Nano (4/5th Gen Electric Lake Blue)
// - Slender anodized lake-blue aluminum chassis + tall vertical full-color TFT
// - Signature Portrait Modes navigated via real polar Click Wheel:
//     1) Cover + Synced Multi-Line Scrolling Lyrics Stage (default)
//     2) Cover + Live 12-Band Liquid-Blue Spectrum (strict 0 Hz idle guard)
//     3) Classic Portrait Nano Menu
//     4) Scrollable Play Queue
// - Strict 0 Hz idle guard & zero in-skin family switchers
// ============================================================================

private enum IPodNanoScreen: Equatable {
    case stageLyrics
    case spectrum
    case menu
    case queue
}

private enum IPodNanoMenuItem: Int, CaseIterable, Identifiable {
    case stageLyrics = 0
    case spectrum
    case queue
    case library
    case equalizer
    case favorite
    case shuffle
    case repeatMode
    case volumeLimit

    var id: Int { rawValue }

    func label(isFavorite: Bool, isShuffled: Bool, repeatMode: RepeatMode, queueCount: Int, volumeLimit: IPodVolumeLimitOption) -> String {
        switch self {
        case .stageLyrics: return "封面与歌词"
        case .spectrum: return "实时频谱"
        case .queue: return "队列 (\(queueCount))"
        case .library: return "展开曲库"
        case .equalizer: return "均衡器"
        case .favorite: return isFavorite ? "取消红心" : "红心收藏"
        case .shuffle: return isShuffled ? "随机：开" : "随机：关"
        case .repeatMode: return "循环：\(repeatMode.rawValue)"
        case .volumeLimit: return "音量上限：\(volumeLimit.shortStatusLabel)"
        }
    }
}

public struct IPodNanoDeckView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = IPodNanoPlateLayout()
    @StateObject private var calibration = PlateCalibrationController(
        plateAssetName: IPodNanoPlateLayout.plateAssetName,
        defaultSelectedID: "screenRect"
    )

    @State private var screen: IPodNanoScreen = .stageLyrics
    @State private var menuIndex: Int = 0
    @State private var queueSelectionIndex: Int = 0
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

    public var body: some View {
        let rects = calibrationRectItems

        HardwarePlateCanvas(
            plateImage: calibration.plateImage,
            fallbackAspectRatio: layout.plateAspectRatio,
            mode: .overlay,
            calibration: calibration,
            calibrationRects: rects,
            calibrationPoints: [],
            fallbackPlate: { size in IPodNanoFallbackPlate(size: size) },
            dynamicLayer: { plateSize in
                let screenFrame = layout.screenRect.denormalized(in: plateSize)
                nanoPortraitLCD(size: screenFrame.size)
                    .frame(width: screenFrame.width, height: screenFrame.height)
                    .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                    .overlay(IPodLCDGlassFinishOverlay(cornerRadius: 2.5))
                    .position(screenFrame.centerPoint)
            },
            overlayLayer: { plateSize in
                let wheelFrame = layout.wheelRect.denormalized(in: plateSize)
                ZStack {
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
                        isDarkWheel: false,
                        accentColor: Color(hex: "#0284c7")
                    )
                    .frame(width: wheelFrame.width, height: wheelFrame.height)
                    .position(wheelFrame.centerPoint)

                    if !calibration.isActive {
                        IPodClickWheelSurface(
                            innerRadiusRatio: layout.wheelInnerRatio,
                            degreesPerStep: 15.0,
                            onRotateStep: { handleWheelRotate($0) },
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
        .shadow(color: .black.opacity(0.32), radius: 14, x: 0, y: 7)
        .shadow(color: .black.opacity(0.16), radius: 3.5, x: 0, y: 2)
        .deckContextMenu(store: store) {
            Button("封面与歌词视图") {
                withAnimation(.easeInOut(duration: 0.16)) { screen = .stageLyrics }
            }
            Button("实时频谱视图") {
                withAnimation(.easeInOut(duration: 0.16)) { screen = .spectrum }
            }
            Button("纵向主菜单") {
                withAnimation(.easeInOut(duration: 0.16)) { screen = .menu }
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
            accentColor: Color(hex: "#0ea5e9"),
            rectItems: rects,
            pointItems: [],
            exportLabel: "iPod Nano Lake Blue",
            onReset: { layout = IPodNanoPlateLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .onAppear {
            calibration.reloadPlate(force: false)
            syncQueueSelection()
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

    // MARK: - Wheel Actions

    private func handleMenuPress() {
        isScrubMode = false
        clearLimitAlert()
        withAnimation(.easeInOut(duration: 0.16)) {
            switch screen {
            case .stageLyrics: screen = .menu
            case .spectrum: screen = .stageLyrics
            case .menu: screen = .stageLyrics
            case .queue: screen = .menu
            }
        }
    }

    private func handleCenterPress() {
        switch screen {
        case .stageLyrics, .spectrum:
            isScrubMode.toggle()
            showVolumeBar = false
            clearLimitAlert()
            if isScrubMode {
                armScrubReset()
            } else {
                scrubResetTask?.cancel()
            }
        case .menu:
            guard let item = IPodNanoMenuItem(rawValue: menuIndex) else { return }
            switch item {
            case .stageLyrics:
                withAnimation(.easeInOut(duration: 0.16)) { screen = .stageLyrics }
            case .spectrum:
                withAnimation(.easeInOut(duration: 0.16)) { screen = .spectrum }
            case .queue:
                syncQueueSelection()
                withAnimation(.easeInOut(duration: 0.16)) { screen = .queue }
            case .library:
                store.commandBus.toggleLibrary()
            case .equalizer:
                store.commandBus.openEQ()
            case .favorite:
                store.commandBus.toggleFavorite()
                flashToast(store.currentTrack?.isFavorite == true ? "♥ 已收藏" : "已取消收藏")
            case .shuffle:
                store.commandBus.toggleShuffle()
                flashToast(store.isShuffled ? "随机：开" : "随机：关")
            case .repeatMode:
                store.commandBus.cycleRepeatMode()
                flashToast("循环：\(store.repeatMode.rawValue)")
            case .volumeLimit:
                store.ipodVolumeLimit = store.ipodVolumeLimit.nextOption
                clearLimitAlert()
                flashToast("音量保护：\(store.ipodVolumeLimit.rawValue)")
            }
        case .queue:
            if !store.playQueue.isEmpty {
                let idx = max(0, min(store.playQueue.count - 1, queueSelectionIndex))
                store.commandBus.playTrack(store.playQueue[idx], inQueue: store.playQueue)
                withAnimation(.easeInOut(duration: 0.16)) { screen = .stageLyrics }
            }
        }
    }

    private func handleCenterDoublePress() {
        guard screen == .stageLyrics || screen == .spectrum else { return }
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
        case .stageLyrics, .spectrum:
            if isScrubMode {
                let dur = max(1.0, store.clock.duration)
                let target = max(0, min(dur, store.clock.currentTime + Double(step) * 3.0))
                store.commandBus.seek(to: target)
                armScrubReset()
            } else {
                adjustVolumeWithLimit(delta: Float(step) * 0.03)
            }
        case .menu:
            menuIndex = max(0, min(IPodNanoMenuItem.allCases.count - 1, menuIndex + step))
        case .queue:
            queueSelectionIndex = max(0, min(max(0, store.playQueue.count - 1), queueSelectionIndex + step))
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

    // MARK: - Tall Portrait LCD Screen

    private var headerTitle: String {
        switch screen {
        case .stageLyrics: return "正在播放"
        case .spectrum: return "频谱"
        case .menu: return "Nano"
        case .queue: return "队列"
        }
    }

    @ViewBuilder
    private func nanoPortraitLCD(size: CGSize) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "#0d1726"), Color(hex: "#070c14")],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                IPodOSStatusBar(
                    title: headerTitle,
                    isPlaying: store.playbackState == .playing,
                    isDark: true,
                    specTag: nil,
                    compact: true
                )

                Group {
                    switch screen {
                    case .stageLyrics:
                        stageLyricsView(size: size)
                    case .spectrum:
                        spectrumView(size: size)
                    case .menu:
                        portraitMenuView()
                    case .queue:
                        portraitQueueView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let limitPct = volumeLimitAlertPercent {
                VStack {
                    Spacer()
                    IPodVolumeLimitBanner(limitPercent: limitPct, compact: true)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 25)
                }
                .transition(.opacity)
            } else if let toast = transientToast {
                Text(toast)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.78))
                    .cornerRadius(6)
                    .transition(.opacity)
            }
        }
    }

    private var nanoPlaybackModeButtons: some View {
        let activeColor = Color(hex: "#38bdf8")
        let inactiveColor = Color(hex: "#64748b").opacity(0.65)
        return HStack(spacing: 3) {
            Button {
                guard !store.isSkinTransitionInputGuarded else { return }
                wheelMotion.fireButtonHaptic()
                store.commandBus.toggleShuffle()
                flashToast(store.isShuffled ? "随机：开" : "随机：关")
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 8.5, weight: store.isShuffled ? .bold : .medium))
                    .foregroundColor(store.isShuffled ? activeColor : inactiveColor)
                    .frame(width: 16, height: 16)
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
                    .font(.system(size: 8.5, weight: store.repeatMode != .off ? .bold : .medium))
                    .foregroundColor(store.repeatMode != .off ? activeColor : inactiveColor)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("循环：\(store.repeatMode.rawValue)")
        }
    }

    private func stageLyricsView(size: CGSize) -> some View {
        let artSize = min(size.width - 18, size.height * 0.41)
        let track = store.currentTrack
        let queuePos = store.playQueue.isEmpty ? "0 / 0" : "\(min(store.queueIndex + 1, store.playQueue.count)) / \(store.playQueue.count)"

        return VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                IPodReflectiveCoverView(
                    artwork: store.currentArtworkImage,
                    size: artSize,
                    reflectionHeight: 8,
                    tilted3D: false,
                    isDark: true
                )

                if track?.isFavorite == true {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 8.5))
                        .foregroundColor(Color(hex: "#f43f5e"))
                        .padding(3)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Circle())
                        .padding(3)
                }
            }
            .padding(.top, 5)

            VStack(spacing: 1) {
                Text(track?.title ?? "未在播放")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(track?.artist ?? "拖入音频或选歌")
                    .font(.system(size: 8.5))
                    .foregroundColor(Color(hex: "#93c5fd"))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)

            HStack(spacing: 4) {
                Text(queuePos)
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(Color(hex: "#64748b"))
                    .lineLimit(1)
                Spacer(minLength: 2)
                nanoPlaybackModeButtons
            }
            .padding(.horizontal, 7)

            // Synced multi-line rolling lyrics viewport (isolated clock leaf)
            IPodNanoLyricsAndBarLeaf(
                store: store,
                clock: store.clock,
                showVolumeBar: showVolumeBar,
                isScrubMode: isScrubMode,
                isLimitHit: volumeLimitAlertPercent != nil
            )
            .padding(.horizontal, 7)
            .padding(.bottom, 6)
        }
    }

    private func spectrumView(size: CGSize) -> some View {
        let artSize = min(size.width - 34, size.height * 0.34)
        let track = store.currentTrack

        return VStack(spacing: 6) {
            IPodReflectiveCoverView(
                artwork: store.currentArtworkImage,
                size: artSize,
                reflectionHeight: 6,
                tilted3D: false,
                isDark: true
            )
            .padding(.top, 8)

            VStack(spacing: 1.5) {
                Text(track?.title ?? "未在播放")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(track?.specBadge ?? "PCM")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#38bdf8"))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    nanoPlaybackModeButtons
                }
            }
            .padding(.horizontal, 7)

            Spacer(minLength: 2)

            IPodLiveMicroSpectrumView(store: store, accent: Color(hex: "#38bdf8"), height: 48)
                .padding(.horizontal, 10)

            IPodNanoCompactFooterBar(
                store: store,
                clock: store.clock,
                showVolumeBar: showVolumeBar,
                isScrubMode: isScrubMode,
                isLimitHit: volumeLimitAlertPercent != nil
            )
            .padding(.horizontal, 7)
            .padding(.bottom, 6)
        }
    }

    private func portraitMenuView() -> some View {
        let items = IPodNanoMenuItem.allCases
        return VStack(spacing: 0) {
            ForEach(items) { item in
                let selected = item.rawValue == menuIndex
                Button {
                    menuIndex = item.rawValue
                    handleCenterPress()
                } label: {
                    HStack(spacing: 4) {
                        Text(item.label(
                            isFavorite: store.currentTrack?.isFavorite == true,
                            isShuffled: store.isShuffled,
                            repeatMode: store.repeatMode,
                            queueCount: store.playQueue.count,
                            volumeLimit: store.ipodVolumeLimit
                        ))
                        .font(.system(size: 10, weight: selected ? .bold : .medium))
                        .foregroundColor(selected ? .white : Color(hex: "#e2e8f0"))
                        .lineLimit(1)
                        Spacer(minLength: 2)
                        if selected {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        selected
                            ? LinearGradient(
                                colors: [Color(hex: "#38bdf8"), Color(hex: "#0284c7")],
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

    private func portraitQueueView() -> some View {
        let queue = store.playQueue
        return Group {
            if queue.isEmpty {
                Text("队列为空")
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: "#94a3b8"))
            } else {
                let windowSize = 9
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
                            withAnimation(.easeInOut(duration: 0.16)) { screen = .stageLyrics }
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 8, design: .monospaced))
                                    .foregroundColor(selected ? .white.opacity(0.85) : Color(hex: "#64748b"))
                                    .frame(width: 16, alignment: .trailing)
                                Text(track.title)
                                    .font(.system(size: 9.5, weight: selected || playing ? .bold : .regular))
                                    .foregroundColor(selected ? .white : Color(hex: "#e2e8f0"))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if playing {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.system(size: 7.5))
                                        .foregroundColor(selected ? .white : Color(hex: "#38bdf8"))
                                }
                            }
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(
                                selected
                                    ? LinearGradient(
                                        colors: [Color(hex: "#38bdf8"), Color(hex: "#0284c7")],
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

    private var calibrationRectItems: [CalibrationRectItem] {
        [
            CalibrationRectItem(
                id: "screenRect",
                label: "竖屏 LCD",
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

// MARK: - Isolated Clock Leaf Views for Nano

private struct IPodNanoLyricsAndBarLeaf: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let showVolumeBar: Bool
    let isScrubMode: Bool
    var isLimitHit: Bool = false

    var body: some View {
        let lines = store.parsedLyrics.lines
        let activeIdx = clock.activeLyricIndex ?? 0

        VStack(spacing: 4) {
            VStack(spacing: 2.5) {
                if lines.isEmpty {
                    Text(store.currentTrack?.album ?? "纯音乐 / 暂无歌词")
                        .font(.system(size: 8.5))
                        .foregroundColor(Color(hex: "#64748b"))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                } else {
                    if activeIdx > 0 {
                        Text(lines[activeIdx - 1].text)
                            .font(.system(size: 8))
                            .foregroundColor(Color(hex: "#64748b"))
                            .lineLimit(1)
                    }
                    Text(lines[min(activeIdx, lines.count - 1)].text)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(Color(hex: "#7dd3fc"))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    if activeIdx + 1 < lines.count {
                        Text(lines[activeIdx + 1].text)
                            .font(.system(size: 8))
                            .foregroundColor(Color(hex: "#64748b"))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            IPodNanoCompactFooterBar(
                store: store,
                clock: clock,
                showVolumeBar: showVolumeBar,
                isScrubMode: isScrubMode,
                isLimitHit: isLimitHit
            )
        }
    }
}

private struct IPodNanoCompactFooterBar: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let showVolumeBar: Bool
    let isScrubMode: Bool
    var isLimitHit: Bool = false

    var body: some View {
        if showVolumeBar {
            let muted = store.commandBus.isMuted
            let vol = Double(muted ? 0 : store.volume)
            let pct = Int((vol * 100.0).rounded())
            HStack(spacing: 4) {
                Image(systemName: isLimitHit ? "ear.trianglebadge.exclamationmark" : (muted ? "speaker.slash.fill" : "speaker.fill"))
                    .font(.system(size: 7.5))
                    .foregroundColor(isLimitHit ? Color(hex: "#f59e0b") : Color(hex: "#94a3b8"))
                IPodCrystalMeterBar(
                    value: vol,
                    isDark: true,
                    height: 6,
                    warningTint: isLimitHit,
                    limitMark: store.ipodVolumeLimit.maxVolume.map(Double.init)
                )
                Text("\(pct)%")
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(isLimitHit ? Color(hex: "#f59e0b") : Color(hex: "#7dd3fc"))
            }
            .frame(height: 17)
        } else {
            let dur = max(0, clock.duration)
            let cur = max(0, min(dur, clock.currentTime))
            let rem = max(0, dur - cur)
            VStack(spacing: 2) {
                ProgressControlSlot(clock: clock, commandBus: store.commandBus, toolTip: "拖动或转动转盘调节进度") { state in
                    IPodCrystalMeterBar(value: state.progress, showScrubDiamond: isScrubMode || state.isDragging, isDark: true, height: 5.5)
                }
                HStack {
                    Text(ipodFormatClock(cur))
                        .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#94a3b8"))
                    Spacer()
                    Text("-\(ipodFormatClock(rem))")
                        .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#94a3b8"))
                }
            }
            .frame(height: 17)
        }
    }
}

private struct IPodNanoFallbackPlate: View {
    let size: CGSize
    var body: some View {
        RoundedRectangle(cornerRadius: size.width * 0.06, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(hex: "#38bdf8"), Color(hex: "#0284c7"), Color(hex: "#0369a1")],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
    }
}

// MARK: - Matched Slender Mini Player (`IPodNanoMiniView`)

public struct IPodNanoMiniView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var plateImage: NSImage? = nil
    @StateObject private var wheelMotion = IPodWheelMotionController()
    @State private var showVol: Bool = false
    @State private var limitAlertPct: Int? = nil
    @State private var volTask: Task<Void, Never>?
    @State private var limitTask: Task<Void, Never>?

    private let layout = IPodNanoPlateLayout()

    public init(store: TapeAmpStore) {
        self.store = store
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
            fallbackPlate: { size in IPodNanoFallbackPlate(size: size) },
            dynamicLayer: { plateSize in
                let screenFrame = layout.screenRect.denormalized(in: plateSize)
                ZStack {
                    VStack(spacing: 3) {
                        IPodOSStatusBar(title: "正在播放", isPlaying: store.playbackState == .playing, isDark: true, compact: true)
                        IPodReflectiveCoverView(
                            artwork: store.currentArtworkImage,
                            size: min(screenFrame.width - 14, screenFrame.height * 0.45),
                            reflectionHeight: 6,
                            isDark: true
                        )
                        .padding(.top, 3)
                        Text(store.currentTrack?.title ?? "TapeAmp")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                        Spacer(minLength: 1)
                        IPodNanoCompactFooterBar(store: store, clock: store.clock, showVolumeBar: showVol, isScrubMode: false, isLimitHit: limitAlertPct != nil)
                            .padding(.horizontal, 5)
                            .padding(.bottom, 4)
                    }
                    .background(Color(hex: "#0a121e"))

                    if let pct = limitAlertPct {
                        VStack {
                            Spacer()
                            IPodVolumeLimitBanner(limitPercent: pct, compact: true)
                                .padding(.horizontal, 4)
                                .padding(.bottom, 22)
                        }
                        .transition(.opacity)
                    }
                }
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
                        isDarkWheel: false,
                        accentColor: Color(hex: "#0284c7")
                    )
                    .frame(width: wheelFrame.width, height: wheelFrame.height)
                    .position(wheelFrame.centerPoint)

                    IPodClickWheelSurface(
                        innerRadiusRatio: layout.wheelInnerRatio,
                        degreesPerStep: 15.0,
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
        .onAppear {
            plateImage = SkinPlateAssetLoader.shared.loadPlate(named: IPodNanoPlateLayout.plateAssetName)?.image
        }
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
}
