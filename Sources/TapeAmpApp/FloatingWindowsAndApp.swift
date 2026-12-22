import SwiftUI
import AppKit
import TapeAmpAudio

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
        p.contentView = NSHostingView(rootView: DesktopLyricsOverlayView(store: store, clock: store.clock))
        panel = p
    }
}

private struct DesktopLyricsOverlayView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    @State private var hovered: Bool = false

    var body: some View {
        let _ = clock.activeLyricIndex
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
        switch store.activeSkin {
        case .cassetteDeck:
            PalmWalkmanMiniView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .cdPlayer:
            CDMiniPlayerView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .gbcAtomicPurple:
            GBCMiniHandheldView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .gbPocketGreen:
            GBPocketMiniHandheldView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .gbDMG01:
            GBDMGMiniHandheldView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .winampClassic:
            WinampDeckView(store: store, shadeMode: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            modernMiniCapsule
        }
    }

    private var modernMiniCapsule: some View {
        let pal = SkinPalette.resolve(
            skin: store.activeSkin,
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
    @ObservedObject var clock: PlaybackClockStore
    let accent: Color
    let border: Color
    let onSeek: (Double) -> Void
    @State private var isHovered = false

    var body: some View {
        GeometryReader { geo in
            let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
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
                        guard clock.duration > 0 else { return }
                        let ratio = max(0, min(1, val.location.x / max(1, geo.size.width)))
                        onSeek(ratio * clock.duration)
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
        popover.contentViewController = NSHostingController(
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

@MainActor
public final class TapeAmpAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private enum PlayerWindowFamily: Hashable {
        case modern
        case hifi
        case walkman
        case cdPlayer
        case handheld
        case winamp

        static func from(_ skin: SkinKind) -> PlayerWindowFamily {
            switch skin {
            case .liquidLight, .liquidDark, .ambientGlow, .minimalPure: return .modern
            case .hifiStudio: return .hifi
            case .cassetteDeck: return .walkman
            case .cdPlayer: return .cdPlayer
            case .gbcAtomicPurple, .gbPocketGreen, .gbDMG01: return .handheld
            case .winampClassic: return .winamp
            }
        }
    }

    private var store: TapeAmpStore!
    private var playerWindow: NSWindow?
    private var libraryWindow: NSWindow?
    private var savedPlayerFrames: [PlayerWindowFamily: NSRect] = [:]
    private var currentPlayerFamily: PlayerWindowFamily?
    private var savedLibraryWindowFrame: NSRect?
    private var savedMiniWindowOrigin: NSPoint?

    private var desktopLyricsController: DesktopLyricsPanelController!
    private var menuBarController: MenuBarStatusController!
    private var winampDockController: WinampDesktopDockController!

    private var isPlayerCurrentlyOpen: Bool {
        playerWindow != nil || winampDockController.isClusterVisible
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
            onFocusPlayer: { [weak self] in self?.openOrFocusPlayerWindow() },
            onToggleLibrary: { [weak self] in self?.toggleLibraryWindow() },
            onToggleMini: { [weak self] in self?.toggleMiniMode() },
            onOpenAudioSettings: { [weak self] in self?.openAudioSettings() }
        )
        winampDockController = WinampDesktopDockController(store: store) { [weak self] in
            self?.handlePlayerClosed()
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
            self?.openOrFocusLibraryWindow()
        }
        store.onToggleLibraryWindow = { [weak self] in
            self?.toggleLibraryWindow()
        }
        store.onFocusPlayerWindow = { [weak self] in
            self?.openOrFocusPlayerWindow()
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

        // Launch behavior: always open independent Skinned Player Window.
        // On first launch with 0 tracks in DB, ALSO open Standalone Library Window to guide folder import!
        openOrFocusPlayerWindow()
        let initialTrackCount = store.database.fetchStats().totalTracks
        if initialTrackCount == 0 {
            openOrFocusLibraryWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Independent Skinned Desktop Player Window (`⌘1`)

    public func openOrFocusMainWindow() {
        openOrFocusPlayerWindow()
    }

    public func openOrFocusPlayerWindow() {
        let skin = store.activeSkin
        let family = PlayerWindowFamily.from(skin)

        if skin == .winampClassic {
            if !winampDockController.isClusterVisible {
                if libraryWindow == nil {
                    store.exitBackgroundLowMemoryMode()
                } else {
                    store.isPlayerWindowVisible = true
                    store.isWindowOccluded = false
                    store.updateMeterActivation()
                }
            } else if store.isMiniPlayerVisible {
                winampDockController.toggleShadeMiniMode()
            }
            let center = savedPlayerFrames[.modern].map { NSPoint(x: $0.midX, y: $0.midY) }
            winampDockController.showCluster(anchorCenter: center)
            currentPlayerFamily = .winamp
            return
        }

        if let win = playerWindow {
            if store.isMiniPlayerVisible {
                exitMiniMode(for: win)
            }
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
            store.isPlayerWindowVisible = true
            store.isWindowOccluded = !win.occlusionState.contains(.visible)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        store.isMiniPlayerVisible = false
        if libraryWindow == nil {
            store.exitBackgroundLowMemoryMode()
        } else {
            store.isPlayerWindowVisible = true
            store.isWindowOccluded = false
            store.updateMeterActivation()
        }

        let defaultSize = skin.defaultPlayerWindowSize
        let initialFrame = savedPlayerFrames[family] ?? NSRect(origin: .zero, size: defaultSize)
        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "TapeAmp"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = skin.minPlayerWindowSize
        win.isReleasedWhenClosed = false
        win.delegate = self

        let hosting = NSHostingController(rootView: PlayerDeckRootView(store: store))
        // CRITICAL macOS performance guard: stop NSHostingController from re-running full-tree sizeThatFits on every child state change!
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: initialFrame.size)
        win.contentViewController = hosting
        win.setFrame(initialFrame, display: true)
        if savedPlayerFrames[family] == nil {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        playerWindow = win
        currentPlayerFamily = family
        store.isPlayerWindowVisible = true
        store.isWindowOccluded = false
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Standalone macOS Native Library Manager Window (`⌘L`)

    public func openOrFocusLibraryWindow() {
        if let win = libraryWindow {
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
            store.isLibraryWindowVisible = true
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        store.prepareLibraryWindowForDisplay()

        let defaultSize = NSSize(width: 1220, height: 760)
        let initialFrame = savedLibraryWindowFrame ?? NSRect(origin: .zero, size: defaultSize)
        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "TapeAmp 曲库"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 940, height: 600)
        win.isReleasedWhenClosed = false
        win.delegate = self

        let hosting = NSHostingController(rootView: LibraryWindowView(store: store))
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: initialFrame.size)
        win.contentViewController = hosting
        win.setFrame(initialFrame, display: true)
        if savedLibraryWindowFrame == nil {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        libraryWindow = win
        store.isLibraryWindowVisible = true
        NSApp.activate(ignoringOtherApps: true)
    }

    public func toggleLibraryWindow() {
        if let win = libraryWindow {
            if win.isVisible && !win.isMiniaturized {
                closeLibraryWindow(win)
            } else {
                openOrFocusLibraryWindow()
            }
        } else {
            openOrFocusLibraryWindow()
        }
    }

    private func closeLibraryWindow(_ win: NSWindow) {
        savedLibraryWindowFrame = win.frame
        win.orderOut(nil)
        win.contentViewController = nil
        libraryWindow = nil
        store.releaseLibraryViewMemory()
        if !isPlayerCurrentlyOpen {
            store.enterBackgroundLowMemoryMode()
        }
    }

    private func handlePlayerClosed() {
        store.isPlayerWindowVisible = false
        if libraryWindow == nil {
            store.enterBackgroundLowMemoryMode()
        }
    }

    private func openAudioSettings() {
        if !isPlayerCurrentlyOpen && libraryWindow == nil {
            openOrFocusPlayerWindow()
        }
        store.showAudioSettingsSheet = true
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Skin Transition & Per-Family Window Sizing

    private func handleSkinChanged(_ skin: SkinKind) {
        let newFamily = PlayerWindowFamily.from(skin)

        if skin == .winampClassic {
            var anchorCenter: NSPoint? = savedPlayerFrames[.modern].map { NSPoint(x: $0.midX, y: $0.midY) }
            if let win = playerWindow {
                if !store.isMiniPlayerVisible, let prev = currentPlayerFamily {
                    savedPlayerFrames[prev] = win.frame
                    anchorCenter = NSPoint(x: win.frame.midX, y: win.frame.midY)
                }
                win.orderOut(nil)
                win.contentViewController = nil
                playerWindow = nil
            }
            store.isMiniPlayerVisible = false
            currentPlayerFamily = .winamp
            winampDockController.showCluster(anchorCenter: anchorCenter)
        } else {
            if winampDockController.isClusterVisible {
                winampDockController.hideCluster()
                openOrFocusPlayerWindow()
            } else if store.isMiniPlayerVisible {
                currentPlayerFamily = newFamily
                adaptMiniWindowSizeIfNeeded(for: skin)
            } else if let win = playerWindow {
                if let prev = currentPlayerFamily, prev != newFamily {
                    savedPlayerFrames[prev] = win.frame
                    let targetFrame: NSRect
                    if let saved = savedPlayerFrames[newFamily] {
                        targetFrame = clampFrameToScreen(saved, screen: win.screen)
                    } else {
                        let newSize = skin.defaultPlayerWindowSize
                        let centered = NSRect(
                            x: win.frame.midX - newSize.width / 2,
                            y: win.frame.midY - newSize.height / 2,
                            width: newSize.width,
                            height: newSize.height
                        )
                        targetFrame = clampFrameToScreen(centered, screen: win.screen)
                    }
                    win.minSize = skin.minPlayerWindowSize
                    win.setFrame(targetFrame, display: true, animate: true)
                } else {
                    win.minSize = skin.minPlayerWindowSize
                }
                currentPlayerFamily = newFamily
            } else {
                currentPlayerFamily = newFamily
                openOrFocusPlayerWindow()
            }
        }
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
        switch skin {
        case .cassetteDeck:
            return NSSize(width: 344, height: 192)
        case .cdPlayer:
            return NSSize(width: 468, height: 84)
        case .gbcAtomicPurple, .gbPocketGreen, .gbDMG01:
            return NSSize(width: 266, height: 446)
        case .winampClassic:
            return NSSize(width: 412, height: 26)
        default:
            return NSSize(width: 468, height: 82)
        }
    }

    public func toggleMiniMode() {
        if store.activeSkin == .winampClassic {
            if !winampDockController.isClusterVisible {
                openOrFocusPlayerWindow()
            }
            winampDockController.toggleShadeMiniMode()
            return
        }
        if playerWindow == nil {
            openOrFocusPlayerWindow()
        }
        guard let win = playerWindow else { return }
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
        savedPlayerFrames[family] = win.frame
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
        let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultSize = skin.defaultPlayerWindowSize
        var targetFrame = savedPlayerFrames[family] ?? NSRect(
            x: visible.midX - defaultSize.width / 2,
            y: visible.midY - defaultSize.height / 2,
            width: defaultSize.width,
            height: defaultSize.height
        )
        let minSz = skin.minPlayerWindowSize
        targetFrame.size.width = max(minSz.width, targetFrame.size.width)
        targetFrame.size.height = max(minSz.height, targetFrame.size.height)
        if !visible.intersects(targetFrame) {
            targetFrame.origin = NSPoint(
                x: visible.midX - targetFrame.width / 2,
                y: visible.midY - targetFrame.height / 2
            )
        }

        win.level = .normal
        win.isMovableByWindowBackground = false
        win.minSize = minSz
        win.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        win.styleMask.insert(.resizable)
        setTrafficLightsHidden(false, on: win)
        store.isMiniPlayerVisible = false

        win.setFrame(targetFrame, display: true, animate: true)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func adaptMiniWindowSizeIfNeeded(for skin: SkinKind) {
        guard store.isMiniPlayerVisible, let win = playerWindow else { return }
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

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === playerWindow else { return }
        let occluded = !win.occlusionState.contains(.visible)
        if store.isWindowOccluded != occluded {
            store.isWindowOccluded = occluded
        }
    }

    public func windowDidMiniaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === playerWindow else { return }
        if !store.isWindowOccluded { store.isWindowOccluded = true }
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === playerWindow else { return }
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
        } else if let win = playerWindow {
            let occluded = !win.occlusionState.contains(.visible)
            if store.isWindowOccluded != occluded {
                store.isWindowOccluded = occluded
            }
        }
        store.syncVolumeFromSystem()
    }

    @objc private func handleAppDidBecomeActive() {
        store.syncVolumeFromSystem()
    }

    /// Closing Library window releases ONLY library RAM without touching Player.
    /// Closing Player window keeps audio playing silently; ONLY when BOTH windows are closed do we enter full low-memory mode!
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === libraryWindow {
            closeLibraryWindow(sender)
            return false
        }
        if sender === playerWindow {
            if !store.isMiniPlayerVisible {
                if let family = currentPlayerFamily {
                    savedPlayerFrames[family] = sender.frame
                }
            } else {
                savedMiniWindowOrigin = sender.frame.origin
                store.isMiniPlayerVisible = false
            }
            sender.orderOut(nil)
            sender.contentViewController = nil
            playerWindow = nil
            handlePlayerClosed()
            return false
        }
        return true
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || store.isMiniPlayerVisible {
            openOrFocusPlayerWindow()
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
        openOrFocusPlayerWindow()
    }

    @objc private func menuOpenAudioSettings() {
        openAudioSettings()
    }

    @objc private func menuImportLocalFolder() {
        store.pickAndImportLocalFolder()
    }

    @objc private func menuSelectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        store.customTheme = nil
        store.activeSkin = SkinKind.fromPersisted(raw)
    }

    @objc private func menuToggleSkinPopover() {
        if NSApp.keyWindow === libraryWindow {
            store.librarySkinPopoverToggleToken &+= 1
        } else if store.activeSkin == .winampClassic && winampDockController.isClusterVisible {
            winampDockController.toggleSkinPopover()
        } else {
            if playerWindow == nil {
                openOrFocusPlayerWindow()
            }
            store.showSkinPopover.toggle()
        }
    }

    @objc private func menuToggleMiniPlayer() {
        toggleMiniMode()
    }

    @objc private func menuFocusSearch() {
        if NSApp.keyWindow === libraryWindow {
            store.searchFocusToken &+= 1
        } else if store.activeSkin == .winampClassic && winampDockController.isClusterVisible {
            winampDockController.focusPlaylistSearch()
        } else {
            store.searchFocusToken &+= 1
        }
    }

    @objc private func menuSelectAppIcon(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = AppIconStyle(rawValue: raw) else { return }
        store.appIconStyle = style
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
        editMenuItem.submenu = editMenu

        // Appearance Menu (外观)
        let appearanceMenuItem = NSMenuItem()
        mainMenu.addItem(appearanceMenuItem)
        let appearanceMenu = NSMenu(title: "外观")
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
        appearanceMenu.addItem(.separator())
        let iconSubmenuItem = NSMenuItem(title: "Dock 应用图标", action: nil, keyEquivalent: "")
        let iconSubmenu = NSMenu(title: "Dock 应用图标")
        for iconStyle in AppIconStyle.allCases {
            let item = NSMenuItem(title: "\(iconStyle.rawValue)（\(iconStyle.subtitle)）", action: #selector(menuSelectAppIcon(_:)), keyEquivalent: "")
            item.representedObject = iconStyle.rawValue
            item.target = self
            iconSubmenu.addItem(item)
        }
        iconSubmenuItem.submenu = iconSubmenu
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
