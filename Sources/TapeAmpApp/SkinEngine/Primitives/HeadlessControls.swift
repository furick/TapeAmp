import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// SkinEngine Primitives: HeadlessControls
// Separates AppKit anti-window-drag gesture handling, drag-debounce, hover
// preview, CoreAudio volume parity, scroll-wheel deltas, and unified hardware
// context menus from visual skin styling.
// ============================================================================

// MARK: - 1. AppKit Non-Window-Draggable Track Overlay (Hover + Drag + Scroll Wheel)

/// AppKit interaction overlay with `mouseDownCanMoveWindow = false` so dragging
/// scrubbers or volume tracks inside borderless hardware windows NEVER drags the window.
/// Also reports normalized hover position (for timeline preview tooltips) and optional
/// scroll-wheel deltas (for tactile hardware volume wheels/sliders).
public struct HeadlessHorizontalTrackOverlay: NSViewRepresentable {
    public var inset: CGFloat
    public var toolTip: String?
    public var enableScrollWheel: Bool
    public var onHoverChanged: ((Bool) -> Void)?
    public var onHoverRatioChanged: ((Double?) -> Void)?
    public var onDragChanged: (Double) -> Void
    public var onDragEnded: ((Double) -> Void)?
    public var onScrollDelta: ((Double) -> Void)?

    public init(
        inset: CGFloat = 0,
        toolTip: String? = nil,
        enableScrollWheel: Bool = false,
        onHoverChanged: ((Bool) -> Void)? = nil,
        onHoverRatioChanged: ((Double?) -> Void)? = nil,
        onDragChanged: @escaping (Double) -> Void,
        onDragEnded: ((Double) -> Void)? = nil,
        onScrollDelta: ((Double) -> Void)? = nil
    ) {
        self.inset = inset
        self.toolTip = toolTip
        self.enableScrollWheel = enableScrollWheel
        self.onHoverChanged = onHoverChanged
        self.onHoverRatioChanged = onHoverRatioChanged
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        self.onScrollDelta = onScrollDelta
    }

    public func makeNSView(context: Context) -> HeadlessHorizontalTrackNSView {
        let view = HeadlessHorizontalTrackNSView()
        apply(to: view)
        return view
    }

    public func updateNSView(_ nsView: HeadlessHorizontalTrackNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: HeadlessHorizontalTrackNSView) {
        view.inset = inset
        view.toolTip = toolTip
        view.enableScrollWheel = enableScrollWheel
        view.onHoverChanged = onHoverChanged
        view.onHoverRatioChanged = onHoverRatioChanged
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onScrollDelta = onScrollDelta
    }
}

public final class HeadlessHorizontalTrackNSView: NSView {
    var inset: CGFloat = 0
    var enableScrollWheel: Bool = false
    var onHoverChanged: ((Bool) -> Void)?
    var onHoverRatioChanged: ((Double?) -> Void)?
    var onDragChanged: ((Double) -> Void)?
    var onDragEnded: ((Double) -> Void)?
    var onScrollDelta: ((Double) -> Void)?

    private var hoverTrackingArea: NSTrackingArea?
    private var isDragging = false

    public override var mouseDownCanMoveWindow: Bool { false }
    public override var isOpaque: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    private func normalizedRatio(for event: NSEvent) -> Double {
        let pt = convert(event.locationInWindow, from: nil)
        let effectiveW = max(1, bounds.width - inset * 2)
        return max(0, min(1, Double((pt.x - inset) / effectiveW)))
    }

    public override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        onHoverRatioChanged?(normalizedRatio(for: event))
    }

    public override func mouseMoved(with event: NSEvent) {
        if !isDragging {
            onHoverRatioChanged?(normalizedRatio(for: event))
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if !isDragging {
            onHoverChanged?(false)
            onHoverRatioChanged?(nil)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        isDragging = true
        let ratio = normalizedRatio(for: event)
        onHoverRatioChanged?(ratio)
        onDragChanged?(ratio)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let ratio = normalizedRatio(for: event)
        onHoverRatioChanged?(ratio)
        onDragChanged?(ratio)
    }

    public override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        let ratio = normalizedRatio(for: event)
        onDragEnded?(ratio)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onHoverRatioChanged?(ratio)
        } else {
            onHoverChanged?(false)
            onHoverRatioChanged?(nil)
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard enableScrollWheel, let onScrollDelta else {
            super.scrollWheel(with: event)
            return
        }
        let rawDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
            ? event.scrollingDeltaY
            : -event.scrollingDeltaX
        guard abs(rawDelta) > 0.001 else { return }
        // Normalize trackpad precise pixel deltas vs discrete mouse wheel notches
        let normalizedStep = event.hasPreciseScrollingDeltas ? (Double(rawDelta) / 220.0) : (Double(rawDelta) * 0.03)
        onScrollDelta(normalizedStep)
    }
}

// MARK: - 2. Headless ProgressControlSlot (Isolated PlaybackClockStore Observer)

public struct ProgressControlState: Equatable, Sendable {
    public let progress: Double
    public let currentTime: Double
    public let duration: Double
    public let isDragging: Bool
    public let isHovered: Bool
    public let previewTime: Double?
    public let hoverProgress: Double?

    public init(
        progress: Double,
        currentTime: Double,
        duration: Double,
        isDragging: Bool,
        isHovered: Bool,
        previewTime: Double?,
        hoverProgress: Double? = nil
    ) {
        self.progress = progress
        self.currentTime = currentTime
        self.duration = duration
        self.isDragging = isDragging
        self.isHovered = isHovered
        self.previewTime = previewTime
        self.hoverProgress = hoverProgress
    }
}

/// Headless progress scrubber slot observing ONLY `ProgressClockStore` (0 Hz impact on siblings, zero 30 Hz meter wakeups).
/// Provides drag-debounce, anti-window-drag overlay, live hover preview time, and exact seek on release.
public struct ProgressControlSlot<Content: View>: View {
    @ObservedObject private var progressClock: ProgressClockStore
    public let inset: CGFloat
    public let toolTip: String?
    public let seekDuringDrag: Bool
    public let onSeek: (Double) -> Void
    @ViewBuilder public let content: (ProgressControlState) -> Content

    @State private var isHovered: Bool = false
    @State private var hoverRatio: Double? = nil
    @State private var dragRatio: Double? = nil
    @State private var settledRatio: Double? = nil
    @State private var settleClearTask: Task<Void, Never>?

    @MainActor
    public init(
        clock: PlaybackClockStore,
        inset: CGFloat = 0,
        toolTip: String? = nil,
        seekDuringDrag: Bool = false,
        onSeek: @escaping (Double) -> Void,
        @ViewBuilder content: @escaping (ProgressControlState) -> Content
    ) {
        self.progressClock = clock.progress
        self.inset = inset
        self.toolTip = toolTip
        self.seekDuringDrag = seekDuringDrag
        self.onSeek = onSeek
        self.content = content
    }

    @MainActor
    public init(
        clock: PlaybackClockStore,
        commandBus: DeckCommandBus,
        inset: CGFloat = 0,
        toolTip: String? = nil,
        seekDuringDrag: Bool = false,
        @ViewBuilder content: @escaping (ProgressControlState) -> Content
    ) {
        self.init(
            clock: clock,
            inset: inset,
            toolTip: toolTip,
            seekDuringDrag: seekDuringDrag,
            onSeek: { seconds in commandBus.seek(to: seconds) },
            content: content
        )
    }

    private var controlState: ProgressControlState {
        let dur = max(0, progressClock.duration)
        let isDragging = (dragRatio != nil)
        let effectiveProgress: Double
        let effectiveTime: Double

        if let dr = dragRatio {
            effectiveProgress = dr
            effectiveTime = dr * dur
        } else if let sr = settledRatio {
            effectiveProgress = sr
            effectiveTime = sr * dur
        } else if dur > 0 {
            effectiveProgress = max(0, min(1, progressClock.currentTime / dur))
            effectiveTime = max(0, min(dur, progressClock.currentTime))
        } else {
            effectiveProgress = 0
            effectiveTime = 0
        }

        let preview: Double?
        if let dr = dragRatio, dur > 0 {
            preview = dr * dur
        } else if isHovered, let hr = hoverRatio, dur > 0 {
            preview = hr * dur
        } else {
            preview = nil
        }

        return ProgressControlState(
            progress: effectiveProgress,
            currentTime: effectiveTime,
            duration: dur,
            isDragging: isDragging,
            isHovered: isHovered,
            previewTime: preview,
            hoverProgress: isHovered ? hoverRatio : nil
        )
    }

    public var body: some View {
        content(controlState)
            .overlay(
                HeadlessHorizontalTrackOverlay(
                    inset: inset,
                    toolTip: toolTip,
                    enableScrollWheel: false,
                    onHoverChanged: { hovering in
                        isHovered = hovering
                        if !hovering && dragRatio == nil {
                            hoverRatio = nil
                        }
                    },
                    onHoverRatioChanged: { ratio in
                        hoverRatio = ratio
                    },
                    onDragChanged: { ratio in
                        guard progressClock.duration > 0 else { return }
                        settleClearTask?.cancel()
                        settledRatio = nil
                        dragRatio = ratio
                        if seekDuringDrag {
                            onSeek(ratio * progressClock.duration)
                        }
                    },
                    onDragEnded: { ratio in
                        let dur = progressClock.duration
                        dragRatio = nil
                        guard dur > 0 else { return }
                        settledRatio = ratio
                        onSeek(ratio * dur)
                        settleClearTask?.cancel()
                        settleClearTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 180_000_000)
                            if !Task.isCancelled {
                                settledRatio = nil
                            }
                        }
                    }
                )
            )
            .onDisappear {
                settleClearTask?.cancel()
                settleClearTask = nil
                dragRatio = nil
                settledRatio = nil
            }
    }
}

// MARK: - 3. Headless VolumeControlSlot (1:1 CoreAudio Parity + Scroll Wheel)

public struct VolumeControlState {
    public let volume: Float
    public let isMuted: Bool
    public let isDragging: Bool
    public let isHovered: Bool
    public let percentage: Int
    public let speakerSymbolName: String
    public let toggleMute: () -> Void

    public init(
        volume: Float,
        isMuted: Bool,
        isDragging: Bool,
        isHovered: Bool,
        toggleMute: @escaping () -> Void
    ) {
        let clamped = max(0, min(1, volume))
        self.volume = clamped
        self.isMuted = isMuted
        self.isDragging = isDragging
        self.isHovered = isHovered
        self.percentage = Int((Double(clamped) * 100.0).rounded())
        if isMuted || clamped <= 0.001 {
            self.speakerSymbolName = "speaker.slash.fill"
        } else if clamped < 0.34 {
            self.speakerSymbolName = "speaker.wave.1.fill"
        } else if clamped < 0.68 {
            self.speakerSymbolName = "speaker.wave.2.fill"
        } else {
            self.speakerSymbolName = "speaker.wave.3.fill"
        }
        self.toggleMute = toggleMute
    }
}

/// Headless volume control slot backed by `DeckCommandBus` (1:1 CoreAudio HAL parity).
/// Attaches a non-window-draggable full-travel drag & scroll-wheel overlay by default
/// (`interactiveTrack: true`). For composite layouts with a separate mute button beside
/// the track, set `interactiveTrack: false` and place `VolumeTrackInteractionOverlay` on
/// just the track view.
public struct VolumeControlSlot<Content: View>: View {
    @ObservedObject private var store: TapeAmpStore
    public let inset: CGFloat
    public let enableScrollWheel: Bool
    public let scrollMultiplier: Double
    public let interactiveTrack: Bool
    public let onVolumeChanged: ((Float) -> Void)?
    @ViewBuilder public let content: (VolumeControlState) -> Content

    @State private var isDragging: Bool = false
    @State private var isHovered: Bool = false

    public init(
        store: TapeAmpStore,
        inset: CGFloat = 0,
        enableScrollWheel: Bool = true,
        scrollMultiplier: Double = 1.0,
        interactiveTrack: Bool = true,
        onVolumeChanged: ((Float) -> Void)? = nil,
        @ViewBuilder content: @escaping (VolumeControlState) -> Content
    ) {
        self.store = store
        self.inset = inset
        self.enableScrollWheel = enableScrollWheel
        self.scrollMultiplier = scrollMultiplier
        self.interactiveTrack = interactiveTrack
        self.onVolumeChanged = onVolumeChanged
        self.content = content
    }

    @MainActor
    public init(
        commandBus: DeckCommandBus,
        inset: CGFloat = 0,
        enableScrollWheel: Bool = true,
        scrollMultiplier: Double = 1.0,
        interactiveTrack: Bool = true,
        onVolumeChanged: ((Float) -> Void)? = nil,
        @ViewBuilder content: @escaping (VolumeControlState) -> Content
    ) {
        self.init(
            store: commandBus.store,
            inset: inset,
            enableScrollWheel: enableScrollWheel,
            scrollMultiplier: scrollMultiplier,
            interactiveTrack: interactiveTrack,
            onVolumeChanged: onVolumeChanged,
            content: content
        )
    }

    public var body: some View {
        let bus = DeckCommandBus(store: store)
        let vol = bus.volume
        let pct = Int((Double(max(0, min(1, vol))) * 100.0).rounded())
        let state = VolumeControlState(
            volume: vol,
            isMuted: bus.isMuted,
            isDragging: isDragging,
            isHovered: isHovered,
            toggleMute: {
                bus.toggleMute()
                onVolumeChanged?(bus.volume)
            }
        )

        Group {
            if interactiveTrack {
                content(state)
                    .overlay(
                        HeadlessHorizontalTrackOverlay(
                            inset: inset,
                            toolTip: "系统音量 \(pct)%",
                            enableScrollWheel: enableScrollWheel,
                            onHoverChanged: { isHovered = $0 },
                            onDragChanged: { ratio in
                                isDragging = true
                                let next = Float(ratio)
                                bus.setVolume(next, commit: false)
                                onVolumeChanged?(next)
                            },
                            onDragEnded: { ratio in
                                isDragging = false
                                let next = Float(ratio)
                                bus.setVolume(next, commit: true)
                                onVolumeChanged?(next)
                            },
                            onScrollDelta: { delta in
                                let step = Float(delta * scrollMultiplier)
                                bus.adjustVolume(delta: step)
                                onVolumeChanged?(bus.volume)
                            }
                        )
                    )
            } else {
                content(state)
            }
        }
    }
}

/// Standalone non-window-draggable slider track + scroll-wheel overlay for skins that place
/// a clickable mute button beside a custom volume track inside `VolumeControlSlot(interactiveTrack: false)`.
public struct VolumeTrackInteractionOverlay: View {
    @ObservedObject private var store: TapeAmpStore
    public let inset: CGFloat
    public let enableScrollWheel: Bool
    public let scrollMultiplier: Double
    public let onHoverChanged: ((Bool) -> Void)?
    public let onDraggingChanged: ((Bool) -> Void)?
    public let onVolumeChanged: ((Float) -> Void)?

    public init(
        store: TapeAmpStore,
        inset: CGFloat = 0,
        enableScrollWheel: Bool = true,
        scrollMultiplier: Double = 1.0,
        onHoverChanged: ((Bool) -> Void)? = nil,
        onDraggingChanged: ((Bool) -> Void)? = nil,
        onVolumeChanged: ((Float) -> Void)? = nil
    ) {
        self.store = store
        self.inset = inset
        self.enableScrollWheel = enableScrollWheel
        self.scrollMultiplier = scrollMultiplier
        self.onHoverChanged = onHoverChanged
        self.onDraggingChanged = onDraggingChanged
        self.onVolumeChanged = onVolumeChanged
    }

    public var body: some View {
        let bus = DeckCommandBus(store: store)
        let pct = Int((Double(max(0, min(1, bus.volume))) * 100.0).rounded())
        HeadlessHorizontalTrackOverlay(
            inset: inset,
            toolTip: "系统音量 \(pct)%",
            enableScrollWheel: enableScrollWheel,
            onHoverChanged: onHoverChanged,
            onDragChanged: { ratio in
                onDraggingChanged?(true)
                let next = Float(ratio)
                bus.setVolume(next, commit: false)
                onVolumeChanged?(next)
            },
            onDragEnded: { ratio in
                onDraggingChanged?(false)
                let next = Float(ratio)
                bus.setVolume(next, commit: true)
                onVolumeChanged?(next)
            },
            onScrollDelta: { delta in
                let step = Float(delta * scrollMultiplier)
                bus.adjustVolume(delta: step)
                onVolumeChanged?(bus.volume)
            }
        )
    }
}

// MARK: - 4. Unified Hardware Context Menu (`DeckContextMenuModifier`)

/// Single unified right-click context menu for ALL hardware skins.
/// Routes every command through `DeckCommandBus` so library visibility, companion folding,
/// skin switching, mini mode, EQ, lyrics, and playback controls never drift across skins.
public struct DeckContextMenuModifier<ExtraMenu: View>: ViewModifier {
    @ObservedObject var store: TapeAmpStore
    @ViewBuilder public let extraMenu: () -> ExtraMenu

    public init(store: TapeAmpStore, @ViewBuilder extraMenu: @escaping () -> ExtraMenu) {
        self.store = store
        self.extraMenu = extraMenu
    }

    public func body(content: Content) -> some View {
        let bus = DeckCommandBus(store: store)
        content.contextMenu {
            Button(bus.isLibraryVisible ? "关闭独立曲库 (⌘L)" : "打开独立曲库 (⌘L)") {
                bus.toggleLibrary()
            }

            if store.activeSkin.isSingleWindowHardware {
                Button(bus.isCompanionHidden ? "展开伴随副屏" : "收起副屏（纯裸机态）") {
                    bus.toggleCompanion()
                }
                Button(bus.isPinnedOnTop ? "取消机身置顶" : "机身始终置顶") {
                    bus.togglePinnedOnTop()
                }
            }

            Divider()

            Button("添加音乐（临时播放）…") {
                store.pickAndQueueTemporaryLocalMedia(append: false)
            }

            Button("导入目录到永久曲库… (⌘O)") {
                store.pickAndImportLocalFolder()
            }

            Button("添加 NAS / 远程音源…") {
                store.showAddRemoteSourceSheet = true
            }

            Divider()

            if ExtraMenu.self != EmptyView.self {
                extraMenu()
                Divider()
            }

            Button("切换皮肤外观 (⌘⇧T)") {
                bus.openSkinSwitcher()
            }

            Button("极简横向迷你条 (⌘⇧M)") {
                bus.toggleMiniPlayer()
            }

            Button("均衡器与音效设置 (⌘,)") {
                bus.openEQ()
            }

            Button(bus.showDesktopLyrics ? "关闭桌面悬浮歌词" : "开启桌面悬浮歌词") {
                bus.toggleDesktopLyrics()
            }

            Divider()

            Button(bus.isPlaying ? "暂停" : "播放") {
                bus.playPause()
            }

            Button("上一曲") {
                bus.previousTrack()
            }

            Button("下一曲") {
                bus.nextTrack()
            }

            Button(bus.isCurrentTrackFavorite ? "取消红心收藏" : "红心收藏") {
                bus.toggleFavorite()
            }
            .disabled(bus.currentTrack == nil)

            Button("循环模式：\(bus.repeatMode.rawValue)") {
                bus.cycleRepeatMode()
            }

            Button(bus.isShuffled ? "关闭随机播放" : "开启随机播放") {
                bus.toggleShuffle()
            }

            Divider()

            Button("关闭窗口") {
                bus.closeMainWindow()
            }
        }
    }
}

public extension View {
    func deckContextMenu<ExtraMenu: View>(
        store: TapeAmpStore,
        @ViewBuilder extraMenu: @escaping () -> ExtraMenu
    ) -> some View {
        modifier(DeckContextMenuModifier(store: store, extraMenu: extraMenu))
    }

    func deckContextMenu(store: TapeAmpStore) -> some View {
        modifier(DeckContextMenuModifier(store: store) { EmptyView() })
    }
}
