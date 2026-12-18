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
// 2. Skin-Adaptive Single-Window Mini Player View (Modern / Palm Walkman / Winamp Shade)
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
            MiniProgressHairline(clock: store.clock, accent: pal.accent, border: pal.border)

            HStack(spacing: 11) {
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

                Spacer(minLength: 6)

                HStack(spacing: 8) {
                    Button(action: { store.playPreviousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 12))
                            .foregroundColor(pal.primaryText)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(action: { store.togglePlayPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 27))
                            .foregroundColor(pal.accent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button(action: { store.playNextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12))
                            .foregroundColor(pal.primaryText)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Rectangle()
                        .fill(pal.border)
                        .frame(width: 1, height: 20)
                        .padding(.horizontal, 2)

                    Button(action: { store.onToggleMiniPlayer?() }) {
                        Image(systemName: "pip.exit")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(pal.secondaryText)
                            .frame(width: 26, height: 26)
                            .background(pal.cardSurface)
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("还原主窗口 (⌘⇧M)")
                }
            }
            .padding(.horizontal, 14)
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

    var body: some View {
        GeometryReader { geo in
            let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
            ZStack(alignment: .leading) {
                Rectangle().fill(border)
                Rectangle().fill(accent).frame(width: geo.size.width * frac)
            }
        }
        .frame(height: 2.5)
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
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("点击还原主窗口")
    }
}

// ============================================================================
// 3. macOS Menu Bar Status Item (Live Menu Bar Lyrics + Lightweight Popover)
// ============================================================================

@MainActor
public final class MenuBarStatusController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let store: TapeAmpStore
    private let onShowMainWindow: () -> Void

    public init(store: TapeAmpStore, onShowMainWindow: @escaping () -> Void) {
        self.store = store
        self.onShowMainWindow = onShowMainWindow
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
        popover.contentSize = NSSize(width: 300, height: 196)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(store: store, onShowMainWindow: { [weak self] in
                self?.popover.performClose(nil)
                self?.onShowMainWindow()
            })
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
    let onShowMainWindow: () -> Void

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

            HStack {
                Button("打开主界面") { onShowMainWindow() }.buttonStyle(.borderedProminent).controlSize(.small)
                if store.desktopLyricsLocked {
                    Button("解锁桌面歌词") { store.desktopLyricsLocked = false }.controlSize(.small)
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(14)
    }
}

// ============================================================================
// 4. TapeAmp AppDelegate (Aggressive Low-Memory Background + 0 Hz Occlusion Guard!)
// ============================================================================

@MainActor
public final class TapeAmpAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var store: TapeAmpStore!
    private var mainWindow: NSWindow?
    private var savedMainWindowFrame: NSRect?
    private var savedMiniWindowOrigin: NSPoint?
    private var desktopLyricsController: DesktopLyricsPanelController!
    private var menuBarController: MenuBarStatusController!
    private var winampDockController: WinampDesktopDockController!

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
        menuBarController = MenuBarStatusController(store: store) { [weak self] in
            self?.openOrFocusMainWindow()
        }
        winampDockController = WinampDesktopDockController(store: store) { [weak self] in
            self?.store.enterBackgroundLowMemoryMode()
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

        openOrFocusMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    public func openOrFocusMainWindow() {
        if store.activeSkin == .winampClassic {
            if !winampDockController.isClusterVisible {
                store.exitBackgroundLowMemoryMode()
            } else if store.isMiniPlayerVisible {
                winampDockController.toggleShadeMiniMode()
            }
            let center = savedMainWindowFrame.map { NSPoint(x: $0.midX, y: $0.midY) }
            winampDockController.showCluster(anchorCenter: center)
            return
        }

        if let win = mainWindow {
            if store.isMiniPlayerVisible {
                exitMiniMode(for: win)
            }
            win.makeKeyAndOrderFront(nil)
            store.isWindowOccluded = !win.occlusionState.contains(.visible)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        store.isMiniPlayerVisible = false
        store.exitBackgroundLowMemoryMode()

        let initialFrame = savedMainWindowFrame ?? NSRect(x: 0, y: 0, width: 1240, height: 760)
        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "TapeAmp"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 960, height: 620)
        win.isReleasedWhenClosed = false
        win.delegate = self
        let hosting = NSHostingController(rootView: MainContentView(store: store))
        // CRITICAL macOS performance guard: stop NSHostingController from re-running full-tree sizeThatFits on every child state change!
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: initialFrame.size)
        win.contentViewController = hosting
        win.setFrame(initialFrame, display: true)
        if savedMainWindowFrame == nil {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        mainWindow = win
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handleSkinChanged(_ skin: SkinKind) {
        if skin == .winampClassic {
            var anchorCenter: NSPoint? = savedMainWindowFrame.map { NSPoint(x: $0.midX, y: $0.midY) }
            if let win = mainWindow {
                if !store.isMiniPlayerVisible {
                    savedMainWindowFrame = win.frame
                    anchorCenter = NSPoint(x: win.frame.midX, y: win.frame.midY)
                }
                win.orderOut(nil)
                win.contentViewController = nil
                mainWindow = nil
            }
            store.isMiniPlayerVisible = false
            winampDockController.showCluster(anchorCenter: anchorCenter)
        } else {
            if winampDockController.isClusterVisible {
                winampDockController.hideCluster()
                openOrFocusMainWindow()
            } else {
                adaptMiniWindowSizeIfNeeded(for: skin)
            }
        }
    }

    // MARK: - Single-Window Smooth Mini-Mode Morph (Zero Second Window!)

    private func preferredMiniSize(for skin: SkinKind) -> NSSize {
        switch skin {
        case .cassetteDeck: return NSSize(width: 332, height: 184)
        case .winampClassic: return NSSize(width: 412, height: 26)
        default: return NSSize(width: 404, height: 82)
        }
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
        savedMainWindowFrame = win.frame
        let targetSize = preferredMiniSize(for: store.activeSkin)
        let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var origin: NSPoint
        if let saved = savedMiniWindowOrigin,
           visible.intersects(NSRect(origin: saved, size: targetSize)) {
            origin = saved
        } else {
            // Shrink smoothly toward the top-right corner of the main window (right where the user clicked!)
            origin = NSPoint(
                x: win.frame.maxX - targetSize.width,
                y: win.frame.maxY - targetSize.height
            )
        }
        origin.x = max(visible.minX + 12, min(visible.maxX - targetSize.width - 12, origin.x))
        origin.y = max(visible.minY + 12, min(visible.maxY - targetSize.height - 12, origin.y))

        store.showSkinPopover = false
        store.showFilterPopover = false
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
        let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var targetFrame = savedMainWindowFrame ?? NSRect(
            x: visible.midX - 620,
            y: visible.midY - 380,
            width: 1240,
            height: 760
        )
        // Ensure restored frame stays reachable on screen
        targetFrame.size.width = max(960, targetFrame.size.width)
        targetFrame.size.height = max(620, targetFrame.size.height)
        if !visible.intersects(targetFrame) {
            targetFrame.origin = NSPoint(
                x: visible.midX - targetFrame.width / 2,
                y: visible.midY - targetFrame.height / 2
            )
        }

        win.level = .normal
        win.isMovableByWindowBackground = false
        win.minSize = NSSize(width: 960, height: 620)
        win.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        win.styleMask.insert(.resizable)
        setTrafficLightsHidden(false, on: win)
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
        win.minSize = targetSize
        win.maxSize = targetSize
        win.setFrame(NSRect(origin: origin, size: targetSize), display: true, animate: true)
    }

    private func setTrafficLightsHidden(_ hidden: Bool, on window: NSWindow) {
        window.standardWindowButton(.closeButton)?.isHidden = hidden
        window.standardWindowButton(.miniaturizeButton)?.isHidden = hidden
        window.standardWindowButton(.zoomButton)?.isHidden = hidden
    }

    // Energy Hard Rule #1: NSWindow occlusionState & miniaturize -> immediate 0 Hz visual stop!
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
        store.syncVolumeFromSystem()
    }

    /// Closing main window keeps TapeAmp playing silently in background while TEARING DOWN SwiftUI views & artwork RAM!
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            if !store.isMiniPlayerVisible {
                savedMainWindowFrame = sender.frame
            } else {
                savedMiniWindowOrigin = sender.frame.origin
                store.isMiniPlayerVisible = false
            }
            sender.orderOut(nil)
            sender.contentViewController = nil
            mainWindow = nil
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

    @objc private func menuSelectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        store.customTheme = nil
        store.activeSkin = SkinKind.fromPersisted(raw)
    }

    @objc private func menuToggleSkinPopover() {
        if store.activeSkin == .winampClassic && winampDockController.isClusterVisible {
            winampDockController.toggleSkinPopover()
        } else {
            store.showSkinPopover.toggle()
        }
    }

    @objc private func menuToggleMiniPlayer() {
        toggleMiniMode()
    }

    @objc private func menuFocusSearch() {
        if store.activeSkin == .winampClassic && winampDockController.isClusterVisible {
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

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 TapeAmp", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 TapeAmp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu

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

        // Native macOS「外观」Menu with ⌘⇧T Skin Switcher & Direct Skin Selection!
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
        let miniItem = NSMenuItem(title: "极简迷你模式", action: #selector(menuToggleMiniPlayer), keyEquivalent: "M")
        miniItem.keyEquivalentModifierMask = [.command, .shift]
        miniItem.target = self
        appearanceMenu.addItem(miniItem)
        appearanceMenuItem.submenu = appearanceMenu

        NSApp.mainMenu = mainMenu
    }
}
