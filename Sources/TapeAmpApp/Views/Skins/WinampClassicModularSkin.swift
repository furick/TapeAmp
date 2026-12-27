import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp × Authentic Winamp 2.x Classic Base Skin (True Multi-Window Magnetic Stack)
// 6 Independent Borderless macOS Windows: Main + EQ + Playlist + Art + Lyrics + Media Library
// ============================================================================

public enum WinampModuleKind: Hashable, CaseIterable, Sendable {
    case main
    case equalizer
    case playlist
    case cover
    case lyrics
    case mediaLibrary
}

enum Winamp2Theme {
    static let moduleWidth: CGFloat = 412
    static let mainHeight: CGFloat = 174
    static let eqHeight: CGFloat = 174
    static let shadeHeight: CGFloat = 26
    static let playlistDefaultSize = CGSize(width: 412, height: 348)
    static let playlistMinSize = CGSize(width: 412, height: 174)
    static let playlistMaxSize = CGSize(width: 824, height: 696)
    static let coverDefaultSize = CGSize(width: 300, height: 348)
    static let coverMinSize = CGSize(width: 220, height: 220)
    static let coverMaxSize = CGSize(width: 600, height: 640)
    static let lyricsDefaultSize = CGSize(width: 300, height: 348)
    static let lyricsMinSize = CGSize(width: 240, height: 174)
    static let lyricsMaxSize = CGSize(width: 680, height: 720)
    static let mediaLibraryDefaultSize = CGSize(width: 920, height: 580)
    static let mediaLibraryMinSize = CGSize(width: 660, height: 440)
    static let mediaLibraryMaxSize = CGSize(width: 1440, height: 960)
    static let snapThreshold: CGFloat = 14

    static let chassisTop = Color(hex: "#35394D")
    static let chassisMid = Color(hex: "#262939")
    static let chassisBottom = Color(hex: "#191B26")
    static let bevelLight = Color(hex: "#727B9B")
    static let bevelDark = Color(hex: "#090A10")
    static let insetLight = Color(hex: "#4E556E")
    static let titleGold = Color(hex: "#EFD896")
    static let titleGoldDim = Color(hex: "#9DA5BD")
    static let lcdGreen = Color(hex: "#00EE3C")
    static let lcdDimGreen = Color(hex: "#0C2914")
    static let ledBright = Color(hex: "#2AFF52")
    static let ledDark = Color(hex: "#1A2229")
    static let plSelectBlue = Color(hex: "#0000C6")
    static let keyFaceTop = Color(hex: "#C5CBD8")
    static let keyFaceBottom = Color(hex: "#7E859A")
    static let crtBackground = Color(hex: "#090C12")
    static let crtStripeAlt = Color(hex: "#0E121B")
    static let crtHover = Color(hex: "#151D2B")
    static let hiResAmber = Color(hex: "#FBBF24")
    static let headerTop = Color(hex: "#454C64")
    static let headerBottom = Color(hex: "#282D3E")
    static let genreBorder = Color(hex: "#2A3B2F")

    /// Iconic 28-step Winamp heat ramp: 0.0 (emerald green) -> 0.5 (lime/yellow) -> 0.8 (orange) -> 1.0 (fiery red).
    static func heatColor(normalized t: Double, dimmed: Bool = false) -> Color {
        let v = max(0.0, min(1.0, t))
        let r: Double
        let g: Double
        let b: Double
        if v < 0.45 {
            let k = v / 0.45
            r = 0.08 + 0.42 * k
            g = 0.56 + 0.34 * k
            b = 0.14 - 0.06 * k
        } else if v < 0.75 {
            let k = (v - 0.45) / 0.30
            r = 0.50 + 0.48 * k
            g = 0.90 - 0.14 * k
            b = 0.08
        } else {
            let k = (v - 0.75) / 0.25
            r = 0.98
            g = 0.76 - 0.58 * k
            b = 0.08
        }
        let m = dimmed ? 0.42 : 1.0
        return Color(red: r * m, green: g * m, blue: b * m)
    }
}

@MainActor
public final class WinampDockState: ObservableObject {
    @Published public var isEQVisible: Bool = true
    @Published public var isPlaylistVisible: Bool = true
    @Published public var isCoverVisible: Bool = true
    @Published public var isLyricsVisible: Bool = true
    @Published public var isMediaLibraryVisible: Bool = false
    @Published public var isMainShaded: Bool = false
    @Published public var isEQShaded: Bool = false
    @Published public var isPlaylistShaded: Bool = false
    @Published public var isCoverShaded: Bool = false
    @Published public var isLyricsShaded: Bool = false
    @Published public var isMediaLibraryShaded: Bool = false
    @Published public var activeModule: WinampModuleKind = .main
    @Published public var autoEQHeadroom: Bool = true
    @Published public var isAlwaysOnTop: Bool = false
    @Published public var showSkinPopover: Bool = false
    @Published public var playlistSearchFocusToken: Int = 0
    @Published public var mediaLibrarySearchFocusToken: Int = 0
    @Published public var isMLLocalMediaExpanded: Bool = true
    @Published public var isMLSourcesExpanded: Bool = true
    @Published public var isMLPlaylistsExpanded: Bool = true
    @Published public var lyricsModuleShowsComments: Bool = false
}

// ============================================================================
// 1. Borderless Key-Capable macOS NSWindow + Magnetic Snapping Controller
// ============================================================================

private final class WinampModuleWindow: NSWindow {
    var onPerformClose: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performClose(_ sender: Any?) {
        onPerformClose?()
    }
}

private struct WinampMLSavedLayout: Codable {
    var isDockedToCluster: Bool
    var offsetXFromMain: Double
    var offsetTopYFromMain: Double
    var width: Double
    var height: Double
    var absoluteX: Double
    var absoluteTopY: Double
}

@MainActor
public final class WinampDesktopDockController: NSObject, NSWindowDelegate {
    private static let mlLayoutDefaultsKey = "com.tapeamp.winamp.mlLayout.v1"

    public let dockState = WinampDockState()
    private let store: TapeAmpStore
    private let onCloseEntireAppToBackground: () -> Void

    private var windows: [WinampModuleKind: WinampModuleWindow] = [:]
    private var savedFrames: [WinampModuleKind: NSRect] = [:]
    private var savedMLLayout: WinampMLSavedLayout?
    private var preShadeMiniBackup: (eq: Bool, pl: Bool, cover: Bool, lyrics: Bool, ml: Bool, mainShaded: Bool)?
    public private(set) var isClusterVisible: Bool = false

    public var isMediaLibraryOpen: Bool {
        windows[.mediaLibrary] != nil && dockState.isMediaLibraryVisible
    }

    // Active drag & resize session state (screen-space coordinates eliminate SwiftUI drag-feedback jitter!)
    private var draggingKind: WinampModuleKind?
    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigins: [WinampModuleKind: NSPoint] = [:]
    private var resizingKind: WinampModuleKind?
    private var resizingStartMouse: NSPoint = .zero
    private var resizingStartFrame: NSRect = .zero

    public init(store: TapeAmpStore, onCloseEntireAppToBackground: @escaping () -> Void) {
        self.store = store
        self.onCloseEntireAppToBackground = onCloseEntireAppToBackground
        if let data = UserDefaults.standard.data(forKey: Self.mlLayoutDefaultsKey),
           let decoded = try? JSONDecoder().decode(WinampMLSavedLayout.self, from: data) {
            self.savedMLLayout = decoded
        }
        super.init()
    }

    private func persistMLLayout(from win: WinampModuleWindow) {
        let f = win.frame
        let unshadedH: CGFloat
        if dockState.isMediaLibraryShaded {
            unshadedH = max(
                Winamp2Theme.mediaLibraryMinSize.height,
                savedFrames[.mediaLibrary]?.height ?? CGFloat(savedMLLayout?.height ?? Double(Winamp2Theme.mediaLibraryDefaultSize.height))
            )
        } else {
            unshadedH = f.height
        }
        let mainFrame = windows[.main]?.frame
        let isDocked = mainFrame != nil && connectedDockedModules(startingFrom: .main).contains(.mediaLibrary)
        let offsetX = mainFrame.map { Double(f.minX - $0.minX) } ?? (savedMLLayout?.offsetXFromMain ?? Double(Winamp2Theme.moduleWidth))
        let offsetTopY = mainFrame.map { Double(f.maxY - $0.maxY) } ?? (savedMLLayout?.offsetTopYFromMain ?? 0)
        let layout = WinampMLSavedLayout(
            isDockedToCluster: isDocked,
            offsetXFromMain: offsetX,
            offsetTopYFromMain: offsetTopY,
            width: Double(f.width),
            height: Double(unshadedH),
            absoluteX: Double(f.minX),
            absoluteTopY: Double(f.maxY)
        )
        savedMLLayout = layout
        if let data = try? JSONEncoder().encode(layout) {
            UserDefaults.standard.set(data, forKey: Self.mlLayoutDefaultsKey)
        }
    }

    private func shiftModules(_ kinds: Set<WinampModuleKind>, by delta: NSPoint) {
        guard abs(delta.x) > 0.5 || abs(delta.y) > 0.5 else { return }
        for k in kinds {
            guard let w = windows[k] else { continue }
            let nextOrigin = NSPoint(x: (w.frame.minX + delta.x).rounded(), y: (w.frame.minY + delta.y).rounded())
            w.setFrameOrigin(nextOrigin)
            savedFrames[k] = w.frame
        }
    }

    public func showCluster(anchorCenter: NSPoint? = nil) {
        if isClusterVisible {
            bringVisibleWindowsToFront()
            return
        }
        isClusterVisible = true
        store.isMainWindowVisible = true
        store.isWindowOccluded = false

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let center = anchorCenter ?? NSPoint(x: screen.midX, y: screen.midY)

        let mainH = dockState.isMainShaded ? Winamp2Theme.shadeHeight : Winamp2Theme.mainHeight
        let eqH = dockState.isEQShaded ? Winamp2Theme.shadeHeight : Winamp2Theme.eqHeight
        let bottomRowH = max(220, min(Winamp2Theme.playlistDefaultSize.height, (screen.height - mainH - eqH - 48).rounded()))
        let plH = dockState.isPlaylistShaded ? Winamp2Theme.shadeHeight : bottomRowH
        let coverH = dockState.isCoverShaded ? Winamp2Theme.shadeHeight : (mainH + eqH)
        let lyricsH = dockState.isLyricsShaded ? Winamp2Theme.shadeHeight : bottomRowH

        let hasRightCol = dockState.isCoverVisible || dockState.isLyricsVisible
        let totalW = Winamp2Theme.moduleWidth + (hasRightCol ? Winamp2Theme.coverDefaultSize.width : 0)
        let totalH = mainH + (dockState.isEQVisible ? eqH : 0) + (dockState.isPlaylistVisible ? plH : 0)

        let defaultX = max(screen.minX + 16, min(screen.maxX - totalW - 16, (center.x - totalW / 2).rounded()))
        let defaultTopY = min(screen.maxY - 20, max(screen.minY + totalH + 16, (center.y + totalH / 2).rounded()))

        let mainFrame = savedFrames[.main] ?? NSRect(x: defaultX, y: defaultTopY - mainH, width: Winamp2Theme.moduleWidth, height: mainH)
        let eqFrame = savedFrames[.equalizer] ?? NSRect(x: mainFrame.minX, y: mainFrame.minY - eqH, width: Winamp2Theme.moduleWidth, height: eqH)
        let plFrame = savedFrames[.playlist] ?? NSRect(x: eqFrame.minX, y: eqFrame.minY - plH, width: Winamp2Theme.playlistDefaultSize.width, height: plH)
        let coverFrame = savedFrames[.cover] ?? NSRect(x: mainFrame.maxX, y: mainFrame.maxY - coverH, width: Winamp2Theme.coverDefaultSize.width, height: coverH)
        let lyricsFrame = savedFrames[.lyrics] ?? NSRect(x: mainFrame.maxX, y: coverFrame.minY - lyricsH, width: Winamp2Theme.lyricsDefaultSize.width, height: lyricsH)

        let mainWin = makeWindow(kind: .main, frame: mainFrame)
        windows[.main] = mainWin
        mainWin.makeKeyAndOrderFront(nil)

        if dockState.isEQVisible {
            let eqWin = makeWindow(kind: .equalizer, frame: eqFrame)
            windows[.equalizer] = eqWin
            eqWin.orderFront(nil)
        }
        if dockState.isPlaylistVisible {
            let plWin = makeWindow(kind: .playlist, frame: plFrame)
            windows[.playlist] = plWin
            plWin.orderFront(nil)
        }
        if dockState.isCoverVisible {
            let covWin = makeWindow(kind: .cover, frame: coverFrame)
            windows[.cover] = covWin
            covWin.orderFront(nil)
        }
        if dockState.isLyricsVisible {
            let lrcWin = makeWindow(kind: .lyrics, frame: lyricsFrame)
            windows[.lyrics] = lrcWin
            lrcWin.orderFront(nil)
        }
        if dockState.isMediaLibraryVisible {
            if let existingML = windows[.mediaLibrary] {
                if existingML.isMiniaturized { existingML.deminiaturize(nil) }
                existingML.orderFront(nil)
            } else {
                store.prepareLibraryWindowForDisplay()
                let mlFrame = resolvedMediaLibraryOpenFrame(mainFrame: mainFrame)
                let mlWin = makeWindow(kind: .mediaLibrary, frame: mlFrame)
                windows[.mediaLibrary] = mlWin
                mlWin.orderFront(nil)
            }
            store.isLibraryWindowVisible = true
        } else {
            store.isLibraryWindowVisible = false
        }

        dockState.activeModule = .main
        NSApp.activate(ignoringOtherApps: true)
        store.ensureCurrentTrackArtworkLoaded()
        store.updateMeterActivation()
    }

    public func hideCluster(preserveMediaLibraryPreference: Bool = false) {
        guard isClusterVisible || !windows.isEmpty else { return }
        if let mlWin = windows[.mediaLibrary] {
            persistMLLayout(from: mlWin)
        }
        for (kind, win) in windows {
            if kind == .mediaLibrary && dockState.isMediaLibraryShaded, let prev = savedFrames[.mediaLibrary] {
                savedFrames[.mediaLibrary] = NSRect(
                    x: win.frame.minX,
                    y: win.frame.maxY - prev.height,
                    width: win.frame.width,
                    height: prev.height
                )
            } else {
                savedFrames[kind] = win.frame
            }
            win.orderOut(nil)
            win.contentViewController = nil
        }
        windows.removeAll()
        isClusterVisible = false
        if !preserveMediaLibraryPreference {
            dockState.isMediaLibraryVisible = false
        }
        dockState.showSkinPopover = false
        store.isMiniPlayerVisible = false
        store.isLibraryWindowVisible = false
    }

    public func bringVisibleWindowsToFront() {
        for kind in [WinampModuleKind.mediaLibrary, .lyrics, .cover, .playlist, .equalizer, .main] {
            if let win = windows[kind] {
                if win.isMiniaturized { win.deminiaturize(nil) }
                win.orderFront(nil)
            }
        }
        windows[.main]?.makeKeyAndOrderFront(nil)
        store.isWindowOccluded = false
        NSApp.activate(ignoringOtherApps: true)
    }

    public func openOrFocusMediaLibrary() {
        if !isMediaLibraryOpen {
            toggleModule(.mediaLibrary)
        } else if store.allFilteredTracks.isEmpty && store.stats.totalTracks > 0 {
            store.prepareLibraryWindowForDisplay()
        }
        if dockState.isMediaLibraryShaded {
            toggleShade(for: .mediaLibrary)
        }
        if let win = windows[.mediaLibrary] {
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
        }
        dockState.activeModule = .mediaLibrary
        store.isLibraryWindowVisible = true
        store.isWindowOccluded = false
        NSApp.activate(ignoringOtherApps: true)
    }

    public func closeMediaLibrary() {
        let hadWindow = (windows[.mediaLibrary] != nil)
        let wasVisible = dockState.isMediaLibraryVisible
        guard hadWindow || wasVisible else { return }
        if let win = windows[.mediaLibrary] {
            persistMLLayout(from: win)
            if dockState.isMediaLibraryShaded, let prev = savedFrames[.mediaLibrary] {
                savedFrames[.mediaLibrary] = NSRect(
                    x: win.frame.minX,
                    y: win.frame.maxY - prev.height,
                    width: win.frame.width,
                    height: prev.height
                )
            } else {
                savedFrames[.mediaLibrary] = win.frame
            }
            win.orderOut(nil)
            win.contentViewController = nil
            windows.removeValue(forKey: .mediaLibrary)
        }
        dockState.isMediaLibraryVisible = false
        store.isLibraryWindowVisible = false
        store.releaseLibraryViewMemory()
        if windows.isEmpty && store.activeSkin == .winampClassic {
            store.isWindowOccluded = true
        }
    }

    public func toggleMediaLibrary() {
        if isMediaLibraryOpen, let win = windows[.mediaLibrary], win.isVisible && !win.isMiniaturized {
            closeMediaLibrary()
        } else {
            openOrFocusMediaLibrary()
        }
    }

    public func focusMediaLibrarySearch() {
        if isMediaLibraryOpen, let win = windows[.mediaLibrary] {
            if dockState.isMediaLibraryShaded {
                toggleShade(for: .mediaLibrary)
            }
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            dockState.activeModule = .mediaLibrary
            dockState.mediaLibrarySearchFocusToken &+= 1
            DispatchQueue.main.async { [weak self] in
                self?.dockState.mediaLibrarySearchFocusToken &+= 1
            }
        } else {
            focusPlaylistSearch()
        }
    }

    public func toggleSkinPopover() {
        dockState.showSkinPopover.toggle()
    }

    public func toggleAlwaysOnTop() {
        dockState.isAlwaysOnTop.toggle()
        let targetLevel: NSWindow.Level = dockState.isAlwaysOnTop ? .floating : .normal
        for (kind, win) in windows {
            if kind == .main && store.isMiniPlayerVisible {
                win.level = .floating
            } else {
                win.level = targetLevel
            }
        }
        store.showTemporaryBanner(dockState.isAlwaysOnTop ? "Winamp 窗口已置顶" : "已取消 Winamp 窗口置顶")
    }

    public func focusPlaylistSearch() {
        guard isClusterVisible else { return }
        if !dockState.isPlaylistVisible {
            toggleModule(.playlist)
        }
        if dockState.isPlaylistShaded {
            toggleShade(for: .playlist)
        }
        windows[.playlist]?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        dockState.activeModule = .playlist
        dockState.playlistSearchFocusToken &+= 1
        DispatchQueue.main.async { [weak self] in
            self?.dockState.playlistSearchFocusToken &+= 1
        }
    }

    /// `⌘⇧M` toggles compact floating Main WindowShade (hiding siblings) <-> restoring full snapped stack.
    public func toggleShadeMiniMode() {
        guard isClusterVisible, windows[.main] != nil else { return }
        if let backup = preShadeMiniBackup {
            preShadeMiniBackup = nil
            if dockState.isMainShaded != backup.mainShaded {
                toggleShade(for: .main)
            }
            if backup.eq && !dockState.isEQVisible { toggleModule(.equalizer) }
            if backup.pl && !dockState.isPlaylistVisible { toggleModule(.playlist) }
            if backup.cover && !dockState.isCoverVisible { toggleModule(.cover) }
            if backup.lyrics && !dockState.isLyricsVisible { toggleModule(.lyrics) }
            if backup.ml && !dockState.isMediaLibraryVisible { toggleModule(.mediaLibrary) }
            windows[.main]?.level = dockState.isAlwaysOnTop ? .floating : .normal
            store.isMiniPlayerVisible = false
        } else {
            preShadeMiniBackup = (
                dockState.isEQVisible,
                dockState.isPlaylistVisible,
                dockState.isCoverVisible,
                dockState.isLyricsVisible,
                dockState.isMediaLibraryVisible,
                dockState.isMainShaded
            )
            if dockState.isMediaLibraryVisible { toggleModule(.mediaLibrary) }
            if dockState.isLyricsVisible { toggleModule(.lyrics) }
            if dockState.isCoverVisible { toggleModule(.cover) }
            if dockState.isPlaylistVisible { toggleModule(.playlist) }
            if dockState.isEQVisible { toggleModule(.equalizer) }
            if !dockState.isMainShaded { toggleShade(for: .main) }
            windows[.main]?.level = .floating
            store.isMiniPlayerVisible = true
        }
    }

    public func toggleModule(_ kind: WinampModuleKind) {
        guard kind != .main else { return }
        let mainFrame = windows[.main]?.frame ?? savedFrames[.main] ?? NSRect(x: 200, y: 500, width: Winamp2Theme.moduleWidth, height: Winamp2Theme.mainHeight)

        switch kind {
        case .main:
            return
        case .equalizer:
            if dockState.isEQVisible, let win = windows[.equalizer] {
                savedFrames[.equalizer] = win.frame
                win.orderOut(nil); win.contentViewController = nil
                windows.removeValue(forKey: .equalizer)
                dockState.isEQVisible = false
            } else {
                dockState.isEQVisible = true
                let h = dockState.isEQShaded ? Winamp2Theme.shadeHeight : Winamp2Theme.eqHeight
                let frame = savedFrames[.equalizer].map { NSRect(x: $0.minX, y: $0.maxY - h, width: Winamp2Theme.moduleWidth, height: h) }
                    ?? NSRect(x: mainFrame.minX, y: mainFrame.minY - h, width: Winamp2Theme.moduleWidth, height: h)
                let win = makeWindow(kind: .equalizer, frame: frame)
                windows[.equalizer] = win; win.orderFront(nil)
            }
        case .playlist:
            if dockState.isPlaylistVisible, let win = windows[.playlist] {
                savedFrames[.playlist] = win.frame
                win.orderOut(nil); win.contentViewController = nil
                windows.removeValue(forKey: .playlist)
                dockState.isPlaylistVisible = false
            } else {
                dockState.isPlaylistVisible = true
                let defaultW = savedFrames[.playlist]?.width ?? Winamp2Theme.playlistDefaultSize.width
                let defaultH = dockState.isPlaylistShaded ? Winamp2Theme.shadeHeight : (savedFrames[.playlist]?.height ?? Winamp2Theme.playlistDefaultSize.height)
                let anchor = windows[.equalizer]?.frame ?? mainFrame
                let frame = savedFrames[.playlist].map { NSRect(x: $0.minX, y: $0.maxY - defaultH, width: max(Winamp2Theme.playlistMinSize.width, $0.width), height: defaultH) }
                    ?? NSRect(x: anchor.minX, y: anchor.minY - defaultH, width: defaultW, height: defaultH)
                let win = makeWindow(kind: .playlist, frame: frame)
                windows[.playlist] = win; win.orderFront(nil)
            }
        case .cover:
            if dockState.isCoverVisible, let win = windows[.cover] {
                savedFrames[.cover] = win.frame
                win.orderOut(nil); win.contentViewController = nil
                windows.removeValue(forKey: .cover)
                dockState.isCoverVisible = false
            } else {
                dockState.isCoverVisible = true
                let defaultW = savedFrames[.cover]?.width ?? Winamp2Theme.coverDefaultSize.width
                let defaultH = dockState.isCoverShaded ? Winamp2Theme.shadeHeight : (savedFrames[.cover]?.height ?? Winamp2Theme.coverDefaultSize.height)
                let frame = savedFrames[.cover].map { NSRect(x: $0.minX, y: $0.maxY - defaultH, width: max(Winamp2Theme.coverMinSize.width, $0.width), height: defaultH) }
                    ?? NSRect(x: mainFrame.maxX, y: mainFrame.maxY - defaultH, width: defaultW, height: defaultH)
                let win = makeWindow(kind: .cover, frame: frame)
                windows[.cover] = win; win.orderFront(nil)
            }
        case .lyrics:
            if dockState.isLyricsVisible, let win = windows[.lyrics] {
                savedFrames[.lyrics] = win.frame
                win.orderOut(nil); win.contentViewController = nil
                windows.removeValue(forKey: .lyrics)
                dockState.isLyricsVisible = false
            } else {
                dockState.isLyricsVisible = true
                let defaultW = savedFrames[.lyrics]?.width ?? Winamp2Theme.lyricsDefaultSize.width
                let defaultH = dockState.isLyricsShaded ? Winamp2Theme.shadeHeight : (savedFrames[.lyrics]?.height ?? Winamp2Theme.lyricsDefaultSize.height)
                let coverAnchor = windows[.cover]?.frame
                let fallbackOrigin = coverAnchor.map { NSPoint(x: $0.minX, y: $0.minY - defaultH) }
                    ?? NSPoint(x: mainFrame.maxX, y: mainFrame.maxY - defaultH)
                let frame = savedFrames[.lyrics].map { NSRect(x: $0.minX, y: $0.maxY - defaultH, width: max(Winamp2Theme.lyricsMinSize.width, $0.width), height: defaultH) }
                    ?? NSRect(origin: fallbackOrigin, size: CGSize(width: defaultW, height: defaultH))
                let win = makeWindow(kind: .lyrics, frame: frame)
                windows[.lyrics] = win; win.orderFront(nil)
            }
        case .mediaLibrary:
            if dockState.isMediaLibraryVisible, windows[.mediaLibrary] != nil {
                closeMediaLibrary()
            } else {
                store.prepareLibraryWindowForDisplay()
                dockState.isMediaLibraryVisible = true
                store.isLibraryWindowVisible = true
                let frame = resolvedMediaLibraryOpenFrame(mainFrame: mainFrame)
                let win = makeWindow(kind: .mediaLibrary, frame: frame)
                windows[.mediaLibrary] = win
                persistMLLayout(from: win)
                win.makeKeyAndOrderFront(nil)
                dockState.activeModule = .mediaLibrary
                store.isWindowOccluded = false
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func resolvedMediaLibraryOpenFrame(mainFrame initialMainFrame: NSRect) -> NSRect {
        let screen = windows[.main]?.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pad: CGFloat = 8

        // 1. Restore persisted user placement (relative to MAIN when docked, or absolute when detached!)
        if let saved = savedMLLayout {
            let maxW = min(Winamp2Theme.mediaLibraryMaxSize.width, max(Winamp2Theme.mediaLibraryMinSize.width, screen.width - pad * 2))
            let maxH = min(Winamp2Theme.mediaLibraryMaxSize.height, max(Winamp2Theme.mediaLibraryMinSize.height, screen.height - pad * 2))
            let w = max(Winamp2Theme.mediaLibraryMinSize.width, min(maxW, CGFloat(saved.width))).rounded()
            let fullH = max(Winamp2Theme.mediaLibraryMinSize.height, min(maxH, CGFloat(saved.height))).rounded()
            let h = dockState.isMediaLibraryShaded ? Winamp2Theme.shadeHeight : fullH

            if saved.isDockedToCluster, let liveMain = windows[.main]?.frame {
                let connected = connectedDockedModules(startingFrom: .main)
                let clusterFrames = connected.compactMap { windows[$0]?.frame }
                var effectiveOffsetX = CGFloat(saved.offsetXFromMain)
                var effectiveOffsetTopY = CGFloat(saved.offsetTopYFromMain)
                var desiredRect = NSRect(
                    x: (liveMain.minX + effectiveOffsetX).rounded(),
                    y: (liveMain.maxY + effectiveOffsetTopY - h).rounded(),
                    width: w,
                    height: h
                )

                // If the sibling module ML was docked against (e.g. ART/LRC) was since closed, re-snap flush to cluster's right edge!
                if !clusterFrames.contains(where: { rectsTouchMagnetically(desiredRect, $0, tolerance: 3.0) }) {
                    let clusterMaxX = clusterFrames.map(\.maxX).max() ?? liveMain.maxX
                    effectiveOffsetX = (clusterMaxX - liveMain.minX).rounded()
                    effectiveOffsetTopY = 0
                    desiredRect = NSRect(
                        x: (liveMain.minX + effectiveOffsetX).rounded(),
                        y: (liveMain.maxY - h).rounded(),
                        width: w,
                        height: h
                    )
                }

                // Shift the docked Winamp cluster just enough to keep the saved 0pt magnetic dock intact inside screen!
                let unionMinX = min(desiredRect.minX, clusterFrames.map(\.minX).min() ?? desiredRect.minX)
                let unionMaxX = max(desiredRect.maxX, clusterFrames.map(\.maxX).max() ?? desiredRect.maxX)
                let unionMinY = min(desiredRect.minY, clusterFrames.map(\.minY).min() ?? desiredRect.minY)
                let unionMaxY = max(desiredRect.maxY, clusterFrames.map(\.maxY).max() ?? desiredRect.maxY)

                var shiftX: CGFloat = 0
                if unionMaxX - unionMinX <= screen.width - pad * 2 {
                    if unionMaxX > screen.maxX - pad {
                        shiftX = (screen.maxX - pad) - unionMaxX
                    } else if unionMinX < screen.minX + pad {
                        shiftX = (screen.minX + pad) - unionMinX
                    }
                }
                var shiftY: CGFloat = 0
                if unionMaxY - unionMinY <= screen.height - pad * 2 {
                    if unionMinY < screen.minY + pad {
                        shiftY = (screen.minY + pad) - unionMinY
                    } else if unionMaxY > screen.maxY - pad {
                        shiftY = (screen.maxY - pad) - unionMaxY
                    }
                }
                shiftModules(connected, by: NSPoint(x: shiftX, y: shiftY))

                let updatedMain = windows[.main]?.frame ?? liveMain
                var finalX = (updatedMain.minX + effectiveOffsetX).rounded()
                var finalTopY = (updatedMain.maxY + effectiveOffsetTopY).rounded()
                finalX = max(screen.minX + pad, min(screen.maxX - w - pad, finalX))
                finalTopY = max(screen.minY + h + pad, min(screen.maxY - pad, finalTopY))
                return NSRect(x: finalX.rounded(), y: (finalTopY - h).rounded(), width: w, height: h)
            }

            let absX = max(screen.minX + pad, min(screen.maxX - w - pad, CGFloat(saved.absoluteX)))
            let absTopY = max(screen.minY + h + pad, min(screen.maxY - pad, CGFloat(saved.absoluteTopY)))
            return NSRect(x: absX.rounded(), y: (absTopY - h).rounded(), width: w, height: h)
        }

        // 2. Standalone ML opened before Main cluster is visible: center cleanly inside visible screen
        guard let liveMain = windows[.main]?.frame else {
            let clampedW = max(Winamp2Theme.mediaLibraryMinSize.width, min(Winamp2Theme.mediaLibraryDefaultSize.width, (screen.width - 24).rounded()))
            let clampedH = dockState.isMediaLibraryShaded
                ? Winamp2Theme.shadeHeight
                : max(Winamp2Theme.mediaLibraryMinSize.height, min(Winamp2Theme.mediaLibraryDefaultSize.height, (screen.height - 24).rounded()))
            let cx = max(screen.minX + 12, (screen.midX - clampedW / 2).rounded())
            let cy = max(screen.minY + 12, (screen.midY - clampedH / 2).rounded())
            return NSRect(x: cx, y: cy, width: clampedW, height: clampedH)
        }

        // 3. First-time magnetic dock: snap 0pt flush to the right edge of the connected Winamp cluster,
        //    matching full stack height (top flush with MAIN, bottom flush with PL/LRC) and sliding cluster left if needed!
        let connected = connectedDockedModules(startingFrom: .main)
        let clusterFrames = connected.compactMap { windows[$0]?.frame }
        let clusterMinX = clusterFrames.map(\.minX).min() ?? liveMain.minX
        let clusterMaxX = clusterFrames.map(\.maxX).max() ?? liveMain.maxX
        let clusterTopY = liveMain.maxY
        let clusterBottomY = clusterFrames.map(\.minY).min() ?? liveMain.minY
        let clusterWidth = clusterMaxX - clusterMinX

        let stackHeight = (clusterTopY - clusterBottomY).rounded()
        let maxAvailH = max(Winamp2Theme.mediaLibraryMinSize.height, (screen.height - pad * 2).rounded())
        let fullH = max(Winamp2Theme.mediaLibraryMinSize.height, min(min(Winamp2Theme.mediaLibraryMaxSize.height, maxAvailH), max(Winamp2Theme.mediaLibraryDefaultSize.height, stackHeight)))
        let targetH = dockState.isMediaLibraryShaded ? Winamp2Theme.shadeHeight : fullH

        let availBesideCluster = (screen.width - clusterWidth - pad * 2).rounded()
        if availBesideCluster >= Winamp2Theme.mediaLibraryMinSize.width {
            // Entire Winamp cluster + ML fits 0pt flush side-by-side with ZERO overlap!
            let mlW = min(Winamp2Theme.mediaLibraryDefaultSize.width, availBesideCluster).rounded()
            let overflowRight = (clusterMaxX + mlW) - (screen.maxX - pad)
            if overflowRight > 0.5 {
                let maxLeftShift = max(0, clusterMinX - (screen.minX + pad))
                let shiftLeft = min(overflowRight, maxLeftShift)
                shiftModules(connected, by: NSPoint(x: -shiftLeft, y: 0))
            }
            let shiftedRightX = connected.compactMap { windows[$0]?.frame.maxX }.max() ?? initialMainFrame.maxX
            let finalX = max(screen.minX + pad, min(screen.maxX - mlW - pad, shiftedRightX.rounded()))
            var topY = windows[.main]?.frame.maxY ?? clusterTopY
            if topY > screen.maxY - pad { topY = screen.maxY - pad }
            if topY - targetH < screen.minY + pad { topY = screen.minY + pad + targetH }
            return NSRect(x: finalX.rounded(), y: (topY - targetH).rounded(), width: mlW, height: targetH)
        }

        // Narrow screen fallback: dock 0pt flush to MAIN/EQ/PL right edge, sliding cluster left first to avoid covering MAIN!
        let availBesideMain = max(Winamp2Theme.mediaLibraryMinSize.width, (screen.width - liveMain.width - pad * 2).rounded())
        let mlW = min(Winamp2Theme.mediaLibraryDefaultSize.width, availBesideMain).rounded()
        let overflowRight = (liveMain.maxX + mlW) - (screen.maxX - pad)
        if overflowRight > 0.5 {
            let maxLeftShift = max(0, clusterMinX - (screen.minX + pad))
            let shiftLeft = min(overflowRight, maxLeftShift)
            shiftModules(connected, by: NSPoint(x: -shiftLeft, y: 0))
        }
        let shiftedMain = windows[.main]?.frame ?? liveMain
        let finalX = max(screen.minX + pad, min(screen.maxX - mlW - pad, shiftedMain.maxX.rounded()))
        var topY = shiftedMain.maxY
        if topY > screen.maxY - pad { topY = screen.maxY - pad }
        if topY - targetH < screen.minY + pad { topY = screen.minY + pad + targetH }
        return NSRect(x: finalX.rounded(), y: (topY - targetH).rounded(), width: mlW, height: targetH)
    }

    public func toggleShade(for kind: WinampModuleKind) {
        guard let win = windows[kind] else { return }
        let oldFrame = win.frame
        let newHeight: CGFloat
        switch kind {
        case .main:
            dockState.isMainShaded.toggle()
            newHeight = dockState.isMainShaded ? Winamp2Theme.shadeHeight : Winamp2Theme.mainHeight
        case .equalizer:
            dockState.isEQShaded.toggle()
            newHeight = dockState.isEQShaded ? Winamp2Theme.shadeHeight : Winamp2Theme.eqHeight
        case .playlist:
            dockState.isPlaylistShaded.toggle()
            if dockState.isPlaylistShaded {
                savedFrames[.playlist] = oldFrame
                newHeight = Winamp2Theme.shadeHeight
            } else {
                newHeight = max(Winamp2Theme.playlistMinSize.height, savedFrames[.playlist]?.height ?? Winamp2Theme.playlistDefaultSize.height)
            }
        case .cover:
            dockState.isCoverShaded.toggle()
            if dockState.isCoverShaded {
                savedFrames[.cover] = oldFrame
                newHeight = Winamp2Theme.shadeHeight
            } else {
                newHeight = max(Winamp2Theme.coverMinSize.height, savedFrames[.cover]?.height ?? Winamp2Theme.coverDefaultSize.height)
            }
        case .lyrics:
            dockState.isLyricsShaded.toggle()
            if dockState.isLyricsShaded {
                savedFrames[.lyrics] = oldFrame
                newHeight = Winamp2Theme.shadeHeight
            } else {
                newHeight = max(Winamp2Theme.lyricsMinSize.height, savedFrames[.lyrics]?.height ?? Winamp2Theme.lyricsDefaultSize.height)
            }
        case .mediaLibrary:
            dockState.isMediaLibraryShaded.toggle()
            if dockState.isMediaLibraryShaded {
                savedFrames[.mediaLibrary] = oldFrame
                newHeight = Winamp2Theme.shadeHeight
            } else {
                newHeight = max(Winamp2Theme.mediaLibraryMinSize.height, savedFrames[.mediaLibrary]?.height ?? Winamp2Theme.mediaLibraryDefaultSize.height)
            }
        }

        // Pin top edge (maxY) so collapsing slides cleanly upward — exact classic Winamp WindowShade!
        let newFrame = NSRect(x: oldFrame.minX, y: oldFrame.maxY - newHeight, width: oldFrame.width, height: newHeight)
        let deltaY = newFrame.minY - oldFrame.minY // > 0 when collapsing upward, < 0 when expanding downward

        // Cascade shift any modules magnetically stacked directly below this module!
        var belowToShift: [WinampModuleKind] = []
        if abs(deltaY) > 0.5 {
            var frontier: [NSRect] = [oldFrame]
            var visited: Set<WinampModuleKind> = [kind]
            while !frontier.isEmpty {
                let cur = frontier.removeFirst()
                for (otherKind, otherWin) in windows where !visited.contains(otherKind) {
                    let of = otherWin.frame
                    let touchesBottom = abs(of.maxY - cur.minY) <= 2.5
                    let overlapsX = min(of.maxX, cur.maxX) - max(of.minX, cur.minX) > 20
                    if touchesBottom && overlapsX {
                        visited.insert(otherKind)
                        belowToShift.append(otherKind)
                        frontier.append(of)
                    }
                }
            }
        }

        win.setFrame(newFrame, display: true, animate: false)
        for k in belowToShift {
            if let ow = windows[k] {
                var of = ow.frame
                of.origin.y += deltaY
                ow.setFrame(of, display: true, animate: false)
            }
        }
    }

    public func minimizeCluster() {
        for win in windows.values {
            win.miniaturize(nil)
        }
        store.isWindowOccluded = true
    }

    public func minimizeModule(_ kind: WinampModuleKind) {
        if kind == .main {
            minimizeCluster()
            return
        }
        windows[kind]?.miniaturize(nil)
        updateOcclusionState()
    }

    public func closeModule(_ kind: WinampModuleKind) {
        if kind == .main {
            hideCluster(preserveMediaLibraryPreference: true)
            onCloseEntireAppToBackground()
        } else if kind == .mediaLibrary {
            closeMediaLibrary()
            if !isClusterVisible && windows.isEmpty {
                onCloseEntireAppToBackground()
            }
        } else {
            toggleModule(kind)
        }
    }

    // MARK: - Screen-Space Zero-Jitter Magnetic Drag & Snap Engine

    public func beginDrag(kind: WinampModuleKind) {
        guard windows[kind] != nil else { return }
        draggingKind = kind
        dragStartMouse = NSEvent.mouseLocation
        dockState.activeModule = kind
        dragStartOrigins.removeAll()

        if kind == .main {
            // Dragging Main moves the entire magnetically-docked connected component!
            let connected = connectedDockedModules(startingFrom: .main)
            for k in connected {
                if let w = windows[k] {
                    dragStartOrigins[k] = w.frame.origin
                }
            }
        } else if let w = windows[kind] {
            // Dragging EQ or Playlist detaches smoothly to freely rearrange/re-snap anywhere!
            dragStartOrigins[kind] = w.frame.origin
        }
    }

    public func updateDrag(kind: WinampModuleKind) {
        guard draggingKind == kind, let primaryWin = windows[kind], let startOrigin = dragStartOrigins[kind] else { return }
        let curMouse = NSEvent.mouseLocation
        let rawDx = curMouse.x - dragStartMouse.x
        let rawDy = curMouse.y - dragStartMouse.y

        let rawRect = NSRect(
            x: (startOrigin.x + rawDx).rounded(),
            y: (startOrigin.y + rawDy).rounded(),
            width: primaryWin.frame.width,
            height: primaryWin.frame.height
        )

        let movingSet = Set(dragStartOrigins.keys)
        let stationaryRects = windows.compactMap { k, w -> NSRect? in
            movingSet.contains(k) ? nil : w.frame
        }
        let screenRect = primaryWin.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let snappedOrigin = applyMagneticSnap(
            rawRect: rawRect,
            stationaryRects: stationaryRects,
            screenRect: screenRect
        )
        let finalDx = snappedOrigin.x - startOrigin.x
        let finalDy = snappedOrigin.y - startOrigin.y

        for (k, orig) in dragStartOrigins {
            if let w = windows[k] {
                w.setFrameOrigin(NSPoint(x: orig.x + finalDx, y: orig.y + finalDy))
            }
        }
    }

    public func endDrag(kind: WinampModuleKind) {
        guard draggingKind == kind else { return }
        for (k, w) in windows {
            savedFrames[k] = w.frame
        }
        if let mlWin = windows[.mediaLibrary] {
            persistMLLayout(from: mlWin)
        }
        draggingKind = nil
        dragStartOrigins.removeAll()
    }

    // MARK: - Live Corner Resize (Playlist / Album Art / Lyrics with Magnetic Flush Alignment!)

    private func resizeBounds(for kind: WinampModuleKind) -> (min: CGSize, max: CGSize) {
        switch kind {
        case .playlist: return (Winamp2Theme.playlistMinSize, Winamp2Theme.playlistMaxSize)
        case .cover: return (Winamp2Theme.coverMinSize, Winamp2Theme.coverMaxSize)
        case .lyrics: return (Winamp2Theme.lyricsMinSize, Winamp2Theme.lyricsMaxSize)
        case .mediaLibrary: return (Winamp2Theme.mediaLibraryMinSize, Winamp2Theme.mediaLibraryMaxSize)
        default: return (CGSize(width: Winamp2Theme.moduleWidth, height: Winamp2Theme.mainHeight), CGSize(width: Winamp2Theme.moduleWidth, height: Winamp2Theme.mainHeight))
        }
    }

    private func isShaded(_ kind: WinampModuleKind) -> Bool {
        switch kind {
        case .main: return dockState.isMainShaded
        case .equalizer: return dockState.isEQShaded
        case .playlist: return dockState.isPlaylistShaded
        case .cover: return dockState.isCoverShaded
        case .lyrics: return dockState.isLyricsShaded
        case .mediaLibrary: return dockState.isMediaLibraryShaded
        }
    }

    public func beginResize(kind: WinampModuleKind) {
        guard let win = windows[kind], !isShaded(kind) else { return }
        resizingKind = kind
        resizingStartMouse = NSEvent.mouseLocation
        resizingStartFrame = win.frame
    }

    public func updateResize(kind: WinampModuleKind) {
        guard resizingKind == kind, let win = windows[kind], !isShaded(kind) else { return }
        let cur = NSEvent.mouseLocation
        let dx = cur.x - resizingStartMouse.x
        let dy = resizingStartMouse.y - cur.y // dragging downward increases height
        let bounds = resizeBounds(for: kind)

        var targetW = max(bounds.min.width, min(bounds.max.width, (resizingStartFrame.width + dx).rounded()))
        var targetH = max(bounds.min.height, min(bounds.max.height, (resizingStartFrame.height + dy).rounded()))

        // Magnetic flush snap for right edge (maxX) and bottom edge (minY) against sibling modules!
        let maxX = resizingStartFrame.minX + targetW
        let minY = resizingStartFrame.maxY - targetH
        for (k, w) in windows where k != kind {
            let of = w.frame
            if abs(maxX - of.maxX) <= Winamp2Theme.snapThreshold {
                targetW = max(bounds.min.width, min(bounds.max.width, of.maxX - resizingStartFrame.minX))
            }
            if abs(minY - of.minY) <= Winamp2Theme.snapThreshold {
                targetH = max(bounds.min.height, min(bounds.max.height, resizingStartFrame.maxY - of.minY))
            }
        }

        let newFrame = NSRect(
            x: resizingStartFrame.minX,
            y: resizingStartFrame.maxY - targetH,
            width: targetW,
            height: targetH
        )
        win.setFrame(newFrame, display: true, animate: false)
    }

    public func endResize(kind: WinampModuleKind) {
        guard resizingKind == kind else { return }
        if let win = windows[kind] {
            savedFrames[kind] = win.frame
            if kind == .mediaLibrary {
                persistMLLayout(from: win)
            }
        }
        resizingKind = nil
    }

    // MARK: - Magnetic Graph & Edge Snap Math

    private func connectedDockedModules(startingFrom root: WinampModuleKind) -> Set<WinampModuleKind> {
        var visited: Set<WinampModuleKind> = [root]
        var queue: [WinampModuleKind] = [root]
        while !queue.isEmpty {
            let cur = queue.removeFirst()
            guard let cf = windows[cur]?.frame else { continue }
            for (other, ow) in windows where !visited.contains(other) {
                if rectsTouchMagnetically(cf, ow.frame, tolerance: 2.5) {
                    visited.insert(other)
                    queue.append(other)
                }
            }
        }
        return visited
    }

    private func rectsTouchMagnetically(_ a: NSRect, _ b: NSRect, tolerance tol: CGFloat) -> Bool {
        let horizOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX) >= -tol
        let vertOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY) >= -tol
        let touchHoriz = (abs(a.maxX - b.minX) <= tol || abs(a.minX - b.maxX) <= tol) && vertOverlap
        let touchVert = (abs(a.maxY - b.minY) <= tol || abs(a.minY - b.maxY) <= tol) && horizOverlap
        return touchHoriz || touchVert
    }

    private func applyMagneticSnap(rawRect: NSRect, stationaryRects: [NSRect], screenRect: NSRect) -> NSPoint {
        let T = Winamp2Theme.snapThreshold
        var bestX = rawRect.minX
        var bestDistX = T + 1
        var bestY = rawRect.minY
        var bestDistY = T + 1

        func considerX(_ candidateMinX: CGFloat) {
            let d = abs(candidateMinX - rawRect.minX)
            if d < bestDistX {
                bestDistX = d
                bestX = candidateMinX
            }
        }
        func considerY(_ candidateMinY: CGFloat) {
            let d = abs(candidateMinY - rawRect.minY)
            if d < bestDistY {
                bestDistY = d
                bestY = candidateMinY
            }
        }

        // 1. Snap to sibling Winamp modules (edge-to-edge AND flush corner alignment!)
        for other in stationaryRects {
            let nearVert = rawRect.maxY >= other.minY - T && rawRect.minY <= other.maxY + T
            let nearHoriz = rawRect.maxX >= other.minX - T && rawRect.minX <= other.maxX + T

            if nearVert {
                considerX(other.maxX)                    // snap left edge to other's right edge
                considerX(other.minX - rawRect.width)    // snap right edge to other's left edge
                considerX(other.minX)                    // flush align left edges
                considerX(other.maxX - rawRect.width)    // flush align right edges
            }
            if nearHoriz {
                considerY(other.maxY)                    // snap bottom edge to other's top edge
                considerY(other.minY - rawRect.height)   // snap top edge to other's bottom edge
                considerY(other.maxY - rawRect.height)   // flush align top edges
                considerY(other.minY)                    // flush align bottom edges
            }
        }

        // 2. Snap to macOS screen edges
        considerX(screenRect.minX)
        considerX(screenRect.maxX - rawRect.width)
        considerY(screenRect.minY)
        considerY(screenRect.maxY - rawRect.height)

        return NSPoint(x: bestX, y: bestY)
    }

    // MARK: - Window Creation & Occlusion Delegate

    private func makeWindow(kind: WinampModuleKind, frame: NSRect) -> WinampModuleWindow {
        let win = WinampModuleWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = true
        win.backgroundColor = NSColor(red: 0.14, green: 0.15, blue: 0.21, alpha: 1.0)
        win.hasShadow = true
        win.level = dockState.isAlwaysOnTop ? .floating : .normal
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.onPerformClose = { [weak self] in
            self?.closeModule(kind)
        }

        let rootView: AnyView
        switch kind {
        case .main:
            rootView = AnyView(WinampMainModuleView(store: store, dock: self, dockState: dockState))
        case .equalizer:
            rootView = AnyView(WinampEqualizerModuleView(store: store, dock: self, dockState: dockState))
        case .playlist:
            rootView = AnyView(WinampPlaylistModuleView(store: store, dock: self, dockState: dockState))
        case .cover:
            rootView = AnyView(WinampCoverModuleView(store: store, dock: self, dockState: dockState))
        case .lyrics:
            rootView = AnyView(WinampLyricsModuleView(store: store, dock: self, dockState: dockState))
        case .mediaLibrary:
            rootView = AnyView(WinampMediaLibraryView(store: store, dock: self, dockState: dockState))
        }

        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: frame.size)
        win.contentViewController = hosting
        // CRITICAL: AppKit resets a borderless window to hosting.view's 0x0 frame upon assigning contentViewController
        // when sizingOptions = []. Always enforce the exact target frame AFTER setting contentViewController!
        win.setFrame(frame, display: true)
        return win
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        guard let win = notification.object as? WinampModuleWindow else { return }
        if let kind = windows.first(where: { $0.value === win })?.key {
            dockState.activeModule = kind
        }
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        updateOcclusionState()
    }

    public func windowDidMiniaturize(_ notification: Notification) {
        updateOcclusionState()
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        updateOcclusionState()
    }

    private func updateOcclusionState() {
        let anyVisible = windows.values.contains { $0.occlusionState.contains(.visible) && !$0.isMiniaturized }
        store.isWindowOccluded = !anyVisible
    }
}

// ============================================================================
// 2. Shared Authentic Winamp 2.x Classic Base-Skin Custom Controls
// ============================================================================

struct WinampChassisFrame<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Winamp2Theme.chassisTop, Winamp2Theme.chassisMid, Winamp2Theme.chassisBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            // Authentic subtle brushed-metal horizontal micro-scanlines
            Canvas { ctx, size in
                var y: CGFloat = 1
                while y < size.height {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.14)))
                    y += 3
                }
            }
            .allowsHitTesting(false)

            content
        }
        // Iconic sharp 1px 3D Winamp outer bevel (light top-left, deep black bottom-right)
        .overlay(
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                Path { p in
                    p.move(to: CGPoint(x: 0.5, y: h - 0.5))
                    p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                    p.addLine(to: CGPoint(x: w - 0.5, y: 0.5))
                }
                .stroke(Winamp2Theme.bevelLight.opacity(0.85), lineWidth: 1)

                Path { p in
                    p.move(to: CGPoint(x: w - 0.5, y: 0.5))
                    p.addLine(to: CGPoint(x: w - 0.5, y: h - 0.5))
                    p.addLine(to: CGPoint(x: 0.5, y: h - 0.5))
                }
                .stroke(Winamp2Theme.bevelDark, lineWidth: 1.2)
            }
            .allowsHitTesting(false)
        )
    }
}

struct WinampInsetWell<Content: View>: View {
    let backgroundColor: Color
    @ViewBuilder let content: Content

    init(backgroundColor: Color = .black, @ViewBuilder content: () -> Content) {
        self.backgroundColor = backgroundColor
        self.content = content()
    }

    var body: some View {
        ZStack {
            backgroundColor
            content
        }
        .overlay(
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                Path { p in
                    p.move(to: CGPoint(x: 0.5, y: h - 0.5))
                    p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                    p.addLine(to: CGPoint(x: w - 0.5, y: 0.5))
                }
                .stroke(Color.black, lineWidth: 1.1)

                Path { p in
                    p.move(to: CGPoint(x: w - 0.5, y: 0.5))
                    p.addLine(to: CGPoint(x: w - 0.5, y: h - 0.5))
                    p.addLine(to: CGPoint(x: 0.5, y: h - 0.5))
                }
                .stroke(Winamp2Theme.insetLight.opacity(0.85), lineWidth: 1)
            }
            .allowsHitTesting(false)
        )
    }
}

/// Authentic grooved-gold Winamp 2.x titlebar with zero-jitter screen-space window dragging!
struct WinampScanlineTitleBar: View {
    let title: String
    let isActive: Bool
    let isShaded: Bool
    let showMinimize: Bool
    let showLightningMenu: Bool
    let onDragBegan: () -> Void
    let onDragChanged: () -> Void
    let onDragEnded: () -> Void
    let onLightningTap: (() -> Void)?
    let onMinimize: (() -> Void)?
    let onToggleShade: () -> Void
    let onClose: () -> Void

    @State private var isDragging = false

    var body: some View {
        HStack(spacing: 5) {
            if showLightningMenu, let onLightningTap {
                Button(action: onLightningTap) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8.5, weight: .black))
                        .foregroundColor(Winamp2Theme.titleGold)
                        .frame(width: 14, height: 14)
                        .background(Color(hex: "#1E2232"))
                        .overlay(Rectangle().stroke(Winamp2Theme.bevelLight.opacity(0.6), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("切换皮肤外观 (⌘⇧T)")
            }

            scanlineGroove

            Text(title)
                .font(.system(size: 9.5, weight: .black, design: .monospaced))
                .tracking(1.4)
                .foregroundColor(isActive ? Winamp2Theme.titleGold : Winamp2Theme.titleGoldDim)
                .lineLimit(1)
                .fixedSize()

            scanlineGroove

            HStack(spacing: 2) {
                if showMinimize, let onMinimize {
                    titleMicroButton("minus", help: "最小化", action: onMinimize)
                }
                titleMicroButton(isShaded ? "square.split.1x2" : "equal", help: isShaded ? "展开模块" : "折叠为 WindowShade 条", action: onToggleShade)
                titleMicroButton("xmark", help: "关闭模块", action: onClose)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 21)
        .background(
            LinearGradient(
                colors: isActive
                    ? [Color(hex: "#2C324B"), Color(hex: "#1A1E30")]
                    : [Color(hex: "#262938"), Color(hex: "#191B26")],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    if !isDragging {
                        isDragging = true
                        onDragBegan()
                    }
                    onDragChanged()
                }
                .onEnded { _ in
                    if isDragging {
                        isDragging = false
                        onDragEnded()
                    }
                }
        )
        .onTapGesture(count: 2) {
            onToggleShade()
        }
    }

    private var scanlineGroove: some View {
        VStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                Rectangle()
                    .fill(
                        isActive
                            ? (i % 2 == 0 ? Winamp2Theme.titleGold.opacity(0.72) : Color(hex: "#584E32"))
                            : (i % 2 == 0 ? Color(hex: "#545C76") : Color(hex: "#252938"))
                    )
                    .frame(height: 1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func titleMicroButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 7.5, weight: .black))
                .foregroundColor(Color(hex: "#1B1E2B"))
                .frame(width: 13, height: 13)
                .background(
                    LinearGradient(
                        colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(Rectangle().stroke(Color.black.opacity(0.7), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Genuine 7-Segment LED Green Digital Clock (`MM:SS`) — the heart of Winamp 2.x's LCD!
private struct WinampSevenSegmentClock: View {
    let seconds: Double
    var compact: Bool = false

    var body: some View {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let mins = (total / 60) % 100
        let secs = total % 60
        let d0 = mins / 10
        let d1 = mins % 10
        let d2 = secs / 10
        let d3 = secs % 10

        HStack(spacing: compact ? 2 : 3.5) {
            SevenSegDigit(digit: d0, compact: compact)
            SevenSegDigit(digit: d1, compact: compact)
            VStack(spacing: compact ? 3 : 5) {
                Rectangle().fill(Winamp2Theme.lcdGreen).frame(width: compact ? 2 : 2.5, height: compact ? 2 : 2.5)
                Rectangle().fill(Winamp2Theme.lcdGreen).frame(width: compact ? 2 : 2.5, height: compact ? 2 : 2.5)
            }
            SevenSegDigit(digit: d2, compact: compact)
            SevenSegDigit(digit: d3, compact: compact)
        }
    }
}

private struct SevenSegDigit: View {
    let digit: Int
    let compact: Bool

    // Segments: 0:top, 1:topRight, 2:botRight, 3:bottom, 4:botLeft, 5:topLeft, 6:middle
    private static let mask: [[Bool]] = [
        [true,  true,  true,  true,  true,  true,  false], // 0
        [false, true,  true,  false, false, false, false], // 1
        [true,  true,  false, true,  true,  false, true ], // 2
        [true,  true,  true,  true,  false, false, true ], // 3
        [false, true,  true,  false, false, true,  true ], // 4
        [true,  false, true,  true,  false, true,  true ], // 5
        [true,  false, true,  true,  true,  true,  true ], // 6
        [true,  true,  true,  false, false, false, false], // 7
        [true,  true,  true,  true,  true,  true,  true ], // 8
        [true,  true,  true,  true,  false, true,  true ]  // 9
    ]

    var body: some View {
        let w: CGFloat = compact ? 7.5 : 11
        let h: CGFloat = compact ? 13 : 20
        let t: CGFloat = compact ? 1.6 : 2.3
        let segs = Self.mask[max(0, min(9, digit))]

        Canvas { ctx, size in
            let midY = size.height / 2
            let rects: [CGRect] = [
                CGRect(x: t, y: 0, width: size.width - t * 2, height: t),                           // 0 top
                CGRect(x: size.width - t, y: t, width: t, height: midY - t * 1.5),                  // 1 topRight
                CGRect(x: size.width - t, y: midY + t * 0.5, width: t, height: midY - t * 1.5),     // 2 botRight
                CGRect(x: t, y: size.height - t, width: size.width - t * 2, height: t),             // 3 bottom
                CGRect(x: 0, y: midY + t * 0.5, width: t, height: midY - t * 1.5),                  // 4 botLeft
                CGRect(x: 0, y: t, width: t, height: midY - t * 1.5),                               // 5 topLeft
                CGRect(x: t, y: midY - t * 0.5, width: size.width - t * 2, height: t)               // 6 middle
            ]
            for i in 0..<7 {
                ctx.fill(
                    Path(rects[i]),
                    with: .color(segs[i] ? Winamp2Theme.lcdGreen : Winamp2Theme.lcdDimGreen)
                )
            }
        }
        .frame(width: w, height: h)
    }
}

/// Classic Clickable Winamp Analyzer: 19-bar Green->Yellow->Red Segmented Spectrum <-> Green Oscilloscope.
private struct WinampAnalyzerCanvas: View {
    let bands: [Float]
    let peaks: [Float]
    let isOscilloscope: Bool

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))

            if isOscilloscope {
                var wave = Path()
                let n = max(1, min(bands.count, 32))
                let midY = size.height / 2
                for i in 0..<n {
                    let x = CGFloat(i) / CGFloat(max(1, n - 1)) * size.width
                    let sign: CGFloat = (i % 2 == 0) ? 1 : -1
                    let amp = CGFloat(max(0, min(1, bands[i]))) * (size.height * 0.44)
                    let y = midY + sign * amp
                    if i == 0 { wave.move(to: CGPoint(x: x, y: y)) } else { wave.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(wave, with: .color(Winamp2Theme.lcdGreen.opacity(0.35)), lineWidth: 2.6)
                ctx.stroke(wave, with: .color(Winamp2Theme.lcdGreen), lineWidth: 1.2)
                return
            }

            let bars = 19
            let gap: CGFloat = 1.5
            let barW = (size.width - CGFloat(bars - 1) * gap) / CGFloat(bars)
            let rows = 14
            let rowGap: CGFloat = 1.0
            let rowH = (size.height - CGFloat(rows - 1) * rowGap) / CGFloat(rows)

            for i in 0..<bars {
                let srcIdx = min(bands.count - 1, (i * bands.count) / bars)
                let val = bands.isEmpty ? 0 : max(0, min(1, bands[srcIdx]))
                let pk = peaks.isEmpty ? 0 : max(0, min(1, peaks[min(peaks.count - 1, srcIdx)]))
                let litRows = Int((val * Float(rows)).rounded())
                let x = CGFloat(i) * (barW + gap)

                for r in 0..<litRows {
                    let frac = Double(r) / Double(max(1, rows - 1))
                    let y = size.height - CGFloat(r + 1) * rowH - CGFloat(r) * rowGap
                    ctx.fill(
                        Path(CGRect(x: x, y: y, width: barW, height: max(1, rowH))),
                        with: .color(Winamp2Theme.heatColor(normalized: frac))
                    )
                }

                if pk > 0.04 {
                    let pkRow = min(rows - 1, Int((pk * Float(rows)).rounded()))
                    let pkY = size.height - CGFloat(pkRow + 1) * rowH - CGFloat(pkRow) * rowGap
                    ctx.fill(
                        Path(CGRect(x: x, y: max(0, pkY), width: barW, height: 1.5)),
                        with: .color(Color(hex: "#D6DCE8"))
                    )
                }
            }
        }
    }
}

/// Chunky 3D Beveled Winamp Keycap with Authentic Glowing Green LED Indicator Bar (`EQ`, `PL`, `ON`, `AUTO`, `SHUFFLE`, `REPEAT`, `LOCAL`).
struct WinampLEDKeycap: View {
    let title: String
    let isOn: Bool
    var width: CGFloat? = nil
    var height: CGFloat = 18
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(isOn ? Winamp2Theme.ledBright : Winamp2Theme.ledDark)
                    .frame(width: 4, height: height - 8)
                    .shadow(color: isOn ? Winamp2Theme.ledBright.opacity(0.85) : .clear, radius: 2.5)
                Text(title)
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .foregroundColor(Color(hex: "#161922"))
                    .lineLimit(1)
            }
            .padding(.horizontal, width == nil ? 6 : 3)
            .frame(width: width, height: height)
            .background(
                LinearGradient(
                    colors: isOn
                        ? [Color(hex: "#D4DAE6"), Color(hex: "#9098AE")]
                        : [Color(hex: "#B5BCCB"), Color(hex: "#737A8E")],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    Path { p in
                        p.move(to: CGPoint(x: 0.5, y: h - 0.5))
                        p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                        p.addLine(to: CGPoint(x: w - 0.5, y: 0.5))
                    }
                    .stroke(Color.white.opacity(0.75), lineWidth: 1)
                    Path { p in
                        p.move(to: CGPoint(x: w - 0.5, y: 0.5))
                        p.addLine(to: CGPoint(x: w - 0.5, y: h - 0.5))
                        p.addLine(to: CGPoint(x: 0.5, y: h - 0.5))
                    }
                    .stroke(Color.black.opacity(0.82), lineWidth: 1)
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Sharp 0px 3D beveled metallic Winamp steel action key (with optional gold highlight state).
struct WinampClassicActionKey: View {
    let title: String
    var isHighlighted: Bool = false
    var isDisabled: Bool = false
    var width: CGFloat? = nil
    var height: CGFloat = 21
    var horizontalPadding: CGFloat = 8
    var fontSize: CGFloat = 8.5
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        let btn = Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: .black, design: .monospaced))
                .foregroundColor(isDisabled ? Color(hex: "#464C5C") : Color(hex: "#161922"))
                .lineLimit(1)
                .padding(.horizontal, width == nil ? horizontalPadding : 2)
                .frame(width: width, height: height)
                .background(
                    LinearGradient(
                        colors: isHighlighted
                            ? [Winamp2Theme.titleGold, Color(hex: "#B59C5A")]
                            : [Color(hex: "#D0D6E4"), Color(hex: "#8A92A8"), Color(hex: "#6F768B")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        Path { p in
                            p.move(to: CGPoint(x: 0.5, y: h - 0.5))
                            p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                            p.addLine(to: CGPoint(x: w - 0.5, y: 0.5))
                        }
                        .stroke(Color.white.opacity(isDisabled ? 0.35 : 0.78), lineWidth: 1)
                        Path { p in
                            p.move(to: CGPoint(x: w - 0.5, y: 0.5))
                            p.addLine(to: CGPoint(x: w - 0.5, y: h - 0.5))
                            p.addLine(to: CGPoint(x: 0.5, y: h - 0.5))
                        }
                        .stroke(Color.black.opacity(0.86), lineWidth: 1)
                    }
                    .allowsHitTesting(false)
                )
                .opacity(isDisabled ? 0.65 : 1.0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)

        if let help {
            btn.help(help)
        } else {
            btn
        }
    }
}

/// Shared 1998 Winamp green/yellow/orange/red recessed heat groove + 3D beveled metallic thumb visual.
private struct WinampHeatSliderTrackVisual: View {
    let fraction: Double
    let heatNorm: Double
    var dimmed: Bool = false
    var isDragging: Bool = false
    var thumbW: CGFloat = 15

    var body: some View {
        let clampedFrac = max(0, min(1, fraction))
        GeometryReader { geo in
            let w = geo.size.width
            let usable = max(1, w - thumbW)
            let thumbX = CGFloat(clampedFrac) * usable

            ZStack(alignment: .leading) {
                // Recessed groove filled with Winamp dynamic heat color
                Rectangle()
                    .fill(Winamp2Theme.heatColor(normalized: heatNorm, dimmed: dimmed).opacity(0.85))
                    .frame(height: 10)
                    .overlay(
                        LinearGradient(colors: [.black.opacity(0.42), .clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                    )
                    .overlay(Rectangle().stroke(Color.black, lineWidth: 1))

                // 3D beveled metallic Winamp thumb cap
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: isDragging
                                ? [Color(hex: "#E4E9F4"), Color(hex: "#9DA5BA")]
                                : [Color(hex: "#D5DBE8"), Color(hex: "#8E96AA")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: thumbW, height: 14)
                    .overlay(
                        HStack(spacing: 2) {
                            Rectangle().fill(Color.black.opacity(0.45)).frame(width: 1, height: 7)
                            Rectangle().fill(Color.black.opacity(0.45)).frame(width: 1, height: 7)
                        }
                    )
                    .overlay(Rectangle().stroke(Color.black.opacity(0.8), lineWidth: 0.8))
                    .offset(x: thumbX)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Iconic Winamp Color-Shifting Volume Heat Slider backed by `VolumeControlSlot`
/// (1:1 CoreAudio parity via `DeckCommandBus`, scroll-wheel support, zero-deadzone drag & right-click mute).
private struct WinampVolumeHeatSlider: View {
    @ObservedObject var store: TapeAmpStore
    private let thumbW: CGFloat = 15

    var body: some View {
        let bus = store.commandBus
        VolumeControlSlot(
            commandBus: bus,
            inset: thumbW / 2,
            enableScrollWheel: true
        ) { state in
            let frac = Double(state.volume)
            WinampHeatSliderTrackVisual(
                fraction: frac,
                heatNorm: frac,
                dimmed: state.isMuted,
                isDragging: state.isDragging,
                thumbW: thumbW
            )
        }
        .frame(height: 16)
        .contextMenu {
            Button(bus.isMuted ? "取消静音" : "静音") {
                bus.toggleMute()
            }
        }
    }
}

/// Iconic Winamp Color-Shifting Horizontal Slider (Balance -1..1 with center snap & double-click reset).
private struct WinampHorizontalHeatSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var centeredBalance: Bool = false

    private let thumbW: CGFloat = 15

    var body: some View {
        let span = max(0.0001, range.upperBound - range.lowerBound)
        let frac = max(0, min(1, (value - range.lowerBound) / span))
        let heatNorm = centeredBalance ? abs(value) : frac

        GeometryReader { geo in
            let w = geo.size.width
            let usable = max(1, w - thumbW)

            WinampHeatSliderTrackVisual(
                fraction: frac,
                heatNorm: heatNorm,
                thumbW: thumbW
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let r = max(0, min(1, (val.location.x - thumbW / 2) / usable))
                        value = range.lowerBound + Double(r) * span
                    }
            )
        }
        .frame(height: 16)
    }
}

/// Iconic Winamp Full-Width Recessed Position/Seek Bar with Amber Metallic Thumb.
/// Backed by `ProgressControlSlot` for isolated clock observation, drag-debounce, and zero-deadzone seek via `DeckCommandBus`.
private struct WinampPositionSeekBar: View {
    let clock: PlaybackClockStore
    let store: TapeAmpStore

    private let thumbW: CGFloat = 42

    var body: some View {
        ProgressControlSlot(
            clock: clock,
            commandBus: store.commandBus,
            inset: thumbW / 2,
            toolTip: "拖拽调整播放进度"
        ) { state in
            GeometryReader { geo in
                let w = geo.size.width
                let usable = max(1, w - thumbW)
                let thumbX = CGFloat(state.progress) * usable

                ZStack(alignment: .leading) {
                    WinampInsetWell {
                        LinearGradient(colors: [Color(hex: "#181C28"), Color(hex: "#0D1018")], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(height: 12)

                    // Classic Winamp amber/tan metallic beveled position slider thumb
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: state.isDragging
                                    ? [Color(hex: "#F4E1AA"), Color(hex: "#C9AF6A"), Color(hex: "#8A7541")]
                                    : [Color(hex: "#E6D298"), Color(hex: "#B59C5A"), Color(hex: "#7A6738")],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: thumbW, height: 14)
                        .overlay(
                            HStack(spacing: 3) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Rectangle().fill(Color.black.opacity(0.45)).frame(width: 1, height: 7)
                                }
                            }
                        )
                        .overlay(
                            GeometryReader { g in
                                Path { p in
                                    p.move(to: CGPoint(x: 0.5, y: g.size.height - 0.5))
                                    p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                                    p.addLine(to: CGPoint(x: g.size.width - 0.5, y: 0.5))
                                }.stroke(Color.white.opacity(0.68), lineWidth: 1)
                                Path { p in
                                    p.move(to: CGPoint(x: g.size.width - 0.5, y: 0.5))
                                    p.addLine(to: CGPoint(x: g.size.width - 0.5, y: g.size.height - 0.5))
                                    p.addLine(to: CGPoint(x: 0.5, y: g.size.height - 0.5))
                                }.stroke(Color.black.opacity(0.85), lineWidth: 1)
                            }
                        )
                        .offset(x: thumbX)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 16)
    }
}

/// THE AUTHENTIC WINAMP 2.x VERTICAL EQ SLIDER (Dynamic Red->Yellow->Green Groove + 3D Metallic Notched Thumb!).
private struct WinampVerticalEQSlider: View {
    let gainDB: Double // -12 ... +12
    let label: String
    let isEQEnabled: Bool
    let onChange: (Double) -> Void
    let onResetZero: () -> Void

    var body: some View {
        let norm = max(0.0, min(1.0, (gainDB + 12.0) / 24.0)) // 0 = -12dB, 0.5 = 0dB, 1 = +12dB
        let grooveColor = Winamp2Theme.heatColor(normalized: norm, dimmed: !isEQEnabled)

        VStack(spacing: 3) {
            GeometryReader { geo in
                let h = geo.size.height
                let thumbH: CGFloat = 14
                let usable = max(1, h - thumbH)
                let thumbY = CGFloat(1.0 - norm) * usable

                ZStack(alignment: .top) {
                    // Recessed dynamic-color groove (iconic Winamp EQ bar background!)
                    ZStack {
                        Rectangle()
                            .fill(grooveColor)
                        // Subtle inner vertical shadow & centerline slot
                        LinearGradient(
                            colors: [.black.opacity(0.45), .clear, .black.opacity(0.35)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        Rectangle()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: 2)
                        // Center 0 dB hairline tick
                        Rectangle()
                            .fill(Color.white.opacity(0.35))
                            .frame(height: 1)
                    }
                    .frame(width: 14, height: h)
                    .overlay(Rectangle().stroke(Color.black, lineWidth: 1.1))

                    // Chunky 3D metallic beveled Winamp EQ thumb cap with dark horizontal notch!
                    ZStack {
                        LinearGradient(
                            colors: [Color(hex: "#DBE0EC"), Color(hex: "#A5ADC2"), Color(hex: "#737B90")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        // Iconic dark center notch line
                        Rectangle()
                            .fill(Color(hex: "#1B1E2A"))
                            .frame(width: 12, height: 1.5)
                        Rectangle()
                            .fill(Color.white.opacity(0.65))
                            .frame(width: 12, height: 0.7)
                            .offset(y: 1.1)
                    }
                    .frame(width: 17, height: thumbH)
                    .overlay(
                        GeometryReader { g in
                            Path { p in
                                p.move(to: CGPoint(x: 0.5, y: g.size.height - 0.5))
                                p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                                p.addLine(to: CGPoint(x: g.size.width - 0.5, y: 0.5))
                            }.stroke(Color.white.opacity(0.82), lineWidth: 1)
                            Path { p in
                                p.move(to: CGPoint(x: g.size.width - 0.5, y: 0.5))
                                p.addLine(to: CGPoint(x: g.size.width - 0.5, y: g.size.height - 0.5))
                                p.addLine(to: CGPoint(x: 0.5, y: g.size.height - 0.5))
                            }.stroke(Color.black.opacity(0.9), lineWidth: 1)
                        }
                    )
                    .offset(y: thumbY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let r = max(0, min(1, 1.0 - (val.location.y - thumbH / 2) / usable))
                            let db = (Double(r) * 24.0) - 12.0
                            let snapped = abs(db) < 0.45 ? 0.0 : db
                            onChange(snapped)
                        }
                )
                .onTapGesture(count: 2) {
                    onResetZero()
                }
            }
            .frame(width: 22, height: 84)

            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: "#B8C4DC"))
                .lineLimit(1)
        }
        .help("\(label): \(String(format: "%+.1f dB", gainDB))（双击归零）")
    }
}

/// Iconic Black-Glass Winamp Equalizer Spline Graph (Top Center of EQ Module).
private struct WinampEQSplineGraph: View {
    let preset: PEQPreset
    let isEnabled: Bool

    var body: some View {
        WinampInsetWell {
            Canvas { ctx, size in
                let midY = size.height / 2

                // Subtle 0 dB center reference line
                var zero = Path()
                zero.move(to: CGPoint(x: 0, y: midY))
                zero.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(zero, with: .color(Color(hex: "#364B66")), lineWidth: 0.8)

                // Preamp horizontal shift reference line
                let preY = midY - CGFloat(max(-12, min(12, preset.preampDB)) / 14.0) * (size.height * 0.42)
                var prePath = Path()
                prePath.move(to: CGPoint(x: 0, y: preY))
                prePath.addLine(to: CGPoint(x: size.width, y: preY))
                ctx.stroke(prePath, with: .color(Color(hex: "#2B6A45").opacity(0.65)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 2]))

                let eq = ParametricEQ(sampleRate: 48000, channels: 2)
                eq.configure(bands: preset.bands, preampDB: 0, sampleRate: 48000, channels: 2)

                let steps = 84
                for i in 0..<steps {
                    let f0 = Double(i) / Double(steps)
                    let f1 = Double(i + 1) / Double(steps)
                    let freq0 = 24.0 * pow(800.0, f0)
                    let freq1 = 24.0 * pow(800.0, f1)
                    let db0 = isEnabled ? max(-14.0, min(14.0, eq.magnitudeDB(atFrequency: freq0))) : 0.0
                    let db1 = isEnabled ? max(-14.0, min(14.0, eq.magnitudeDB(atFrequency: freq1))) : 0.0

                    let x0 = CGFloat(f0) * size.width
                    let x1 = CGFloat(f1) * size.width
                    let y0 = midY - CGFloat(db0 / 14.0) * (size.height * 0.43)
                    let y1 = midY - CGFloat(db1 / 14.0) * (size.height * 0.43)

                    let heatNorm = max(0, min(1, ((db0 + db1) * 0.5 + 12.0) / 24.0))
                    var seg = Path()
                    seg.move(to: CGPoint(x: x0, y: y0))
                    seg.addLine(to: CGPoint(x: x1, y: y1))
                    ctx.stroke(
                        seg,
                        with: .color(Winamp2Theme.heatColor(normalized: heatNorm, dimmed: !isEnabled)),
                        lineWidth: 1.8
                    )
                }
            }
        }
    }
}

private struct WinampBevelTransportButton: View {
    let symbol: String
    var width: CGFloat = 31
    var height: CGFloat = 23
    var iconSize: CGFloat = 10.5
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .black))
                .foregroundColor(Color(hex: "#181C26"))
                .frame(width: width, height: height)
                .background(
                    LinearGradient(
                        colors: [Color(hex: "#D3D9E6"), Color(hex: "#959DB2"), Color(hex: "#6B7287")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        Path { p in
                            p.move(to: CGPoint(x: 0.5, y: h - 0.5))
                            p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                            p.addLine(to: CGPoint(x: w - 0.5, y: 0.5))
                        }.stroke(Color.white.opacity(0.8), lineWidth: 1)
                        Path { p in
                            p.move(to: CGPoint(x: w - 0.5, y: 0.5))
                            p.addLine(to: CGPoint(x: w - 0.5, y: h - 0.5))
                            p.addLine(to: CGPoint(x: 0.5, y: h - 0.5))
                        }.stroke(Color.black.opacity(0.88), lineWidth: 1)
                    }
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// ============================================================================
// 3. Module 1: Authentic Winamp Main Deck Window (412 × 174 / Shade 412 × 26)
// ============================================================================

public struct WinampMainModuleView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    @ObservedObject var dockState: WinampDockState
    unowned let dock: WinampDesktopDockController

    @State private var isOscilloscope: Bool = false

    public init(store: TapeAmpStore, dock: WinampDesktopDockController, dockState: WinampDockState) {
        self.store = store
        self.clock = store.clock
        self.dock = dock
        self.dockState = dockState
    }

    private var skinPopoverPalette: SkinPalette {
        SkinPalette.resolve(
            skin: .winampClassic,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor
        )
    }

    public var body: some View {
        WinampChassisFrame {
            if dockState.isMainShaded {
                mainWindowShadeBar
            } else {
                VStack(spacing: 0) {
                    WinampScanlineTitleBar(
                        title: "WINAMP",
                        isActive: dockState.activeModule == .main,
                        isShaded: false,
                        showMinimize: true,
                        showLightningMenu: true,
                        onDragBegan: { dock.beginDrag(kind: .main) },
                        onDragChanged: { dock.updateDrag(kind: .main) },
                        onDragEnded: { dock.endDrag(kind: .main) },
                        onLightningTap: { dockState.showSkinPopover.toggle() },
                        onMinimize: { dock.minimizeCluster() },
                        onToggleShade: { handleMainShadeToggle() },
                        onClose: { dock.closeModule(.main) }
                    )
                    .popover(isPresented: $dockState.showSkinPopover, arrowEdge: .bottom) {
                        SkinSwitcherPopoverView(store: store, palette: skinPopoverPalette) {
                            dockState.showSkinPopover = false
                        }
                    }

                    mainBodyContent
                        .padding(.horizontal, 10)
                        .padding(.top, 7)
                        .padding(.bottom, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contextMenu {
            winampMainContextMenu
        }
        .onChange(of: store.activeSkin) { _, newSkin in
            if newSkin != .winampClassic {
                dockState.showSkinPopover = false
            }
        }
        .onChange(of: store.showSkinPopover) { _, show in
            if show {
                dockState.showSkinPopover = true
                store.showSkinPopover = false
            }
        }
        .modifier(TapeAmpGlobalModalsModifier(store: store))
    }

    private func toggleWinampMediaLibrary() {
        if store.onToggleLibraryWindow != nil {
            store.commandBus.toggleLibrary()
        } else {
            dock.toggleMediaLibrary()
        }
    }

    private func handleMainShadeToggle() {
        if store.commandBus.isMiniPlayerVisible {
            if store.onToggleMiniPlayer != nil {
                store.commandBus.toggleMiniPlayer()
            } else {
                dock.toggleShadeMiniMode()
            }
        } else {
            dock.toggleShade(for: .main)
        }
    }

    private func toggleWinampMiniMode() {
        if store.onToggleMiniPlayer != nil {
            store.commandBus.toggleMiniPlayer()
        } else {
            dock.toggleShadeMiniMode()
        }
    }

    @ViewBuilder
    private var winampMainContextMenu: some View {
        let bus = store.commandBus
        Button(dockState.isMediaLibraryVisible || bus.isLibraryVisible ? "隐藏媒体库 ML (⌘L)" : "打开媒体库 ML (⌘L)") {
            toggleWinampMediaLibrary()
        }
        Button(bus.isMiniPlayerVisible ? "还原完整六模块 (⌘⇧M)" : "迷你 WindowShade 模式 (⌘⇧M)") {
            toggleWinampMiniMode()
        }
        Button(dockState.isAlwaysOnTop ? "取消窗口置顶" : "窗口置顶") {
            dock.toggleAlwaysOnTop()
        }
        Divider()
        Button("切换皮肤外观 (⌘⇧T)") {
            dockState.showSkinPopover.toggle()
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
        Button(bus.isMuted ? "取消静音" : "静音") {
            bus.toggleMute()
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
        Button("关闭至后台播放") {
            dock.closeModule(.main)
        }
    }

    private var mainWindowShadeBar: some View {
        let bus = store.commandBus
        return HStack(spacing: 4) {
            Button(action: { dockState.showSkinPopover.toggle() }) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8.5, weight: .black))
                    .foregroundColor(Winamp2Theme.titleGold)
                    .frame(width: 15, height: 15)
                    .background(Color(hex: "#1E2232"))
                    .overlay(Rectangle().stroke(Winamp2Theme.bevelLight.opacity(0.6), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $dockState.showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(store: store, palette: skinPopoverPalette) {
                    dockState.showSkinPopover = false
                }
            }

            WinampInsetWell {
                WinampSevenSegmentClock(seconds: clock.currentTime, compact: true)
                    .padding(.horizontal, 3)
            }
            .frame(width: 46, height: 18)

            HStack(spacing: 1.5) {
                WinampBevelTransportButton(symbol: "backward.end.fill", width: 18, height: 17, iconSize: 7.5, help: "上一曲") { bus.previousTrack() }
                WinampBevelTransportButton(symbol: "play.fill", width: 18, height: 17, iconSize: 7.5, help: "播放") { if !bus.isPlaying { bus.playPause() } }
                WinampBevelTransportButton(symbol: "pause.fill", width: 18, height: 17, iconSize: 7.5, help: "暂停") { if bus.isPlaying { bus.playPause() } }
                WinampBevelTransportButton(symbol: "stop.fill", width: 18, height: 17, iconSize: 7.5, help: "停止") { bus.stop() }
                WinampBevelTransportButton(symbol: "forward.end.fill", width: 18, height: 17, iconSize: 7.5, help: "下一曲") { bus.nextTrack() }
            }

            WinampInsetWell {
                Text(bus.currentTrack.map { "\($0.artist) - \($0.title)" } ?? "TAPEAMP WINAMP")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(Winamp2Theme.lcdGreen)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 18)

            // Shade Heart + [词] + [ML] micro buttons
            Button(action: { bus.toggleFavorite() }) {
                let fav = bus.isCurrentTrackFavorite
                Image(systemName: fav ? "heart.fill" : "heart")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(fav ? Color(hex: "#FF3B5C") : Color(hex: "#1B1E2B"))
                    .frame(width: 15, height: 15)
                    .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .disabled(bus.currentTrack == nil)
            .help("红心收藏")

            Button(action: { bus.toggleDesktopLyrics() }) {
                Text("词")
                    .font(.system(size: 8.5, weight: .black))
                    .foregroundColor(bus.showDesktopLyrics ? Winamp2Theme.ledBright : Color(hex: "#1B1E2B"))
                    .frame(width: 16, height: 15)
                    .background(bus.showDesktopLyrics ? Color(hex: "#14261D") : Color(hex: "#B5BCCB"))
                    .overlay(Rectangle().stroke(Color.black.opacity(0.8), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .help("开关桌面悬浮歌词 [词]")

            let mlActive = dockState.isMediaLibraryVisible || bus.isLibraryVisible
            Button(action: { toggleWinampMediaLibrary() }) {
                Text("ML")
                    .font(.system(size: 7.5, weight: .black, design: .monospaced))
                    .foregroundColor(mlActive ? Winamp2Theme.ledBright : Color(hex: "#1B1E2B"))
                    .frame(width: 21, height: 15)
                    .background(mlActive ? Color(hex: "#14261D") : Color(hex: "#B5BCCB"))
                    .overlay(Rectangle().stroke(Color.black.opacity(0.8), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .help("打开 / 隐藏 Winamp 媒体库 (⌘L)")

            HStack(spacing: 2) {
                Button(action: { handleMainShadeToggle() }) {
                    Image(systemName: "square.split.1x2")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help(bus.isMiniPlayerVisible ? "还原完整六模块 (⌘⇧M)" : "展开主窗口")

                Button(action: { dock.closeModule(.main) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help("关闭至后台播放")
            }
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    dock.beginDragIfNeeded(kind: .main)
                    dock.updateDrag(kind: .main)
                }
                .onEnded { _ in dock.endDrag(kind: .main) }
        )
        .onTapGesture(count: 2) { handleMainShadeToggle() }
    }

    private var mainBodyContent: some View {
        let bus = store.commandBus
        return VStack(spacing: 6) {
            // Top Section: Left LCD (O-A-I-D-V + 7-seg Clock + Spectrum) & Right Info + Vol/Bal/EQ/PL
            HStack(spacing: 8) {
                // Left LCD Well (148 × 72)
                WinampInsetWell {
                    HStack(spacing: 5) {
                        // Active Classic O-A-I-D-V Clutterbar Micro-Buttons
                        VStack(spacing: 1) {
                            clutterButton("O", active: bus.isEQEnabled, help: "O · 打开均衡器、声道平衡与 DAC 设置 (⌘,)") {
                                bus.openEQ()
                            }
                            clutterButton("A", active: dockState.isAlwaysOnTop, help: "A · 切换 Winamp 窗口置顶") {
                                dock.toggleAlwaysOnTop()
                            }
                            clutterButton("I", active: false, help: "I · 编辑当前歌曲元信息 (⌘I)") {
                                if let cur = bus.currentTrack {
                                    store.openTagEditor(for: [cur])
                                }
                            }
                            clutterButton("D", active: bus.showDesktopLyrics, help: "D · 开关桌面悬浮歌词 [词]") {
                                bus.toggleDesktopLyrics()
                            }
                            clutterButton("V", active: dockState.isMediaLibraryVisible || bus.isLibraryVisible, help: "V · 打开 / 隐藏 Winamp 媒体库 (⌘L)") {
                                toggleWinampMediaLibrary()
                            }
                        }
                        .padding(.leading, 3)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                playbackGlyph
                                Spacer(minLength: 2)
                                WinampSevenSegmentClock(seconds: clock.currentTime)
                            }
                            .padding(.trailing, 4)

                            WinampAnalyzerCanvas(
                                bands: clock.meterSnapshot.spectrumBands,
                                peaks: clock.meterSnapshot.spectrumPeaks,
                                isOscilloscope: isOscilloscope
                            )
                            .frame(height: 30)
                            .contentShape(Rectangle())
                            .onTapGesture { isOscilloscope.toggle() }
                            .help("点击切换频谱 / 示波器")
                        }
                        .padding(.vertical, 5)
                        .padding(.trailing, 5)
                    }
                }
                .frame(width: 148, height: 74)

                // Right LCD + Format + Volume/Balance/EQ/PL
                VStack(spacing: 5) {
                    // Track Marquee LCD
                    WinampInsetWell {
                        Text(marqueeText)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Winamp2Theme.lcdGreen)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                    }
                    .frame(height: 20)

                    // kbps · kHz · STEREO · Heart micro-button row
                    HStack(spacing: 4) {
                        lcdMiniReadout(kbpsText, width: 34)
                        Text("kbps").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(Color(hex: "#B5C0D8"))
                        lcdMiniReadout(khzText, width: 24)
                        Text("kHz").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(Color(hex: "#B5C0D8"))
                        Spacer(minLength: 2)
                        Text("STEREO")
                            .font(.system(size: 8, weight: .black, design: .monospaced))
                            .foregroundColor(Winamp2Theme.lcdGreen)
                        Button(action: { bus.toggleFavorite() }) {
                            let isFav = bus.isCurrentTrackFavorite
                            Image(systemName: isFav ? "heart.fill" : "heart")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(isFav ? Color(hex: "#FF3B5C") : Color(hex: "#181C26"))
                                .frame(width: 17, height: 15)
                                .background(
                                    LinearGradient(
                                        colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(Rectangle().stroke(Color.black.opacity(0.82), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .disabled(bus.currentTrack == nil)
                        .help(bus.isCurrentTrackFavorite ? "取消红心收藏" : "红心收藏当前歌曲")
                    }
                    .frame(height: 17)

                    // Volume Heat Slider (`VolumeControlSlot`) + Real Bidirectional Balance Slider + [EQ] [PL] [ML] LED Keycaps
                    HStack(spacing: 4) {
                        WinampVolumeHeatSlider(store: store)
                            .frame(width: 72)

                        WinampHorizontalHeatSlider(
                            value: Binding(
                                get: { Double(store.channelBalance) },
                                set: { raw in
                                    let snapped = abs(raw) < 0.04 ? 0.0 : raw
                                    store.setChannelBalance(Float(snapped))
                                }
                            ),
                            range: -1...1,
                            centeredBalance: true
                        )
                        .frame(width: 44)
                        .onTapGesture(count: 2) { store.setChannelBalance(0.0) }
                        .help(winampBalanceTooltip)

                        Spacer(minLength: 1)

                        WinampLEDKeycap(title: "EQ", isOn: dockState.isEQVisible, width: 32, height: 18) {
                            dock.toggleModule(.equalizer)
                        }
                        .help("显示 / 隐藏均衡器窗口")

                        WinampLEDKeycap(title: "PL", isOn: dockState.isPlaylistVisible, width: 32, height: 18) {
                            dock.toggleModule(.playlist)
                        }
                        .help("显示 / 隐藏播放列表窗口")

                        WinampLEDKeycap(title: "ML", isOn: dockState.isMediaLibraryVisible || bus.isLibraryVisible, width: 32, height: 18) {
                            toggleWinampMediaLibrary()
                        }
                        .help("打开 / 隐藏 Winamp 媒体库 (⌘L)")
                    }
                }
            }

            // Full-Width Amber Position Seek Bar (`ProgressControlSlot`)
            WinampPositionSeekBar(clock: clock, store: store)

            // Bottom Row: Classic 5 Transport Keys + Eject + Shuffle/Repeat + [ART] [LRC] + Skin Switcher
            HStack(spacing: 3) {
                HStack(spacing: 2) {
                    WinampBevelTransportButton(symbol: "backward.end.fill", width: 27, height: 22, iconSize: 10, help: "上一曲") { bus.previousTrack() }
                    WinampBevelTransportButton(symbol: "play.fill", width: 27, height: 22, iconSize: 10, help: "播放") { if !bus.isPlaying { bus.playPause() } }
                    WinampBevelTransportButton(symbol: "pause.fill", width: 27, height: 22, iconSize: 10, help: "暂停") { if bus.isPlaying { bus.playPause() } }
                    WinampBevelTransportButton(symbol: "stop.fill", width: 27, height: 22, iconSize: 10, help: "停止") { bus.stop() }
                    WinampBevelTransportButton(symbol: "forward.end.fill", width: 27, height: 22, iconSize: 10, help: "下一曲") { bus.nextTrack() }
                }

                WinampBevelTransportButton(symbol: "eject.fill", width: 24, height: 22, iconSize: 9, help: "导入本地音乐文件夹") {
                    store.pickAndImportLocalFolder()
                }
                .padding(.leading, 2)

                Spacer(minLength: 2)

                WinampLEDKeycap(title: "SHUF", isOn: bus.isShuffled, width: 46, height: 20) {
                    bus.toggleShuffle()
                }
                .help("随机播放")

                WinampLEDKeycap(
                    title: bus.repeatMode == .one ? "REP1" : "REP",
                    isOn: bus.repeatMode != .off,
                    width: 44,
                    height: 20
                ) {
                    bus.cycleRepeatMode()
                }
                .help("循环模式：\(bus.repeatMode.rawValue)")

                WinampLEDKeycap(title: "ART", isOn: dockState.isCoverVisible, width: 39, height: 20) {
                    dock.toggleModule(.cover)
                }
                .help("显示 / 隐藏专辑封面窗口")

                WinampLEDKeycap(title: "LRC", isOn: dockState.isLyricsVisible, width: 39, height: 20) {
                    dock.toggleModule(.lyrics)
                }
                .help("显示 / 隐藏歌词窗口")

                Button(action: { dockState.showSkinPopover.toggle() }) {
                    Text("SKIN")
                        .font(.system(size: 8, weight: .black, design: .monospaced))
                        .foregroundColor(Winamp2Theme.titleGold)
                        .frame(width: 31, height: 20)
                        .background(Color(hex: "#202434"))
                        .overlay(Rectangle().stroke(Winamp2Theme.bevelLight.opacity(0.65), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .help("切换外观皮肤 (⌘⇧T)")
            }
        }
    }

    @ViewBuilder
    private var playbackGlyph: some View {
        switch store.playbackState {
        case .playing:
            Image(systemName: "play.fill")
                .font(.system(size: 9))
                .foregroundColor(Winamp2Theme.lcdGreen)
        case .paused:
            Image(systemName: "pause.fill")
                .font(.system(size: 9))
                .foregroundColor(Color(hex: "#FACC15"))
        default:
            Image(systemName: "stop.fill")
                .font(.system(size: 8.5))
                .foregroundColor(Color(hex: "#EF4444"))
        }
    }

    private func clutterButton(_ letter: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 7.2, weight: .black, design: .monospaced))
                .foregroundColor(active ? Winamp2Theme.titleGold : Color(hex: "#67728C"))
                .frame(width: 11, height: 11)
                .background(active ? Winamp2Theme.titleGold.opacity(0.14) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var winampBalanceTooltip: String {
        let b = store.channelBalance
        if abs(b) < 0.01 { return "声道平衡：居中（Bit-Perfect 直出，双击归中）" }
        let pct = Int((abs(b) * 100).rounded())
        return b < 0 ? "声道平衡：偏左 \(pct)%（双击归中恢复直出）" : "声道平衡：偏右 \(pct)%（双击归中恢复直出）"
    }

    private func lcdMiniReadout(_ text: String, width: CGFloat) -> some View {
        WinampInsetWell {
            Text(text)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(Winamp2Theme.lcdGreen)
                .lineLimit(1)
        }
        .frame(width: width, height: 15)
    }

    private var marqueeText: String {
        guard let t = store.currentTrack else { return "*** TAPEAMP LOSSLESS ***" }
        let idxPrefix = store.queueIndex >= 0 ? "\(store.queueIndex + 1). " : ""
        return "\(idxPrefix)\(t.artist) - \(t.title) (\(formatClock(clock.duration)))  ***"
    }

    private var kbpsText: String {
        guard let t = store.currentTrack else { return "---" }
        if t.bitrate > 0 { return "\(t.bitrate / 1000)" }
        return "\(max(320, (t.sampleRate * t.bitDepth * max(1, t.channels)) / 1000))"
    }

    private var khzText: String {
        guard let t = store.currentTrack else { return "--" }
        return "\(t.sampleRate / 1000)"
    }
}

// ============================================================================
// 4. Module 2: Authentic Winamp 2.x Equalizer Window (412 × 174 / Shade 412 × 26)
// ============================================================================

public struct WinampEqualizerModuleView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var dockState: WinampDockState
    unowned let dock: WinampDesktopDockController

    public init(store: TapeAmpStore, dock: WinampDesktopDockController, dockState: WinampDockState) {
        self.store = store
        self.dock = dock
        self.dockState = dockState
    }

    public var body: some View {
        WinampChassisFrame {
            if dockState.isEQShaded {
                eqWindowShadeBar
            } else {
                VStack(spacing: 0) {
                    WinampScanlineTitleBar(
                        title: "WINAMP EQUALIZER",
                        isActive: dockState.activeModule == .equalizer,
                        isShaded: false,
                        showMinimize: false,
                        showLightningMenu: false,
                        onDragBegan: { dock.beginDrag(kind: .equalizer) },
                        onDragChanged: { dock.updateDrag(kind: .equalizer) },
                        onDragEnded: { dock.endDrag(kind: .equalizer) },
                        onLightningTap: nil,
                        onMinimize: nil,
                        onToggleShade: { dock.toggleShade(for: .equalizer) },
                        onClose: { dock.closeModule(.equalizer) }
                    )

                    VStack(spacing: 8) {
                        // Top Control Strip: [ON] [AUTO] + Black-Glass Spline Graph + [PRESETS]
                        HStack(spacing: 6) {
                            WinampLEDKeycap(title: "ON", isOn: store.isStyleEQEnabled, width: 42, height: 22) {
                                store.setEQEnabled(!store.isStyleEQEnabled)
                            }
                            .help("开关 10 段均衡器")

                            WinampLEDKeycap(title: "AUTO", isOn: dockState.autoEQHeadroom, width: 52, height: 22) {
                                dockState.autoEQHeadroom.toggle()
                            }
                            .help("自动防削波增益保护")

                            WinampEQSplineGraph(
                                preset: store.dspConfig.peqPreset,
                                isEnabled: store.isEQEnabled
                            )
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)

                            Menu {
                                ForEach([PEQPresetCategory.reference, .genre, .tuning], id: \.self) { cat in
                                    Menu(cat.rawValue) {
                                        ForEach(PEQPreset.builtInPresets(in: cat)) { p in
                                            Button {
                                                store.selectEQPreset(p)
                                            } label: {
                                                if store.isStyleEQEnabled && store.matchedEQPreset?.id == p.id {
                                                    Label(p.name, systemImage: "checkmark")
                                                } else {
                                                    Text(p.name)
                                                }
                                            }
                                        }
                                    }
                                }
                                if !store.eqRepository.customPresets.isEmpty {
                                    Menu("我的预设") {
                                        ForEach(store.eqRepository.customPresets) { p in
                                            Button(p.name) {
                                                store.selectEQPreset(p)
                                            }
                                        }
                                    }
                                }
                                Divider()
                                Button("耳机适配与高级均衡…") {
                                    store.commandBus.openEQ()
                                }
                                Button("重置平直 (0 dB)") {
                                    store.resetEQToFlat()
                                }
                            } label: {
                                Text("PRESETS")
                                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                    .foregroundColor(Color(hex: "#161922"))
                                    .frame(width: 62, height: 22)
                                    .background(
                                        LinearGradient(
                                            colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .overlay(Rectangle().stroke(Color.black.opacity(0.82), lineWidth: 0.9))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("选择均衡器预设")
                        }

                        // Authentic Winamp Slider Deck: PREAMP | +12/0/-12 Scale | 10 Heat-Color Band Sliders
                        HStack(alignment: .top, spacing: 0) {
                            WinampVerticalEQSlider(
                                gainDB: store.dspConfig.peqPreset.preampDB,
                                label: "PRE",
                                isEQEnabled: store.isEQEnabled,
                                onChange: { val in
                                    store.updateEQPreampDB(val)
                                },
                                onResetZero: {
                                    store.updateEQPreampDB(0)
                                }
                            )
                            .frame(width: 28)

                            // Iconic Winamp dB scale ruler between Preamp & 10 Bands
                            VStack {
                                Text("+12db")
                                Spacer()
                                Text("0db")
                                Spacer()
                                Text("-12db")
                            }
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#95A2BC"))
                            .frame(width: 34, height: 84)
                            .padding(.horizontal, 2)

                            // 10 Authentic Winamp Vertical Band Sliders (safely capped to 10 bands)
                            HStack(spacing: 4) {
                                let sliderCount = min(10, store.dspConfig.peqPreset.bands.count)
                                ForEach(0..<sliderCount, id: \.self) { idx in
                                    let band = store.dspConfig.peqPreset.bands[idx]
                                    let freqLabel = band.frequency >= 1000 ? "\(Int(band.frequency / 1000))K" : "\(Int(band.frequency))"
                                    WinampVerticalEQSlider(
                                        gainDB: band.gainDB,
                                        label: freqLabel,
                                        isEQEnabled: store.isStyleEQEnabled,
                                        onChange: { newGain in
                                            store.updateEQBandGain(index: idx, gainDB: newGain, autoPreamp: dockState.autoEQHeadroom)
                                        },
                                        onResetZero: {
                                            store.updateEQBandGain(index: idx, gainDB: 0, autoPreamp: dockState.autoEQHeadroom)
                                        }
                                    )
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 7)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: store.activeSkin) { _, newSkin in
            if newSkin != .winampClassic {
                dockState.showSkinPopover = false
            }
        }
    }

    private var eqWindowShadeBar: some View {
        HStack(spacing: 8) {
            Text("WINAMP EQ")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)

            WinampLEDKeycap(title: "ON", isOn: store.commandBus.isEQEnabled, width: 38, height: 17) {
                store.setEQEnabled(!store.commandBus.isEQEnabled)
            }

            WinampInsetWell {
                Text(store.commandBus.isEQEnabled ? store.activeEQShortLabel : "BYPASS")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(store.commandBus.isEQEnabled ? Winamp2Theme.lcdGreen : Color(hex: "#6B7280"))
                    .padding(.horizontal, 6)
            }
            .frame(height: 17)

            Spacer()

            HStack(spacing: 2) {
                Button(action: { dock.toggleShade(for: .equalizer) }) {
                    Image(systemName: "square.split.1x2")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                Button(action: { dock.closeModule(.equalizer) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    dock.beginDragIfNeeded(kind: .equalizer)
                    dock.updateDrag(kind: .equalizer)
                }
                .onEnded { _ in dock.endDrag(kind: .equalizer) }
        )
        .onTapGesture(count: 2) { dock.toggleShade(for: .equalizer) }
    }
}

// ============================================================================
// 5. Module 3: Authentic Resizable Winamp Playlist Editor Window
// ============================================================================

public struct WinampPlaylistModuleView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var dockState: WinampDockState
    unowned let dock: WinampDesktopDockController

    private enum PlaylistSourceMode: Equatable {
        case currentQueue
        case allLibrary
        case favorites
        case playHistory
        case customPlaylist(String, String)
    }

    @State private var sourceMode: PlaylistSourceMode = .currentQueue
    @State private var loadedCustomTracks: [TrackRecord] = []
    @State private var searchQuery: String = ""
    @State private var selectedRowID: String?
    @State private var lastClickTrackID: String?
    @State private var lastClickTime: CFAbsoluteTime = 0
    @State private var isResizing: Bool = false
    @FocusState private var isSearchFocused: Bool

    public init(store: TapeAmpStore, dock: WinampDesktopDockController, dockState: WinampDockState) {
        self.store = store
        self.dock = dock
        self.dockState = dockState
    }

    private var baseTracks: [TrackRecord] {
        switch sourceMode {
        case .currentQueue:
            // Strict isolation: PL queue shows ONLY the active playQueue — opening/filtering/closing ML never mutates it!
            return store.playQueue
        case .allLibrary:
            return store.allFilteredTracks.isEmpty ? store.tracks : store.allFilteredTracks
        case .favorites:
            return store.allFilteredTracks.filter(\.isFavorite)
        case .playHistory:
            return store.playHistory.map(\.track)
        case .customPlaylist:
            return loadedCustomTracks
        }
    }

    private var visibleTracks: [TrackRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return baseTracks }
        return baseTracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

    private var totalDurationSeconds: Double {
        visibleTracks.reduce(0) { $0 + $1.duration }
    }

    public var body: some View {
        WinampChassisFrame {
            if dockState.isPlaylistShaded {
                playlistWindowShadeBar
            } else {
                VStack(spacing: 0) {
                    WinampScanlineTitleBar(
                        title: "WINAMP PLAYLIST",
                        isActive: dockState.activeModule == .playlist,
                        isShaded: false,
                        showMinimize: false,
                        showLightningMenu: false,
                        onDragBegan: { dock.beginDrag(kind: .playlist) },
                        onDragChanged: { dock.updateDrag(kind: .playlist) },
                        onDragEnded: { dock.endDrag(kind: .playlist) },
                        onLightningTap: nil,
                        onMinimize: nil,
                        onToggleShade: { dock.toggleShade(for: .playlist) },
                        onClose: { dock.closeModule(.playlist) }
                    )

                    // Always-ready Winamp CRT Search Strip (click directly OR press ⌘F from any Winamp window!)
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(isSearchFocused || !searchQuery.isEmpty ? Winamp2Theme.lcdGreen : Winamp2Theme.lcdGreen.opacity(0.55))
                        TextField("搜索歌曲 / 歌手 / 专辑…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Winamp2Theme.lcdGreen)
                            .focused($isSearchFocused)
                            .onSubmit {
                                let list = visibleTracks
                                if let sel = selectedRowID, let hit = list.first(where: { $0.id == sel }) {
                                    store.commandBus.playTrack(hit, inQueue: list)
                                } else if let first = list.first {
                                    selectedRowID = first.id
                                    store.commandBus.playTrack(first, inQueue: list)
                                }
                            }
                            .onExitCommand {
                                if !searchQuery.isEmpty {
                                    searchQuery = ""
                                }
                                isSearchFocused = false
                            }

                        if !searchQuery.isEmpty {
                            Text("\(visibleTracks.count)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundColor(Winamp2Theme.titleGold)
                            Button(action: { searchQuery = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Color(hex: "#8A94AA"))
                            }
                            .buttonStyle(.plain)
                            .help("清空搜索")
                        } else {
                            Text("⌘F")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.45))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(Color.black)
                    .overlay(
                        Rectangle().stroke(
                            isSearchFocused ? Winamp2Theme.lcdGreen.opacity(0.75) : Winamp2Theme.insetLight.opacity(0.65),
                            lineWidth: 1
                        )
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        isSearchFocused = true
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 6)

                    // Pure Black Terminal Tracklist
                    WinampInsetWell {
                        let list = visibleTracks
                        if list.isEmpty {
                            VStack(spacing: 6) {
                                Text(sourceMode == .currentQueue && searchQuery.isEmpty ? "PLAYLIST EMPTY" : "NO TRACKS")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.62))
                                if sourceMode == .currentQueue && searchQuery.isEmpty {
                                    Text("在 [ML] 媒体库双击播放或点击 ENQUEUE 添加")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(Winamp2Theme.titleGold.opacity(0.6))
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(list.enumerated()), id: \.offset) { idx, t in
                                        let isCur = store.currentTrack?.id == t.id
                                        let isSel = selectedRowID == t.id
                                        HStack(spacing: 6) {
                                            Text("\(idx + 1).")
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundColor(isCur ? .white : Winamp2Theme.lcdGreen.opacity(0.8))
                                                .frame(minWidth: 28, alignment: .trailing)
                                            Text("\(t.artist) - \(t.title)")
                                                .font(.system(size: 11, weight: isCur ? .bold : .regular, design: .monospaced))
                                                .foregroundColor(isCur ? .white : Winamp2Theme.lcdGreen)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text(formatClock(t.duration))
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundColor(isCur ? .white : Winamp2Theme.lcdGreen.opacity(0.85))
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(isSel ? Winamp2Theme.plSelectBlue : Color.clear)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            let now = CFAbsoluteTimeGetCurrent()
                                            let isDouble = (lastClickTrackID == t.id) && (now - lastClickTime <= NSEvent.doubleClickInterval)
                                            selectedRowID = t.id
                                            if isDouble {
                                                lastClickTrackID = nil
                                                lastClickTime = 0
                                                store.commandBus.playTrack(t, inQueue: list)
                                            } else {
                                                lastClickTrackID = t.id
                                                lastClickTime = now
                                            }
                                        }
                                        .contextMenu {
                                            Button("立即播放") {
                                                selectedRowID = t.id
                                                store.commandBus.playTrack(t, inQueue: list)
                                            }
                                            Button(t.isFavorite ? "取消红心收藏" : "红心收藏") {
                                                store.commandBus.toggleFavorite(for: t)
                                            }
                                            Divider()
                                            Button("加入歌单...") {
                                                store.addToPlaylistTrackIDs = [t.id]
                                            }
                                            Button("编辑元信息…") {
                                                store.openTagEditor(for: [t])
                                            }
                                            if t.originType == .local {
                                                Divider()
                                                Button("在访达中显示原始文件") {
                                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: t.filePath)])
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 6)

                    // Classic Winamp Playlist Bottom Control Bar + Corner Resize Grip
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            plMiniKey("+ ADD", help: "导入本地音乐文件夹") {
                                store.pickAndImportLocalFolder()
                            }
                            plMiniKey("FIND", isHighlighted: isSearchFocused || !searchQuery.isEmpty, help: "搜索播放列表 (⌘F)") {
                                isSearchFocused = true
                            }
                            Menu {
                                Button("当前队列 (\(store.playQueue.count))") { sourceMode = .currentQueue }
                                Button("全部歌曲 (\(store.stats.totalTracks))") {
                                    if store.allFilteredTracks.isEmpty && store.stats.totalTracks > 0 {
                                        store.prepareLibraryWindowForDisplay()
                                    }
                                    sourceMode = .allLibrary
                                }
                                Button("红心收藏 (\(store.stats.favoriteTracks))") {
                                    if store.allFilteredTracks.isEmpty && store.stats.totalTracks > 0 {
                                        store.prepareLibraryWindowForDisplay()
                                    }
                                    sourceMode = .favorites
                                }
                                Button("历史播放 (\(store.playHistory.count))") { sourceMode = .playHistory }
                                if !store.playlists.isEmpty {
                                    Divider()
                                    ForEach(store.playlists) { pl in
                                        Button("歌单：\(pl.name) (\(pl.trackCount))") {
                                            loadedCustomTracks = store.database.fetchPlaylistTracks(playlistId: pl.id)
                                            sourceMode = .customPlaylist(pl.id, pl.name)
                                        }
                                    }
                                }
                            } label: {
                                Text("LIST")
                                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                    .foregroundColor(Color(hex: "#161922"))
                                    .padding(.horizontal, 7)
                                    .frame(height: 20)
                                    .background(LinearGradient(colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")], startPoint: .top, endPoint: .bottom))
                                    .overlay(Rectangle().stroke(Color.black.opacity(0.85), lineWidth: 0.9))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("切换歌单 / 曲库来源")
                        }

                        Spacer(minLength: 4)

                        // Recessed LCD Total Time & Track Count (isolated clock leaf — 0 Hz impact on playlist rows!)
                        WinampPlaylistTimeLCD(
                            clock: store.clock,
                            totalDuration: totalDurationSeconds,
                            count: visibleTracks.count
                        )

                        // Bottom-Right Authentic Winamp Diagonal Resize Handle (`///`)
                        WinampCornerResizeGrip(isResizing: $isResizing) {
                            dock.beginResize(kind: .playlist)
                        } onUpdate: {
                            dock.updateResize(kind: .playlist)
                        } onEnd: {
                            dock.endResize(kind: .playlist)
                        }
                        .help("拖拽自由缩放播放列表大小")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: dockState.playlistSearchFocusToken) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: store.activeSkin) { _, newSkin in
            if newSkin != .winampClassic {
                dockState.showSkinPopover = false
            }
        }
    }

    private func plMiniKey(_ title: String, isHighlighted: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                .foregroundColor(Color(hex: "#161922"))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(
                    LinearGradient(
                        colors: isHighlighted
                            ? [Winamp2Theme.titleGold, Color(hex: "#A89050")]
                            : [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(Rectangle().stroke(Color.black.opacity(0.85), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var playlistWindowShadeBar: some View {
        HStack(spacing: 8) {
            Text("PLAYLIST")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)

            WinampInsetWell {
                Text("\(visibleTracks.count) TRACKS · \(formatClock(totalDurationSeconds))")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(Winamp2Theme.lcdGreen)
                    .padding(.horizontal, 6)
            }
            .frame(height: 17)

            Spacer()

            HStack(spacing: 2) {
                Button(action: { dock.toggleShade(for: .playlist) }) {
                    Image(systemName: "square.split.1x2")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                Button(action: { dock.closeModule(.playlist) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    dock.beginDragIfNeeded(kind: .playlist)
                    dock.updateDrag(kind: .playlist)
                }
                .onEnded { _ in dock.endDrag(kind: .playlist) }
        )
        .onTapGesture(count: 2) { dock.toggleShade(for: .playlist) }
    }
}

private struct WinampPlaylistTimeLCD: View {
    @ObservedObject var clock: PlaybackClockStore
    let totalDuration: Double
    let count: Int

    var body: some View {
        WinampInsetWell {
            Text("\(formatClock(clock.currentTime))/\(formatClock(totalDuration)) [\(count)]")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(Winamp2Theme.lcdGreen)
                .lineLimit(1)
                .padding(.horizontal, 6)
        }
        .frame(height: 19)
    }
}

extension WinampDesktopDockController {
    func beginDragIfNeeded(kind: WinampModuleKind) {
        if draggingKind != kind {
            beginDrag(kind: kind)
        }
    }
}

struct WinampCornerResizeGrip: View {
    @Binding var isResizing: Bool
    let onBegin: () -> Void
    let onUpdate: () -> Void
    let onEnd: () -> Void

    var body: some View {
        Canvas { ctx, size in
            for offset in [4.0, 8.0, 12.0] {
                var p = Path()
                p.move(to: CGPoint(x: size.width - offset, y: size.height - 1))
                p.addLine(to: CGPoint(x: size.width - 1, y: size.height - offset))
                ctx.stroke(p, with: .color(Winamp2Theme.bevelLight), lineWidth: 1.1)
            }
        }
        .frame(width: 16, height: 18)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    if !isResizing {
                        isResizing = true
                        onBegin()
                    }
                    onUpdate()
                }
                .onEnded { _ in
                    if isResizing {
                        isResizing = false
                        onEnd()
                    }
                }
        )
    }
}

// ============================================================================
// 6. Module 4: Magnetic Winamp Album Art Window (`WINAMP ALBUM ART`)
// ============================================================================

public struct WinampCoverModuleView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var dockState: WinampDockState
    unowned let dock: WinampDesktopDockController
    @State private var isResizing: Bool = false

    public init(store: TapeAmpStore, dock: WinampDesktopDockController, dockState: WinampDockState) {
        self.store = store
        self.dock = dock
        self.dockState = dockState
    }

    public var body: some View {
        WinampChassisFrame {
            if dockState.isCoverShaded {
                coverWindowShadeBar
            } else {
                VStack(spacing: 0) {
                    WinampScanlineTitleBar(
                        title: "ALBUM ART",
                        isActive: dockState.activeModule == .cover,
                        isShaded: false,
                        showMinimize: false,
                        showLightningMenu: false,
                        onDragBegan: { dock.beginDrag(kind: .cover) },
                        onDragChanged: { dock.updateDrag(kind: .cover) },
                        onDragEnded: { dock.endDrag(kind: .cover) },
                        onLightningTap: nil,
                        onMinimize: nil,
                        onToggleShade: { dock.toggleShade(for: .cover) },
                        onClose: { dock.closeModule(.cover) }
                    )

                    // Recessed CRT Frame holding full square Album Cover
                    WinampInsetWell {
                        GeometryReader { geo in
                            let side = max(60, min(geo.size.width, geo.size.height) - 10)
                            ZStack {
                                Color.black
                                if let img = store.currentArtworkImage {
                                    Image(nsImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: side, height: side)
                                        .clipped()
                                        .overlay(Rectangle().stroke(Winamp2Theme.insetLight.opacity(0.45), lineWidth: 1))
                                        .shadow(color: .black.opacity(0.7), radius: 6, y: 2)
                                } else {
                                    VStack(spacing: 8) {
                                        Image(systemName: "opticaldisc")
                                            .font(.system(size: 46, weight: .ultraLight))
                                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.45))
                                        Text("NO COVER ART")
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.5))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 7)

                    // Bottom Album LCD Strip + Heart + Corner Resize Grip
                    HStack(spacing: 6) {
                        WinampInsetWell {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(store.currentTrack?.title ?? "TAPEAMP")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(Winamp2Theme.lcdGreen)
                                    .lineLimit(1)
                                Text(store.currentTrack.map { "\($0.artist) · \($0.album)" } ?? "WAITING FOR TRACK")
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.68))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 28)

                        if store.commandBus.currentTrack != nil {
                            let isFav = store.commandBus.isCurrentTrackFavorite
                            Button(action: { store.commandBus.toggleFavorite() }) {
                                Image(systemName: isFav ? "heart.fill" : "heart")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(isFav ? Color(hex: "#FF3B5C") : Color(hex: "#181C26"))
                                    .frame(width: 24, height: 24)
                                    .background(LinearGradient(colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")], startPoint: .top, endPoint: .bottom))
                                    .overlay(Rectangle().stroke(Color.black.opacity(0.85), lineWidth: 0.9))
                            }
                            .buttonStyle(.plain)
                            .help(isFav ? "取消红心收藏" : "红心收藏")
                        }

                        WinampCornerResizeGrip(isResizing: $isResizing) {
                            dock.beginResize(kind: .cover)
                        } onUpdate: {
                            dock.updateResize(kind: .cover)
                        } onEnd: {
                            dock.endResize(kind: .cover)
                        }
                        .help("拖拽自由缩放封面窗口")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var coverWindowShadeBar: some View {
        HStack(spacing: 7) {
            if let img = store.currentArtworkImage {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 17, height: 17)
                    .clipped()
                    .overlay(Rectangle().stroke(Color.black, lineWidth: 0.8))
            } else {
                Text("ART")
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .foregroundColor(Winamp2Theme.titleGold)
            }

            WinampInsetWell {
                Text(store.currentTrack?.album ?? "NO ALBUM")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(Winamp2Theme.lcdGreen)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 17)

            HStack(spacing: 2) {
                Button(action: { dock.toggleShade(for: .cover) }) {
                    Image(systemName: "square.split.1x2")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                Button(action: { dock.closeModule(.cover) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    dock.beginDragIfNeeded(kind: .cover)
                    dock.updateDrag(kind: .cover)
                }
                .onEnded { _ in dock.endDrag(kind: .cover) }
        )
        .onTapGesture(count: 2) { dock.toggleShade(for: .cover) }
    }
}

// ============================================================================
// 7. Module 5: Magnetic Winamp Synced Lyrics Window (`WINAMP LYRICS`)
// ============================================================================

public struct WinampLyricsModuleView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    @ObservedObject var dockState: WinampDockState
    unowned let dock: WinampDesktopDockController

    @State private var isResizing: Bool = false

    public init(store: TapeAmpStore, dock: WinampDesktopDockController, dockState: WinampDockState) {
        self.store = store
        self.clock = store.clock
        self.dock = dock
        self.dockState = dockState
    }

    private var commentsPluginID: String? {
        store.primaryCommentsPlugin?.id
    }

    public var body: some View {
        WinampChassisFrame {
            if dockState.isLyricsShaded {
                lyricsWindowShadeBar
            } else {
                VStack(spacing: 0) {
                    WinampScanlineTitleBar(
                        title: dockState.lyricsModuleShowsComments && commentsPluginID != nil ? "WINAMP COMMENTS" : "WINAMP LYRICS",
                        isActive: dockState.activeModule == .lyrics,
                        isShaded: false,
                        showMinimize: false,
                        showLightningMenu: false,
                        onDragBegan: { dock.beginDrag(kind: .lyrics) },
                        onDragChanged: { dock.updateDrag(kind: .lyrics) },
                        onDragEnded: { dock.endDrag(kind: .lyrics) },
                        onLightningTap: nil,
                        onMinimize: nil,
                        onToggleShade: { dock.toggleShade(for: .lyrics) },
                        onClose: { dock.closeModule(.lyrics) }
                    )

                    // Optional [歌词 | 热评] segmented switch (auto-hidden when comments plugin disabled)
                    if let pid = commentsPluginID {
                        HStack(spacing: 4) {
                            winampCRTModeButton("歌词", active: !dockState.lyricsModuleShowsComments) {
                                dockState.lyricsModuleShowsComments = false
                            }
                            winampCRTModeButton("热评", active: dockState.lyricsModuleShowsComments) {
                                dockState.lyricsModuleShowsComments = true
                                store.loadCommentsForCurrentTrack(pluginId: pid)
                            }
                            Spacer()
                            if dockState.lyricsModuleShowsComments {
                                Button(store.showLatestComments ? "最新" : "热评") {
                                    store.showLatestComments.toggle()
                                }
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(Winamp2Theme.titleGold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.65))
                                .overlay(Rectangle().stroke(Winamp2Theme.insetLight.opacity(0.7), lineWidth: 0.8))
                                .buttonStyle(.plain)
                                .help("切换热门评论 / 最新评论")

                                Button(action: { store.loadCommentsForCurrentTrack(pluginId: pid) }) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundColor(Winamp2Theme.lcdGreen)
                                        .frame(width: 18, height: 16)
                                        .background(Color.black.opacity(0.65))
                                        .overlay(Rectangle().stroke(Winamp2Theme.insetLight.opacity(0.7), lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)
                                .help("刷新热评")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                    }

                    if dockState.lyricsModuleShowsComments, let pid = commentsPluginID {
                        winampCRTCommentsWell(pluginId: pid)
                            .padding(.horizontal, 10)
                            .padding(.top, 6)
                    } else {
                        // Pure Black CRT Synced Lyrics Well
                        WinampInsetWell {
                            if store.parsedLyrics.lines.isEmpty {
                                VStack(spacing: 10) {
                                    Text(store.currentTrack == nil ? "WAITING FOR AUDIO" : "NO LYRICS")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.6))
                                    if store.currentTrack != nil {
                                        Button(action: {
                                            Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: false) }
                                        }) {
                                            Text("ONLINE MATCH")
                                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                                .foregroundColor(Color(hex: "#161922"))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(LinearGradient(colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")], startPoint: .top, endPoint: .bottom))
                                                .overlay(Rectangle().stroke(Color.black, lineWidth: 0.9))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                ScrollViewReader { proxy in
                                    ScrollView(showsIndicators: false) {
                                        LazyVStack(spacing: 9) {
                                            Spacer().frame(height: 26)
                                            ForEach(Array(store.parsedLyrics.lines.enumerated()), id: \.element.id) { idx, line in
                                                let isActive = idx == clock.activeLyricIndex
                                                VStack(spacing: 2) {
                                                    Text(line.text)
                                                        .font(.system(size: isActive ? 13 : 11, weight: isActive ? .bold : .regular, design: .monospaced))
                                                        .foregroundColor(isActive ? .white : Winamp2Theme.lcdGreen.opacity(0.58))
                                                        .shadow(color: isActive ? Winamp2Theme.lcdGreen.opacity(0.75) : .clear, radius: 4)
                                                        .multilineTextAlignment(.center)
                                                    if let trans = line.translation, !trans.isEmpty {
                                                        Text(trans)
                                                            .font(.system(size: 10, design: .monospaced))
                                                            .foregroundColor(isActive ? Winamp2Theme.titleGold : Winamp2Theme.titleGold.opacity(0.45))
                                                            .multilineTextAlignment(.center)
                                                    }
                                                }
                                                .frame(maxWidth: .infinity)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 3)
                                                .background(isActive ? Winamp2Theme.plSelectBlue.opacity(0.55) : Color.clear)
                                                .id(idx)
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    if line.timestamp >= 0 {
                                                        store.commandBus.seek(to: line.timestamp)
                                                    }
                                                }
                                            }
                                            Spacer().frame(height: 72)
                                        }
                                    }
                                    .onChange(of: clock.activeLyricIndex) { _, newIdx in
                                        if let i = newIdx {
                                            withAnimation(.easeInOut(duration: 0.28)) {
                                                proxy.scrollTo(i, anchor: .center)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                    }

                    // Bottom Control Bar: Script Cycle | -0.5 | +0.5 | MATCH | [词] Desktop | Corner Resize
                    HStack(spacing: 4) {
                        lrcMiniKey(store.chineseScriptMode.rawValue, help: "切换歌词原文 / 简体 / 繁体") {
                            let all = EncodingFixer.ChineseScriptMode.allCases
                            if let cur = all.firstIndex(of: store.chineseScriptMode) {
                                store.chineseScriptMode = all[(cur + 1) % all.count]
                            }
                        }
                        lrcMiniKey("-0.5", help: "歌词提前 0.5 秒") { store.lyricOffsetSeconds -= 0.5 }
                        lrcMiniKey("+0.5", help: "歌词延后 0.5 秒") { store.lyricOffsetSeconds += 0.5 }
                        lrcMiniKey("搜词", help: "在线匹配歌词") {
                            Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: false) }
                        }

                        Spacer(minLength: 2)

                        WinampLEDKeycap(title: "词", isOn: store.commandBus.showDesktopLyrics, width: 32, height: 19) {
                            store.commandBus.toggleDesktopLyrics()
                        }
                        .help("开关桌面悬浮歌词")

                        WinampCornerResizeGrip(isResizing: $isResizing) {
                            dock.beginResize(kind: .lyrics)
                        } onUpdate: {
                            dock.updateResize(kind: .lyrics)
                        } onEnd: {
                            dock.endResize(kind: .lyrics)
                        }
                        .help("拖拽自由缩放歌词窗口")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: store.primaryCommentsPlugin?.id) { _, newID in
            if newID == nil && dockState.lyricsModuleShowsComments {
                dockState.lyricsModuleShowsComments = false
            }
        }
        .onChange(of: store.currentTrack?.id) { _, _ in
            if dockState.lyricsModuleShowsComments, let pid = commentsPluginID {
                store.loadCommentsForCurrentTrack(pluginId: pid)
            }
        }
    }

    private func winampCRTModeButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundColor(active ? Winamp2Theme.lcdGreen : Color(hex: "#9DA5BD"))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(active ? Color.black : Color(hex: "#1C1F2D"))
                .overlay(Rectangle().stroke(active ? Winamp2Theme.lcdGreen.opacity(0.75) : Winamp2Theme.insetLight.opacity(0.6), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
    }

    private func winampCRTCommentsWell(pluginId: String) -> some View {
        WinampInsetWell {
            if store.isLoadingComments {
                VStack(spacing: 6) {
                    Text("LOADING COMMENTS...")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = store.commentError {
                VStack(spacing: 8) {
                    Text(err)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Winamp2Theme.titleGold)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                    Button("RETRY") {
                        store.loadCommentsForCurrentTrack(pluginId: pluginId)
                    }
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundColor(Color(hex: "#161922"))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(LinearGradient(colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")], startPoint: .top, endPoint: .bottom))
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let items = store.showLatestComments ? store.commentFeed.latestComments : store.commentFeed.hotComments
                if items.isEmpty {
                    Text(store.commentFeed.notice ?? "NO COMMENTS · PLAY A TRACK")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if let matched = store.commentFeed.matchedSongTitle {
                                Text("> \(matched) [\(store.commentFeed.totalCount)]")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundColor(Winamp2Theme.titleGold)
                                    .lineLimit(1)
                            }
                            ForEach(items) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text("@\(item.authorName)")
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(Winamp2Theme.titleGold)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("▲\(item.likedCount)")
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.75))
                                    }
                                    Text(item.content)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(Winamp2Theme.lcdGreen)
                                        .textSelection(.enabled)
                                    if let repAuthor = item.repliedAuthor, let repBody = item.repliedContent, !repBody.isEmpty {
                                        Text("  ↳ @\(repAuthor): \(repBody)")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.65))
                                    }
                                    HStack {
                                        Text(item.timeDisplay)
                                            .font(.system(size: 8.5, design: .monospaced))
                                            .foregroundColor(Winamp2Theme.lcdGreen.opacity(0.45))
                                        Spacer()
                                        Button("COPY") {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(item.content, forType: .string)
                                            store.showTemporaryBanner("已复制评论金句")
                                        }
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .foregroundColor(Winamp2Theme.titleGold.opacity(0.85))
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(7)
                                .background(Color(hex: "#0A140D"))
                                .overlay(Rectangle().stroke(Winamp2Theme.lcdGreen.opacity(0.22), lineWidth: 0.8))
                            }
                        }
                        .padding(8)
                    }
                }
            }
        }
    }

    private func lrcMiniKey(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                .foregroundColor(Color(hex: "#161922"))
                .padding(.horizontal, 6)
                .frame(height: 19)
                .background(LinearGradient(colors: [Color(hex: "#D0D6E4"), Color(hex: "#7E869C")], startPoint: .top, endPoint: .bottom))
                .overlay(Rectangle().stroke(Color.black.opacity(0.85), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var lyricsWindowShadeBar: some View {
        HStack(spacing: 7) {
            Text("LRC")
                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                .foregroundColor(Winamp2Theme.titleGold)

            WinampInsetWell {
                Text(store.currentLyricLineText ?? (store.currentTrack?.title ?? "NO LYRICS"))
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Winamp2Theme.lcdGreen)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 17)

            HStack(spacing: 2) {
                Button(action: { dock.toggleShade(for: .lyrics) }) {
                    Image(systemName: "square.split.1x2")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                Button(action: { dock.closeModule(.lyrics) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundColor(Color(hex: "#1B1E2B"))
                        .frame(width: 14, height: 14)
                        .background(LinearGradient(colors: [Color(hex: "#CED4E2"), Color(hex: "#828A9E")], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    dock.beginDragIfNeeded(kind: .lyrics)
                    dock.updateDrag(kind: .lyrics)
                }
                .onEnded { _ in dock.endDrag(kind: .lyrics) }
        )
        .onTapGesture(count: 2) { dock.toggleShade(for: .lyrics) }
    }
}
