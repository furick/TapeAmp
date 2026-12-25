import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Hardware Skin: iPod Shuffle (4th Gen Anodized Silver)
// - Pure screenless anodized aluminum square jewel floating on desktop
// - Authentic 5-way physical metallic click pad (`+` / `-` 1:1 hardware volume,
//   `⏮` / `⏭`, black center `⏯` + double-click favorite; strictly click-only, zero scroll wheel!)
// - Physical top-left VoiceOver button (toggles Option 2A Companion Console)
// - Physical top-right 3-position mode switch (Shuffle / Sequential / Repeat 1)
// - Microscopic pinhole green/amber status LED (strictly 0 Hz at rest!)
// - Restrained hover-only micro HUD pill (completely invisible at rest)
// ============================================================================

private enum ShuffleLEDFlash: Equatable {
    case none
    case amber
    case green
}

public struct IPodShuffleDeckView: View {
    @ObservedObject var store: TapeAmpStore

    @State private var layout = IPodShufflePlateLayout()
    @StateObject private var calibration = PlateCalibrationController(
        plateAssetName: IPodShufflePlateLayout.plateAssetName,
        defaultSelectedID: "padRect"
    )

    @State private var activePadZone: IPodWheelZone = .none
    @State private var isHovered: Bool = false
    @State private var ledFlash: ShuffleLEDFlash = .none
    @State private var statusPillText: String? = nil
    @State private var isPillWarning: Bool = false

    @State private var flashTask: Task<Void, Never>?
    @State private var pillTask: Task<Void, Never>?

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var switchPositionIndex: Int {
        if store.isShuffled { return 0 }
        if store.repeatMode == .one { return 2 }
        return 1
    }

    private var modeLabel: String {
        if store.isShuffled { return "随机播放" }
        if store.repeatMode == .one { return "单曲循环" }
        return "顺序播放"
    }

    public var body: some View {
        let rects = calibrationRectItems
        let points = calibrationPointItems

        HardwarePlateCanvas(
            plateImage: calibration.plateImage,
            fallbackAspectRatio: layout.plateAspectRatio,
            mode: .overlay,
            calibration: calibration,
            calibrationRects: rects,
            calibrationPoints: points,
            fallbackPlate: { size in IPodShuffleFallbackPlate(size: size) },
            dynamicLayer: { plateSize in
                // Pure screenless hardware: only the pinhole LED & subtle 3-position switch nub indicator
                ZStack {
                    pinholeStatusLED(in: plateSize)
                    modeSwitchPositionIndicator(in: plateSize)
                }
                .frame(width: plateSize.width, height: plateSize.height)
            },
            overlayLayer: { plateSize in
                let padFrame = layout.padRect.denormalized(in: plateSize)
                ZStack {
                    IPodWheelTactileFeedbackOverlay(
                        activeZone: activePadZone,
                        innerRatio: layout.padInnerRatio,
                        isDarkWheel: activePadZone == .center
                    )
                    .frame(width: padFrame.width, height: padFrame.height)
                    .position(padFrame.centerPoint)

                    if !calibration.isActive {
                        // Concentric 5-way metallic physical click pad (+ / - / prev / next / center play)
                        IPodShufflePadSurface(
                            innerRadiusRatio: layout.padInnerRatio,
                            onVolumeStep: { delta in
                                fireButtonHaptic()
                                let res = applyIPodVolumeLimit(currentVolume: store.volume, delta: delta, option: store.ipodVolumeLimit)
                                if abs(res.targetVolume - store.volume) > 0.0005 {
                                    store.commandBus.setVolume(res.targetVolume, commit: true)
                                }
                                let pct = Int((Double(max(0, min(1, res.targetVolume))) * 100.0).rounded())
                                if res.hitLimit, let limitPct = res.limitPercent {
                                    triggerFlash(.amber)
                                    showPill("音量保护上限 \(limitPct)%", warning: true)
                                } else {
                                    triggerFlash(pct >= 100 || pct <= 0 ? .amber : .green)
                                    showPill("音量 \(pct)%")
                                }
                            },
                            onPrevious: {
                                fireButtonHaptic()
                                store.commandBus.previousTrack()
                                triggerFlash(.green)
                                showPill(store.currentTrack?.title ?? "上一曲")
                            },
                            onNext: {
                                fireButtonHaptic()
                                store.commandBus.nextTrack()
                                triggerFlash(.green)
                                showPill(store.currentTrack?.title ?? "下一曲")
                            },
                            onPlayPause: {
                                fireButtonHaptic()
                                store.commandBus.playPause()
                                triggerFlash(store.playbackState == .playing ? .green : .amber)
                            },
                            onCenterDoubleClick: {
                                fireButtonHaptic()
                                if store.currentTrack != nil {
                                    store.commandBus.toggleFavorite()
                                    triggerFlash(.amber)
                                    showPill(store.currentTrack?.isFavorite == true ? "♥ 已收藏" : "已取消收藏")
                                }
                            },
                            onActiveZoneChanged: { activePadZone = $0 }
                        )
                        .frame(width: padFrame.width, height: padFrame.height)
                        .position(padFrame.centerPoint)

                        // Top-left physical VoiceOver button -> toggles Companion Console / Library
                        NormalizedHotspotButton(
                            normalizedRect: layout.voiceOverRect,
                            plateSize: plateSize,
                            tooltip: store.isHardwarePeripheralHidden ? "展开右侧伴随台" : "展开/收起曲库",
                            shape: .roundedRect(4)
                        ) {
                            if store.isHardwarePeripheralHidden {
                                store.commandBus.showCompanion()
                                showPill("已展开伴随台")
                            } else {
                                store.commandBus.toggleLibrary()
                            }
                            triggerFlash(.green)
                        }

                        // Top-right 3-position sliding mode switch -> Shuffle / Order / Repeat One
                        NormalizedHotspotButton(
                            normalizedRect: layout.modeSwitchRect,
                            plateSize: plateSize,
                            tooltip: "切换播放模式（当前：\(modeLabel)）",
                            shape: .roundedRect(4)
                        ) {
                            cycleShuffleHardwareSwitch()
                        }
                    }

                    // Restrained hover-only or action-triggered micro status pill (100% invisible at rest!)
                    if let pill = activeHoverOrTransientPill {
                        VStack {
                            Spacer()
                            HStack(spacing: 4) {
                                if isPillWarning && statusPillText != nil {
                                    Image(systemName: "ear.trianglebadge.exclamationmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundColor(Color(hex: "#f59e0b"))
                                } else {
                                    Circle()
                                        .fill(store.playbackState == .playing ? Color(hex: "#22c55e") : Color(hex: "#f59e0b"))
                                        .frame(width: 5, height: 5)
                                }
                                Text(pill)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(isPillWarning && statusPillText != nil ? 0.86 : 0.76))
                            .overlay(
                                Capsule().stroke(
                                    (isPillWarning && statusPillText != nil)
                                        ? Color(hex: "#f59e0b").opacity(0.8)
                                        : Color.white.opacity(0.16),
                                    lineWidth: (isPillWarning && statusPillText != nil) ? 0.9 : 0.6
                                )
                            )
                            .clipShape(Capsule())
                            .padding(.bottom, 6)
                        }
                        .frame(width: plateSize.width, height: plateSize.height)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .frame(width: plateSize.width, height: plateSize.height)
            }
        )
        .shadow(color: .black.opacity(0.24), radius: 13, x: 0, y: 6)
        .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1.5)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        .deckContextMenu(store: store) {
            Button("拨片模式：\(modeLabel)（点此切换）") {
                cycleShuffleHardwareSwitch()
            }
            IPodVolumeLimitContextMenu(store: store) { opt in
                showPill("音量保护：\(opt.rawValue)")
            }
            Divider()
            PlateCalibrationMenuItems(controller: calibration, store: store)
        }
        .plateCalibrationSupport(
            controller: calibration,
            store: store,
            accentColor: Color(hex: "#16a34a"),
            rectItems: rects,
            pointItems: points,
            exportLabel: "iPod Shuffle Silver",
            onReset: { layout = IPodShufflePlateLayout() },
            exportSwiftCode: { layout.exportSwiftCode() }
        )
        .onAppear {
            calibration.reloadPlate(force: false)
        }
        .onDisappear {
            flashTask?.cancel()
            pillTask?.cancel()
        }
    }

    private func fireButtonHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    // MARK: - Top Hardware Details & Feedback

    private var activeHoverOrTransientPill: String? {
        if let statusPillText {
            return statusPillText
        }
        guard isHovered, !calibration.isActive else { return nil }
        if let track = store.currentTrack {
            let fav = track.isFavorite ? " ♥" : ""
            return "\(track.title)\(fav) · \(modeLabel)"
        }
        return "未在播放 · \(modeLabel)"
    }

    @ViewBuilder
    private func pinholeStatusLED(in plateSize: CGSize) -> some View {
        let pt = CGPoint(x: layout.ledPoint.x * plateSize.width, y: layout.ledPoint.y * plateSize.height)
        let color: Color = {
            switch ledFlash {
            case .amber: return Color(hex: "#f59e0b")
            case .green: return Color(hex: "#4ade80")
            case .none:
                return store.playbackState == .playing ? Color(hex: "#22c55e") : Color(hex: "#d97706").opacity(0.55)
            }
        }()
        let glowRadius: CGFloat = (ledFlash != .none || store.playbackState == .playing) ? 4.5 : 1.5

        Circle()
            .fill(color)
            .frame(width: 4.2, height: 4.2)
            .shadow(color: color.opacity(0.92), radius: glowRadius)
            .position(pt)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func modeSwitchPositionIndicator(in plateSize: CGSize) -> some View {
        // Ultra-subtle machined micro-dot along the top-right switch slot reflecting 3 positions
        let sw = layout.modeSwitchRect.denormalized(in: plateSize)
        let frac: CGFloat = switchPositionIndex == 0 ? 0.22 : (switchPositionIndex == 1 ? 0.50 : 0.78)
        let dotColor: Color = switchPositionIndex == 0 ? Color(hex: "#22c55e") : (switchPositionIndex == 2 ? Color(hex: "#0284c7") : Color(hex: "#64748b"))

        Circle()
            .fill(dotColor)
            .frame(width: 3.5, height: 3.5)
            .shadow(color: dotColor.opacity(0.65), radius: 2)
            .position(x: sw.minX + sw.width * frac, y: sw.minY + 3.5)
            .allowsHitTesting(false)
    }

    private func cycleShuffleHardwareSwitch() {
        // 3-position hardware slider cycle: Shuffle -> Sequential -> Repeat One
        if store.isShuffled {
            store.isShuffled = false
            store.repeatMode = .all
        } else if store.repeatMode != .one {
            store.isShuffled = false
            store.repeatMode = .one
        } else {
            store.repeatMode = .all
            store.isShuffled = true
        }
        triggerFlash(.amber)
        showPill("拨片：\(modeLabel)")
    }

    private func triggerFlash(_ kind: ShuffleLEDFlash) {
        ledFlash = kind
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { ledFlash = .none }
        }
    }

    private func showPill(_ text: String, warning: Bool = false) {
        withAnimation(.easeOut(duration: 0.12)) {
            isPillWarning = warning
            statusPillText = text
        }
        pillTask?.cancel()
        pillTask = Task {
            try? await Task.sleep(nanoseconds: warning ? 2_000_000_000 : 1_700_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) {
                    statusPillText = nil
                    isPillWarning = false
                }
            }
        }
    }

    private var calibrationRectItems: [CalibrationRectItem] {
        [
            CalibrationRectItem(
                id: "padRect",
                label: "同心圆按键",
                kind: .button,
                getRect: { layout.padRect },
                setRect: { layout.padRect = $0 }
            ),
            CalibrationRectItem(
                id: "voiceOverRect",
                label: "VoiceOver 键",
                kind: .button,
                getRect: { layout.voiceOverRect },
                setRect: { layout.voiceOverRect = $0 }
            ),
            CalibrationRectItem(
                id: "modeSwitchRect",
                label: "顶部三态拨片",
                kind: .button,
                getRect: { layout.modeSwitchRect },
                setRect: { layout.modeSwitchRect = $0 }
            )
        ]
    }

    private var calibrationPointItems: [CalibrationPointItem] {
        [
            CalibrationPointItem(
                id: "ledPoint",
                label: "状态微孔 LED",
                getPoint: { layout.ledPoint },
                setPoint: { layout.ledPoint = $0 }
            )
        ]
    }
}

private struct IPodShuffleFallbackPlate: View {
    let size: CGSize
    var body: some View {
        RoundedRectangle(cornerRadius: size.width * 0.05, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(hex: "#e5e7eb"), Color(hex: "#cbd5e1")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }
}

// MARK: - Matched Palm-Jewel Mini Player (`IPodShuffleMiniView`)

public struct IPodShuffleMiniView: View {
    @ObservedObject var store: TapeAmpStore
    @State private var plateImage: NSImage? = nil
    @State private var activePadZone: IPodWheelZone = .none
    @State private var isHovered: Bool = false
    @State private var limitPill: String? = nil
    @State private var pillTask: Task<Void, Never>?

    private let layout = IPodShufflePlateLayout()

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private func fireButtonHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    private func flashLimitPill(_ text: String) {
        withAnimation(.easeOut(duration: 0.12)) { limitPill = text }
        pillTask?.cancel()
        pillTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) { limitPill = nil }
            }
        }
    }

    public var body: some View {
        HardwarePlateCanvas(
            plateImage: plateImage,
            fallbackAspectRatio: layout.plateAspectRatio,
            mode: .overlay,
            fallbackPlate: { size in IPodShuffleFallbackPlate(size: size) },
            dynamicLayer: { plateSize in
                let pt = CGPoint(x: layout.ledPoint.x * plateSize.width, y: layout.ledPoint.y * plateSize.height)
                let color = limitPill != nil
                    ? Color(hex: "#f59e0b")
                    : (store.playbackState == .playing ? Color(hex: "#22c55e") : Color(hex: "#d97706").opacity(0.6))
                Circle()
                    .fill(color)
                    .frame(width: 3.6, height: 3.6)
                    .shadow(color: color.opacity(0.85), radius: 3)
                    .position(pt)
                    .allowsHitTesting(false)
            },
            overlayLayer: { plateSize in
                let padFrame = layout.padRect.denormalized(in: plateSize)
                ZStack {
                    IPodWheelTactileFeedbackOverlay(
                        activeZone: activePadZone,
                        innerRatio: layout.padInnerRatio,
                        isDarkWheel: activePadZone == .center
                    )
                    .frame(width: padFrame.width, height: padFrame.height)
                    .position(padFrame.centerPoint)

                    IPodShufflePadSurface(
                        innerRadiusRatio: layout.padInnerRatio,
                        onVolumeStep: { delta in
                            fireButtonHaptic()
                            let res = applyIPodVolumeLimit(currentVolume: store.volume, delta: delta, option: store.ipodVolumeLimit)
                            if abs(res.targetVolume - store.volume) > 0.0005 {
                                store.commandBus.setVolume(res.targetVolume, commit: true)
                            }
                            if res.hitLimit, let limitPct = res.limitPercent {
                                flashLimitPill("音量保护上限 \(limitPct)%")
                            }
                        },
                        onPrevious: { fireButtonHaptic(); store.commandBus.previousTrack() },
                        onNext: { fireButtonHaptic(); store.commandBus.nextTrack() },
                        onPlayPause: { fireButtonHaptic(); store.commandBus.playPause() },
                        onCenterDoubleClick: { fireButtonHaptic(); store.commandBus.toggleFavorite() },
                        onActiveZoneChanged: { activePadZone = $0 }
                    )
                    .frame(width: padFrame.width, height: padFrame.height)
                    .position(padFrame.centerPoint)

                    NormalizedHotspotButton(
                        normalizedRect: layout.voiceOverRect,
                        plateSize: plateSize,
                        tooltip: "返回完整模式",
                        shape: .roundedRect(3)
                    ) {
                        store.commandBus.toggleMiniPlayer()
                    }

                    if let text = limitPill ?? (isHovered ? store.currentTrack?.title : nil) {
                        VStack {
                            Spacer()
                            Text(text)
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Color.black.opacity(limitPill != nil ? 0.86 : 0.76))
                                .overlay(
                                    Capsule().stroke(limitPill != nil ? Color(hex: "#f59e0b").opacity(0.8) : .clear, lineWidth: 0.8)
                                )
                                .clipShape(Capsule())
                                .padding(.bottom, 4)
                        }
                        .frame(width: plateSize.width, height: plateSize.height)
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: plateSize.width, height: plateSize.height)
            }
        )
        .padding(8)
        .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
        .onHover { isHovered = $0 }
        .deckContextMenu(store: store) {
            IPodVolumeLimitContextMenu(store: store)
        }
        .onAppear {
            plateImage = SkinPlateAssetLoader.shared.loadPlate(named: IPodShufflePlateLayout.plateAssetName)?.image
        }
        .onDisappear {
            pillTask?.cancel()
        }
    }
}
