import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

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
// 2. Skin-Adaptive Single-Window Mini Player View (All 11 Skins!)
// ============================================================================

public struct MiniPlayerContentView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        SkinRegistry.shared.descriptor(for: store.activeSkin).makeMiniView(store)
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
        let pal = SkinPalette.resolve(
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
                    secondaryText: pal.secondaryText
                ) {
                    store.onToggleMiniPlayer?()
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.currentTrack?.title ?? "TapeAmp")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(pal.primaryText)
                        .lineLimit(1)
                    Text(store.currentTrack.map { "\($0.artist) · \($0.specBadge)" } ?? "未在播放")
                        .font(.system(size: 10.5))
                        .foregroundColor(pal.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    if let track = store.currentTrack {
                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 12))
                                .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : pal.secondaryText)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                    }

                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(pal.primaryText)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 27))
                            .foregroundColor(pal.accent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("播放 / 暂停")

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(pal.primaryText)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    Button(action: { store.toggleMute() }) {
                        Image(systemName: store.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundColor(store.volume <= 0.001 ? pal.accent : pal.secondaryText)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.volume <= 0.001 ? "恢复音量" : "点击静音")

                    DesktopLyricsBadgeButton(
                        store: store,
                        accent: pal.accent,
                        secondaryText: pal.secondaryText
                    )

                    Rectangle()
                        .fill(pal.border)
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 1)

                    Button(action: { store.onToggleLibraryWindow?() }) {
                        Image(systemName: store.isLibraryWindowVisible ? "books.vertical.fill" : "books.vertical")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(store.isLibraryWindowVisible ? pal.accent : pal.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(pal.cardSurface)
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开 / 隐藏独立曲库管理 (⌘L)")

                    Button(action: { store.onToggleMiniPlayer?() }) {
                        Image(systemName: "pip.exit")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(pal.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(pal.cardSurface)
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("还原播放端窗口 (⌘⇧M)")
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(pal.windowBackground)
        .ignoresSafeArea()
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
                Rectangle().fill(border).frame(height: isHovered ? 4.5 : 2.5)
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
        .frame(height: 6)
    }
}

private struct MiniExpandableCoverThumb: View {
    let image: NSImage?
    let cardSurface: Color
    let secondaryText: Color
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
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("点击还原播放端窗口")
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

    public init(
        store: TapeAmpStore,
        onFocusPlayer: @escaping () -> Void,
        onToggleLibrary: @escaping () -> Void,
        onToggleMini: @escaping () -> Void,
        onOpenAudioSettings: @escaping () -> Void
    ) {
        self.store = store
        self.onFocusPlayer = onFocusPlayer
        self.onToggleLibrary = onToggleLibrary
        self.onToggleMini = onToggleMini
        self.onOpenAudioSettings = onOpenAudioSettings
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
    /// Single unified main window hosting all 8 non-Winamp skins (Modern Library+Immersive OR Hardware Deck+Option 2A Companion Console).
    private var mainWindow: NSWindow?
    private var savedCompactFrames: [PlayerWindowFamily: NSRect] = [:]
    private var savedExpandedHardwareFrame: NSRect?
    private var preExpandCompactOriginX: CGFloat?
    private var isProgrammaticWindowFrameChange: Bool = false
    private var currentPlayerFamily: PlayerWindowFamily?
    private var savedMiniWindowOrigin: NSPoint?

    private var desktopLyricsController: DesktopLyricsPanelController!
    private var menuBarController: MenuBarStatusController!
    private var winampDockController: WinampDesktopDockController!
    private var tagEditorController: TagEditorWindowController!
    private weak var appearanceMenuRef: NSMenu?
    private weak var appearanceDockIconSeparator: NSMenuItem?
    private weak var appearanceDockIconItem: NSMenuItem?

    private var isAnyPrimaryWindowOpen: Bool {
        mainWindow != nil || winampDockController.isClusterVisible || winampDockController.isMediaLibraryOpen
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
            onOpenAudioSettings: { [weak self] in self?.openAudioSettings() }
        )
        winampDockController = WinampDesktopDockController(store: store) { [weak self] in
            self?.handleWinampClusterClosed()
        }
        tagEditorController = TagEditorWindowController(store: store)

        store.onOpenTagEditor = { [weak self] tracks in
            self?.tagEditorController.open(tracks: tracks)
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
        store.onHardwareLibraryExpandedChanged = { [weak self] _ in
            self?.adaptMainWindowForHardwareDockLayout(animated: false)
        }
        store.onHardwareDockLayoutChanged = { [weak self] in
            self?.adaptMainWindowForHardwareDockLayout(animated: false)
        }
        store.onHardwareWindowResizeDelta = { [weak self] dx, dy in
            self?.resizeExpandedHardwareLibraryBy(dx: dx, dy: dy)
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
        let initialTrackCount = store.database.fetchStats().totalTracks
        if store.activeSkin == .winampClassic {
            openOrFocusMainWindow()
            if initialTrackCount == 0 {
                openOrFocusWinampLibraryWindow()
            }
        } else {
            if store.activeSkin.isSingleWindowHardware && initialTrackCount == 0 {
                store.isHardwareLibraryExpanded = true
            }
            openOrFocusMainWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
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

        if let win = mainWindow {
            if store.isMiniPlayerVisible {
                exitMiniMode(for: win)
            }
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
            store.isMainWindowVisible = true
            store.isWindowOccluded = !win.occlusionState.contains(.visible)
            if skin.isModernDeck || store.isHardwareLibraryExpanded {
                store.prepareLibraryWindowForDisplay()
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

        let isExpandedHardware = skin.isSingleWindowHardware && store.isHardwareLibraryExpanded
        let initialFrame = computeFrameForMainWindow(skin: skin, family: family, expandedHardwareWing: isExpandedHardware, anchorScreen: NSScreen.main)
        let minSize = computeMinSize(skin: skin, expandedHardwareWing: isExpandedHardware)

        let win: NSWindow
        if skin.isSingleWindowHardware {
            // Option C: Borderless transparent floating hardware chassis + magnetic dual-bay peripheral!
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
        if savedCompactFrames[family] == nil && (!isExpandedHardware || savedExpandedHardwareFrame == nil) {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        mainWindow = win
        currentPlayerFamily = family
        store.isMainWindowVisible = true
        store.isLibraryWindowVisible = skin.isModernDeck || store.isHardwareLibraryExpanded
        store.isWindowOccluded = false
        store.updateMeterActivation()
        NSApp.activate(ignoringOtherApps: true)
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
        if mainWindow == nil {
            if store.activeSkin.isSingleWindowHardware {
                store.isHardwarePeripheralHidden = false
                store.isHardwareLibraryExpanded = true
            }
            openOrFocusMainWindow()
            return
        }
        if store.isMiniPlayerVisible, let win = mainWindow {
            exitMiniMode(for: win)
        }
        if store.activeSkin.isModernDeck {
            if store.showImmersiveView {
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.showImmersiveView = false
                }
            }
        } else {
            if store.isHardwarePeripheralHidden {
                store.isHardwarePeripheralHidden = false
            }
            if !store.isHardwareLibraryExpanded {
                store.isHardwareLibraryExpanded = true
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

        if mainWindow == nil {
            if store.activeSkin.isSingleWindowHardware {
                store.isHardwarePeripheralHidden = false
                store.isHardwareLibraryExpanded = true
            }
            openOrFocusMainWindow()
            return
        }
        if store.isMiniPlayerVisible, let win = mainWindow {
            exitMiniMode(for: win)
        }

        if store.activeSkin.isModernDeck {
            if store.showImmersiveView {
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.showImmersiveView = false
                }
            }
            mainWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // 6+ Single-Window Hardware Skins: atomic zero-flicker expand/collapse of Option 2A dual-column Library!
            if store.isHardwarePeripheralHidden {
                store.isHardwarePeripheralHidden = false
                store.isHardwareLibraryExpanded = true
            } else {
                store.isHardwareLibraryExpanded.toggle()
            }
        }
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
                if (win is BorderlessKeyableWindow) && store.isHardwareLibraryExpanded {
                    savedExpandedHardwareFrame = win.frame
                } else {
                    savedCompactFrames[family] = win.frame
                }
            }
        }
        win.orderOut(nil)
        win.contentViewController = nil
        mainWindow = nil
        store.isMainWindowVisible = false
        if store.activeSkin != .winampClassic {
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

    // MARK: - Option 2A Borderless Hardware Three-State Geometry (Zero Hinge · Left-Anchored!)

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
        } else if store.isHardwareLibraryExpanded {
            let baseExpanded = skin.expandedLibraryPeripheralSize(forScreenWidth: screenW)
            let periphW = max(780, baseExpanded.width + store.hardwareLibraryExtraWidth)
            let periphH = max(468, baseExpanded.height + store.hardwareLibraryExtraHeight)
            contentW = chassis.width + skin.hardwareCompanionGap + periphW
            contentH = max(chassis.height, periphH)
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
        let isExpanding = store.isHardwareLibraryExpanded && !store.isHardwarePeripheralHidden

        // Anchor left hardware top-left position rock-solid!
        // If expanding near the right screen edge requires nudging left to fit on screen, remember the
        // pre-expand X so collapsing restores smoothly unless the user manually dragged the expanded window.
        var desiredX = win.frame.minX
        if !isExpanding, let restoreX = preExpandCompactOriginX {
            desiredX = restoreX
            preExpandCompactOriginX = nil
        }

        let targetOrigin = NSPoint(
            x: desiredX,
            y: win.frame.maxY - targetSize.height
        )
        let clamped = clampFrameToScreen(NSRect(origin: targetOrigin, size: targetSize), screen: win.screen)

        if isExpanding && clamped.minX < win.frame.minX - 1.0 {
            if preExpandCompactOriginX == nil {
                preExpandCompactOriginX = win.frame.minX
            }
        } else if isExpanding {
            preExpandCompactOriginX = nil
        }

        isProgrammaticWindowFrameChange = true
        defer { isProgrammaticWindowFrameChange = false }

        if animated {
            win.setFrame(clamped, display: true, animate: true)
        } else {
            // Atomic single-frame update: sync NSWindow bounds + SwiftUI layout in the SAME CA transaction
            // so the left hardware chassis never jumps left or flickers by even 1 pixel!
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

    private func resizeExpandedHardwareLibraryBy(dx: CGFloat, dy: CGFloat) {
        guard store.activeSkin.isSingleWindowHardware,
              store.isHardwareLibraryExpanded,
              !store.isMiniPlayerVisible,
              let win = mainWindow else { return }
        let skin = store.activeSkin
        let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1512, height: 915)
        let baseExpanded = skin.expandedLibraryPeripheralSize(forScreenWidth: visible.width)
        let margin2 = skin.hardwareShadowMargin * 2
        let maxExtraW = max(0, visible.width - skin.soloHardwareChassisSize.width - skin.hardwareCompanionGap - baseExpanded.width - margin2 - 24)
        let minExtraW = 780 - baseExpanded.width
        let maxExtraH = max(0, visible.height - baseExpanded.height - margin2 - 24)
        let minExtraH = 468 - baseExpanded.height

        let nextW = max(minExtraW, min(maxExtraW, store.hardwareLibraryExtraWidth + dx))
        let nextH = max(minExtraH, min(maxExtraH, store.hardwareLibraryExtraHeight + dy))
        if abs(nextW - store.hardwareLibraryExtraWidth) > 0.5 || abs(nextH - store.hardwareLibraryExtraHeight) > 0.5 {
            store.hardwareLibraryExtraWidth = nextW
            store.hardwareLibraryExtraHeight = nextH
            adaptMainWindowForHardwareDockLayout(animated: false)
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
            store.showImmersiveView = false
            store.isMiniPlayerVisible = false
            currentPlayerFamily = .winamp
            winampDockController.showCluster(anchorCenter: anchorCenter)
            return
        }

        // Leaving Winamp -> hide Winamp cluster cleanly WITHOUT releasing active library memory or forgetting ML open state
        if winampDockController.isClusterVisible || winampDockController.isMediaLibraryOpen {
            winampDockController.hideCluster(preserveMediaLibraryPreference: true)
        }

        if skin.isModernDeck {
            store.isLibraryWindowVisible = true
        } else {
            store.showImmersiveView = false
            store.isLibraryWindowVisible = store.isHardwareLibraryExpanded
        }

        // If already in Mini Mode, simply adapt mini size cleanly
        if store.isMiniPlayerVisible, let win = mainWindow {
            currentPlayerFamily = newFamily
            adaptMiniWindowSizeIfNeeded(for: skin)
            win.makeKeyAndOrderFront(nil)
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
            } else if needsBorderless {
                // Borderless Hardware -> Borderless Hardware: atomic zero-flicker frame update to new skin's silhouette!
                preExpandCompactOriginX = nil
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
                currentPlayerFamily = newFamily
                if win.isMiniaturized { win.deminiaturize(nil) }
                win.makeKeyAndOrderFront(nil)
                store.isMainWindowVisible = true
                store.isWindowOccluded = !win.occlusionState.contains(.visible)
                if store.isHardwareLibraryExpanded {
                    store.prepareLibraryWindowForDisplay()
                }
                store.updateMeterActivation()
                NSApp.activate(ignoringOtherApps: true)
            } else {
                let expanded = false
                win.minSize = computeMinSize(skin: skin, expandedHardwareWing: expanded)
                currentPlayerFamily = newFamily
                if win.isMiniaturized { win.deminiaturize(nil) }
                win.makeKeyAndOrderFront(nil)
                store.isMainWindowVisible = true
                store.isWindowOccluded = !win.occlusionState.contains(.visible)
                store.prepareLibraryWindowForDisplay()
                store.updateMeterActivation()
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            currentPlayerFamily = newFamily
            openOrFocusMainWindow()
        }
        store.ensureAlbumsLoadedForRackSkinIfNeeded()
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

    // MARK: - Single-Window Smooth Mini-Mode Morph (All 11 Skins!)

    private func preferredMiniSize(for skin: SkinKind) -> NSSize {
        let sz = SkinRegistry.shared.descriptor(for: skin).miniWindowSize
        return NSSize(width: sz.width, height: sz.height)
    }

    public func toggleMiniMode() {
        if store.activeSkin == .winampClassic {
            if !winampDockController.isClusterVisible {
                openOrFocusMainWindow()
            }
            winampDockController.toggleShadeMiniMode()
            return
        }
        if mainWindow == nil {
            openOrFocusMainWindow()
        }
        guard let win = mainWindow else { return }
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
        if store.activeSkin.isSingleWindowHardware && store.isHardwareLibraryExpanded {
            savedExpandedHardwareFrame = win.frame
        } else {
            savedCompactFrames[family] = win.frame
        }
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
        win.isMovableByWindowBackground = true
        win.setFrame(NSRect(origin: origin, size: targetSize), display: true, animate: true)
    }

    private func exitMiniMode(for win: NSWindow) {
        savedMiniWindowOrigin = win.frame.origin
        let skin = store.activeSkin
        let family = PlayerWindowFamily.from(skin)
        let expanded = skin.isSingleWindowHardware && store.isHardwareLibraryExpanded
        let targetFrame = computeFrameForMainWindow(skin: skin, family: family, expandedHardwareWing: expanded, anchorScreen: win.screen)
        let minSz = computeMinSize(skin: skin, expandedHardwareWing: expanded)

        win.level = .normal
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
        guard let win = notification.object as? NSWindow, win === mainWindow else { return }
        if !isProgrammaticWindowFrameChange {
            // User manually dragged the window — respect their new anchor position on subsequent collapse
            preExpandCompactOriginX = nil
        }
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === mainWindow else { return }
        let occluded = !win.occlusionState.contains(.visible)
        if store.isWindowOccluded != occluded {
            store.isWindowOccluded = occluded
        }
    }

    public func windowDidMiniaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === mainWindow else { return }
        if !store.isWindowOccluded { store.isWindowOccluded = true }
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === mainWindow else { return }
        let occluded = !win.occlusionState.contains(.visible)
        if store.isWindowOccluded != occluded {
            store.isWindowOccluded = occluded
        }
    }

    @objc private func handleAppDidHide() {
        if !store.isWindowOccluded { store.isWindowOccluded = true }
    }

    @objc private func handleAppDidUnhide() {
        if store.activeSkin == .winampClassic {
            store.isWindowOccluded = !winampDockController.isClusterVisible
        } else if let win = mainWindow {
            let occluded = !win.occlusionState.contains(.visible)
            if store.isWindowOccluded != occluded {
                store.isWindowOccluded = occluded
            }
        }
        store.syncVolumeFromSystem()
    }

    @objc private func handleAppDidBecomeActive() {
        store.setAppActive(true)
        store.syncVolumeFromSystem()
    }

    @objc private func handleAppDidResignActive() {
        store.setAppActive(false)
    }

    /// Closing main window keeps audio playing silently in low-memory background mode (~20 MB RSS).
    /// Clicking Dock icon restores the window cleanly.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            closeUnifiedMainWindow(saveFrame: true)
            store.enterBackgroundLowMemoryMode()
            return false
        }
        return true
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || store.isMiniPlayerVisible {
            openOrFocusMainWindow()
        }
        return true
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        store?.handleDroppedURLs(urls)
    }

    public func applicationWillTerminate(_ notification: Notification) {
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
            if mainWindow == nil || store.isMiniPlayerVisible {
                openOrFocusMainWindow()
            }
            if store.isHardwarePeripheralHidden {
                store.isHardwarePeripheralHidden = false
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
        appMenu.addItem(withTitle: "关于 TapeAmp", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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
        let miniItem = NSMenuItem(title: "切换极简迷你模式", action: #selector(menuToggleMiniPlayer), keyEquivalent: "M")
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
