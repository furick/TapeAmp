import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary
import TapeAmpUpdater

// ============================================================================
// 0. Independent Resizable MusicTag PC Metadata Editor Window Controller (⌘I)
// ============================================================================

@MainActor
public final class TagEditorWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
        super.init()
    }

    public func open(tracks: [TrackRecord]) {
        guard !tracks.isEmpty else { return }

        let targetFrame: NSRect
        if let existing = window {
            targetFrame = existing.frame
        } else {
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 120, y: 80, width: 1440, height: 900)
            let w: CGFloat = min(1180, visible.width - 60)
            let h: CGFloat = min(740, visible.height - 60)
            targetFrame = NSRect(x: visible.midX - w / 2, y: visible.midY - h / 2, width: w, height: h)
        }

        let win: NSWindow
        if let existing = window {
            win = existing
        } else {
            let created = NSWindow(
                contentRect: targetFrame,
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "TapeAmp · 元信息编辑器"
            created.minSize = NSSize(width: 960, height: 600)
            created.isReleasedWhenClosed = false
            created.delegate = self
            window = created
            win = created
        }

        let rootView = TagEditorWindowView(store: store, tracks: tracks) { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: targetFrame.size)
        win.contentViewController = hosting
        win.setFrame(targetFrame, display: true)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func close() {
        window?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        // Release full SwiftUI hierarchy & preview artwork immediately to preserve ~20 MB background RSS.
        closing.contentViewController = nil
        window = nil
    }
}

// ============================================================================
// 0.5 Independent Software Update Window Controller (Skin-Independent)
// ============================================================================

@MainActor
public final class UpdateWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let coordinator: UpdateCoordinator
    private let onBeforeTerminateForUpdate: () -> Void

    public init(
        coordinator: UpdateCoordinator,
        onBeforeTerminateForUpdate: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onBeforeTerminateForUpdate = onBeforeTerminateForUpdate
        super.init()
    }

    public func open(triggerCheck: Bool) {
        if triggerCheck {
            coordinator.checkForUpdates(userInitiated: true)
        }

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 120, y: 120, width: 1280, height: 800)
        let size = NSSize(width: 520, height: 420)
        let frame = NSRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )

        let created = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        created.title = "TapeAmp · 软件更新"
        created.isReleasedWhenClosed = false
        created.delegate = self

        let rootView = SoftwareUpdateView(
            coordinator: coordinator,
            onInstallAndRelaunch: { [weak self] in
                guard let self else { return }
                self.coordinator.installPreparedUpdate(
                    beforeTerminate: self.onBeforeTerminateForUpdate,
                    terminateApp: { NSApp.terminate(nil) }
                )
            },
            onClose: { [weak self] in
                self?.close()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: size)
        created.contentViewController = hosting
        created.setFrame(frame, display: true)
        created.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = created
    }

    public func close() {
        window?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        // Release SwiftUI tree immediately on close to keep background RSS minimal.
        closing.contentViewController = nil
        window = nil
    }
}

// ============================================================================
// 1. Desktop Floating Lyrics NSPanel (All Spaces, Click-Through Lockable)
// ============================================================================

@MainActor
public final class DesktopLyricsPanelController {
    private var panel: NSPanel?
    private let store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public func setVisible(_ visible: Bool) {
        if visible {
            if panel == nil { createPanel() }
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
            panel = nil // Release panel resources completely when closed
        }
    }

    public func setClickThroughLocked(_ locked: Bool) {
        panel?.ignoresMouseEvents = locked
    }

    private func createPanel() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 200, y: 80, width: 1200, height: 800)
        let width: CGFloat = 760
        let height: CGFloat = 92
        let rect = NSRect(x: screen.midX - width / 2, y: screen.minY + 46, width: width, height: height)

        let p = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isMovableByWindowBackground = true
        p.ignoresMouseEvents = store.desktopLyricsLocked
        let hostingView = NSHostingView(rootView: DesktopLyricsOverlayView(store: store, lyricClock: store.clock.lyric))
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: rect.size)
        p.contentView = hostingView
        panel = p
    }
}

private struct DesktopLyricsOverlayView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var lyricClock: LyricClockStore
    @State private var hovered: Bool = false

    var body: some View {
        let _ = lyricClock.activeLyricIndex
        VStack(spacing: 4) {
            if hovered && !store.desktopLyricsLocked {
                HStack(spacing: 8) {
                    Button(action: { store.playPreviousTrack() }) { Image(systemName: "backward.fill") }
                    Button(action: { store.togglePlayPause() }) { Image(systemName: store.playbackState == .playing ? "pause.fill" : "play.fill") }
                    Button(action: { store.playNextTrack() }) { Image(systemName: "forward.fill") }
                    Divider().frame(height: 12)
                    Button("锁定穿透") { store.desktopLyricsLocked = true }
                    Button(action: { store.showDesktopLyrics = false }) { Image(systemName: "xmark") }
                }
                .font(.system(size: 10.5))
                .foregroundColor(.white)
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.65))
                .cornerRadius(12)
            }

            Text(store.currentLyricLineText ?? (store.currentTrack?.title ?? "TapeAmp 桌面歌词"))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.92), radius: 5, x: 0, y: 2)
                .lineLimit(1)

            if let trans = store.currentLyricTranslationText, !trans.isEmpty {
                Text(trans)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
        .background(hovered && !store.desktopLyricsLocked ? Color.black.opacity(0.28) : Color.clear)
        .cornerRadius(12)
        .onHover { hovered = $0 }
    }
}

// ============================================================================
// 2. Unified Skin-Tinted Compact Horizontal Mini Capsule (~364 × 66pt)
//    Shared across all Modern & Hardware skins (Winamp retains native Shade bar)
// ============================================================================

public struct MiniPlayerContentView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        ModernMiniCapsuleView(store: store)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ModernMiniCapsuleView: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.colorScheme) private var systemColorScheme

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        modernMiniCapsule
    }

    private var modernMiniCapsule: some View {
        let effScheme = store.resolvedColorScheme(systemScheme: systemColorScheme)
        let pal = SkinPalette.libraryWindowPalette(
            skin: store.activeSkin,
            colorScheme: effScheme,
            walkmanColorway: store.walkmanColorway,
            cdPlayerStyle: store.cdPlayerStyle,
            ipodClassicFinish: store.ipodClassicFinish,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
        return VStack(spacing: 0) {
            MiniProgressHairline(clock: store.clock, accent: pal.accent, border: pal.border) { target in
                store.seek(to: target)
            }

            HStack(spacing: 10) {
                MiniExpandableCoverThumb(
                    image: store.currentArtworkImage,
                    cardSurface: pal.cardSurface,
                    secondaryText: pal.secondaryText,
                    border: pal.border
                ) {
                    store.onToggleMiniPlayer?()
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(store.currentTrack?.title ?? "TapeAmp")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(pal.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(store.currentTrack?.artist ?? "未在播放")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(pal.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                HStack(spacing: 4) {
                    let isFav = store.currentTrack?.isFavorite == true
                    MiniCapsuleIconButton(
                        systemName: isFav ? "heart.fill" : "heart",
                        fontSize: 12,
                        foreground: store.currentTrack == nil
                            ? pal.secondaryText.opacity(0.35)
                            : (isFav ? Color(hex: "#F43F5E") : pal.secondaryText),
                        hoverFill: pal.cardSurface,
                        isDisabled: store.currentTrack == nil,
                        helpText: store.currentTrack == nil
                            ? "暂无正在播放的歌曲"
                            : (isFav ? "取消红心收藏" : "红心收藏"),
                        accessibilityLabelText: isFav ? "取消红心收藏" : "红心收藏"
                    ) {
                        if let track = store.currentTrack {
                            store.toggleFavorite(for: track)
                        }
                    }

                    MiniCapsuleIconButton(
                        systemName: "backward.fill",
                        fontSize: 11.5,
                        foreground: pal.primaryText,
                        hoverFill: pal.cardSurface,
                        helpText: "上一曲",
                        accessibilityLabelText: "上一曲"
                    ) {
                        store.playPreviousTrack()
                    }

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 28))
                            .foregroundColor(pal.accent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(store.playbackState == .playing ? "暂停" : "播放")
                    .accessibilityLabel(store.playbackState == .playing ? "暂停" : "播放")

                    MiniCapsuleIconButton(
                        systemName: "forward.fill",
                        fontSize: 11.5,
                        foreground: pal.primaryText,
                        hoverFill: pal.cardSurface,
                        helpText: "下一曲",
                        accessibilityLabelText: "下一曲"
                    ) {
                        store.playNextTrack()
                    }

                    MiniCapsuleIconButton(
                        systemName: store.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        fontSize: 11,
                        foreground: store.volume <= 0.001 ? pal.accent : pal.secondaryText,
                        hoverFill: pal.cardSurface,
                        helpText: store.volume <= 0.001 ? "恢复音量" : "点击静音",
                        accessibilityLabelText: store.volume <= 0.001 ? "恢复音量" : "静音"
                    ) {
                        store.toggleMute()
                    }

                    Rectangle()
                        .fill(pal.border)
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)

                    MiniCapsuleIconButton(
                        systemName: "pip.exit",
                        fontSize: 12,
                        foreground: pal.secondaryText,
                        hoverFill: pal.cardSurface.opacity(1.2),
                        baseFill: pal.cardSurface,
                        size: 26,
                        cornerRadius: 6,
                        helpText: "还原播放端窗口 (⌘⇧M)",
                        accessibilityLabelText: "还原播放端窗口"
                    ) {
                        store.onToggleMiniPlayer?()
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(pal.windowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(pal.border, lineWidth: 1)
        )
        .ignoresSafeArea()
    }
}

private struct MiniCapsuleIconButton: View {
    let systemName: String
    let fontSize: CGFloat
    let foreground: Color
    let hoverFill: Color
    var baseFill: Color = .clear
    var size: CGFloat = 24
    var cornerRadius: CGFloat = 12
    var isDisabled: Bool = false
    let helpText: String
    let accessibilityLabelText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundColor(foreground)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isHovered && !isDisabled ? hoverFill : baseFill)
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText)
    }
}

private struct MiniProgressHairline: View {
    @ObservedObject var progressClock: ProgressClockStore
    let accent: Color
    let border: Color
    let onSeek: (Double) -> Void
    @State private var isHovered = false

    init(clock: PlaybackClockStore, accent: Color, border: Color, onSeek: @escaping (Double) -> Void) {
        self.progressClock = clock.progress
        self.accent = accent
        self.border = border
        self.onSeek = onSeek
    }

    var body: some View {
        GeometryReader { geo in
            let frac = progressClock.duration > 0 ? max(0, min(1, progressClock.currentTime / progressClock.duration)) : 0
            ZStack(alignment: .leading) {
                Rectangle().fill(border.opacity(0.65)).frame(height: isHovered ? 4.5 : 2.5)
                Rectangle().fill(accent).frame(width: geo.size.width * frac, height: isHovered ? 4.5 : 2.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        guard progressClock.duration > 0 else { return }
                        let ratio = max(0, min(1, val.location.x / max(1, geo.size.width)))
                        onSeek(ratio * progressClock.duration)
                    }
            )
        }
        .frame(height: 5)
    }
}

private struct MiniExpandableCoverThumb: View {
    let image: NSImage?
    let cardSurface: Color
    let secondaryText: Color
    let border: Color
    let onRestore: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onRestore) {
            ZStack {
                if let img = image {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    cardSurface
                    Image(systemName: "music.note").foregroundColor(secondaryText)
                }
                if hovered {
                    Color.black.opacity(0.45)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(border.opacity(0.75), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
        .help("点击还原播放端窗口")
        .accessibilityLabel("还原播放端窗口")
    }
}

// ============================================================================
// 3. macOS Menu Bar Status Item (Live Menu Bar Lyrics + Dual-Window Popover)
// ============================================================================

@MainActor
public final class MenuBarStatusController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let store: TapeAmpStore
    private let onFocusPlayer: () -> Void
    private let onToggleLibrary: () -> Void
    private let onToggleMini: () -> Void
    private let onOpenAudioSettings: () -> Void
    private let onOpenUpdates: () -> Void

    public init(
        store: TapeAmpStore,
        onFocusPlayer: @escaping () -> Void,
        onToggleLibrary: @escaping () -> Void,
        onToggleMini: @escaping () -> Void,
        onOpenAudioSettings: @escaping () -> Void,
        onOpenUpdates: @escaping () -> Void
    ) {
        self.store = store
        self.onFocusPlayer = onFocusPlayer
        self.onToggleLibrary = onToggleLibrary
        self.onToggleMini = onToggleMini
        self.onOpenAudioSettings = onOpenAudioSettings
        self.onOpenUpdates = onOpenUpdates
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "TapeAmp")
            btn.imagePosition = .imageLeading
            btn.action = #selector(togglePopover)
            btn.target = self
        }

        popover.behavior = .transient
        popover.contentSize = NSSize(width: 318, height: 224)
        let menuHosting = NSHostingController(
            rootView: MenuBarPopoverView(
                store: store,
                onFocusPlayer: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.onFocusPlayer()
                },
                onToggleLibrary: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.onToggleLibrary()
                },
                onToggleMini: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.onToggleMini()
                },
                onOpenAudioSettings: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.onOpenAudioSettings()
                },
                onOpenUpdates: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.onOpenUpdates()
                }
            )
        )
        menuHosting.sizingOptions = []
        menuHosting.view.frame = NSRect(origin: .zero, size: popover.contentSize)
        popover.contentViewController = menuHosting
    }

    public func updateLyricText(_ lyric: String?) {
        guard let btn = statusItem.button else { return }
        if store.showMenuBarLyrics, let text = lyric, !text.isEmpty {
            let truncated = text.count > 28 ? String(text.prefix(27)) + "…" : text
            btn.title = " \(truncated)"
        } else {
            btn.title = ""
        }
    }

    @objc private func togglePopover() {
        guard let btn = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            let targetHeight: CGFloat = store.updateCoordinator.availableRelease != nil ? 260 : 224
            let targetSize = NSSize(width: 318, height: targetHeight)
            popover.contentSize = targetSize
            popover.contentViewController?.view.frame = NSRect(origin: .zero, size: targetSize)
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    let onFocusPlayer: () -> Void
    let onToggleLibrary: () -> Void
    let onToggleMini: () -> Void
    let onOpenAudioSettings: () -> Void
    let onOpenUpdates: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.currentTrack?.title ?? "TapeAmp")
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                    Text(store.currentTrack.map { "\($0.artist) · \($0.specBadge)" } ?? "未在播放")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let track = store.currentTrack {
                    Button(action: { store.toggleFavorite(for: track) }) {
                        Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                            .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : .secondary)
                    }.buttonStyle(.plain)
                }
            }

            HStack(spacing: 22) {
                Spacer()
                Button(action: { store.playPreviousTrack() }) { Image(systemName: "backward.fill").font(.system(size: 15)) }.buttonStyle(.plain)
                Button(action: { store.togglePlayPause() }) {
                    Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 30))
                }.buttonStyle(.plain)
                Button(action: { store.playNextTrack() }) { Image(systemName: "forward.fill").font(.system(size: 15)) }.buttonStyle(.plain)
                Spacer()
            }

            Divider()

            HStack {
                Toggle("菜单栏歌词", isOn: $store.showMenuBarLyrics).toggleStyle(.checkbox).font(.system(size: 11.5))
                Spacer()
                Toggle("桌面歌词", isOn: $store.showDesktopLyrics).toggleStyle(.checkbox).font(.system(size: 11.5))
            }

            HStack(spacing: 6) {
                Button("显示播放端") { onFocusPlayer() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("曲库管理") { onToggleLibrary() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("迷你") { onToggleMini() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
            }

            MenuBarUpdatePill(
                coordinator: store.updateCoordinator,
                onOpenUpdates: onOpenUpdates
            )

            HStack {
                Button("均衡器与设置…") { onOpenAudioSettings() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                if store.desktopLyricsLocked {
                    Button("解锁桌面歌词") { store.desktopLyricsLocked = false }
                        .controlSize(.mini)
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(14)
    }
}

private struct MenuBarUpdatePill: View {
    @ObservedObject var coordinator: UpdateCoordinator
    let onOpenUpdates: () -> Void

    var body: some View {
        if let rel = coordinator.availableRelease {
            Button(action: onOpenUpdates) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11.5))
                    Text("新版本 v\(rel.version.normalizedString) 可用")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundColor(.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.12))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
        }
    }
}

// ============================================================================
// 4. TapeAmp Dual-Window AppDelegate
//    - Independent Skinned Desktop Player Window (`playerWindow` / Winamp cluster)
//    - Independent macOS Native Library Manager Window (`libraryWindow`, `⌘L`)
//    - Graded Level 1/2 Low-Memory Background + 0 Hz Occlusion Guard
// ============================================================================

/// Transparent borderless window that remains keyable & mainable for Option C floating hardware skins.
private final class BorderlessKeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
public final class TapeAmpAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private enum PlayerWindowFamily: Hashable {
        case modern
        case hifi
        case walkman
        case ipod
        case cdPlayer
        case handheld
        case winamp

        static func from(_ skin: SkinKind) -> PlayerWindowFamily {
            switch skin {
            case .liquidGlass, .ambientGlow: return .modern
            case .hifiStudio: return .hifi
            case .cassetteDeck: return .walkman
            case .ipodClassic, .ipodNano, .ipodShuffle: return .ipod
            case .cdMuji, .cdDiscman, .cd100: return .cdPlayer
            case .gbcAtomicPurple, .gbPocketGreen, .gbDMG01: return .handheld
            case .winampClassic: return .winamp
            }
        }
    }

    private var store: TapeAmpStore!
    /// Unified main window hosting Modern Single-Window skins OR compact 2-state Hardware Deck (Solo / Deck + Companion).
    private var mainWindow: NSWindow?
    /// Independent, standard resizable macOS Library window (`⌘L`) with fused bottom Mini Transport Bar.
    private var hardwareLibraryWindow: NSWindow?
    /// True while `mainWindow` is temporarily tucked away during single-window Hardware Deck <-> Library morph (Option B).
    private var hardwareDeckHiddenForLibrary: Bool = false
    private var savedCompactFrames: [PlayerWindowFamily: NSRect] = [:]
    private var savedHardwareLibraryFrame: NSRect?
    private var isProgrammaticWindowFrameChange: Bool = false
    private var currentPlayerFamily: PlayerWindowFamily?
    private var savedMiniWindowOrigin: NSPoint?

    private var desktopLyricsController: DesktopLyricsPanelController!
    private var menuBarController: MenuBarStatusController!
    private var winampDockController: WinampDesktopDockController!
    private var tagEditorController: TagEditorWindowController!
    private var updateWindowController: UpdateWindowController!
    private weak var appMenuRef: NSMenu?
    private weak var checkUpdatesMenuItem: NSMenuItem?
    private weak var appearanceMenuRef: NSMenu?
    private weak var appearanceDockIconSeparator: NSMenuItem?
    private weak var appearanceDockIconItem: NSMenuItem?

    private var isAnyPrimaryWindowOpen: Bool {
        (mainWindow?.isVisible == true) || hardwareLibraryWindow != nil || winampDockController.isClusterVisible || winampDockController.isMediaLibraryOpen
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        do {
            store = try TapeAmpStore()
        } catch {
            let alert = NSAlert()
            alert.messageText = "TapeAmp 初始化失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        setupMainMenu()

        desktopLyricsController = DesktopLyricsPanelController(store: store)
        menuBarController = MenuBarStatusController(
            store: store,
            onFocusPlayer: { [weak self] in self?.openOrFocusMainWindow() },
            onToggleLibrary: { [weak self] in self?.toggleLibraryWindow() },
            onToggleMini: { [weak self] in self?.toggleMiniMode() },
            onOpenAudioSettings: { [weak self] in self?.openAudioSettings() },
            onOpenUpdates: { [weak self] in self?.openUpdateWindow(triggerCheck: false) }
        )
        winampDockController = WinampDesktopDockController(store: store) { [weak self] in
            self?.handleWinampClusterClosed()
        }
        tagEditorController = TagEditorWindowController(store: store)
        updateWindowController = UpdateWindowController(
            coordinator: store.updateCoordinator,
            onBeforeTerminateForUpdate: { [weak self] in
                self?.store.flushPersistedPlayQueueNow()
                self?.store.audioEngine.stop()
            }
        )

        store.onOpenTagEditor = { [weak self] tracks in
            self?.tagEditorController.open(tracks: tracks)
        }
        store.onOpenUpdateWindow = { [weak self] triggerCheck in
            self?.openUpdateWindow(triggerCheck: triggerCheck)
        }
        store.updateCoordinator.onBackgroundUpdateDiscovered = { [weak self] _ in
            guard let self else { return }
            if NSApp.isActive && !self.store.isWindowOccluded {
                self.updateWindowController.open(triggerCheck: false)
            }
        }

        store.onToggleDesktopLyrics = { [weak self] visible in
            self?.desktopLyricsController.setVisible(visible)
        }
        store.onToggleDesktopLyricsLock = { [weak self] locked in
            self?.desktopLyricsController.setClickThroughLocked(locked)
        }
        store.onUpdateMenuBarLyric = { [weak self] text in
            self?.menuBarController.updateLyricText(text)
        }
        store.onToggleMiniPlayer = { [weak self] in
            self?.toggleMiniMode()
        }
        store.onOpenLibraryWindow = { [weak self] in
            self?.openLibraryView()
        }
        store.onToggleLibraryWindow = { [weak self] in
            self?.toggleLibraryWindow()
        }
        store.onFocusPlayerWindow = { [weak self] in
            self?.openOrFocusMainWindow()
        }
        store.onHardwareLibraryExpandedChanged = { [weak self] expanded in
            guard let self, self.store.activeSkin.isSingleWindowHardware else { return }
            if expanded {
                self.openOrFocusHardwareLibraryWindow()
            } else {
                self.closeHardwareLibraryWindow(saveFrame: true, preserveExpansionFlag: true, restoreHardwareDeck: true)
            }
        }
        store.onHardwareDockLayoutChanged = { [weak self] in
            self?.adaptMainWindowForHardwareDockLayout(animated: false)
        }
        store.onHardwarePinnedOnTopChanged = { [weak self] _ in
            self?.applyHardwareWindowLevelIfNeeded()
        }
        store.onMinimizeMainWindow = { [weak self] in
            self?.mainWindow?.miniaturize(nil)
        }
        store.onCloseMainWindow = { [weak self] in
            self?.closeMainWindowGracefully()
        }
        store.onSkinChanged = { [weak self] skin in
            DispatchQueue.main.async {
                self?.handleSkinChanged(skin)
            }
        }
        store.onAppIconStyleChanged = { [weak self] style in
            self?.applyAppIcon(style)
        }
        applyAppIcon(store.appIconStyle)

        // Energy Hard Rule #1: observe macOS application hide/unhide -> 0 Hz pause when hidden!
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidHide),
            name: NSApplication.didHideNotification,
            object: NSApp
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidUnhide),
            name: NSApplication.didUnhideNotification,
            object: NSApp
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: NSApp
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: NSApp
        )

        // Launch behavior: ALWAYS a single cohesive skin experience (never a ghost dark modern window behind a retro skin!)
        // Hardware skins start compact (Deck + Companion with actionable empty-queue import CTAs) instead of dumping a giant Library window.
        let initialTrackCount = store.database.fetchStats().totalTracks
        if store.activeSkin == .winampClassic {
            openOrFocusMainWindow()
            if initialTrackCount == 0 {
                openOrFocusWinampLibraryWindow()
            }
        } else {
            openOrFocusMainWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        store.updateCoordinator.startAutomaticChecks(initialDelaySeconds: 6.0)
    }

    // MARK: - Unified Single Main Window (`⌘1`)

    public func openOrFocusMainWindow() {
        let skin = store.activeSkin
        let family = PlayerWindowFamily.from(skin)

        if skin == .winampClassic {
            closeUnifiedMainWindow(saveFrame: true)
            if !winampDockController.isClusterVisible {
                if !winampDockController.isMediaLibraryOpen {
                    store.exitBackgroundLowMemoryMode()
                } else {
                    store.isMainWindowVisible = true
                    store.isWindowOccluded = false
                    store.updateMeterActivation()
                }
            } else if store.isMiniPlayerVisible {
                winampDockController.toggleShadeMiniMode()
            }
            let center = savedCompactFrames[.modern].map { NSPoint(x: $0.midX, y: $0.midY) }
            winampDockController.showCluster(anchorCenter: center)
            currentPlayerFamily = .winamp
            return
        }

        if winampDockController.isClusterVisible || winampDockController.isMediaLibraryOpen {
            winampDockController.hideCluster(preserveMediaLibraryPreference: true)
        }

        // Option B single-window morph: returning to Hardware Deck closes the fused Library window cleanly first.
        if skin.isSingleWindowHardware && (hardwareLibraryWindow != nil || store.isHardwareLibraryExpanded) {
            hardwareDeckHiddenForLibrary = false
            closeHardwareLibraryWindow(
                saveFrame: true,
                preserveExpansionFlag: false,
                restoreHardwareDeck: false,
                allowBackgroundLowMemory: false
            )
        }

        if let win = mainWindow {
            hardwareDeckHiddenForLibrary = false
            if store.isMiniPlayerVisible {
                exitMiniMode(for: win)
            }
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
            store.isMainWindowVisible = true
            updateAggregateWindowOcclusion()
            if skin.isModernDeck {
                store.prepareLibraryWindowForDisplay()
            } else {
                store.ensureCurrentTrackArtworkLoaded()
            }
            store.updateMeterActivation()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        store.isMiniPlayerVisible = false
        store.exitBackgroundLowMemoryMode()
        if skin.isModernDeck || store.isHardwareLibraryExpanded {
            store.prepareLibraryWindowForDisplay()
        }

        let initialFrame = computeFrameForMainWindow(skin: skin, family: family, expandedHardwareWing: false, anchorScreen: NSScreen.main)
        let minSize = computeMinSize(skin: skin, expandedHardwareWing: false)

        let win: NSWindow
        if skin.isSingleWindowHardware {
            // Borderless transparent floating hardware chassis + optional compact Companion console!
            let bw = BorderlessKeyableWindow(
                contentRect: initialFrame,
                styleMask: [.borderless, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            bw.title = "TapeAmp"
            bw.isOpaque = false
            bw.backgroundColor = .clear
            bw.hasShadow = false // Authentic per-module shadows rendered directly in SwiftUI!
            bw.isMovableByWindowBackground = true
            bw.level = store.isHardwareDeckPinnedOnTop ? .floating : .normal
            bw.isReleasedWhenClosed = false
            bw.delegate = self
            win = bw
        } else {
            let tw = NSWindow(
                contentRect: initialFrame,
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            tw.title = "TapeAmp"
            tw.titleVisibility = .hidden
            tw.titlebarAppearsTransparent = true
            tw.minSize = minSize
            tw.isReleasedWhenClosed = false
            tw.delegate = self
            win = tw
        }

        let hosting = NSHostingController(rootView: PlayerDeckRootView(store: store))
        // CRITICAL macOS performance guard: stop NSHostingController from re-running full-tree sizeThatFits on every child state change!
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: initialFrame.size)
        if skin.isSingleWindowHardware {
            hosting.view.wantsLayer = true
            hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        }
        win.contentViewController = hosting
        win.setFrame(initialFrame, display: true)
        if savedCompactFrames[family] == nil {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        mainWindow = win
        currentPlayerFamily = family
        store.isMainWindowVisible = true
        store.isLibraryWindowVisible = skin.isModernDeck || (hardwareLibraryWindow != nil)
        store.isWindowOccluded = false
        store.updateMeterActivation()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applyHardwareWindowLevelIfNeeded() {
        guard let win = mainWindow, !store.isMiniPlayerVisible else { return }
        if store.activeSkin.isSingleWindowHardware {
            win.level = store.isHardwareDeckPinnedOnTop ? .floating : .normal
        } else {
            win.level = .normal
        }
    }

    // MARK: - Single-Window Morphed Hardware Library Window (`⌘L`, Built-in Mini Transport Bar)

    private func openOrFocusHardwareLibraryWindow() {
        guard store.activeSkin.isSingleWindowHardware else { return }

        // Option B: Smoothly tuck the Hardware Deck out of sight while Library (+ bottom Mini Transport Bar) owns the stage.
        if let deckWin = mainWindow, deckWin.isVisible {
            if store.isMiniPlayerVisible {
                savedMiniWindowOrigin = deckWin.frame.origin
            } else if let family = currentPlayerFamily {
                savedCompactFrames[family] = deckWin.frame
            }
            deckWin.orderOut(nil)
            store.isMainWindowVisible = false
            hardwareDeckHiddenForLibrary = true
        } else if mainWindow != nil {
            hardwareDeckHiddenForLibrary = true
        }

        if let existing = hardwareLibraryWindow {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
            store.isLibraryWindowVisible = true
            updateAggregateWindowOcclusion()
            store.prepareLibraryWindowForDisplay()
            store.updateMeterActivation()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        store.exitBackgroundLowMemoryMode()
        store.prepareLibraryWindowForDisplay()

        let anchorScreen = mainWindow?.screen ?? NSScreen.main
        let visible = anchorScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultSize = NSSize(
            width: min(1140, visible.width - 60),
            height: min(720, visible.height - 60)
        )
        let initialFrame: NSRect
        if let saved = savedHardwareLibraryFrame {
            initialFrame = clampFrameToScreen(saved, screen: anchorScreen)
        } else {
            initialFrame = clampFrameToScreen(
                NSRect(
                    x: visible.midX - defaultSize.width / 2,
                    y: visible.midY - defaultSize.height / 2,
                    width: defaultSize.width,
                    height: defaultSize.height
                ),
                screen: anchorScreen
            )
        }

        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "TapeAmp 曲库"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 860, height: 540)
        win.isReleasedWhenClosed = false
        win.delegate = self

        let hosting = NSHostingController(
            rootView: LibraryWindowView(store: store, presentation: .hardwareStandalone)
        )
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: initialFrame.size)
        win.contentViewController = hosting
        win.setFrame(initialFrame, display: true)
        win.makeKeyAndOrderFront(nil)

        hardwareLibraryWindow = win
        store.isLibraryWindowVisible = true
        store.isWindowOccluded = false
        store.updateMeterActivation()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeHardwareLibraryWindow(
        saveFrame: Bool,
        preserveExpansionFlag: Bool,
        restoreHardwareDeck: Bool = true,
        allowBackgroundLowMemory: Bool = true
    ) {
        if let win = hardwareLibraryWindow {
            if saveFrame {
                savedHardwareLibraryFrame = win.frame
            }
            win.orderOut(nil)
            win.contentViewController = nil
            hardwareLibraryWindow = nil
        }
        if !preserveExpansionFlag && store.isHardwareLibraryExpanded {
            store.isHardwareLibraryExpanded = false
        }
        if !store.activeSkin.isModernDeck && store.activeSkin != .winampClassic {
            store.isLibraryWindowVisible = false
        }

        if restoreHardwareDeck && store.activeSkin.isSingleWindowHardware && hardwareDeckHiddenForLibrary {
            hardwareDeckHiddenForLibrary = false
            if let deckWin = mainWindow {
                if deckWin.isMiniaturized { deckWin.deminiaturize(nil) }
                deckWin.makeKeyAndOrderFront(nil)
                store.isMainWindowVisible = true
                updateAggregateWindowOcclusion()
                store.ensureCurrentTrackArtworkLoaded()
                store.updateMeterActivation()
                NSApp.activate(ignoringOtherApps: true)
                return
            } else {
                openOrFocusMainWindow()
                return
            }
        }

        updateAggregateWindowOcclusion()
        if allowBackgroundLowMemory && !isAnyPrimaryWindowOpen {
            store.enterBackgroundLowMemoryMode()
        }
    }

    private func updateAggregateWindowOcclusion() {
        let mainVisible = mainWindow.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false
        let libVisible = hardwareLibraryWindow.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false
        let winampVisible = winampDockController.isClusterVisible || winampDockController.isMediaLibraryOpen
        let occluded = !(mainVisible || libVisible || winampVisible)
        if store.isWindowOccluded != occluded {
            store.isWindowOccluded = occluded
        }
    }

    private func closeMainWindowGracefully() {
        guard mainWindow != nil else { return }
        closeUnifiedMainWindow(saveFrame: true)
        if !isAnyPrimaryWindowOpen {
            store.enterBackgroundLowMemoryMode()
        }
    }

    public func openOrFocusPlayerWindow() {
        openOrFocusMainWindow()
    }

    // MARK: - Library Open / Toggle (`⌘L`)

    public func openLibraryView() {
        if store.activeSkin == .winampClassic {
            openOrFocusWinampLibraryWindow()
            return
        }
        if store.activeSkin.isSingleWindowHardware {
            if !store.isHardwareLibraryExpanded {
                store.isHardwareLibraryExpanded = true
            } else {
                openOrFocusHardwareLibraryWindow()
            }
            return
        }
        if mainWindow == nil {
            openOrFocusMainWindow()
            return
        }
        if store.isMiniPlayerVisible, let win = mainWindow {
            exitMiniMode(for: win)
        }
        if store.showImmersiveView {
            withAnimation(.easeInOut(duration: 0.22)) {
                store.showImmersiveView = false
            }
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func toggleLibraryWindow() {
        if store.activeSkin == .winampClassic {
            winampDockController.toggleMediaLibrary()
            return
        }

        if store.activeSkin.isSingleWindowHardware {
            store.isHardwareLibraryExpanded.toggle()
            return
        }

        if mainWindow == nil {
            openOrFocusMainWindow()
            return
        }
        if store.isMiniPlayerVisible, let win = mainWindow {
            exitMiniMode(for: win)
        }

        if store.showImmersiveView {
            withAnimation(.easeInOut(duration: 0.22)) {
                store.showImmersiveView = false
            }
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Winamp 6th Borderless Magnetic Media Library Module (`ML`)

    private func openOrFocusWinampLibraryWindow() {
        guard store.activeSkin == .winampClassic else { return }
        if !winampDockController.isClusterVisible && !winampDockController.isMediaLibraryOpen {
            store.exitBackgroundLowMemoryMode()
        }
        winampDockController.openOrFocusMediaLibrary()
    }

    private func closeWinampLibraryWindow() {
        guard winampDockController.isMediaLibraryOpen || winampDockController.dockState.isMediaLibraryVisible else { return }
        winampDockController.closeMediaLibrary()
        if !isAnyPrimaryWindowOpen {
            store.enterBackgroundLowMemoryMode()
        }
    }

    private func closeUnifiedMainWindow(saveFrame: Bool) {
        guard let win = mainWindow else { return }
        if saveFrame {
            if store.isMiniPlayerVisible {
                savedMiniWindowOrigin = win.frame.origin
                store.isMiniPlayerVisible = false
            } else if let family = currentPlayerFamily {
                savedCompactFrames[family] = win.frame
            }
        }
        win.orderOut(nil)
        win.contentViewController = nil
        mainWindow = nil
        store.isMainWindowVisible = false
        if store.activeSkin.isModernDeck {
            store.isLibraryWindowVisible = false
        }
    }

    private func handleWinampClusterClosed() {
        store.isMainWindowVisible = false
        if !winampDockController.isMediaLibraryOpen {
            store.enterBackgroundLowMemoryMode()
        }
    }

    private func openAudioSettings() {
        if !isAnyPrimaryWindowOpen {
            openOrFocusMainWindow()
        }
        store.showAudioSettingsSheet = true
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openUpdateWindow(triggerCheck: Bool) {
        updateWindowController.open(triggerCheck: triggerCheck)
    }

    // MARK: - Compact 2-State Borderless Hardware Geometry (Solo vs. Deck + Companion)

    private func computeBorderlessHardwareSize(for skin: SkinKind, screen: NSScreen? = nil) -> NSSize {
        let margin = skin.hardwareShadowMargin
        let chassis = skin.soloHardwareChassisSize
        let screenW = (screen ?? mainWindow?.screen ?? NSScreen.main)?.visibleFrame.width ?? 1512
        if abs(store.activeHardwareScreenWidth - screenW) > 1 {
            store.activeHardwareScreenWidth = screenW
        }

        let contentW: CGFloat
        let contentH: CGFloat

        if store.isHardwarePeripheralHidden {
            contentW = chassis.width
            contentH = chassis.height
        } else {
            let periph = skin.compactPeripheralSize
            contentW = chassis.width + skin.hardwareCompanionGap + periph.width
            contentH = max(chassis.height, periph.height)
        }
        return NSSize(width: ceil(contentW + margin * 2), height: ceil(contentH + margin * 2))
    }

    private func adaptMainWindowForHardwareDockLayout(animated: Bool) {
        guard store.activeSkin.isSingleWindowHardware,
              !store.isMiniPlayerVisible,
              let win = mainWindow else { return }
        let skin = store.activeSkin
        let targetSize = computeBorderlessHardwareSize(for: skin, screen: win.screen)
        let targetOrigin = NSPoint(
            x: win.frame.minX,
            y: win.frame.maxY - targetSize.height
        )
        let clamped = clampFrameToScreen(NSRect(origin: targetOrigin, size: targetSize), screen: win.screen)

        isProgrammaticWindowFrameChange = true
        defer { isProgrammaticWindowFrameChange = false }

        if animated {
            win.setFrame(clamped, display: true, animate: true)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            win.setFrame(clamped, display: true, animate: false)
            win.contentView?.layoutSubtreeIfNeeded()
            NSAnimationContext.endGrouping()
            CATransaction.commit()
        }
    }

    private func computeMinSize(skin: SkinKind, expandedHardwareWing: Bool) -> NSSize {
        if skin.isSingleWindowHardware {
            return computeBorderlessHardwareSize(for: skin)
        }
        return skin.minPlayerWindowSize
    }

    private func computeFrameForMainWindow(
        skin: SkinKind,
        family: PlayerWindowFamily,
        expandedHardwareWing: Bool,
        anchorScreen: NSScreen?
    ) -> NSRect {
        let visible = anchorScreen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1512, height: 915)
        if skin.isSingleWindowHardware {
            let sz = computeBorderlessHardwareSize(for: skin, screen: anchorScreen)
            if let saved = savedCompactFrames[family] {
                let origin = NSPoint(x: saved.minX, y: saved.maxY - sz.height)
                return clampFrameToScreen(NSRect(origin: origin, size: sz), screen: anchorScreen)
            }
            return clampFrameToScreen(
                NSRect(x: visible.midX - sz.width / 2, y: visible.midY - sz.height / 2, width: sz.width, height: sz.height),
                screen: anchorScreen
            )
        }
        if let saved = savedCompactFrames[family] {
            return clampFrameToScreen(saved, screen: anchorScreen)
        }
        let sz = skin.defaultPlayerWindowSize
        return clampFrameToScreen(
            NSRect(x: visible.midX - sz.width / 2, y: visible.midY - sz.height / 2, width: sz.width, height: sz.height),
            screen: anchorScreen
        )
    }

    // MARK: - Skin Transition & Per-Family Window Sizing

    private func handleSkinChanged(_ skin: SkinKind) {
        store.beginSkinTransitionInputGuard(duration: 0.45)
        defer { store.beginSkinTransitionInputGuard(duration: 0.45) }
        let newFamily = PlayerWindowFamily.from(skin)

        // Switching TO Winamp 5-module cluster
        if skin == .winampClassic {
            var anchorCenter: NSPoint? = savedCompactFrames[.modern].map { NSPoint(x: $0.midX, y: $0.midY) }
            if let win = mainWindow {
                anchorCenter = NSPoint(x: win.frame.midX, y: win.frame.midY)
                closeUnifiedMainWindow(saveFrame: true)
            }
            hardwareDeckHiddenForLibrary = false
            closeHardwareLibraryWindow(
                saveFrame: true,
                preserveExpansionFlag: true,
                restoreHardwareDeck: false,
                allowBackgroundLowMemory: false
            )
            store.showImmersiveView = false
            store.isMiniPlayerVisible = false
            currentPlayerFamily = .winamp
            winampDockController.showCluster(anchorCenter: anchorCenter)
            store.ensureCurrentTrackArtworkLoaded()
            return
        }

        // Leaving Winamp -> hide Winamp cluster cleanly WITHOUT releasing active library memory or forgetting ML open state
        if winampDockController.isClusterVisible || winampDockController.isMediaLibraryOpen {
            winampDockController.hideCluster(preserveMediaLibraryPreference: true)
        }

        if skin.isModernDeck {
            hardwareDeckHiddenForLibrary = false
            closeHardwareLibraryWindow(
                saveFrame: true,
                preserveExpansionFlag: true,
                restoreHardwareDeck: false,
                allowBackgroundLowMemory: false
            )
            store.isLibraryWindowVisible = true
        } else {
            store.showImmersiveView = false
            store.isLibraryWindowVisible = store.isHardwareLibraryExpanded
        }

        // If already in Mini Mode, simply adapt mini size cleanly
        if store.isMiniPlayerVisible, let win = mainWindow {
            currentPlayerFamily = newFamily
            adaptMiniWindowSizeIfNeeded(for: skin)
            if skin.isSingleWindowHardware && store.isHardwareLibraryExpanded {
                openOrFocusHardwareLibraryWindow()
            } else {
                win.makeKeyAndOrderFront(nil)
            }
            return
        }

        if let win = mainWindow {
            let needsBorderless = skin.isSingleWindowHardware
            let currentlyBorderless = (win is BorderlessKeyableWindow)
            if needsBorderless != currentlyBorderless {
                // Swap cleanly between Standard Titled Modern Window <-> Transparent Borderless Hardware Window!
                let anchorCenter = NSPoint(x: win.frame.midX, y: win.frame.midY)
                let screen = win.screen
                closeUnifiedMainWindow(saveFrame: true)
                currentPlayerFamily = newFamily
                openOrFocusMainWindow()
                if let recreated = mainWindow {
                    let sz = recreated.frame.size
                    let centered = clampFrameToScreen(
                        NSRect(x: anchorCenter.x - sz.width / 2, y: anchorCenter.y - sz.height / 2, width: sz.width, height: sz.height),
                        screen: screen
                    )
                    recreated.setFrame(centered, display: true)
                }
                if skin.isSingleWindowHardware && store.isHardwareLibraryExpanded {
                    openOrFocusHardwareLibraryWindow()
                }
            } else if needsBorderless {
                // Borderless Hardware -> Borderless Hardware: atomic zero-flicker frame update to new skin's silhouette!
                let targetSize = computeBorderlessHardwareSize(for: skin, screen: win.screen)
                let targetFrame = clampFrameToScreen(
                    NSRect(x: win.frame.minX, y: win.frame.maxY - targetSize.height, width: targetSize.width, height: targetSize.height),
                    screen: win.screen
                )
                isProgrammaticWindowFrameChange = true
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0
                win.setFrame(targetFrame, display: true, animate: false)
                win.contentView?.layoutSubtreeIfNeeded()
                NSAnimationContext.endGrouping()
                CATransaction.commit()
                isProgrammaticWindowFrameChange = false
                win.level = store.isHardwareDeckPinnedOnTop ? .floating : .normal
                currentPlayerFamily = newFamily
                if store.isHardwareLibraryExpanded {
                    openOrFocusHardwareLibraryWindow()
                } else {
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    win.makeKeyAndOrderFront(nil)
                    store.isMainWindowVisible = true
                    updateAggregateWindowOcclusion()
                    store.updateMeterActivation()
                    NSApp.activate(ignoringOtherApps: true)
                }
            } else {
                let expanded = false
                win.minSize = computeMinSize(skin: skin, expandedHardwareWing: expanded)
                win.level = .normal
                currentPlayerFamily = newFamily
                if win.isMiniaturized { win.deminiaturize(nil) }
                win.makeKeyAndOrderFront(nil)
                store.isMainWindowVisible = true
                updateAggregateWindowOcclusion()
                store.prepareLibraryWindowForDisplay()
                store.updateMeterActivation()
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            currentPlayerFamily = newFamily
            openOrFocusMainWindow()
            if skin.isSingleWindowHardware && store.isHardwareLibraryExpanded {
                openOrFocusHardwareLibraryWindow()
            }
        }
        store.ensureAlbumsLoadedForRackSkinIfNeeded()
        store.ensureCurrentTrackArtworkLoaded()
    }

    private func clampFrameToScreen(_ frame: NSRect, screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var r = frame
        r.size.width = min(r.size.width, visible.width - 24)
        r.size.height = min(r.size.height, visible.height - 24)
        r.origin.x = max(visible.minX + 12, min(visible.maxX - r.size.width - 12, r.origin.x))
        r.origin.y = max(visible.minY + 12, min(visible.maxY - r.size.height - 12, r.origin.y))
        return r
    }

    // MARK: - Unified Compact Horizontal Mini-Mode Morph (All Non-Winamp Skins)

    private func preferredMiniSize(for skin: SkinKind) -> NSSize {
        return NSSize(width: 404, height: 64)
    }

    public func toggleMiniMode() {
        if store.activeSkin == .winampClassic {
            if !winampDockController.isClusterVisible {
                openOrFocusMainWindow()
            }
            winampDockController.toggleShadeMiniMode()
            return
        }
        if store.activeSkin.isSingleWindowHardware && hardwareLibraryWindow != nil {
            hardwareDeckHiddenForLibrary = false
            closeHardwareLibraryWindow(
                saveFrame: true,
                preserveExpansionFlag: false,
                restoreHardwareDeck: false,
                allowBackgroundLowMemory: false
            )
        }
        if mainWindow == nil {
            openOrFocusMainWindow()
        }
        guard let win = mainWindow else { return }
        if !win.isVisible {
            win.makeKeyAndOrderFront(nil)
            store.isMainWindowVisible = true
        }
        if store.isMiniPlayerVisible {
            exitMiniMode(for: win)
        } else {
            enterMiniMode(for: win)
        }
    }

    private func enterMiniMode(for win: NSWindow) {
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
            return
        }
        let family = PlayerWindowFamily.from(store.activeSkin)
        savedCompactFrames[family] = win.frame
        let targetSize = preferredMiniSize(for: store.activeSkin)
        let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var origin: NSPoint
        if let saved = savedMiniWindowOrigin,
           visible.intersects(NSRect(origin: saved, size: targetSize)) {
            origin = saved
        } else {
            origin = NSPoint(
                x: win.frame.maxX - targetSize.width,
                y: win.frame.maxY - targetSize.height
            )
        }
        origin.x = max(visible.minX + 12, min(visible.maxX - targetSize.width - 12, origin.x))
        origin.y = max(visible.minY + 12, min(visible.maxY - targetSize.height - 12, origin.y))

        store.showSkinPopover = false
        store.isMiniPlayerVisible = true

        setTrafficLightsHidden(true, on: win)
        win.styleMask.remove(.resizable)
        win.minSize = targetSize
        win.maxSize = targetSize
        win.level = .floating
        win.hasShadow = true
        win.isMovableByWindowBackground = true
        win.setFrame(NSRect(origin: origin, size: targetSize), display: true, animate: true)
        store.ensureCurrentTrackArtworkLoaded()
    }

    private func exitMiniMode(for win: NSWindow) {
        savedMiniWindowOrigin = win.frame.origin
        let skin = store.activeSkin
        let family = PlayerWindowFamily.from(skin)
        let targetFrame = computeFrameForMainWindow(skin: skin, family: family, expandedHardwareWing: false, anchorScreen: win.screen)
        let minSz = computeMinSize(skin: skin, expandedHardwareWing: false)

        win.level = (skin.isSingleWindowHardware && store.isHardwareDeckPinnedOnTop) ? .floating : .normal
        win.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        if win is BorderlessKeyableWindow {
            win.isMovableByWindowBackground = true
            win.minSize = NSSize(width: 240, height: 240)
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
        } else {
            win.isMovableByWindowBackground = false
            win.minSize = minSz
            win.styleMask.insert(.resizable)
            setTrafficLightsHidden(false, on: win)
        }
        store.isMiniPlayerVisible = false

        win.setFrame(targetFrame, display: true, animate: true)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func adaptMiniWindowSizeIfNeeded(for skin: SkinKind) {
        guard store.isMiniPlayerVisible, let win = mainWindow else { return }
        let targetSize = preferredMiniSize(for: skin)
        let origin = NSPoint(
            x: win.frame.maxX - targetSize.width,
            y: win.frame.maxY - targetSize.height
        )
        let clamped = clampFrameToScreen(NSRect(origin: origin, size: targetSize), screen: win.screen)
        win.minSize = targetSize
        win.maxSize = targetSize
        win.setFrame(clamped, display: true, animate: true)
    }

    private func setTrafficLightsHidden(_ hidden: Bool, on window: NSWindow) {
        window.standardWindowButton(.closeButton)?.isHidden = hidden
        window.standardWindowButton(.miniaturizeButton)?.isHidden = hidden
        window.standardWindowButton(.zoomButton)?.isHidden = hidden
    }

    // MARK: - Energy Hard Rule #1: Occlusion & Window Lifecycle Delegates

    public func windowDidMove(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win === hardwareLibraryWindow {
            savedHardwareLibraryFrame = win.frame
        }
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = notification.object as? NSWindow,
              (win === mainWindow || win === hardwareLibraryWindow) else { return }
        updateAggregateWindowOcclusion()
    }

    public func windowDidMiniaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow,
              (win === mainWindow || win === hardwareLibraryWindow) else { return }
        updateAggregateWindowOcclusion()
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow,
              (win === mainWindow || win === hardwareLibraryWindow) else { return }
        updateAggregateWindowOcclusion()
    }

    @objc private func handleAppDidHide() {
        if !store.isWindowOccluded { store.isWindowOccluded = true }
    }

    @objc private func handleAppDidUnhide() {
        updateAggregateWindowOcclusion()
        store.syncVolumeFromSystem()
    }

    @objc private func handleAppDidBecomeActive() {
        store.setAppActive(true)
        store.syncVolumeFromSystem()
        store.updateCoordinator.checkIfOverdueOnActivation()
    }

    @objc private func handleAppDidResignActive() {
        store.setAppActive(false)
    }

    /// Closing main window keeps audio playing silently in low-memory background mode (~20 MB RSS).
    /// Closing hardwareLibraryWindow restores the morphed Hardware Deck seamlessly (Option B).
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === hardwareLibraryWindow {
            closeHardwareLibraryWindow(saveFrame: true, preserveExpansionFlag: false, restoreHardwareDeck: true)
            return false
        }
        if sender === mainWindow {
            closeUnifiedMainWindow(saveFrame: true)
            if !isAnyPrimaryWindowOpen {
                store.enterBackgroundLowMemoryMode()
            }
            return false
        }
        return true
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let libWin = hardwareLibraryWindow {
            if libWin.isMiniaturized { libWin.deminiaturize(nil) }
            libWin.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        if !flag || store.isMiniPlayerVisible {
            openOrFocusMainWindow()
        }
        return true
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        store?.handleDroppedURLs(urls)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        store?.flushPersistedPlayQueueNow()
        store?.audioEngine.stop()
    }

    // MARK: - Main Menu Actions

    @objc private func menuOpenOrToggleLibrary() {
        toggleLibraryWindow()
    }

    @objc private func menuFocusPlayer() {
        openOrFocusMainWindow()
    }

    @objc private func menuOpenAudioSettings() {
        openAudioSettings()
    }

    @objc private func menuCheckForUpdates() {
        let shouldTriggerCheck = (store.updateCoordinator.availableRelease == nil)
        openUpdateWindow(triggerCheck: shouldTriggerCheck)
    }

    @objc private func menuImportLocalFolder() {
        store.pickAndImportLocalFolder()
    }

    @objc private func menuSelectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        store.switchSkin(to: SkinKind.fromPersisted(raw), clearCustomTheme: true, deferred: false)
    }

    @objc private func menuToggleSkinPopover() {
        if store.activeSkin == .winampClassic && winampDockController.isClusterVisible {
            winampDockController.toggleSkinPopover()
        } else if store.activeSkin.isModernDeck {
            if mainWindow == nil || store.isMiniPlayerVisible {
                openOrFocusMainWindow()
            }
            store.librarySkinPopoverToggleToken &+= 1
        } else {
            if mainWindow == nil || store.isMiniPlayerVisible || hardwareLibraryWindow != nil {
                openOrFocusMainWindow()
            }
            store.librarySkinPopoverToggleToken &+= 1
        }
    }

    @objc private func menuToggleMiniPlayer() {
        toggleMiniMode()
    }

    @objc private func menuFocusSearch() {
        if store.activeSkin == .winampClassic {
            winampDockController.focusMediaLibrarySearch()
        } else if store.activeSkin.isSingleWindowHardware {
            let libraryIsKey = hardwareLibraryWindow?.isKeyWindow == true
            if libraryIsKey {
                store.searchFocusToken &+= 1
            } else if !store.isHardwarePeripheralHidden && !store.isMiniPlayerVisible {
                store.hardwareSubTab = .queue
                DispatchQueue.main.async { [weak self] in
                    self?.store.queueSearchFocusToken &+= 1
                }
            } else {
                openLibraryView()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.store.searchFocusToken &+= 1
                }
            }
        } else if store.activeSkin == .hifiStudio || store.showImmersiveView || store.activeRightPanel == .queue {
            store.queueSearchFocusToken &+= 1
        } else {
            store.searchFocusToken &+= 1
        }
    }

    @objc private func menuOpenTagEditor() {
        if !store.selectedTrackIDs.isEmpty {
            store.openTagEditor(trackIDs: Array(store.selectedTrackIDs))
        } else if let cur = store.currentTrack {
            store.openTagEditor(for: [cur])
        } else if !store.tracks.isEmpty {
            store.openTagEditor(for: Array(store.tracks.prefix(200)))
        }
    }

    @objc private func menuSelectAppIcon(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = AppIconStyle(rawValue: raw) else { return }
        store.appIconStyle = style
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === appMenuRef {
            if let rel = store?.updateCoordinator.availableRelease {
                checkUpdatesMenuItem?.title = "更新可用（v\(rel.version.normalizedString)）…"
            } else {
                checkUpdatesMenuItem?.title = "检查更新…"
            }
            return
        }
        guard menu === appearanceMenuRef else { return }
        // Easter Egg: reveal Dock App Icon submenu ONLY when holding Option (⌥) while opening the 外观 menu.
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        appearanceDockIconSeparator?.isHidden = !optionHeld
        appearanceDockIconItem?.isHidden = !optionHeld
        if optionHeld, let sub = appearanceDockIconItem?.submenu {
            for item in sub.items {
                if let raw = item.representedObject as? String,
                   let style = AppIconStyle(rawValue: raw) {
                    item.state = (style == store?.appIconStyle) ? .on : .off
                }
            }
        }
    }

    private func applyAppIcon(_ style: AppIconStyle) {
        if let img = style.loadNSImage() {
            NSApp.applicationIconImage = img
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.delegate = self
        appMenuRef = appMenu
        appMenu.addItem(withTitle: "关于 TapeAmp", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let checkUpdatesItem = NSMenuItem(title: "检查更新…", action: #selector(menuCheckForUpdates), keyEquivalent: "")
        checkUpdatesItem.target = self
        checkUpdatesMenuItem = checkUpdatesItem
        appMenu.addItem(checkUpdatesItem)
        appMenu.addItem(.separator())
        let audioSettingsItem = NSMenuItem(title: "声音与均衡器设置…", action: #selector(menuOpenAudioSettings), keyEquivalent: ",")
        audioSettingsItem.target = self
        appMenu.addItem(audioSettingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 TapeAmp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "文件")
        let importItem = NSMenuItem(title: "导入本地音乐文件夹…", action: #selector(menuImportLocalFolder), keyEquivalent: "o")
        importItem.target = self
        fileMenu.addItem(importItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu

        // Edit Menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let findItem = NSMenuItem(title: "搜索歌曲", action: #selector(menuFocusSearch), keyEquivalent: "f")
        findItem.target = self
        editMenu.addItem(findItem)
        let editTagsItem = NSMenuItem(title: "编辑元信息…", action: #selector(menuOpenTagEditor), keyEquivalent: "i")
        editTagsItem.target = self
        editMenu.addItem(editTagsItem)
        editMenuItem.submenu = editMenu

        // Appearance Menu (外观)
        let appearanceMenuItem = NSMenuItem()
        mainMenu.addItem(appearanceMenuItem)
        let appearanceMenu = NSMenu(title: "外观")
        appearanceMenu.delegate = self
        appearanceMenuRef = appearanceMenu
        let togglePop = NSMenuItem(title: "切换皮肤外观面板", action: #selector(menuToggleSkinPopover), keyEquivalent: "T")
        togglePop.keyEquivalentModifierMask = [.command, .shift]
        togglePop.target = self
        appearanceMenu.addItem(togglePop)
        appearanceMenu.addItem(.separator())
        for skin in SkinKind.allCases {
            let item = NSMenuItem(title: skin.rawValue, action: #selector(menuSelectSkin(_:)), keyEquivalent: "")
            item.representedObject = skin.rawValue
            item.target = self
            appearanceMenu.addItem(item)
        }
        let iconSep = NSMenuItem.separator()
        iconSep.isHidden = true
        appearanceDockIconSeparator = iconSep
        appearanceMenu.addItem(iconSep)

        let iconSubmenuItem = NSMenuItem(title: "Dock 应用图标", action: nil, keyEquivalent: "")
        iconSubmenuItem.isHidden = true
        let iconSubmenu = NSMenu(title: "Dock 应用图标")
        for iconStyle in AppIconStyle.allCases {
            let item = NSMenuItem(title: "\(iconStyle.rawValue)（\(iconStyle.subtitle)）", action: #selector(menuSelectAppIcon(_:)), keyEquivalent: "")
            item.representedObject = iconStyle.rawValue
            item.target = self
            iconSubmenu.addItem(item)
        }
        iconSubmenuItem.submenu = iconSubmenu
        appearanceDockIconItem = iconSubmenuItem
        appearanceMenu.addItem(iconSubmenuItem)

        appearanceMenu.addItem(.separator())
        let miniItem = NSMenuItem(title: "切换迷你模式", action: #selector(menuToggleMiniPlayer), keyEquivalent: "M")
        miniItem.keyEquivalentModifierMask = [.command, .shift]
        miniItem.target = self
        appearanceMenu.addItem(miniItem)
        appearanceMenuItem.submenu = appearanceMenu

        // Window Menu (窗口 — Dual-Window Ergonomics: ⌘1 Player, ⌘L Library)
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        let showPlayerItem = NSMenuItem(title: "显示播放端", action: #selector(menuFocusPlayer), keyEquivalent: "1")
        showPlayerItem.target = self
        windowMenu.addItem(showPlayerItem)

        let openLibItem = NSMenuItem(title: "打开曲库管理", action: #selector(menuOpenOrToggleLibrary), keyEquivalent: "l")
        openLibItem.target = self
        windowMenu.addItem(openLibItem)
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}
