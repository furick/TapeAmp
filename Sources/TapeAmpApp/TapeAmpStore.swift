import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpAudio
import TapeAmpSources
import TapeAmpLibrary
import TapeAmpPlugins

/// Calm 3-Group Infuse × Roon Sidebar Architecture:
/// Group 1 (音乐库): allTracks, albums, artists, favorites, playHistory
/// Group 2 (文件与音源): localFolder(path), remoteSource(id)
/// Group 3 (歌单): custom & smart playlists
public enum SidebarDestination: Hashable, Sendable {
    case allTracks
    case albums
    case artists
    case favorites
    case playHistory
    case localFolder(String)
    case remoteSource(String)
    case playlist(String)
    case smartPlaylist(String)
}

public enum RepeatMode: String, CaseIterable, Sendable {
    case off = "顺序播放"
    case all = "列表循环"
    case one = "单曲循环"

    public var icon: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

public enum RightPanelMode: Equatable, Sendable {
    case queue
    case comments(String)
}

public enum QueueDrawerMode: Int, Sendable {
    case queue = 0
    case history = 1
}

/// Isolated ~0.2 Hz active lyric line store so scrolling/desktop lyrics never wake on 30 Hz meters or 10 Hz clock ticks.
@MainActor
public final class LyricClockStore: ObservableObject {
    @Published public var activeLyricIndex: Int?
}

/// Isolated playback progress store (never fires on 30 Hz audio level meters).
@MainActor
public final class ProgressClockStore: ObservableObject {
    @Published public var currentTime: Double = 0
    @Published public var duration: Double = 0
}

/// Isolated 1 Hz integer-second clock store for `MM:SS` text labels.
@MainActor
public final class SecondClockStore: ObservableObject {
    @Published public var elapsedSecond: Int = 0
    @Published public var durationSecond: Int = 0
}

/// Isolated track selection state so single/multi-clicking rows in a 6,790+ track library
/// NEVER invalidates `TapeAmpStore`, `LibraryWindowView`, or off-screen rows (`O(visible rows)`).
@MainActor
public final class TrackSelectionStore: ObservableObject {
    @Published public var selectedTrackIDs: Set<String> = []
}

/// Isolated current-track & playing-state highlight store for library/history rows so play/pause
/// or track changes only re-render visible rows without diffing all 6,790 rows.
@MainActor
public final class PlaybackRowStateStore: ObservableObject {
    @Published public var currentTrackID: String? = nil
    @Published public var isPlaying: Bool = false
}

/// High-frequency (10–30 Hz) playback clock, level meters & active lyric index isolated from `TapeAmpStore`.
/// Only tiny leaf views (scrubber, digital clock, VU/spectrum, Walkman bay, lyrics) observe this object,
/// dropping full-library SwiftUI diffing during playback from 30 Hz -> 0 Hz!
@MainActor
public final class PlaybackClockStore: ObservableObject {
    public let progress = ProgressClockStore()
    public let second = SecondClockStore()
    public let lyric = LyricClockStore()

    @Published public var currentTime: Double = 0 {
        didSet {
            if abs(progress.currentTime - currentTime) > 0.001 {
                progress.currentTime = currentTime
            }
            let whole = max(0, Int(currentTime.rounded(.down)))
            if second.elapsedSecond != whole {
                second.elapsedSecond = whole
            }
        }
    }
    @Published public var duration: Double = 0 {
        didSet {
            if abs(progress.duration - duration) > 0.001 {
                progress.duration = duration
            }
            let whole = max(0, Int(duration.rounded(.down)))
            if second.durationSecond != whole {
                second.durationSecond = whole
            }
        }
    }
    @Published public var meterSnapshot: AudioMeterSnapshot = .silent
    @Published public var activeLyricIndex: Int? {
        didSet {
            if lyric.activeLyricIndex != activeLyricIndex {
                lyric.activeLyricIndex = activeLyricIndex
            }
        }
    }
}

@MainActor
public final class TapeAmpStore: ObservableObject {
    // Core Subsystems
    public let database: LibraryDatabase
    public let scanner: StreamingFolderScanner
    public let artworkCache: ArtworkCache
    public let streamCache: RemoteStreamCache
    public let remoteManager: RemoteSourceManager
    public let reachabilityMonitor: SourceReachabilityMonitor
    public let pluginHost: PluginHost
    public let batchTagEngine: BatchTagEngine
    public let audioEngine: TapeAmpAudioEngine
    public let eqRepository: EQPresetRepository
    public let remoteController: InlineRemoteController
    public let clock = PlaybackClockStore()
    public let selection = TrackSelectionStore()
    public let playbackRowState = PlaybackRowStateStore()
    /// Shared cross-skin library navigation & drill-down session (Modern, Hardware Wing, and Winamp ML).
    public let librarySession = LibrarySessionController()

    // Playback Published State (low-frequency ONLY — never fires at 10–30 Hz!)
    @Published public var playbackState: PlaybackState = .stopped {
        didSet {
            let playing = (playbackState == .playing)
            if playbackRowState.isPlaying != playing {
                playbackRowState.isPlaying = playing
            }
        }
    }
    @Published public var currentTrack: TrackRecord? {
        didSet {
            let tid = currentTrack?.id
            if playbackRowState.currentTrackID != tid {
                playbackRowState.currentTrackID = tid
            }
        }
    }
    @Published public var currentStreamFormat: AudioStreamFormat?
    @Published public var signalPath: SignalPathSnapshot = .idle
    @Published public var volume: Float = 0.85
    @Published public var repeatMode: RepeatMode = .all {
        didSet {
            if !isRestoringPlaybackModes {
                UserDefaults.standard.set(repeatMode.rawValue, forKey: "com.tapeamp.repeatMode")
            }
            if currentTrack != nil && !playQueue.isEmpty {
                prepareNextGaplessTrack()
            }
        }
    }
    @Published public var isShuffled: Bool = false {
        didSet {
            if !isRestoringPlaybackModes {
                UserDefaults.standard.set(isShuffled, forKey: "com.tapeamp.isShuffled")
            }
            if currentTrack != nil && !playQueue.isEmpty {
                prepareNextGaplessTrack()
            }
        }
    }
    private var isRestoringPlaybackModes: Bool = false
    @Published public var playQueue: [TrackRecord] = [] {
        didSet {
            if !isRestoringPersistedQueue {
                schedulePersistPlayQueue()
            }
        }
    }
    @Published public var queueIndex: Int = -1 {
        didSet {
            if !isRestoringPersistedQueue {
                schedulePersistPlayQueue()
            }
        }
    }
    private var isRestoringPersistedQueue: Bool = false
    private var persistQueueTask: Task<Void, Never>?
    @Published public var statusBanner: String?

    // Audio Device & DSP Published State
    @Published public var outputDevices: [AudioOutputDevice] = []
    @Published public var selectedDeviceUID: String?
    @Published public var dspConfig: DSPConfiguration = DSPConfiguration() {
        didSet {
            let clamped = DSPConfiguration.clampBalance(dspConfig.channelBalance)
            if channelBalance != clamped {
                channelBalance = clamped
            }
        }
    }
    @Published public var channelBalance: Float = 0.0 {
        didSet {
            let clamped = DSPConfiguration.clampBalance(channelBalance)
            if channelBalance != clamped {
                channelBalance = clamped
                return
            }
            if dspConfig.channelBalance != clamped {
                dspConfig.channelBalance = clamped
                audioEngine.updateDSPConfig(dspConfig)
            }
        }
    }
    @Published public var fullMemoryPreload: Bool = false
    @Published public var streamCacheLimitGB: Double = 2.0
    @Published public var autoSwitchEQByDevice: Bool = true {
        didSet {
            UserDefaults.standard.set(autoSwitchEQByDevice, forKey: "com.tapeamp.autoSwitchEQByDevice")
        }
    }
    private var lastAutoSwitchedDeviceUID: String?

    // Unified Library Published State
    @Published public var destination: SidebarDestination = .allTracks {
        didSet {
            guard oldValue != destination else { return }
            if !selectedTrackIDs.isEmpty {
                selectedTrackIDs.removeAll()
            }
            lastSelectedTrackID = nil
            if showFilterPopover { showFilterPopover = false }
            if showSkinPopover { showSkinPopover = false }
        }
    }
    @Published public var searchQuery: String = ""
    @Published public var searchFocusToken: Int = 0
    @Published public var queueSearchFocusToken: Int = 0
    @Published public var libraryFilter: LibraryQueryFilter = LibraryQueryFilter()
    @Published public var availableGenres: [String] = []
    @Published public var tracks: [TrackRecord] = []
    @Published public var allFilteredTracks: [TrackRecord] = []
    @Published public var albums: [AlbumSummary] = []
    @Published public var artists: [ArtistSummary] = []
    @Published public var playHistory: [PlayHistoryEntry] = []
    @Published public var libraryDataRevision: UInt64 = 0
    @Published public var librarySortRevision: UInt64 = 0
    @Published public private(set) var destinationTracksRevision: UInt64 = 0
    private var destinationTracksCache: [String: [TrackRecord]] = [:]
    private var destinationTracksCacheVersion: UInt64 = 0
    @Published public var sortPreferences: PerViewLibrarySortPreferences = PerViewLibrarySortPreferences()
    @Published public private(set) var appliedSortPreferences: PerViewLibrarySortPreferences = PerViewLibrarySortPreferences()
    @Published public private(set) var appliedSortOrder: LibrarySortOrder = .defaultOrder
    public private(set) var libraryContentRevision: UInt64 = 0
    @Published public var playlists: [PlaylistRecord] = []
    @Published public var smartPlaylists: [SmartPlaylistRecord] = []
    @Published public var watchedFolders: [String] = []
    @Published public var folderTrees: [FolderTreeNode] = []
    @Published public var stats: LibraryStats = .empty
    @Published public var scanProgress: ScanProgress?
    // Strict macOS native selection: starts empty! Floating batch bar ONLY appears when >= 2 selected.
    // Backed by isolated `selection` store so clicking rows never invalidates `TapeAmpStore` or all 6,790 rows.
    public var selectedTrackIDs: Set<String> {
        get { selection.selectedTrackIDs }
        set {
            if selection.selectedTrackIDs != newValue {
                selection.selectedTrackIDs = newValue
            }
        }
    }
    public var lastSelectedTrackID: String?
    @Published public var remoteSources: [RemoteSourceConfig] = []
    @Published public var sourceReachability: [String: SourceReachabilityState] = [:]
    @Published public var activeFileBrowserSourceID: String = "local"

    // Skins & Visual State
    private var skinTransitionInputGuardUntil: CFAbsoluteTime = 0

    /// True briefly during and right after a skin switch so dismissing an NSPopover / swapping
    /// NSWindows can never leak a stray click-through, double-click, or Return shortcut into
    /// underlying playback controls (e.g. single-click queue rows or Walkman transport hotspots).
    public var isSkinTransitionInputGuarded: Bool {
        CFAbsoluteTimeGetCurrent() < skinTransitionInputGuardUntil
    }

    public func beginSkinTransitionInputGuard(duration: TimeInterval = 0.45) {
        if duration <= 0 {
            skinTransitionInputGuardUntil = 0
            return
        }
        let deadline = CFAbsoluteTimeGetCurrent() + duration
        if deadline > skinTransitionInputGuardUntil {
            skinTransitionInputGuardUntil = deadline
        }
    }

    /// Unified skin switcher entry point.
    /// - Arms the transition input guard immediately before popover/sheet dismissal.
    /// - When `deferred == true` (required for NSPopover/sheet actions), applies `activeSkin` on the
    ///   next main-runloop tick so the hosting window is never torn down synchronously mid-dismissal.
    public func switchSkin(to targetSkin: SkinKind, clearCustomTheme: Bool = true, deferred: Bool = false) {
        beginSkinTransitionInputGuard(duration: 0.45)
        let apply: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.beginSkinTransitionInputGuard(duration: 0.45)
            if clearCustomTheme && self.customTheme != nil {
                self.customTheme = nil
            }
            if self.activeSkin != targetSkin {
                self.activeSkin = targetSkin
            }
        }
        if deferred {
            DispatchQueue.main.async(execute: apply)
        } else {
            apply()
        }
    }

    @Published public var activeSkin: SkinKind = .liquidGlass {
        didSet {
            UserDefaults.standard.set(activeSkin.rawValue, forKey: "com.tapeamp.activeSkin")
            if let mappedCD = activeSkin.cdStyle, cdPlayerStyle != mappedCD {
                cdPlayerStyle = mappedCD
            }
            showSkinPopover = false
            guard activeSkin != oldValue else { return }
            if activeSkin.supportsAppearanceMode {
                syncHardwareDayNightVariant(for: libraryAppearance, systemScheme: Self.currentOSColorScheme)
            }
            updateMeterActivation()
            onSkinChanged?(activeSkin)
            ensureAlbumsLoadedForRackSkinIfNeeded()
        }
    }
    @Published public var appIconStyle: AppIconStyle = .autoCassette {
        didSet {
            UserDefaults.standard.set(appIconStyle.rawValue, forKey: "com.tapeamp.appIconStyle")
            onAppIconStyleChanged?(appIconStyle)
        }
    }
    @Published public var walkmanColorway: WalkmanColorway = .dayBlueSilver {
        didSet {
            UserDefaults.standard.set(walkmanColorway.rawValue, forKey: "com.tapeamp.walkmanColorway")
            if walkmanColorway.isDay {
                lastDayWalkmanColorway = walkmanColorway
            } else {
                lastNightWalkmanColorway = walkmanColorway
            }
        }
    }
    @Published public var cdPlayerStyle: CDPlayerStyle = .cd100 {
        didSet {
            UserDefaults.standard.set(cdPlayerStyle.rawValue, forKey: "com.tapeamp.cdPlayerStyle")
            if !cdPlayerStyle.isDarkDesk {
                lastDayCDStyle = cdPlayerStyle
            }
        }
    }
    @Published public var ipodClassicFinish: IPodClassicFinish = .silverDay {
        didSet {
            UserDefaults.standard.set(ipodClassicFinish.rawValue, forKey: "com.tapeamp.ipodClassicFinish")
        }
    }
    /// Simple safe volume cap for iPod skins (`60% / 70% / 80% / 关闭`), defaulting to `70%`.
    @Published public var ipodVolumeLimit: IPodVolumeLimitOption = .limit70 {
        didSet {
            UserDefaults.standard.set(ipodVolumeLimit.rawValue, forKey: "com.tapeamp.ipodVolumeLimit")
        }
    }
    @Published public var libraryAppearance: LibraryAppearanceMode = .system {
        didSet {
            UserDefaults.standard.set(libraryAppearance.rawValue, forKey: "com.tapeamp.libraryAppearance")
        }
    }
    /// Controls the independent resizable macOS Library window (`⌘L`) for hardware skins.
    @Published public var isHardwareLibraryExpanded: Bool = false {
        didSet {
            guard isHardwareLibraryExpanded != oldValue else { return }
            if activeSkin.isSingleWindowHardware {
                isLibraryWindowVisible = isHardwareLibraryExpanded
            }
            if isHardwareLibraryExpanded {
                prepareLibraryWindowForDisplay()
            }
            if !suppressNextHardwareLayoutCallback {
                onHardwareLibraryExpandedChanged?(isHardwareLibraryExpanded)
            } else {
                suppressNextHardwareLayoutCallback = false
            }
        }
    }
    /// Active live sub-screen tab on the companion console (`[队列] [歌词] [热评]`).
    /// Defaults to `.queue` (VOX / Pine / TTPlayer pattern) so empty/first launch lands on the actionable Drop Zone.
    @Published public var hardwareSubTab: HardwareSubTab = .queue
    /// Collapse into pure Solo Bare Hardware floating directly on the desktop wallpaper.
    @Published public var isHardwarePeripheralHidden: Bool = false {
        didSet {
            guard isHardwarePeripheralHidden != oldValue else { return }
            if !suppressNextHardwareLayoutCallback {
                onHardwareDockLayoutChanged?()
            } else {
                suppressNextHardwareLayoutCallback = false
            }
        }
    }
    /// Optional Always-on-Top pin for Solo / Hardware deck window (replaces redundant scaled-hardware Mini mode).
    @Published public var isHardwareDeckPinnedOnTop: Bool = UserDefaults.standard.bool(forKey: "com.tapeamp.hwDeckPinnedOnTop") {
        didSet {
            guard isHardwareDeckPinnedOnTop != oldValue else { return }
            UserDefaults.standard.set(isHardwareDeckPinnedOnTop, forKey: "com.tapeamp.hwDeckPinnedOnTop")
            onHardwarePinnedOnTopChanged?(isHardwareDeckPinnedOnTop)
        }
    }
    /// Snapshot of the last cleared play queue so accidental clears can be undone in one click.
    @Published public var lastClearedPlayQueue: [TrackRecord] = []
    private var lastClearedQueueIndex: Int = -1
    private var suppressNextHardwareLayoutCallback: Bool = false
    /// User-resized extra width/height on the expanded Option C Library peripheral (persisted across sessions).
    @Published public var hardwareLibraryExtraWidth: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "com.tapeamp.hwLibExtraW.v2")) {
        didSet { UserDefaults.standard.set(Double(hardwareLibraryExtraWidth), forKey: "com.tapeamp.hwLibExtraW.v2") }
    }
    @Published public var hardwareLibraryExtraHeight: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "com.tapeamp.hwLibExtraH.v2")) {
        didSet { UserDefaults.standard.set(Double(hardwareLibraryExtraHeight), forKey: "com.tapeamp.hwLibExtraH.v2") }
    }
    @Published public var activeHardwareScreenWidth: CGFloat = NSScreen.main?.visibleFrame.width ?? 1512
    private var lastDayWalkmanColorway: WalkmanColorway = .dayBlueSilver
    private var lastNightWalkmanColorway: WalkmanColorway = .nightBlackGold
    private var lastDayCDStyle: CDPlayerStyle = .cd100
    private var lastObservedSystemScheme: ColorScheme = TapeAmpStore.currentOSColorScheme
    @Published public private(set) var observedOSColorScheme: ColorScheme = TapeAmpStore.currentOSColorScheme
    @Published public var cassetteRackViewMode: CassetteRackViewMode = .cases
    @Published public var cassetteRackSearchQuery: String = ""
    @Published public var isWalkmanDoorOpen: Bool = false
    @Published public var walkmanSwapTrigger: UUID = UUID() {
        didSet {
            if hardwareSwapTrigger != walkmanSwapTrigger {
                hardwareSwapTrigger = walkmanSwapTrigger
            }
        }
    }
    @Published public var hardwareSwapTrigger: UUID = UUID() {
        didSet {
            if walkmanSwapTrigger != hardwareSwapTrigger {
                walkmanSwapTrigger = hardwareSwapTrigger
            }
        }
    }
    @Published public var walkmanReelZipToken: Int = 0
    @Published public var walkmanReelZipDirection: Int = 1 // +1 FF, -1 REW

    @Published public var customTheme: CustomThemeSpec?
    @Published public var currentDominantPalette: DominantPalette = .defaultPalette
    @Published public var ambientPrimaryColor: Color = Color(red: 0.14, green: 0.22, blue: 0.34)
    @Published public var ambientAccentColor: Color = Color(red: 0.94, green: 0.62, blue: 0.24)
    @Published public var currentArtworkImage: NSImage?
    @Published public var showImmersiveView: Bool = false
    // Single-purpose right slide-over panel opened from dedicated bottom dock buttons (☰ Queue or 💬 Comments)
    @Published public var activeRightPanel: RightPanelMode? = nil
    @Published public var queueDrawerMode: QueueDrawerMode = .queue
    @Published public var showLatestComments: Bool = false

    // Lyrics State
    @Published public var parsedLyrics: ParsedLyrics = .empty
    @Published public var chineseScriptMode: EncodingFixer.ChineseScriptMode = .original {
        didSet { rebuildDisplayedLyrics() }
    }
    @Published public var lyricOffsetSeconds: Double = 0
    @Published public var showDesktopLyrics: Bool = false {
        didSet { onToggleDesktopLyrics?(showDesktopLyrics) }
    }
    @Published public var desktopLyricsLocked: Bool = false {
        didSet { onToggleDesktopLyricsLock?(desktopLyricsLocked) }
    }
    @Published public var showMenuBarLyrics: Bool = false {
        didSet { onUpdateMenuBarLyric?(currentLyricLineText) }
    }

    // Plugins & NetEase Comments State
    @Published public var installedPlugins: [InstalledPlugin] = []
    @Published public var commentFeed: PluginCommentFeedResponse = .empty
    @Published public var isLoadingComments: Bool = false
    @Published public var commentError: String?

    // Lifecycle, Energy Guard & Modals
    @Published public var isPlayerWindowVisible: Bool = true {
        didSet {
            if isMainWindowVisible != isPlayerWindowVisible {
                isMainWindowVisible = isPlayerWindowVisible
            }
            if isPlayerWindowVisible {
                flushLatestPlaybackClockToUI()
            }
            updateMeterActivation()
        }
    }
    @Published public var isMainWindowVisible: Bool = true {
        didSet {
            if isPlayerWindowVisible != isMainWindowVisible {
                isPlayerWindowVisible = isMainWindowVisible
            }
            if isMainWindowVisible {
                flushLatestPlaybackClockToUI()
            }
            updateMeterActivation()
        }
    }
    @Published public var isLibraryWindowVisible: Bool = false
    @Published public var isWindowOccluded: Bool = false {
        didSet {
            if !isWindowOccluded {
                flushLatestPlaybackClockToUI()
            }
            updateMeterActivation()
        }
    }
    @Published public var isMiniPlayerVisible: Bool = false {
        didSet {
            if isMiniPlayerVisible {
                flushLatestPlaybackClockToUI()
            }
            updateMeterActivation()
        }
    }
    @Published public var showSkinPopover: Bool = false
    @Published public var librarySkinPopoverToggleToken: Int = 0
    @Published public var showFilterPopover: Bool = false
    @Published public var batchStudioTracks: [TrackRecord]?
    @Published public var addToPlaylistTrackIDs: [String]?
    @Published public var showCreatePlaylistSheet: Bool = false
    @Published public var showAddRemoteSourceSheet: Bool = false
    @Published public var showPluginManagerSheet: Bool = false
    @Published public var showSkinCenterSheet: Bool = false
    @Published public var showAudioSettingsSheet: Bool = false

    // Window Controller Hooks
    public var onToggleDesktopLyrics: ((Bool) -> Void)?
    public var onToggleDesktopLyricsLock: ((Bool) -> Void)?
    public var onOpenTagEditor: (([TrackRecord]) -> Void)?
    public var onUpdateMenuBarLyric: ((String?) -> Void)?
    public var onToggleMiniPlayer: (() -> Void)?
    public var onOpenLibraryWindow: (() -> Void)?
    public var onToggleLibraryWindow: (() -> Void)?
    public var onFocusPlayerWindow: (() -> Void)?
    public var onHardwareLibraryExpandedChanged: ((Bool) -> Void)?
    public var onHardwareDockLayoutChanged: (() -> Void)?
    public var onHardwarePinnedOnTopChanged: ((Bool) -> Void)?
    public var onHardwareWindowResizeDelta: ((CGFloat, CGFloat) -> Void)?
    public var onMinimizeMainWindow: (() -> Void)?
    public var onCloseMainWindow: (() -> Void)?
    public var onSkinChanged: ((SkinKind) -> Void)?
    public var onAppIconStyleChanged: ((AppIconStyle) -> Void)?
    public var onDidEnterBackgroundLowMemory: (() -> Void)?

    private var meterTimer: Timer?
    private var meterTimerInterval: TimeInterval = 0
    /// Tracks whether TapeAmp is the frontmost macOS application (non-@Published to avoid full-tree diffs on focus switch).
    public private(set) var isAppActive: Bool = NSApp.isActive
    /// Authoritative playback position/duration kept up-to-date at 0 UI cost even when window is hidden/occluded.
    public private(set) var latestPlaybackTime: Double = 0
    public private(set) var latestPlaybackDuration: Double = 0
    private var latestActiveLyricIndex: Int?
    private var lastBannerTask: Task<Void, Never>?
    private var rawCurrentLyricsText: String = ""
    private var cachedNowPlayingArtworkData: Data?
    private var lastLocalVolumeWrite: CFAbsoluteTime = 0
    private var lastLocalVolumeValue: Float = -1
    private var volumeReconcileTask: Task<Void, Never>?
    private var deviceVolumeSettleTask: Task<Void, Never>?
    private var appDidBecomeActiveObserver: NSObjectProtocol?
    private var workspaceDidWakeObserver: NSObjectProtocol?
    private var screensDidWakeObserver: NSObjectProtocol?
    private var appAppearanceObservation: NSKeyValueObservation?
    private var preMuteVolume: Float = 0.25
    private var consecutiveUnreachableSkips: Int = 0
    private var plannedNextTrackID: String?
    private var gaplessHandoff = GaplessQueueHandoff()
    private var libraryRefreshGeneration: UInt64 = 0
    private var libraryDataVersion: UInt64 = 0
    private var trackReloadGeneration: UInt64 = 0
    private var lastLoadedTracksKey: String = ""
    private var latestPlaybackGeneration: UInt64 = 0
    private var isLibraryMemoryReleased: Bool = false

    /// True ONLY when UI animation loops (Walkman 3D CADisplayLink / VU / Spectrum) are allowed to tick.
    /// Strictly enforces Energy Hard Rule #1: 0 Hz when occluded, minimized, hidden, or paused!
    public var shouldAnimateVisuals: Bool {
        ((isMainWindowVisible && !isWindowOccluded) || isMiniPlayerVisible) && playbackState == .playing
    }

    /// True macOS system Light/Dark appearance, immune to any `.preferredColorScheme(...)` override on SwiftUI windows.
    public static var currentOSColorScheme: ColorScheme {
        if let app = NSApp, app.appearance == nil {
            let match = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? .dark : .light
        }
        if let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle"),
           style.caseInsensitiveCompare("Dark") == .orderedSame {
            return .dark
        }
        return .light
    }

    /// Explicit Day/Night appearance setter that also synchronizes capable hardware skins (Walkman, iPod Classic).
    public func setAppearanceMode(_ mode: LibraryAppearanceMode, systemScheme: ColorScheme) {
        let trueSystem = Self.currentOSColorScheme
        lastObservedSystemScheme = trueSystem
        if observedOSColorScheme != trueSystem {
            observedOSColorScheme = trueSystem
        }
        libraryAppearance = mode
        syncHardwareDayNightVariant(for: mode, systemScheme: trueSystem)
    }

    /// Re-reads the live macOS system Light/Dark appearance and updates both `@Published observedOSColorScheme`
    /// and hardware Day/Night variants (Walkman / iPod Classic), even when individual windows pin `.preferredColorScheme`.
    public func refreshSystemAppearanceFromOS(explicitScheme: ColorScheme? = nil) {
        let trueSystem = explicitScheme ?? Self.currentOSColorScheme
        let changed = (lastObservedSystemScheme != trueSystem) || (observedOSColorScheme != trueSystem)
        lastObservedSystemScheme = trueSystem
        if observedOSColorScheme != trueSystem {
            observedOSColorScheme = trueSystem
        }
        guard changed, libraryAppearance == .system, activeSkin.supportsAppearanceMode else { return }
        syncHardwareDayNightVariant(for: .system, systemScheme: trueSystem)
    }

    /// Keeps Follow-System appearance synced when macOS toggles Dark/Light mode live.
    public func syncSystemAppearanceIfNeeded(_ systemScheme: ColorScheme) {
        _ = systemScheme
        refreshSystemAppearanceFromOS()
    }

    /// Effective ColorScheme for Day/Night-capable skins.
    public func resolvedColorScheme(systemScheme: ColorScheme) -> ColorScheme {
        libraryAppearance.colorScheme ?? observedOSColorScheme
    }

    private func syncHardwareDayNightVariant(for mode: LibraryAppearanceMode, systemScheme: ColorScheme) {
        let effectiveDark = (mode.colorScheme ?? systemScheme) == .dark
        switch activeSkin {
        case .cassetteDeck:
            if effectiveDark && walkmanColorway.isDay {
                walkmanColorway = lastNightWalkmanColorway
            } else if !effectiveDark && !walkmanColorway.isDay {
                walkmanColorway = lastDayWalkmanColorway
            }
        case .ipodClassic:
            let desired: IPodClassicFinish = effectiveDark ? .obsidianNight : .silverDay
            if ipodClassicFinish != desired {
                ipodClassicFinish = desired
            }
        default:
            break
        }
    }

    public init(dbPath: String? = nil, artworkCache: ArtworkCache? = nil, dataDirectory: URL? = nil) throws {
        let resolvedDataDir: URL?
        if let dataDirectory {
            resolvedDataDir = dataDirectory
        } else if let envDir = ProcessInfo.processInfo.environment["TAPEAMP_DATA_DIR"], !envDir.isEmpty {
            resolvedDataDir = URL(fileURLWithPath: envDir, isDirectory: true)
        } else {
            resolvedDataDir = nil
        }

        if let dir = resolvedDataDir {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let effectiveDBPath = dbPath ?? resolvedDataDir?.appendingPathComponent("library.sqlite").path
        let effectiveArtworkCache: ArtworkCache
        if let artworkCache {
            effectiveArtworkCache = artworkCache
        } else if let dir = resolvedDataDir {
            effectiveArtworkCache = ArtworkCache(diskDirectory: dir.appendingPathComponent("Covers", isDirectory: true))
        } else {
            effectiveArtworkCache = .shared
        }

        let effectiveRemoteManager: RemoteSourceManager
        if let dir = resolvedDataDir {
            let isolatedKeychain = KeychainStore(service: "com.tapeamp.app.isolated.\(dir.lastPathComponent)")
            effectiveRemoteManager = RemoteSourceManager(
                storageURL: dir.appendingPathComponent("remote_sources.json"),
                keychain: isolatedKeychain,
                cache: RemoteStreamCache.shared
            )
        } else {
            effectiveRemoteManager = RemoteSourceManager(cache: RemoteStreamCache.shared)
        }

        self.database = try LibraryDatabase(path: effectiveDBPath)
        self.artworkCache = effectiveArtworkCache
        self.streamCache = RemoteStreamCache.shared
        self.scanner = StreamingFolderScanner(database: database)
        self.remoteManager = effectiveRemoteManager
        self.reachabilityMonitor = SourceReachabilityMonitor.shared
        self.pluginHost = PluginHost(database: database)
        self.batchTagEngine = BatchTagEngine(database: database, artworkCache: effectiveArtworkCache)
        self.audioEngine = TapeAmpAudioEngine()
        self.eqRepository = EQPresetRepository(dataDirectory: resolvedDataDir)

        var actionBridge: ((RemoteMediaAction) -> Void)?
        self.remoteController = InlineRemoteController(
            clickWindowSeconds: 0.35,
            isMultiClickEnabled: true,
            onAction: { action in
                Task { @MainActor in
                    actionBridge?(action)
                }
            }
        )

        if let rawWM = UserDefaults.standard.string(forKey: "com.tapeamp.walkmanColorway"),
           let wm = WalkmanColorway(rawValue: rawWM) {
            self.walkmanColorway = wm
        }
        var restoredCDStyle: CDPlayerStyle?
        if let rawCD = UserDefaults.standard.string(forKey: "com.tapeamp.cdPlayerStyle"),
           let cd = CDPlayerStyle(rawValue: rawCD) {
            self.cdPlayerStyle = cd
            restoredCDStyle = cd
        }
        if let rawIPod = UserDefaults.standard.string(forKey: "com.tapeamp.ipodClassicFinish"),
           let finish = IPodClassicFinish(rawValue: rawIPod) {
            self.ipodClassicFinish = finish
        }
        if let rawLimit = UserDefaults.standard.string(forKey: "com.tapeamp.ipodVolumeLimit"),
           let limit = IPodVolumeLimitOption(rawValue: rawLimit) {
            self.ipodVolumeLimit = limit
        }
        let persistedRawSkin = UserDefaults.standard.string(forKey: "com.tapeamp.activeSkin")
        if let rawSkin = persistedRawSkin {
            let migratedSkin = SkinKind.fromPersisted(rawSkin, legacyCDStyle: restoredCDStyle)
            self.activeSkin = migratedSkin
            if migratedSkin.rawValue != rawSkin {
                UserDefaults.standard.set(migratedSkin.rawValue, forKey: "com.tapeamp.activeSkin")
            }
        }
        if let rawLibApp = UserDefaults.standard.string(forKey: "com.tapeamp.libraryAppearance"),
           let libApp = LibraryAppearanceMode(rawValue: rawLibApp) {
            self.libraryAppearance = libApp
        } else if persistedRawSkin == "液态琉璃 · 浅" {
            self.libraryAppearance = .light
        }
        if self.activeSkin.supportsAppearanceMode {
            syncHardwareDayNightVariant(for: self.libraryAppearance, systemScheme: Self.currentOSColorScheme)
        }
        if let rawIcon = UserDefaults.standard.string(forKey: "com.tapeamp.appIconStyle") {
            let migratedIcon = AppIconStyle.fromPersisted(rawIcon)
            self.appIconStyle = migratedIcon
            if migratedIcon.rawValue != rawIcon {
                UserDefaults.standard.set(migratedIcon.rawValue, forKey: "com.tapeamp.appIconStyle")
            }
        }
        if let rawDevUID = UserDefaults.standard.string(forKey: "com.tapeamp.selectedDeviceUID"),
           !rawDevUID.isEmpty {
            self.selectedDeviceUID = rawDevUID
            self.audioEngine.selectOutputDevice(uid: rawDevUID)
        } else {
            self.selectedDeviceUID = nil
            self.audioEngine.selectOutputDevice(uid: nil)
        }
        if UserDefaults.standard.object(forKey: "com.tapeamp.autoSwitchEQByDevice") != nil {
            self.autoSwitchEQByDevice = UserDefaults.standard.bool(forKey: "com.tapeamp.autoSwitchEQByDevice")
        }
        if let rawSortPrefs = UserDefaults.standard.data(forKey: "com.tapeamp.perViewSortPreferences"),
           let restoredSort = try? JSONDecoder().decode(PerViewLibrarySortPreferences.self, from: rawSortPrefs) {
            self.sortPreferences = restoredSort
            self.appliedSortPreferences = restoredSort
        }
        if let rawDSP = UserDefaults.standard.data(forKey: "com.tapeamp.dspConfig"),
           let restoredDSP = try? JSONDecoder().decode(DSPConfiguration.self, from: rawDSP) {
            self.dspConfig = restoredDSP
            self.channelBalance = restoredDSP.channelBalance
            self.audioEngine.updateDSPConfig(restoredDSP)
        }
        self.isRestoringPlaybackModes = true
        if let savedRepeat = UserDefaults.standard.string(forKey: "com.tapeamp.repeatMode"),
           let mode = RepeatMode(rawValue: savedRepeat) {
            self.repeatMode = mode
        }
        if UserDefaults.standard.object(forKey: "com.tapeamp.isShuffled") != nil {
            self.isShuffled = UserDefaults.standard.bool(forKey: "com.tapeamp.isShuffled")
        }
        self.isRestoringPlaybackModes = false

        self.remoteManager.registerCloudPluginFactory { [pluginHost, streamCache] cfg in
            pluginHost.makeCloudSourceProvider(for: cfg, cache: streamCache)
        }
        self.batchTagEngine.registerPluginScrapers(pluginHost.makeMetadataScrapers())

        actionBridge = { [weak self] action in
            self?.handleRemoteMediaAction(action)
        }
        self.remoteController.install()

        wireCallbacks()
        refreshDevices()
        self.volume = audioEngine.syncVolumeFromHardware()
        if self.volume > 0.01 {
            self.preMuteVolume = self.volume
        } else if let unmuted = audioEngine.unmutedHardwareVolume(), unmuted > 0.01 {
            self.preMuteVolume = unmuted
        }
        refreshPlugins()
        refreshRemoteSources()
        self.watchedFolders = database.listWatchedFolders()
        self.librarySession.syncWithStore(self)
        refreshLibraryState()

        if watchedFolders.isEmpty,
           let envDir = ProcessInfo.processInfo.environment["TAPEAMP_DEFAULT_MUSIC_DIR"],
           !envDir.isEmpty,
           FileManager.default.fileExists(atPath: envDir) {
            Task {
                await self.importLocalFolders([envDir])
            }
        } else if !watchedFolders.isEmpty {
            scanner.startWatching(folders: watchedFolders)
        }

        // Initial non-blocking reachability probe for remote sources
        Task {
            await self.probeAllRemoteSources()
        }

        // Restore last active play queue session (Foobar2000 / Winamp style — paused, zero auto-play)
        restorePersistedQueueIfAvailable()

        // Real-time macOS system Light/Dark mode observation via native in-process AppKit KVO (0% idle CPU, zero IPC)
        self.appAppearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshSystemAppearanceFromOS()
            }
        }

        // Re-sync volume & appearance whenever TapeAmp returns to foreground (e.g. after sleep/wake or Control Center changes)
        self.appDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncVolumeFromSystem()
                self?.refreshSystemAppearanceFromOS()
            }
        }

        // Recover Bluetooth / CoreAudio IOProc cleanly after Clamshell DarkWake, sleep/wake, or KVM display wake
        self.workspaceDidWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshDevices()
                self.syncVolumeFromSystem()
                self.refreshSystemAppearanceFromOS()
                self.audioEngine.requestHardwareRecovery(reason: "NSWorkspace.didWake")
            }
        }

        self.screensDidWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshDevices()
                self.syncVolumeFromSystem()
                self.refreshSystemAppearanceFromOS()
                self.audioEngine.requestHardwareRecovery(reason: "NSWorkspace.screensDidWake")
            }
        }
    }

    deinit {
        appAppearanceObservation?.invalidate()
        if let observer = appDidBecomeActiveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = workspaceDidWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let observer = screensDidWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    private func wireCallbacks() {
        audioEngine.deviceManager.onDevicesChanged = { [weak self] devices in
            Task { @MainActor in
                guard let self else { return }
                self.outputDevices = devices
                if self.selectedDeviceUID == nil {
                    self.audioEngine.handleSystemDefaultOutputChanged()
                }
                if let dev = self.audioEngine.resolveOutputDevice() {
                    self.audioEngine.deviceManager.startMonitoring(activeDeviceID: dev.id)
                    self.applyDeviceEQBindingIfNeeded(for: dev)
                }
                self.syncVolumeFromSystem()
                self.scheduleDeviceVolumeSettleSync()
            }
        }

        audioEngine.deviceManager.onHardwareVolumeChanged = { [weak self] hwVol in
            Task { @MainActor in
                guard let self else { return }
                // Suppress delayed intermediate CoreAudio/Bluetooth AVRCP echoes while our own slider write is in flight;
                // `scheduleVolumeReconcileAfterLocalWrite()` performs the final 1:1 hardware settle sync right after.
                if CFAbsoluteTimeGetCurrent() - self.lastLocalVolumeWrite < 0.22 {
                    return
                }
                self.applyExternalHardwareVolume(hwVol)
            }
        }

        audioEngine.onStatusUpdate = { [weak self] update in
            Task { @MainActor in
                guard let self else { return }
                if update.generation > 0 {
                    if update.generation < self.latestPlaybackGeneration {
                        return
                    }
                    self.latestPlaybackGeneration = update.generation
                }
                let stateChanged = (self.playbackState != update.state)
                if stateChanged {
                    self.playbackState = update.state
                }
                if update.state == .playing {
                    self.consecutiveUnreachableSkips = 0
                }
                // Track authoritative playback position at zero UI cost even when occluded/hidden/closed.
                if update.currentTime >= 0 {
                    self.latestPlaybackTime = update.currentTime
                }
                if update.duration >= 0 {
                    self.latestPlaybackDuration = update.duration
                }

                // Publish UI clock strictly under Energy & Background Guardrails:
                // - Occluded / hidden / minimized / closed (`!shouldAnimateVisuals`): 0 Hz UI clock publishing!
                // - Non-frontmost visible (`!isAppActive && !isMiniPlayerVisible`): throttled to 2 Hz (0.5s delta)
                // - Frontmost or floating Mini Player: smooth 10 Hz (0.05s delta)
                if self.shouldAnimateVisuals {
                    let timeThreshold: Double = (self.isAppActive || self.isMiniPlayerVisible) ? 0.05 : 0.5
                    if update.currentTime >= 0,
                       abs(self.clock.currentTime - update.currentTime) >= timeThreshold
                        || (update.currentTime == 0 && self.clock.currentTime != 0) {
                        self.clock.currentTime = update.currentTime
                    }
                    if update.duration >= 0, abs(self.clock.duration - update.duration) > 0.01 {
                        self.clock.duration = update.duration
                    }
                }
                if let fmt = update.streamFormat, self.currentStreamFormat != fmt {
                    self.currentStreamFormat = fmt
                }
                if (!update.signalPath.steps.isEmpty || update.state == .stopped), self.signalPath != update.signalPath {
                    self.signalPath = update.signalPath
                }
                if let notice = update.statusNotice {
                    self.showTemporaryBanner(notice)
                }
                self.updateActiveLyricLine()
                if stateChanged {
                    if self.shouldAnimateVisuals {
                        self.flushLatestPlaybackClockToUI()
                    }
                    self.syncNowPlaying()
                    self.updateMeterActivation()
                }
            }
        }

        audioEngine.onTrackFinished = { [weak self] finishedId, gaplessContinued, nextTrackId in
            Task { @MainActor in
                guard let self else { return }
                self.database.recordPlay(trackId: finishedId)
                // Ignore stale finish callbacks from an already-superseded track so they can never hijack active playback.
                guard self.currentTrack?.id == finishedId else { return }
                if gaplessContinued {
                    self.advanceQueueIndexAfterGapless(playingTrackId: nextTrackId)
                } else {
                    self.playNextTrack(autoAdvance: true)
                }
            }
        }

        audioEngine.onUnreachableRemoteTrack = { [weak self] failedTrackId, reason in
            Task { @MainActor in
                guard let self else { return }
                if let failed = self.playQueue.first(where: { $0.id == failedTrackId }) {
                    self.sourceReachability[failed.sourceId] = .offline
                    self.syncFilterOnlineSources()
                }
                // Ignore stale unreachable errors for a track that is no longer the active playing track.
                guard self.currentTrack?.id == failedTrackId else { return }
                self.showTemporaryBanner(reason)
                self.consecutiveUnreachableSkips += 1
                if self.consecutiveUnreachableSkips < min(5, max(1, self.playQueue.count)) {
                    self.playNextTrack(autoAdvance: true)
                } else {
                    self.consecutiveUnreachableSkips = 0
                    self.audioEngine.stop()
                }
            }
        }

        audioEngine.onError = { [weak self] errMsg in
            Task { @MainActor in
                self?.showTemporaryBanner("⚠️ \(errMsg)")
            }
        }

        reachabilityMonitor.onNetworkPathChanged = { [weak self] _ in
            Task { @MainActor in
                await self?.probeAllRemoteSources()
            }
        }

        scanner.onProgress = { [weak self] prog in
            Task { @MainActor in
                self?.scanProgress = prog.isFinished ? nil : prog
            }
        }

        scanner.onLibraryUpdated = { [weak self] in
            Task { @MainActor in
                self?.refreshLibraryState()
            }
        }
    }

    // MARK: - Memory & Energy Lifecycle Guard (20–35 MB Background Target + 0 Hz Occlusion Stop!)

    private var activeSkinUsesAlbumRack: Bool {
        activeSkin == .cassetteDeck || activeSkin.isCDPlayer || activeSkin.isHandheld
    }

    /// Graded Level 1 Release: called when ONLY the standalone Library window closes while the Player window remains open.
    /// Releases heavy library arrays and thumbnail cache WITHOUT stopping player meters or clearing `currentArtworkImage`.
    /// Preserves lightweight `albums` metadata (~250 KB) whenever the active player skin displays a Cassette/CD/Cartridge Rack.
    public func releaseLibraryViewMemory() {
        isLibraryWindowVisible = false
        isLibraryMemoryReleased = true
        libraryRefreshGeneration &+= 1
        trackReloadGeneration &+= 1
        artworkCache.purgeMemory()
        tracks = []
        allFilteredTracks = []
        if !(isPlayerWindowVisible && activeSkinUsesAlbumRack) {
            albums = []
        }
        artists = []
        playHistory = []
        folderTrees = []
        lastLoadedTracksKey = ""
        selectedTrackIDs.removeAll()
        lastSelectedTrackID = nil
        librarySession.releaseCachedDataForLowMemory()
    }

    /// Lightly hydrates ONLY `albums` off-main-thread when switching into a hardware rack skin after Library was closed.
    public func ensureAlbumsLoadedForRackSkinIfNeeded() {
        guard isPlayerWindowVisible, activeSkinUsesAlbumRack, albums.isEmpty, stats.totalTracks > 0 else { return }
        let db = self.database
        let filter = self.libraryFilter
        let gen = self.libraryRefreshGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            let loadedAlbums = db.fetchAlbums(filter: filter)
            await MainActor.run { [weak self] in
                guard let self, self.libraryRefreshGeneration == gen else { return }
                if self.albums.isEmpty {
                    self.albums = loadedAlbums
                }
            }
        }
    }

    /// Ensures the active track's artwork is hydrated whenever any player surface becomes visible or switches skins.
    public func ensureCurrentTrackArtworkLoaded() {
        guard let cur = currentTrack, currentArtworkImage == nil else { return }
        loadArtworkForCurrentTrack(cur)
    }

    /// Hydrates the main/library window when opened or focused.
    /// When library data is already warm in memory (e.g. during skin switches), avoids redundant SQLite reloads and selection churn.
    public func prepareLibraryWindowForDisplay(forceRefresh: Bool = false) {
        isLibraryWindowVisible = true
        isWindowOccluded = false
        if forceRefresh || isLibraryMemoryReleased || (allFilteredTracks.isEmpty && stats.totalTracks > 0) {
            isLibraryMemoryReleased = false
            refreshLibraryState()
        } else {
            reloadTracksForCurrentDestination()
        }
        if let cur = currentTrack, currentArtworkImage == nil {
            loadArtworkForCurrentTrack(cur)
        }
        if latestPlaybackTime > 0 || latestPlaybackDuration > 0 {
            flushLatestPlaybackClockToUI()
        }
        updateMeterActivation()
    }

    public func enterBackgroundLowMemoryMode() {
        isPlayerWindowVisible = false
        isLibraryWindowVisible = false
        isLibraryMemoryReleased = true
        libraryRefreshGeneration &+= 1
        trackReloadGeneration &+= 1
        stopMeterTimer()
        audioEngine.meterEngine.isEnabled = false
        artworkCache.purgeMemory()
        SkinPlateAssetLoader.shared.clearCache()
        WalkmanHDPlateDeckView.clearPlateSliceCache()
        eqRepository.purgeCatalogMemory()
        streamCache.purgeMemoryCache()
        pluginHost.unloadIdleContexts(olderThan: 0)
        currentArtworkImage = nil
        cachedNowPlayingArtworkData = nil
        tracks = []
        allFilteredTracks = []
        lastLoadedTracksKey = ""
        destinationTracksCache.removeAll()
        albums = []
        artists = []
        playHistory = []
        folderTrees = []
        selectedTrackIDs.removeAll()
        lastSelectedTrackID = nil
        commentFeed = .empty
        librarySession.releaseCachedDataForLowMemory()
        onDidEnterBackgroundLowMemory?()
    }

    public func exitBackgroundLowMemoryMode() {
        isPlayerWindowVisible = true
        isWindowOccluded = false
        if isLibraryMemoryReleased || (allFilteredTracks.isEmpty && stats.totalTracks > 0) {
            isLibraryMemoryReleased = false
            refreshLibraryState()
        }
        if let cur = currentTrack, currentArtworkImage == nil {
            loadArtworkForCurrentTrack(cur)
        }
        if latestPlaybackTime > 0 || latestPlaybackDuration > 0 {
            flushLatestPlaybackClockToUI()
        }
        updateMeterActivation()
    }

    /// Updates frontmost activation state without triggering full-store view diffs; throttles background timers cleanly.
    public func setAppActive(_ active: Bool) {
        guard isAppActive != active else { return }
        isAppActive = active
        if active {
            flushLatestPlaybackClockToUI()
        }
        updateMeterActivation()
    }

    /// Immediately reconciles UI clocks and active lyric line from authoritative playback state on focus/un-occlusion.
    public func flushLatestPlaybackClockToUI() {
        if latestPlaybackDuration >= 0, abs(clock.duration - latestPlaybackDuration) > 0.01 {
            clock.duration = latestPlaybackDuration
        }
        if latestPlaybackTime >= 0, abs(clock.currentTime - latestPlaybackTime) > 0.01 {
            clock.currentTime = latestPlaybackTime
        }
        if clock.activeLyricIndex != latestActiveLyricIndex {
            clock.activeLyricIndex = latestActiveLyricIndex
        }
    }

    /// Desired meter polling interval: 30 Hz when frontmost/mini, 8 Hz when non-frontmost visible, 0 Hz when occluded/paused.
    public var desiredMeterTimerInterval: TimeInterval? {
        guard shouldAnimateVisuals && (activeSkin.usesLiveMeters || isMiniPlayerVisible) else {
            return nil
        }
        return (isAppActive || isMiniPlayerVisible) ? (1.0 / 30.0) : (1.0 / 8.0)
    }

    public func updateMeterActivation() {
        guard let interval = desiredMeterTimerInterval else {
            audioEngine.meterEngine.isEnabled = false
            stopMeterTimer()
            if playbackState != .playing && clock.meterSnapshot != .silent {
                clock.meterSnapshot = .silent
            }
            return
        }
        audioEngine.meterEngine.isEnabled = true
        startMeterTimer(interval: interval)
    }

    private func startMeterTimer(interval: TimeInterval) {
        if meterTimer != nil && abs(meterTimerInterval - interval) < 0.001 {
            return
        }
        stopMeterTimer()
        meterTimerInterval = interval
        // Runs directly on Main RunLoop via `MainActor.assumeIsolated` (zero per-tick Task allocation or queue buildup!)
        meterTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.shouldAnimateVisuals else { return }
                let next = self.audioEngine.meterEngine.latestSnapshot()
                if next != self.clock.meterSnapshot {
                    self.clock.meterSnapshot = next
                }
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
        meterTimerInterval = 0
    }

    // MARK: - Unified Library Refresh & Roon Focus Filtering

    public func syncFilterOnlineSources() {
        libraryFilter.onlineSourceIds = Set(
            remoteSources.compactMap { cfg in
                let st = sourceReachability[cfg.id] ?? .online
                return st == .online ? cfg.id : nil
            }
        )
        libraryFilter.includedRemoteSourceIds = Set(
            remoteSources.filter(\.includeInUnifiedLibrary).map(\.id)
        )
    }

    public func refreshLibraryState(isFilterOrSortChange: Bool = false) {
        syncFilterOnlineSources()
        libraryRefreshGeneration &+= 1
        libraryDataVersion &+= 1
        lastLoadedTracksKey = ""
        let gen = libraryRefreshGeneration
        let db = self.database
        let filter = self.libraryFilter
        let sortPrefs = self.sortPreferences

        Task.detached(priority: .userInitiated) { [weak self] in
            let snap = db.fetchLibraryRefreshSnapshot(filter: filter, sortPreferences: sortPrefs)
            await MainActor.run { [weak self] in
                guard let self, self.libraryRefreshGeneration == gen else { return }
                self.watchedFolders = snap.watchedFolders
                self.playlists = snap.playlists
                self.smartPlaylists = snap.smartPlaylists
                self.stats = snap.stats
                self.availableGenres = snap.availableGenres
                self.albums = snap.albums
                self.artists = snap.artists
                self.playHistory = snap.playHistory
                self.folderTrees = snap.folderTrees
                self.allFilteredTracks = snap.filteredTracks
                self.appliedSortOrder = filter.sortOrder
                self.appliedSortPreferences = sortPrefs
                self.libraryDataRevision &+= 1
                self.libraryContentRevision &+= 1
                if isFilterOrSortChange {
                    self.librarySortRevision &+= 1
                }
                self.reloadTracksForCurrentDestination(force: true)
            }
        }
    }

    public func reloadPlayHistory() {
        let db = self.database
        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = db.fetchPlayHistory(limit: 200)
            await MainActor.run { [weak self] in
                self?.playHistory = loaded
            }
        }
    }

    private func recordPlaybackIntoHistory(_ track: TrackRecord) {
        let db = self.database
        let trackID = track.id
        let now = Date().timeIntervalSince1970
        Task.detached(priority: .utility) { [weak self] in
            db.recordPlayHistory(trackId: trackID, playedAt: now)
            let updated = db.fetchPlayHistory(limit: 200)
            await MainActor.run { [weak self] in
                self?.playHistory = updated
            }
        }
    }

    public func clearPlayHistory() {
        let db = self.database
        playHistory = []
        Task.detached(priority: .userInitiated) { [weak self] in
            db.clearPlayHistory()
            await MainActor.run { [weak self] in
                self?.showTemporaryBanner("已清空历史播放记录")
            }
        }
    }

    // MARK: - Per-View Bidirectional Sorting (0-SQLite Instant Re-Sort + Persistence)

    public func activeSortSpec(for context: LibrarySortContext) -> LibrarySortSpec {
        sortPreferences[context]
    }

    public func appliedSortSpec(for context: LibrarySortContext) -> LibrarySortSpec {
        appliedSortPreferences[context]
    }

    /// Selects a sort field for the given view; clicking the already-active field flips ascending <-> descending.
    public func setSortField(_ field: LibrarySortField, for context: LibrarySortContext) {
        let current = sortPreferences[context]
        let next: LibrarySortSpec = (current.field == field)
            ? current.toggledDirection()
            : LibrarySortSpec(field: field, direction: field.defaultDirection)
        applySortSpec(next, for: context)
    }

    /// Explicitly sets ascending or descending direction for the active sort field in `context`.
    public func setSortDirection(_ direction: LibrarySortDirection, for context: LibrarySortContext) {
        let current = sortPreferences[context]
        guard current.direction != direction else { return }
        applySortSpec(LibrarySortSpec(field: current.field, direction: direction), for: context)
    }

    /// One-click direction flip (`↑` <-> `↓`) for the current view's active sort field.
    public func toggleSortDirection(for context: LibrarySortContext) {
        applySortSpec(sortPreferences[context].toggledDirection(), for: context)
    }

    /// One-click A–Z alphabetical index toggle pill.
    public func toggleAlphabetSort(for context: LibrarySortContext) {
        let current = sortPreferences[context]
        if current.supportsAlphabetIndex(for: context) {
            let fallback: LibrarySortSpec = (context == .artists)
                ? LibrarySortSpec(field: .trackCount, direction: .descending)
                : LibrarySortSpec(field: .addedAt, direction: .descending)
            applySortSpec(fallback, for: context)
        } else {
            applySortSpec(LibrarySortSpec(field: .title, direction: .ascending), for: context)
        }
    }

    public func resetSort(for context: LibrarySortContext) {
        applySortSpec(.defaultSpec(for: context), for: context)
    }

    private func persistSortPreferences() {
        if let encoded = try? JSONEncoder().encode(sortPreferences) {
            UserDefaults.standard.set(encoded, forKey: "com.tapeamp.perViewSortPreferences")
        }
    }

    private func applySortSpec(_ spec: LibrarySortSpec, for context: LibrarySortContext) {
        guard sortPreferences[context] != spec else { return }
        sortPreferences[context] = spec
        persistSortPreferences()

        libraryRefreshGeneration &+= 1
        trackReloadGeneration &+= 1
        let gen = libraryRefreshGeneration
        let dest = destination
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        switch context {
        case .artists:
            if artists.count <= 2000 {
                self.artists = LibrarySorter.sortArtists(artists, by: spec)
                self.appliedSortPreferences.artists = spec
                self.libraryDataVersion &+= 1
                self.libraryDataRevision &+= 1
                self.librarySortRevision &+= 1
                return
            }
            let curArtists = artists
            Task.detached(priority: .userInitiated) { [weak self] in
                let sorted = LibrarySorter.sortArtists(curArtists, by: spec)
                await MainActor.run { [weak self] in
                    guard let self, self.libraryRefreshGeneration == gen else { return }
                    self.artists = sorted
                    self.appliedSortPreferences.artists = spec
                    self.libraryDataVersion &+= 1
                    self.libraryDataRevision &+= 1
                    self.librarySortRevision &+= 1
                }
            }

        case .albums:
            let curAlbums = albums
            Task.detached(priority: .userInitiated) { [weak self] in
                let sorted = LibrarySorter.sortAlbums(curAlbums, by: spec)
                await MainActor.run { [weak self] in
                    guard let self, self.libraryRefreshGeneration == gen else { return }
                    self.albums = sorted
                    self.appliedSortPreferences.albums = spec
                    self.libraryDataVersion &+= 1
                    self.libraryDataRevision &+= 1
                    self.librarySortRevision &+= 1
                }
            }

        case .artistAlbums:
            // Scoped strictly to the active Artist Profile's Albums tab; 0-SQLite instant in-memory re-sort in LibrarySessionController!
            self.appliedSortPreferences.artistAlbums = spec
            self.librarySortRevision &+= 1

        case .artistTracks:
            // Scoped strictly to the active Artist Profile's Tracks tab; 0-SQLite instant in-memory re-sort in LibrarySessionController!
            self.appliedSortPreferences.artistTracks = spec
            self.librarySortRevision &+= 1

        case .tracks:
            let curAllTracks = allFilteredTracks
            let curTracks = tracks
            Task.detached(priority: .userInitiated) { [weak self] in
                let sortedAll = LibrarySorter.sortTracks(curAllTracks, by: spec)
                let sortedActive: [TrackRecord]?
                if !q.isEmpty || dest == .favorites {
                    sortedActive = LibrarySorter.sortTracks(curTracks, by: spec)
                } else if dest == .allTracks {
                    sortedActive = sortedAll
                } else {
                    sortedActive = nil
                }
                await MainActor.run { [weak self] in
                    guard let self, self.libraryRefreshGeneration == gen else { return }
                    self.libraryDataVersion &+= 1
                    self.allFilteredTracks = sortedAll
                    if let sortedActive {
                        self.tracks = sortedActive
                        if q.isEmpty && dest == .allTracks {
                            self.lastLoadedTracksKey = "\(self.libraryDataVersion)|allTracks|\(spec.signature)"
                        } else {
                            self.lastLoadedTracksKey = "\(self.libraryDataVersion)|\(dest)|\(q)|\(self.libraryFilter.genre ?? "")|\(self.libraryFilter.sourceScope)|\(self.libraryFilter.specFilter.rawValue)|\(spec.signature)|\(self.libraryFilter.hideOfflineRemote)"
                        }
                    }
                    self.appliedSortPreferences.tracks = spec
                    self.libraryDataRevision &+= 1
                    self.librarySortRevision &+= 1
                }
            }
        }
    }

    public func applyLibraryFilter(_ mutate: (inout LibraryQueryFilter) -> Void) {
        let previous = libraryFilter
        mutate(&libraryFilter)
        guard libraryFilter != previous else { return }

        var prevNormalized = previous
        prevNormalized.sortOrder = libraryFilter.sortOrder
        let isSortOnlyChange = (prevNormalized == libraryFilter) && (previous.sortOrder != libraryFilter.sortOrder)

        // Legacy compatibility path when caller mutates `libraryFilter.sortOrder` directly (e.g. Winamp ML)
        if isSortOnlyChange {
            let ctx: LibrarySortContext
            switch destination {
            case .albums: ctx = .albums
            case .artists: ctx = .artists
            default: ctx = .tracks
            }
            appliedSortOrder = libraryFilter.sortOrder
            applySortSpec(libraryFilter.sortOrder.toSortSpec(for: ctx), for: ctx)
            return
        }

        // Fast filtered projection path (skips playlists/stats/folderTrees/playHistory SQL queries!)
        syncFilterOnlineSources()
        libraryRefreshGeneration &+= 1
        libraryDataVersion &+= 1
        lastLoadedTracksKey = ""
        let gen = libraryRefreshGeneration
        let db = self.database
        let filter = self.libraryFilter
        let sortPrefs = self.sortPreferences

        Task.detached(priority: .userInitiated) { [weak self] in
            let proj = db.fetchFilteredLibraryProjection(filter: filter, sortPreferences: sortPrefs)
            await MainActor.run { [weak self] in
                guard let self, self.libraryRefreshGeneration == gen else { return }
                self.availableGenres = proj.availableGenres
                self.albums = proj.albums
                self.artists = proj.artists
                self.allFilteredTracks = proj.filteredTracks
                self.appliedSortOrder = filter.sortOrder
                self.appliedSortPreferences = sortPrefs
                self.libraryDataRevision &+= 1
                self.libraryContentRevision &+= 1
                self.librarySortRevision &+= 1
                self.reloadTracksForCurrentDestination(force: true)
            }
        }
    }

    public func resetLibraryFilter() {
        applyLibraryFilter { filter in
            filter.genre = nil
            filter.sourceScope = .all
            filter.specFilter = .all
        }
    }

    public func reloadTracksForCurrentDestination(force: Bool = false) {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let dest = destination
        let trackSort = sortPreferences.tracks
        // Clicking 专辑 / 艺术家 / 历史播放 / 本地目录 (managed by LibrarySessionController.fetchFolderTracksAsync)
        // does NOT need a redundant track query in TapeAmpStore!
        if q.isEmpty {
            switch dest {
            case .albums, .artists, .playHistory, .localFolder:
                return
            default:
                break
            }
        }
        // Clicking 全部歌曲 with empty search instantly uses pre-computed single-pass `allFilteredTracks` (0ms SQLite!)
        if q.isEmpty && dest == .allTracks && !allFilteredTracks.isEmpty {
            let cacheKey = "\(libraryDataVersion)|allTracks|\(trackSort.signature)"
            if force || lastLoadedTracksKey != cacheKey {
                lastLoadedTracksKey = cacheKey
                if tracks.count != allFilteredTracks.count
                    || tracks.first?.id != allFilteredTracks.first?.id
                    || tracks.last?.id != allFilteredTracks.last?.id {
                    tracks = allFilteredTracks
                }
            }
            return
        }

        if destinationTracksCacheVersion != libraryDataVersion {
            destinationTracksCache.removeAll(keepingCapacity: false)
            destinationTracksCacheVersion = libraryDataVersion
        }

        let cacheKey = "\(libraryDataVersion)|\(dest)|\(q)|\(libraryFilter.genre ?? "")|\(libraryFilter.sourceScope)|\(libraryFilter.specFilter.rawValue)|\(trackSort.signature)|\(libraryFilter.hideOfflineRemote)"
        if !force && cacheKey == lastLoadedTracksKey && !tracks.isEmpty {
            return
        }
        if !force, let cached = destinationTracksCache[cacheKey] {
            lastLoadedTracksKey = cacheKey
            tracks = cached
            destinationTracksRevision &+= 1
            return
        }

        trackReloadGeneration &+= 1
        let gen = trackReloadGeneration
        let db = self.database
        let filter = self.libraryFilter
        let smartList = self.smartPlaylists
        let expectedVersion = self.libraryDataVersion

        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded: [TrackRecord]
            if !q.isEmpty {
                let matched = db.searchTracks(query: q).filter { filter.matchesTrack($0) }
                loaded = LibrarySorter.sortTracks(matched, by: trackSort)
            } else {
                switch dest {
                case .albums, .artists, .allTracks:
                    loaded = db.fetchTracks(filter: filter, sortSpec: trackSort)
                case .favorites:
                    let favs = db.fetchFavorites().filter { filter.matchesTrack($0) }
                    loaded = LibrarySorter.sortTracks(favs, by: trackSort)
                case .playHistory:
                    loaded = []
                case .localFolder(let rootPath):
                    loaded = db.fetchTracks(inFolder: rootPath, recursive: true)
                case .remoteSource(let sourceId):
                    loaded = db.fetchTracks(forSourceId: sourceId)
                case .playlist(let pid):
                    loaded = db.fetchPlaylistTracks(playlistId: pid)
                case .smartPlaylist(let spid):
                    if let sp = smartList.first(where: { $0.id == spid }) {
                        loaded = db.evaluateSmartPlaylist(sp)
                    } else {
                        loaded = []
                    }
                }
            }
            await MainActor.run { [weak self] in
                guard let self, self.trackReloadGeneration == gen else { return }
                self.lastLoadedTracksKey = cacheKey
                if self.libraryDataVersion == expectedVersion && q.isEmpty {
                    if self.destinationTracksCache.count >= 6 {
                        self.destinationTracksCache.removeAll(keepingCapacity: true)
                    }
                    self.destinationTracksCache[cacheKey] = loaded
                }
                self.tracks = loaded
                self.destinationTracksRevision &+= 1
            }
        }
    }

    /// Opens the standalone MusicTag PC metadata editor window (hydrating full lyrics off the main thread).
    public func openTagEditor(for selected: [TrackRecord]) {
        openBatchTagStudio(for: selected)
    }

    public func openTagEditor(trackIDs: [String]) {
        openBatchTagStudio(trackIDs: trackIDs)
    }

    /// Hydrates full TrackRecords WITH embedded_lyrics off the main thread before opening the Tag Editor window.
    public func openBatchTagStudio(for selected: [TrackRecord]) {
        guard !selected.isEmpty else { return }
        let ids = selected.map(\.id)
        let db = self.database
        Task.detached(priority: .userInitiated) { [weak self] in
            let hydrated = db.fetchTracksWithLyrics(ids: ids)
            let finalTracks = hydrated.isEmpty ? selected : hydrated
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let openWindow = self.onOpenTagEditor {
                    openWindow(finalTracks)
                } else {
                    self.batchStudioTracks = finalTracks
                }
            }
        }
    }

    /// Opens the Tag Editor directly from selected track IDs (works reliably across Albums, Artists, Folders & All Tracks).
    public func openBatchTagStudio(trackIDs: [String]) {
        guard !trackIDs.isEmpty else { return }
        let db = self.database
        Task.detached(priority: .userInitiated) { [weak self] in
            let hydrated = db.fetchTracksWithLyrics(ids: trackIDs)
            guard !hydrated.isEmpty else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let openWindow = self.onOpenTagEditor {
                    openWindow(hydrated)
                } else {
                    self.batchStudioTracks = hydrated
                }
            }
        }
    }

    /// Refreshes library tables, queue entries, and active playback UI (artwork + lyrics + Now Playing) after tag edits.
    public func didCommitTagEdits(_ updatedTracks: [TrackRecord]) {
        if !updatedTracks.isEmpty {
            let updatedByID = Dictionary(uniqueKeysWithValues: updatedTracks.map { ($0.id, $0) })
            for idx in playQueue.indices {
                if let fresh = updatedByID[playQueue[idx].id] {
                    playQueue[idx] = fresh
                }
            }
        }
        refreshLibraryState()
        guard let cur = currentTrack,
              let fresh = updatedTracks.first(where: { $0.id == cur.id }) else {
            return
        }
        currentTrack = fresh
        cachedNowPlayingArtworkData = nil
        loadArtworkForCurrentTrack(fresh)
        loadLyrics(for: fresh)
        syncNowPlaying()
    }

    // MARK: - Strict macOS Native Track Selection (Finder / Apple Music)

    public func handleTrackRowClick(trackID: String, visibleTrackIDs: [String]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor = lastSelectedTrackID,
           let i0 = visibleTrackIDs.firstIndex(of: anchor),
           let i1 = visibleTrackIDs.firstIndex(of: trackID) {
            let range = i0 < i1 ? i0...i1 : i1...i0
            for idx in range {
                selectedTrackIDs.insert(visibleTrackIDs[idx])
            }
        } else if flags.contains(.command) {
            if selectedTrackIDs.contains(trackID) {
                selectedTrackIDs.remove(trackID)
            } else {
                selectedTrackIDs.insert(trackID)
            }
            lastSelectedTrackID = trackID
        } else {
            selectedTrackIDs = [trackID]
            lastSelectedTrackID = trackID
        }
    }

    public func clearTrackSelection() {
        selectedTrackIDs.removeAll()
        lastSelectedTrackID = nil
    }

    public func playSingleSelectedTrackIfAny(in visibleTracks: [TrackRecord]) -> Bool {
        guard selectedTrackIDs.count == 1, let tid = selectedTrackIDs.first,
              let track = visibleTracks.first(where: { $0.id == tid }) else {
            return false
        }
        playTrack(track, inQueue: visibleTracks)
        return true
    }

    /// Plays the current track selection on Return:
    /// - Single selection: plays that track inside the full visible queue.
    /// - Multi-selection: plays all selected tracks in visible list order.
    public func playSelectedTracksIfAny(in visibleTracks: [TrackRecord]) -> Bool {
        guard !selectedTrackIDs.isEmpty else { return false }
        if selectedTrackIDs.count == 1 {
            return playSingleSelectedTrackIfAny(in: visibleTracks)
        }
        let selected = selectedTrackIDs
        var seen: Set<String> = []
        var ordered: [TrackRecord] = []
        for track in visibleTracks where selected.contains(track.id) {
            if seen.insert(track.id).inserted {
                ordered.append(track)
            }
        }
        guard let first = ordered.first else { return false }
        playTrack(first, inQueue: ordered)
        return true
    }

    // MARK: - Permanent Library Import vs. Ad-Hoc Temporary Play Queue

    public func importLocalFolders(_ paths: [String]) async {
        let count = await scanner.scanLocalFolders(paths)
        watchedFolders = database.listWatchedFolders()
        scanner.startWatching(folders: watchedFolders)
        if count > 0 {
            showTemporaryBanner("已导入 \(count) 首曲目至永久曲库")
        }
        refreshLibraryState()
    }

    /// Permanent Library Folder Import (used inside Library window & File menu).
    public func pickAndImportLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "导入到曲库"
        panel.message = "选择本地音乐文件夹加入永久曲库监控"
        if panel.runModal() == .OK {
            let paths = panel.urls.map(\.path)
            guard !paths.isEmpty else { return }
            Task {
                await self.importLocalFolders(paths)
                if let first = paths.first {
                    self.destination = .localFolder(first)
                }
            }
        }
    }

    /// Frontend Ad-Hoc Media Picker: picks individual audio files OR folders into the temporary play queue
    /// WITHOUT modifying permanent `watchedFolders` in Library.
    public func pickAndQueueTemporaryLocalMedia(append: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = append ? "追加到列表" : "加入播放列表"
        panel.message = "选择音频文件或文件夹立即播放"
        var allowed: [UTType] = [.folder, .audio]
        for ext in ["flac", "ape", "wv", "dsf", "dff", "cue", "ogg", "opus", "alac", "m4a", "wav", "aiff", "aif", "mp3"] {
            if let ut = UTType(filenameExtension: ext), !allowed.contains(ut) {
                allowed.append(ut)
            }
        }
        panel.allowedContentTypes = allowed
        if panel.runModal() == .OK {
            let urls = panel.urls
            guard !urls.isEmpty else { return }
            queueTemporaryLocalURLs(urls, append: append, autoPlay: !append || playQueue.isEmpty)
        }
    }

    public func removeWatchedLocalFolder(_ path: String) {
        let folderName = (path as NSString).lastPathComponent
        database.removeWatchedFolder(path)
        database.deleteTracks(forSourceId: "local", folderPrefix: path)
        watchedFolders = database.listWatchedFolders()
        scanner.startWatching(folders: watchedFolders)
        if destination == .localFolder(path) {
            destination = .allTracks
        }
        refreshLibraryState()
        showTemporaryBanner("已从曲库移除「\(folderName)」")
    }

    /// Explicitly promotes a local folder from a temporary queue track into permanent watched Library folders.
    public func promoteFolderToLibrary(_ folderPath: String) {
        guard !folderPath.isEmpty else { return }
        Task {
            await self.importLocalFolders([folderPath])
            self.destination = .localFolder(folderPath)
        }
    }

    public func isLocalFolderWatched(_ folderPath: String) -> Bool {
        watchedFolders.contains { watched in
            folderPath == watched || folderPath.hasPrefix(watched.hasSuffix("/") ? watched : watched + "/")
        }
    }

    public func handleDroppedURLs(_ urls: [URL], intoLibrary: Bool = false) {
        guard !urls.isEmpty else { return }
        if !intoLibrary {
            queueTemporaryLocalURLs(urls, append: false, autoPlay: true)
            return
        }

        // Dropped inside Library window: directories import permanently into watchedFolders;
        // loose audio files play in temporary queue without polluting watchedFolders.
        var dirs: [String] = []
        var looseFiles: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    dirs.append(u.path)
                } else if RemoteEntry.supportedAudioExtensions.contains(u.pathExtension.lowercased()) {
                    looseFiles.append(u)
                }
            }
        }
        if !dirs.isEmpty {
            Task {
                await self.importLocalFolders(dirs)
                if let first = dirs.first {
                    self.destination = .localFolder(first)
                }
            }
        }
        if !looseFiles.isEmpty {
            queueTemporaryLocalURLs(looseFiles, append: false, autoPlay: dirs.isEmpty)
        }
    }

    /// Synchronous directory & audio file collector safe to call from `Task.detached` without Swift 6 async-iterator warnings.
    private nonisolated static func collectAudioFilePaths(from urls: [URL]) -> [String] {
        let fm = FileManager.default
        var audioPaths: [String] = []
        var seenPaths: Set<String> = []

        func appendIfAudio(_ path: String) {
            let ext = (path as NSString).pathExtension.lowercased()
            guard RemoteEntry.supportedAudioExtensions.contains(ext), ext != "cue" else { return }
            if seenPaths.insert(path).inserted {
                audioPaths.append(path)
            }
        }

        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                var folderFiles: [String] = []
                if let enumerator = fm.enumerator(
                    at: u,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    while let fileURL = enumerator.nextObject() as? URL {
                        if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                            folderFiles.append(fileURL.path)
                        }
                    }
                }
                folderFiles.sort { $0.localizedStandardCompare($1) == .orderedAscending }
                for p in folderFiles { appendIfAudio(p) }
            } else {
                appendIfAudio(u.path)
            }
        }
        return audioPaths
    }

    /// Recursively loads local audio files & folders strictly into the active temporary play queue
    /// (zero writes to `watchedFolders` or `tracks`; reuses existing DB metadata/favorites if already indexed).
    public func queueTemporaryLocalURLs(_ urls: [URL], append: Bool = false, autoPlay: Bool = true) {
        let db = self.database
        Task.detached(priority: .userInitiated) {
            let audioPaths = Self.collectAudioFilePaths(from: urls)
            guard !audioPaths.isEmpty else { return }

            let loaded: [TrackRecord] = audioPaths.map { path in
                let trackID = "local:\(path)"
                if let existing = db.fetchTrack(id: trackID) {
                    return existing
                }
                let meta = NativeTagReaderWriter.readLocal(path: path, includeArtwork: false)
                return TrackRecord(
                    id: trackID,
                    originType: .local,
                    sourceId: "adhoc",
                    sourceLabel: "临时播放",
                    filePath: path,
                    folderPath: (path as NSString).deletingLastPathComponent,
                    title: meta.title,
                    artist: meta.artist,
                    album: meta.album,
                    duration: meta.duration,
                    sampleRate: meta.sampleRate > 0 ? meta.sampleRate : 44100,
                    bitDepth: meta.bitDepth > 0 ? meta.bitDepth : 16,
                    channels: meta.channels > 0 ? meta.channels : 2,
                    format: meta.formatName,
                    embeddedLyrics: meta.lyrics,
                    hasArtwork: true,
                    artworkKey: ArtworkCache.makeKey(for: path)
                )
            }

            await MainActor.run { [weak self] in
                guard let self, !loaded.isEmpty else { return }
                if append && !self.playQueue.isEmpty {
                    let existingIDs = Set(self.playQueue.map(\.id))
                    let fresh = loaded.filter { !existingIDs.contains($0.id) }
                    if !fresh.isEmpty {
                        self.playQueue.append(contentsOf: fresh)
                        self.showTemporaryBanner("已加入播放队列（\(fresh.count) 首）")
                    }
                    if autoPlay, self.currentTrack == nil, let first = loaded.first {
                        self.playTrack(first, inQueue: self.playQueue)
                    }
                } else {
                    if autoPlay, let first = loaded.first {
                        self.playTrack(first, inQueue: loaded)
                    } else {
                        self.playQueue = loaded
                        self.queueIndex = 0
                    }
                    self.showTemporaryBanner("已加入播放队列（\(loaded.count) 首）")
                }
            }
        }
    }

    // MARK: - Lightweight Play Queue Session Persistence (Foobar2000 / Winamp Model)

    private struct PersistedQueueSession: Codable {
        var version: Int = 2
        var queueIndex: Int
        var currentTrackID: String?
        /// Complete ordered track IDs for the entire queue (no 2,000-track truncation!).
        var trackIDs: [String]?
        /// Fallback full records for ad-hoc / non-library tracks (plus active track safety copy).
        var tracks: [TrackRecord]
    }

    private static var persistedQueueFileURL: URL {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSup.appendingPathComponent("TapeAmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last_queue.json")
    }

    private func buildPersistedQueueSession() -> PersistedQueueSession? {
        guard !playQueue.isEmpty else { return nil }
        let allIDs = playQueue.map(\.id)
        let activeID: String?
        if let cur = currentTrack, allIDs.contains(cur.id) {
            activeID = cur.id
        } else if queueIndex >= 0 && queueIndex < playQueue.count {
            activeID = playQueue[queueIndex].id
        } else {
            activeID = playQueue.first?.id
        }

        // Persist full records only for ad-hoc (non-library) tracks + the active track as fallback,
        // while keeping the entire ordered `trackIDs` list intact even for 10,000+ track queues.
        var fallbackRecords: [TrackRecord] = []
        var seenFallbackIDs: Set<String> = []
        for t in playQueue {
            if t.sourceId == "adhoc" || t.id == activeID {
                if seenFallbackIDs.insert(t.id).inserted {
                    var copy = t
                    copy.embeddedLyrics = ""
                    fallbackRecords.append(copy)
                }
            }
        }
        return PersistedQueueSession(
            version: 2,
            queueIndex: queueIndex,
            currentTrackID: activeID,
            trackIDs: allIDs,
            tracks: fallbackRecords
        )
    }

    private func schedulePersistPlayQueue() {
        persistQueueTask?.cancel()
        let payload = buildPersistedQueueSession()
        let destURL = Self.persistedQueueFileURL
        persistQueueTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            if let payload {
                if let data = try? JSONEncoder().encode(payload) {
                    try? data.write(to: destURL, options: .atomic)
                }
            } else {
                try? FileManager.default.removeItem(at: destURL)
            }
        }
    }

    /// Synchronously flushes the current play queue & exact active track ID on app termination
    /// so quitting within the 350ms debounce window never loses the latest track switch.
    public func flushPersistedPlayQueueNow() {
        persistQueueTask?.cancel()
        persistQueueTask = nil
        let destURL = Self.persistedQueueFileURL
        if let payload = buildPersistedQueueSession() {
            if let data = try? JSONEncoder().encode(payload) {
                try? data.write(to: destURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: destURL)
        }
    }

    private func restorePersistedQueueIfAvailable() {
        let url = Self.persistedQueueFileURL
        guard let data = try? Data(contentsOf: url),
              let session = try? JSONDecoder().decode(PersistedQueueSession.self, from: data) else {
            return
        }
        let orderedIDs: [String]
        if let ids = session.trackIDs, !ids.isEmpty {
            orderedIDs = ids
        } else {
            orderedIDs = session.tracks.map(\.id)
        }
        guard !orderedIDs.isEmpty else { return }

        // Single fast batch DB map lookup instead of N per-track SQLite queries on launch
        var dbByID: [String: TrackRecord] = [:]
        for t in database.fetchAllTracks() {
            dbByID[t.id] = t
        }
        var fallbackByID: [String: TrackRecord] = [:]
        for t in session.tracks {
            fallbackByID[t.id] = t
        }

        let fm = FileManager.default
        var restored: [TrackRecord] = []
        restored.reserveCapacity(orderedIDs.count)
        for id in orderedIDs {
            guard let candidate = dbByID[id] ?? fallbackByID[id] else { continue }
            if candidate.originType == .local && !fm.fileExists(atPath: candidate.filePath) {
                continue
            }
            restored.append(candidate)
        }
        guard !restored.isEmpty else { return }

        let safeIdx: Int
        if let targetID = session.currentTrackID,
           let exactIdx = restored.firstIndex(where: { $0.id == targetID }) {
            safeIdx = exactIdx
        } else {
            safeIdx = max(0, min(session.queueIndex, restored.count - 1))
        }

        isRestoringPersistedQueue = true
        self.playQueue = restored
        self.queueIndex = safeIdx
        let rawTrack = restored[safeIdx]
        let hydratedActive = database.fetchTrack(id: rawTrack.id) ?? rawTrack
        self.currentTrack = hydratedActive
        loadArtworkForCurrentTrack(hydratedActive)
        loadLyrics(for: hydratedActive)
        isRestoringPersistedQueue = false
    }

    // MARK: - Playback Queue & Walkman Tape Coordination

    private func isHardwareSwapSkin(_ skin: SkinKind) -> Bool {
        skin == .cassetteDeck
            || skin.isCDPlayer
            || skin.isHandheld
    }

    public func playTrack(_ track: TrackRecord, inQueue queue: [TrackRecord]? = nil, triggerTapeSwap: Bool = false) {
        let previousAlbum = currentTrack?.album
        if let q = queue, !q.isEmpty {
            playQueue = q
            queueIndex = q.firstIndex(where: { $0.id == track.id }) ?? 0
        } else if let idx = playQueue.firstIndex(where: { $0.id == track.id }) {
            queueIndex = idx
        } else {
            playQueue = [track]
            queueIndex = 0
        }

        let albumChanged = (previousAlbum != nil && previousAlbum != track.album)
        if triggerTapeSwap || (albumChanged && isHardwareSwapSkin(activeSkin)) {
            let swapToken = UUID()
            hardwareSwapTrigger = swapToken
        }
        startPlayingCurrentTrack(track)
    }

    private var playAlbumRequestGeneration: UInt64 = 0

    /// Plays an entire album (used by Walkman / CD / Game Boy Rack & Album Wall); triggers hardware swap when active!
    /// Fetches album tracks off the main thread so rapid clicks never block UI responsiveness.
    public func playAlbum(_ album: AlbumSummary, shuffled: Bool = false, triggerTapeSwap: Bool = true) {
        playAlbumRequestGeneration &+= 1
        let gen = playAlbumRequestGeneration
        let db = self.database
        let albumName = album.album
        let albumArtist = album.albumArtist
        let isSwapSkin = isHardwareSwapSkin(activeSkin)

        Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = db.fetchTracks(album: albumName, albumArtist: albumArtist)
            let queue = shuffled ? fetched.shuffled() : fetched
            guard let first = queue.first else { return }
            await MainActor.run { [weak self] in
                guard let self, self.playAlbumRequestGeneration == gen else { return }
                self.playTrack(first, inQueue: queue, triggerTapeSwap: triggerTapeSwap && isSwapSkin)
            }
        }
    }

    public func playRemoteEntry(_ entry: RemoteEntry, source: RemoteSourceConfig, siblings: [RemoteEntry]) {
        let audioSiblings = siblings.filter { !$0.isDirectory && $0.isSupportedAudioFile }
        let queueRecords = audioSiblings.map { makeRemoteTrackRecord(entry: $0, source: source) }
        let target = makeRemoteTrackRecord(entry: entry, source: source)
        playTrack(target, inQueue: queueRecords.isEmpty ? [target] : queueRecords)
    }

    private func makeRemoteTrackRecord(entry: RemoteEntry, source: RemoteSourceConfig) -> TrackRecord {
        let baseTitle = entry.title ?? (entry.name as NSString).deletingPathExtension
        let ext = (entry.name as NSString).pathExtension.uppercased()
        return TrackRecord(
            id: entry.id,
            originType: .remote,
            sourceId: source.id,
            sourceLabel: "\(source.kind.rawValue) · \(source.name)",
            filePath: entry.path,
            folderPath: (entry.path as NSString).deletingLastPathComponent,
            title: baseTitle,
            artist: entry.artist ?? source.name,
            album: entry.album ?? (entry.path as NSString).deletingLastPathComponent,
            duration: entry.duration ?? 0,
            format: ext.isEmpty ? "AUDIO" : ext,
            fileSize: entry.size ?? 0,
            hasArtwork: entry.coverURL != nil,
            artworkKey: ArtworkCache.makeKey(for: entry.id),
            remoteExtraId: entry.extraId ?? entry.directStreamURL?.absoluteString,
            remoteDirectURL: entry.coverURL?.absoluteString
        )
    }

    private func startPlayingCurrentTrack(_ track: TrackRecord) {
        currentTrack = track
        latestPlaybackTime = 0
        latestPlaybackDuration = track.duration
        latestActiveLyricIndex = nil
        clock.currentTime = 0
        clock.duration = track.duration
        lyricOffsetSeconds = 0
        clock.activeLyricIndex = nil
        cachedNowPlayingArtworkData = nil

        let descriptor = makePlayableDescriptor(for: track)
        audioEngine.play(track: descriptor)
        prepareNextGaplessTrack()
        recordPlaybackIntoHistory(track)

        loadLyrics(for: track)
        loadArtworkForCurrentTrack(track)
        syncNowPlaying()
        if case .comments(let pid) = activeRightPanel {
            loadCommentsForCurrentTrack(pluginId: pid)
        }
    }

    private func makePlayableDescriptor(for track: TrackRecord) -> PlayableTrackDescriptor {
        if track.originType == .local {
            return PlayableTrackDescriptor(
                id: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                sourceOriginLabel: track.sourceLabel,
                localFilePath: track.filePath,
                filenameHint: (track.filePath as NSString).lastPathComponent,
                cueStartFrame: track.cueStartFrame,
                cueEndFrame: track.cueEndFrame,
                replayGainTrackDB: track.replayGainTrackDB,
                replayGainAlbumDB: track.replayGainAlbumDB,
                replayGainPeak: track.replayGainPeak
            )
        } else {
            let mgr = self.remoteManager
            let streamDirectURL: URL? = {
                if let extra = track.remoteExtraId,
                   (extra.hasPrefix("http://") || extra.hasPrefix("https://")) {
                    return URL(string: extra)
                }
                return nil
            }()
            let entry = RemoteEntry(
                id: track.id,
                name: (track.filePath as NSString).lastPathComponent,
                path: track.filePath,
                isDirectory: false,
                size: track.fileSize > 0 ? track.fileSize : nil,
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: track.duration,
                coverURL: track.remoteDirectURL.flatMap(URL.init(string:)),
                directStreamURL: streamDirectURL,
                extraId: track.remoteExtraId
            )
            return PlayableTrackDescriptor(
                id: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                sourceOriginLabel: track.sourceLabel,
                localFilePath: nil,
                remoteByteSourceFactory: {
                    guard let provider = mgr.provider(for: track.sourceId) else {
                        throw AudioSourceError.unreachableOffline("\(track.sourceLabel) 未配置或离线")
                    }
                    return try await provider.openByteSource(for: entry)
                },
                filenameHint: (track.filePath as NSString).lastPathComponent,
                cueStartFrame: track.cueStartFrame,
                cueEndFrame: track.cueEndFrame,
                replayGainTrackDB: track.replayGainTrackDB,
                replayGainAlbumDB: track.replayGainAlbumDB,
                replayGainPeak: track.replayGainPeak
            )
        }
    }

    private var gaplessRepeatPolicy: GaplessQueueHandoff.RepeatPolicy {
        switch repeatMode {
        case .off: return .off
        case .all: return .all
        case .one: return .one
        }
    }

    private func prepareNextGaplessTrack() {
        let nextID = gaplessHandoff.planNextTrackID(
            queueIDs: playQueue.map(\.id),
            currentIndex: queueIndex,
            currentTrackID: currentTrack?.id,
            repeatPolicy: gaplessRepeatPolicy,
            isShuffled: isShuffled
        )
        plannedNextTrackID = nextID
        let nextTrack: TrackRecord?
        if let nextID {
            nextTrack = playQueue.first(where: { $0.id == nextID }) ?? (currentTrack?.id == nextID ? currentTrack : nil)
        } else {
            nextTrack = nil
        }
        guard let next = nextTrack else {
            plannedNextTrackID = nil
            gaplessHandoff.plannedNextTrackID = nil
            audioEngine.setNextGaplessTrack(nil)
            return
        }
        plannedNextTrackID = next.id
        audioEngine.setNextGaplessTrack(makePlayableDescriptor(for: next))
    }

    private func advanceQueueIndexAfterGapless(playingTrackId: String? = nil) {
        guard !playQueue.isEmpty else {
            plannedNextTrackID = nil
            gaplessHandoff.plannedNextTrackID = nil
            return
        }
        let targetID = playingTrackId ?? plannedNextTrackID
        gaplessHandoff.plannedNextTrackID = plannedNextTrackID
        let resolvedIndex = gaplessHandoff.resolveAdvancedIndex(
            queueIDs: playQueue.map(\.id),
            currentIndex: queueIndex,
            repeatPolicy: gaplessRepeatPolicy,
            playingTrackId: targetID
        )
        plannedNextTrackID = nil
        guard let nextIdx = resolvedIndex, nextIdx >= 0, nextIdx < playQueue.count else { return }

        queueIndex = nextIdx
        let nowTrack = playQueue[queueIndex]
        currentTrack = nowTrack
        latestPlaybackTime = 0
        latestPlaybackDuration = nowTrack.duration
        latestActiveLyricIndex = nil
        clock.currentTime = 0
        clock.duration = nowTrack.duration
        lyricOffsetSeconds = 0
        clock.activeLyricIndex = nil
        cachedNowPlayingArtworkData = nil
        loadLyrics(for: nowTrack)
        loadArtworkForCurrentTrack(nowTrack)
        prepareNextGaplessTrack()
        recordPlaybackIntoHistory(nowTrack)
        syncNowPlaying()
        if case .comments(let pid) = activeRightPanel {
            loadCommentsForCurrentTrack(pluginId: pid)
        }
    }

    public func togglePlayPause() {
        if playbackState == .stopped {
            if let cur = currentTrack {
                playTrack(cur)
            } else if let first = tracks.first {
                playTrack(first, inQueue: tracks)
            } else if let first = allFilteredTracks.first {
                playTrack(first, inQueue: allFilteredTracks)
            }
        } else {
            audioEngine.togglePlayPause()
        }
    }

    public func playNextTrack(autoAdvance: Bool = false) {
        guard !playQueue.isEmpty else { return }
        if repeatMode == .one && autoAdvance, let cur = currentTrack {
            startPlayingCurrentTrack(cur)
            return
        }
        if isShuffled {
            if playQueue.count > 1 {
                var candidate = Int.random(in: 0..<playQueue.count)
                if candidate == queueIndex {
                    candidate = (candidate + 1) % playQueue.count
                }
                queueIndex = candidate
            } else {
                queueIndex = 0
            }
        } else {
            let nextIdx = queueIndex + 1
            if nextIdx < playQueue.count {
                queueIndex = nextIdx
            } else if repeatMode == .all || !autoAdvance {
                queueIndex = 0
            } else {
                plannedNextTrackID = nil
                gaplessHandoff.plannedNextTrackID = nil
                audioEngine.stop()
                return
            }
        }
        // Walkman Prev/Next triggers 240ms reel FF zip on the SAME cassette — never ejects!
        if activeSkin == .cassetteDeck && !autoAdvance {
            walkmanReelZipDirection = 1
            walkmanReelZipToken &+= 1
        }
        startPlayingCurrentTrack(playQueue[queueIndex])
    }

    public func playPreviousTrack() {
        guard !playQueue.isEmpty else { return }
        if max(latestPlaybackTime, clock.currentTime) > 4.0 {
            seek(to: 0)
            return
        }
        queueIndex = (queueIndex - 1 + playQueue.count) % playQueue.count
        if activeSkin == .cassetteDeck {
            walkmanReelZipDirection = -1
            walkmanReelZipToken &+= 1
        }
        startPlayingCurrentTrack(playQueue[queueIndex])
    }

    public func seek(to seconds: Double) {
        let effectiveDuration = max(latestPlaybackDuration, clock.duration)
        let clamped = max(0, min(effectiveDuration, seconds))
        latestPlaybackTime = clamped
        clock.currentTime = clamped
        audioEngine.seek(to: clamped)
        updateActiveLyricLine()
        syncNowPlaying()
    }

    public func setVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        lastLocalVolumeWrite = CFAbsoluteTimeGetCurrent()
        lastLocalVolumeValue = clamped
        volume = clamped
        if clamped > 0.01 {
            preMuteVolume = clamped
        }
        audioEngine.volume = clamped
        scheduleVolumeReconcileAfterLocalWrite()
    }

    public func syncVolumeFromSystem() {
        let hw = audioEngine.syncVolumeFromHardware()
        if hw > 0.01 {
            preMuteVolume = hw
        } else if let unmuted = audioEngine.unmutedHardwareVolume(), unmuted > 0.01 {
            preMuteVolume = unmuted
        }
        if abs(volume - hw) > 0.002 {
            volume = hw
        }
    }

    private func applyExternalHardwareVolume(_ hwVol: Float) {
        let clamped = max(0.0, min(1.0, hwVol))
        audioEngine.applySyncedHardwareVolume(clamped)
        if clamped > 0.01 {
            preMuteVolume = clamped
        } else if let unmuted = audioEngine.unmutedHardwareVolume(), unmuted > 0.01 {
            preMuteVolume = unmuted
        }
        if abs(volume - clamped) > 0.002 {
            volume = clamped
        }
    }

    private func scheduleVolumeReconcileAfterLocalWrite() {
        volumeReconcileTask?.cancel()
        volumeReconcileTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled, let self else { return }
            self.syncVolumeFromSystem()
        }
    }

    private func scheduleDeviceVolumeSettleSync() {
        deviceVolumeSettleTask?.cancel()
        deviceVolumeSettleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self else { return }
            self.syncVolumeFromSystem()
        }
    }

    public func stepVolume(_ delta: Float) {
        setVolume(volume + delta)
    }

    public func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    /// Unified 4-state playback mode cycle for handheld `SELECT` hardware key:
    /// 列表循环 -> 单曲循环 -> 随机播放 -> 顺序播放 -> 列表循环.
    public func cycleCombinedPlaybackMode() {
        if isShuffled {
            isShuffled = false
            repeatMode = .off
            showTemporaryBanner("播放模式：顺序播放")
        } else {
            switch repeatMode {
            case .off:
                repeatMode = .all
                showTemporaryBanner("播放模式：列表循环")
            case .all:
                repeatMode = .one
                showTemporaryBanner("播放模式：单曲循环")
            case .one:
                repeatMode = .all
                isShuffled = true
                showTemporaryBanner("播放模式：随机播放")
            }
        }
    }

    public var combinedPlaybackModeLabel: String {
        if isShuffled { return "随机播放" }
        switch repeatMode {
        case .off: return "顺序播放"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }

    public var combinedPlaybackModeShortBadge: String {
        if isShuffled { return "SHUF" }
        switch repeatMode {
        case .off: return "SEQ"
        case .all: return "REP·A"
        case .one: return "REP·1"
        }
    }

    public func toggleMute() {
        if volume > 0.001 {
            preMuteVolume = volume
            lastLocalVolumeWrite = CFAbsoluteTimeGetCurrent()
            lastLocalVolumeValue = 0.0
            if audioEngine.setHardwareMuted(true) {
                audioEngine.applySyncedHardwareVolume(0.0)
                volume = 0.0
                scheduleVolumeReconcileAfterLocalWrite()
            } else {
                setVolume(0.0)
            }
        } else {
            let storedHW = audioEngine.unmutedHardwareVolume()
            if let hw = storedHW, hw > 0.01, audioEngine.setHardwareMuted(false) {
                lastLocalVolumeWrite = CFAbsoluteTimeGetCurrent()
                lastLocalVolumeValue = hw
                preMuteVolume = hw
                audioEngine.applySyncedHardwareVolume(hw)
                volume = hw
                scheduleVolumeReconcileAfterLocalWrite()
            } else {
                let restored: Float = (preMuteVolume > 0.01) ? preMuteVolume : 0.25
                setVolume(restored)
            }
        }
    }

    /// Promote-on-Commit: guarantees any ad-hoc / temporary track IDs being favorited or added to a playlist
    /// are indexed as single tracks (`sourceId = "adhoc"`) in SQLite without polluting `watchedFolders`.
    public func ensureTracksPromotedForCommit(trackIDs: [String]) {
        for tid in trackIDs where !database.trackExists(id: tid) {
            if let t = playQueue.first(where: { $0.id == tid })
                ?? (currentTrack?.id == tid ? currentTrack : nil) {
                database.ensureTrackIndexedForCommit(t)
            }
        }
    }

    public func toggleFavorite(for track: TrackRecord) {
        // Promote-on-Commit: if this track came from an ad-hoc temporary queue, persist ONLY this single track
        // in SQLite so its Favorite never vanishes, while keeping permanent `watchedFolders` 100% clean.
        database.ensureTrackIndexedForCommit(track)
        let newFav = database.toggleFavorite(trackId: track.id)
        if currentTrack?.id == track.id {
            currentTrack?.isFavorite = newFav
        }
        for i in playQueue.indices where playQueue[i].id == track.id {
            playQueue[i].isFavorite = newFav
        }
        if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
            tracks[idx].isFavorite = newFav
        }
        if let idx = allFilteredTracks.firstIndex(where: { $0.id == track.id }) {
            allFilteredTracks[idx].isFavorite = newFav
        }
        for i in playHistory.indices where playHistory[i].track.id == track.id {
            var updatedTrack = playHistory[i].track
            updatedTrack.isFavorite = newFav
            playHistory[i] = PlayHistoryEntry(
                id: playHistory[i].id,
                track: updatedTrack,
                playedAt: playHistory[i].playedAt
            )
        }
        libraryDataRevision &+= 1
        libraryContentRevision &+= 1
        refreshLibraryState()
    }

    /// Sets favorite status for one or more tracks in a single SQLite transaction,
    /// respecting Promote-on-Commit for ad-hoc tracks and refreshing memory state once.
    public func setFavorite(_ isFavorite: Bool, for targetTracks: [TrackRecord]) {
        guard !targetTracks.isEmpty else { return }
        var seen: Set<String> = []
        var uniqueTracks: [TrackRecord] = []
        uniqueTracks.reserveCapacity(targetTracks.count)
        for track in targetTracks where seen.insert(track.id).inserted {
            uniqueTracks.append(track)
        }
        guard !uniqueTracks.isEmpty else { return }

        let ids = uniqueTracks.map(\.id)
        let idSet = Set(ids)
        database.ensureTracksIndexedForCommit(uniqueTracks)
        database.setFavorites(isFavorite, forTrackIds: ids)

        if let cur = currentTrack, idSet.contains(cur.id) {
            currentTrack?.isFavorite = isFavorite
        }
        for i in playQueue.indices where idSet.contains(playQueue[i].id) {
            playQueue[i].isFavorite = isFavorite
        }
        for i in tracks.indices where idSet.contains(tracks[i].id) {
            tracks[i].isFavorite = isFavorite
        }
        for i in allFilteredTracks.indices where idSet.contains(allFilteredTracks[i].id) {
            allFilteredTracks[i].isFavorite = isFavorite
        }
        for i in playHistory.indices where idSet.contains(playHistory[i].track.id) {
            var updatedTrack = playHistory[i].track
            updatedTrack.isFavorite = isFavorite
            playHistory[i] = PlayHistoryEntry(
                id: playHistory[i].id,
                track: updatedTrack,
                playedAt: playHistory[i].playedAt
            )
        }

        libraryDataRevision &+= 1
        libraryContentRevision &+= 1
        refreshLibraryState()

        if uniqueTracks.count > 1 {
            showTemporaryBanner(isFavorite ? "已将 \(uniqueTracks.count) 首加入红心收藏" : "已取消 \(uniqueTracks.count) 首红心收藏")
        }
    }

    /// Removes one or more tracks from a custom playlist ONLY (strictly non-destructive; never touches disk files).
    public func removeTracks(_ trackIDs: [String], fromPlaylist playlistID: String) {
        let uniqueIDs = Array(Set(trackIDs))
        guard !uniqueIDs.isEmpty else { return }
        database.removeTracks(uniqueIDs, fromPlaylist: playlistID)

        let removedSet = Set(uniqueIDs)
        if !selectedTrackIDs.isDisjoint(with: removedSet) {
            selectedTrackIDs.subtract(removedSet)
        }
        if let last = lastSelectedTrackID, removedSet.contains(last) {
            lastSelectedTrackID = nil
        }

        refreshLibraryState()
        showTemporaryBanner(uniqueIDs.count == 1 ? "已从歌单移出" : "已从歌单移出 \(uniqueIDs.count) 首")
    }

    /// Removes tracks from the currently viewed custom playlist if one is active (strictly non-destructive).
    public func removeTracksFromActiveCustomPlaylist(_ trackIDs: [String]) {
        guard case .playlist(let playlistID) = destination else { return }
        removeTracks(trackIDs, fromPlaylist: playlistID)
    }

    /// Promotes any ad-hoc tracks if needed and adds `trackIDs` to the specified custom playlist in one step.
    public func addTracks(_ trackIDs: [String], toPlaylist playlist: PlaylistRecord) {
        var seen: Set<String> = []
        let uniqueIDs = trackIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !uniqueIDs.isEmpty else { return }
        ensureTracksPromotedForCommit(trackIDs: uniqueIDs)
        database.addTracks(uniqueIDs, toPlaylist: playlist.id)
        refreshLibraryState()
        showTemporaryBanner("已将 \(uniqueIDs.count) 首加入「\(playlist.name)」")
    }

    public func setRating(for track: TrackRecord, rating: Int) {
        database.ensureTrackIndexedForCommit(track)
        database.setRating(trackId: track.id, rating: rating)
        if currentTrack?.id == track.id {
            currentTrack?.rating = rating
        }
        refreshLibraryState()
    }

    // MARK: - Media Keys & EarPods Multi-Click Inline Remote

    private func handleRemoteMediaAction(_ action: RemoteMediaAction) {
        switch action {
        case .togglePlayPause: togglePlayPause()
        case .play: if playbackState == .paused { audioEngine.resume() } else if playbackState == .stopped { togglePlayPause() }
        case .pause: audioEngine.pause()
        case .nextTrack: playNextTrack(autoAdvance: false)
        case .previousTrack: playPreviousTrack()
        case .seek(let t): seek(to: t)
        }
    }

    private func syncNowPlaying() {
        guard let track = currentTrack else {
            remoteController.clearNowPlaying()
            return
        }
        remoteController.updateNowPlaying(
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: max(latestPlaybackDuration, clock.duration),
            elapsed: latestPlaybackTime,
            isPlaying: playbackState == .playing,
            artworkData: cachedNowPlayingArtworkData
        )
    }

    // MARK: - Devices & DSP Controls

    public func refreshDevices() {
        outputDevices = audioEngine.deviceManager.listOutputDevices()
        // Keep `selectedDeviceUID == nil` meaning "跟随系统默认输出" (never overwrite with a hardcoded physical UID!)
        if let dev = audioEngine.resolveOutputDevice() {
            audioEngine.deviceManager.startMonitoring(activeDeviceID: dev.id)
            applyDeviceEQBindingIfNeeded(for: dev, showBanner: false)
        }
    }

    /// Selects a concrete output device UID, or `nil` / `""` to follow the macOS system default output seamlessly.
    public func selectOutputDevice(_ uid: String?) {
        let normalized = (uid?.isEmpty == true) ? nil : uid
        selectedDeviceUID = normalized
        if let normalized {
            UserDefaults.standard.set(normalized, forKey: "com.tapeamp.selectedDeviceUID")
        } else {
            UserDefaults.standard.removeObject(forKey: "com.tapeamp.selectedDeviceUID")
        }
        audioEngine.selectOutputDevice(uid: normalized)
        if let dev = audioEngine.resolveOutputDevice() {
            audioEngine.deviceManager.startMonitoring(activeDeviceID: dev.id)
            applyDeviceEQBindingIfNeeded(for: dev)
        }
        syncVolumeFromSystem()
        scheduleDeviceVolumeSettleSync()
    }

    private func persistDSPConfig() {
        if let data = try? JSONEncoder().encode(dspConfig) {
            UserDefaults.standard.set(data, forKey: "com.tapeamp.dspConfig")
        }
    }

    public func applyDSPConfig() {
        let clamped = DSPConfiguration.clampBalance(dspConfig.channelBalance)
        if dspConfig.channelBalance != clamped {
            dspConfig.channelBalance = clamped
        }
        if channelBalance != clamped {
            channelBalance = clamped
        }
        audioEngine.updateDSPConfig(dspConfig)
        persistDSPConfig()
    }

    public func setChannelBalance(_ value: Float) {
        let clamped = DSPConfiguration.clampBalance(value)
        if channelBalance != clamped {
            channelBalance = clamped
        }
        if dspConfig.channelBalance != clamped {
            dspConfig.channelBalance = clamped
        }
        audioEngine.updateDSPConfig(dspConfig)
        persistDSPConfig()
    }

    public var isStyleEQEnabled: Bool {
        !dspConfig.isPureDirectBypass && dspConfig.peqEnabled
    }

    public var isHeadphoneEQActive: Bool {
        !dspConfig.isPureDirectBypass
            && dspConfig.headphoneEQEnabled
            && dspConfig.headphoneProfile != nil
            && dspConfig.headphoneStrength > 0.001
    }

    public var isEQEnabled: Bool {
        isStyleEQEnabled || isHeadphoneEQActive
    }

    public func syncPureDirectBypassState() {
        let hasHeadphone = dspConfig.headphoneEQEnabled
            && dspConfig.headphoneProfile != nil
            && dspConfig.headphoneStrength > 0.001
        let needsDSP = dspConfig.peqEnabled
            || hasHeadphone
            || dspConfig.replayGainMode != .off
            || dspConfig.upsampleMode != .autoOnly
        dspConfig.isPureDirectBypass = !needsDSP
        applyDSPConfig()
    }

    public var matchedEQPreset: PEQPreset? {
        let all = PEQPreset.builtInPresets + eqRepository.customPresets + eqRepository.allCommunityStylePresets
        return all.first { preset in
            guard preset.bands.count == dspConfig.peqPreset.bands.count else { return false }
            return zip(preset.bands, dspConfig.peqPreset.bands).allSatisfy {
                abs($0.frequency - $1.frequency) < 0.5 && abs($0.gainDB - $1.gainDB) < 0.05
            }
        }
    }

    public var activeEQShortLabel: String {
        let styleShort = matchedEQPreset?.shortName ?? dspConfig.peqPreset.shortName
        if isHeadphoneEQActive, let hp = dspConfig.headphoneProfile {
            let hpShort = hp.model.count <= 10 ? hp.model : String(hp.model.prefix(10))
            if isStyleEQEnabled && dspConfig.peqPreset.id != "flat" {
                return "\(hpShort)+\(styleShort)"
            }
            return hpShort
        }
        return styleShort
    }

    public func setEQEnabled(_ enabled: Bool, showBanner: Bool = false) {
        dspConfig.peqEnabled = enabled
        syncPureDirectBypassState()
        if showBanner {
            showTemporaryBanner(enabled ? "声音均衡已开启 · \(activeEQShortLabel)" : "声音均衡已关闭")
        }
    }

    public func setHeadphoneEQEnabled(_ enabled: Bool) {
        dspConfig.headphoneEQEnabled = enabled
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func selectHeadphoneProfile(_ profile: HeadphoneEQProfile) {
        dspConfig.headphoneProfile = profile
        dspConfig.headphoneEQEnabled = true
        if dspConfig.headphoneStrength < 0.05 {
            dspConfig.headphoneStrength = 1.0
        }
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func clearHeadphoneProfile() {
        dspConfig.headphoneProfile = nil
        dspConfig.headphoneEQEnabled = false
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func setHeadphoneStrength(_ strength: Double) {
        dspConfig.headphoneStrength = DSPConfiguration.clampStrength(strength)
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func selectEQPreset(_ preset: PEQPreset) {
        dspConfig.peqPreset = preset
        dspConfig.peqEnabled = true
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func updateEQBandGain(index: Int, gainDB: Double, autoPreamp: Bool = true) {
        guard index >= 0 && index < dspConfig.peqPreset.bands.count else { return }
        var updatedBands = dspConfig.peqPreset.bands
        updatedBands[index].gainDB = gainDB
        let maxBoost = updatedBands.map(\.gainDB).max() ?? 0
        let computedPreamp = autoPreamp ? (maxBoost > 0 ? -min(maxBoost * 0.5, 6.0) : 0.0) : dspConfig.peqPreset.preampDB
        let matched = PEQPreset.builtInPresets.first { preset in
            preset.bands.count == updatedBands.count &&
                zip(preset.bands, updatedBands).allSatisfy { abs($0.gainDB - $1.gainDB) < 0.05 }
        }
        dspConfig.peqPreset = PEQPreset(
            id: matched?.id ?? "custom",
            name: matched?.name ?? "自定义均衡",
            preampDB: autoPreamp ? (matched?.preampDB ?? computedPreamp) : computedPreamp,
            bands: updatedBands,
            category: matched?.category ?? .custom,
            subtitle: matched?.subtitle ?? "手动微调参数"
        )
        dspConfig.peqEnabled = true
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func updateEQPreampDB(_ db: Double) {
        let clamped = max(-12.0, min(12.0, db))
        dspConfig.peqPreset = PEQPreset(
            id: dspConfig.peqPreset.id,
            name: dspConfig.peqPreset.name,
            preampDB: clamped,
            bands: dspConfig.peqPreset.bands,
            category: dspConfig.peqPreset.category,
            subtitle: dspConfig.peqPreset.subtitle,
            source: dspConfig.peqPreset.source
        )
        dspConfig.peqEnabled = true
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func resetEQToFlat() {
        dspConfig.peqPreset = .flat
        syncPureDirectBypassState()
        autoUpdateBoundDeviceIfNeeded()
    }

    public func saveCurrentStyleAsCustomPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = PEQPreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: trimmed,
            preampDB: dspConfig.peqPreset.preampDB,
            bands: dspConfig.peqPreset.bands,
            category: .custom,
            subtitle: "自建 \(dspConfig.peqPreset.bands.count) 段均衡",
            source: "本地自建"
        )
        eqRepository.saveCustomPreset(preset)
        dspConfig.peqPreset = preset
        dspConfig.peqEnabled = true
        syncPureDirectBypassState()
        showTemporaryBanner("已保存预设「\(trimmed)」")
    }

    public func activeOutputDevice() -> AudioOutputDevice? {
        if let uid = selectedDeviceUID, let hit = outputDevices.first(where: { $0.uid == uid }) {
            return hit
        }
        return audioEngine.resolveOutputDevice()
    }

    public var isCurrentDeviceEQBound: Bool {
        guard let dev = activeOutputDevice() else { return false }
        return eqRepository.binding(forDeviceUID: dev.uid) != nil
    }

    public func bindCurrentEQToActiveDevice() {
        guard let dev = activeOutputDevice() else { return }
        let binding = DeviceEQBinding(
            deviceUID: dev.uid,
            deviceName: dev.name,
            headphoneEQEnabled: dspConfig.headphoneEQEnabled,
            headphoneProfile: dspConfig.headphoneProfile,
            headphoneStrength: dspConfig.headphoneStrength,
            peqEnabled: dspConfig.peqEnabled,
            peqPreset: dspConfig.peqPreset
        )
        eqRepository.saveDeviceBinding(binding)
        lastAutoSwitchedDeviceUID = dev.uid
        showTemporaryBanner("已为「\(dev.name)」记住当前均衡配置")
    }

    public func unbindCurrentDeviceEQ() {
        guard let dev = activeOutputDevice() else { return }
        eqRepository.removeDeviceBinding(forDeviceUID: dev.uid)
        showTemporaryBanner("已取消「\(dev.name)」的自动均衡记忆")
    }

    private func autoUpdateBoundDeviceIfNeeded() {
        guard let dev = activeOutputDevice(), eqRepository.binding(forDeviceUID: dev.uid) != nil else { return }
        let binding = DeviceEQBinding(
            deviceUID: dev.uid,
            deviceName: dev.name,
            headphoneEQEnabled: dspConfig.headphoneEQEnabled,
            headphoneProfile: dspConfig.headphoneProfile,
            headphoneStrength: dspConfig.headphoneStrength,
            peqEnabled: dspConfig.peqEnabled,
            peqPreset: dspConfig.peqPreset
        )
        eqRepository.saveDeviceBinding(binding)
    }

    private func applyDeviceEQBindingIfNeeded(for device: AudioOutputDevice, showBanner: Bool = true) {
        guard autoSwitchEQByDevice else { return }
        guard lastAutoSwitchedDeviceUID != device.uid else { return }
        lastAutoSwitchedDeviceUID = device.uid
        guard let binding = eqRepository.binding(forDeviceUID: device.uid) else { return }
        dspConfig.headphoneEQEnabled = binding.headphoneEQEnabled
        dspConfig.headphoneProfile = binding.headphoneProfile
        dspConfig.headphoneStrength = binding.headphoneStrength
        dspConfig.peqEnabled = binding.peqEnabled
        dspConfig.peqPreset = binding.peqPreset
        syncPureDirectBypassState()
        if showBanner {
            showTemporaryBanner("已自动切换「\(device.name)」均衡配置")
        }
    }

    public struct EQShareSnapshot: Sendable {
        public let name: String
        public let brand: String?
        public let preampDB: Double
        public let bands: [PEQBand]
        public let shareCode: String
        public let summary: String
    }

    /// Builds an exportable snapshot of the active EQ (headphone, style, or combined dual-layer).
    public func buildCurrentEQShareSnapshot() -> EQShareSnapshot? {
        let (name, brand, preamp, bands) = currentExportableEQSnapshot()
        let code = EQPresetCodec.encodeShareCode(name: name, preampDB: preamp, bands: bands, brand: brand)
        guard !code.isEmpty else { return nil }
        let summary = "\(bands.count) 段 PEQ · Preamp \(String(format: "%.1f dB", preamp))"
        return EQShareSnapshot(name: name, brand: brand, preampDB: preamp, bands: bands, shareCode: code, summary: summary)
    }

    /// Copies a rendered EQ QR card CGImage onto the macOS clipboard (PNG + TIFF for universal WeChat/Notes/Preview paste).
    public func copyEQQRImageToClipboard(_ cgImage: CGImage) {
        guard let pngData = EQQRCodeCodec.pngData(from: cgImage) else { return }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pngData, forType: .png)
        if let tiff = nsImage.tiffRepresentation {
            pb.setData(tiff, forType: .tiff)
        }
        showTemporaryBanner("已复制 EQ 二维码图片")
    }

    /// Saves a rendered EQ QR card CGImage as PNG via native NSSavePanel.
    public func saveEQQRImageAsPNG(_ cgImage: CGImage, suggestedName: String) {
        guard let pngData = EQQRCodeCodec.pngData(from: cgImage) else { return }
        let panel = NSSavePanel()
        panel.title = "导出 EQ 二维码图片"
        panel.allowedContentTypes = [.png]
        let safeFile = suggestedName.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeFile.isEmpty ? "TapeAmp_EQ" : safeFile) QR.png"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try pngData.write(to: url, options: .atomic)
                showTemporaryBanner("已导出二维码至 \(url.lastPathComponent)")
            } catch {
                showTemporaryBanner("导出二维码失败：\(error.localizedDescription)")
            }
        }
    }

    /// Exports active EQ (composite or active layer) as a single-line TapeAmp share code onto the clipboard.
    public func copyCurrentEQShareCode() {
        let (name, brand, preamp, bands) = currentExportableEQSnapshot()
        let code = EQPresetCodec.encodeShareCode(name: name, preampDB: preamp, bands: bands, brand: brand)
        guard !code.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        showTemporaryBanner("已复制 TapeAmp 分享码")
    }

    /// Exports active EQ as standard AutoEQ / Equalizer APO `.txt` via native save panel.
    public func exportCurrentEQAsAutoEQFile() {
        let (name, _, preamp, bands) = currentExportableEQSnapshot()
        let text = EQPresetCodec.exportEqualizerAPOText(name: name, preampDB: preamp, bands: bands)
        let panel = NSSavePanel()
        panel.title = "导出 AutoEQ / Equalizer APO 参数文件"
        panel.allowedContentTypes = [.plainText]
        let safeFile = name.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeFile.isEmpty ? "TapeAmp_EQ" : safeFile) ParametricEQ.txt"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                showTemporaryBanner("已导出至 \(url.lastPathComponent)")
            } catch {
                showTemporaryBanner("导出失败：\(error.localizedDescription)")
            }
        }
    }

    private func currentExportableEQSnapshot() -> (name: String, brand: String?, preamp: Double, bands: [PEQBand]) {
        if isHeadphoneEQActive && !isStyleEQEnabled, let hp = dspConfig.headphoneProfile {
            return (hp.displayName, hp.brand, hp.scaledPreampDB(strength: dspConfig.headphoneStrength), hp.scaledBands(strength: dspConfig.headphoneStrength))
        }
        if isHeadphoneEQActive && isStyleEQEnabled, let hp = dspConfig.headphoneProfile {
            let combined = hp.scaledBands(strength: dspConfig.headphoneStrength) + dspConfig.peqPreset.bands
            let preamp = hp.scaledPreampDB(strength: dspConfig.headphoneStrength) + dspConfig.peqPreset.preampDB
            return ("\(hp.displayName) + \(dspConfig.peqPreset.name)", hp.brand, preamp, combined)
        }
        return (dspConfig.peqPreset.name, nil, dspConfig.peqPreset.preampDB, dspConfig.peqPreset.bands)
    }

    public func togglePureDirectBypass() {
        if isEQEnabled {
            dspConfig.peqEnabled = false
            dspConfig.headphoneEQEnabled = false
            syncPureDirectBypassState()
            showTemporaryBanner("均衡器已关闭")
        } else {
            dspConfig.peqEnabled = true
            syncPureDirectBypassState()
            showTemporaryBanner("声音均衡已开启 · \(activeEQShortLabel)")
        }
    }

    public func applyMemoryPreloadSetting() {
        audioEngine.fullMemoryPreloadEnabled = fullMemoryPreload
    }

    public func applyStreamCacheLimit() {
        let bytes = Int64(streamCacheLimitGB * 1024 * 1024 * 1024)
        streamCache.setMaxDiskBytes(bytes)
    }

    // MARK: - Artwork & Lyrics

    /// Non-blocking helper returning a local VFS path for local tracks OR already-mounted SMB/NFS tracks.
    public func resolvedLocalAudioPath(for track: TrackRecord) -> String? {
        if track.originType == .local {
            return track.filePath
        }
        guard let mounted = remoteManager.provider(for: track.sourceId) as? MountedFileResolvingProvider else {
            return nil
        }
        return mounted.resolvedLocalFilePath(forRemotePath: track.filePath)
    }

    private func loadArtworkForCurrentTrack(_ track: TrackRecord) {
        let trackID = track.id
        let remoteMgr = self.remoteManager
        Task {
            var localPath: String? = track.originType == .local ? track.filePath : nil
            if localPath == nil,
               track.originType == .remote,
               let mounted = remoteMgr.provider(for: track.sourceId) as? MountedFileResolvingProvider {
                localPath = mounted.resolvedLocalFilePath(forRemotePath: track.filePath)
                if localPath == nil {
                    localPath = try? await mounted.resolveMountedLocalFilePath(forRemotePath: track.filePath)
                }
            }
            let remoteURL = track.remoteDirectURL.flatMap(URL.init(string:))
            var img = await artworkCache.loadImage(
                key: track.artworkKey,
                localAudioPath: localPath,
                remoteCoverURL: track.originType == .remote ? remoteURL : nil,
                bucket: .player
            )
            if img == nil {
                img = await artworkCache.loadImage(
                    key: track.artworkKey,
                    localAudioPath: localPath,
                    remoteCoverURL: track.originType == .remote ? remoteURL : nil,
                    bucket: .wall
                )
            }
            guard self.currentTrack?.id == trackID else { return }
            self.currentArtworkImage = img
            // Encode Now Playing artwork ONCE off main thread (never every 0.8s on main thread!)
            if let cgImg = img?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let encoded = await Task.detached(priority: .utility) { () -> Data? in
                    let rep = NSBitmapImageRep(cgImage: cgImg)
                    return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78])
                }.value
                if self.currentTrack?.id == trackID {
                    self.cachedNowPlayingArtworkData = encoded
                    self.syncNowPlaying()
                }
            } else {
                self.cachedNowPlayingArtworkData = nil
                self.syncNowPlaying()
            }
            let pal = await artworkCache.loadPalette(
                key: track.artworkKey,
                localAudioPath: localPath
            )
            guard self.currentTrack?.id == trackID else { return }
            guard self.currentDominantPalette != pal else { return }
            let primaryCol = Color(red: pal.primaryR, green: pal.primaryG, blue: pal.primaryB)
            let accentCol = Color(red: pal.accentR, green: pal.accentG, blue: pal.accentB)
            let shouldAnimatePalette = self.shouldAnimateVisuals
                && self.isAppActive
                && (self.activeSkin == .ambientGlow || self.showImmersiveView)
            if shouldAnimatePalette {
                withAnimation(.easeInOut(duration: 0.55)) {
                    self.currentDominantPalette = pal
                    self.ambientPrimaryColor = primaryCol
                    self.ambientAccentColor = accentCol
                }
            } else {
                self.currentDominantPalette = pal
                self.ambientPrimaryColor = primaryCol
                self.ambientAccentColor = accentCol
            }
        }
    }

    private func loadLyrics(for track: TrackRecord) {
        if !track.embeddedLyrics.isEmpty {
            rawCurrentLyricsText = track.embeddedLyrics
            rebuildDisplayedLyrics()
            return
        }
        // Lightweight list rows omit embedded_lyrics; fetch full lyrics asynchronously ONLY for the 1 playing song!
        rawCurrentLyricsText = ""
        parsedLyrics = .empty
        clock.activeLyricIndex = nil
        let trackID = track.id
        let isLocal = track.originType == .local
        let filePath = track.filePath
        let sourceId = track.sourceId
        let db = self.database
        let remoteMgr = self.remoteManager

        Task.detached(priority: .userInitiated) { [weak self] in
            var raw = db.fetchTrack(id: trackID)?.embeddedLyrics ?? ""
            if raw.isEmpty || !LyricsEngine.parse(raw).isSynced {
                let sidecar: String?
                if isLocal {
                    sidecar = LyricsEngine.loadSidecarLyrics(forAudioFilePath: filePath)
                } else if let mounted = remoteMgr.provider(for: sourceId) as? MountedFileResolvingProvider {
                    var localMounted = mounted.resolvedLocalFilePath(forRemotePath: filePath)
                    if localMounted == nil {
                        localMounted = try? await mounted.resolveMountedLocalFilePath(forRemotePath: filePath)
                    }
                    sidecar = localMounted.flatMap { LyricsEngine.loadSidecarLyrics(forAudioFilePath: $0) }
                } else {
                    sidecar = nil
                }
                raw = LyricsEngine.preferredLyrics(embedded: raw, sidecar: sidecar)
            }
            let finalRaw = raw
            await MainActor.run { [weak self] in
                guard let self, self.currentTrack?.id == trackID else { return }
                self.rawCurrentLyricsText = finalRaw
                self.rebuildDisplayedLyrics()
            }
        }
    }

    private func rebuildDisplayedLyrics() {
        parsedLyrics = LyricsEngine.parse(rawCurrentLyricsText).convertingChinese(to: chineseScriptMode)
        updateActiveLyricLine()
    }

    private func updateActiveLyricLine() {
        let wantsVisibleLyrics = shouldAnimateVisuals || showDesktopLyrics || showMenuBarLyrics
        guard wantsVisibleLyrics else { return }
        let idx = parsedLyrics.activeLineIndex(at: latestPlaybackTime, offsetSeconds: lyricOffsetSeconds)
        if idx != latestActiveLyricIndex {
            latestActiveLyricIndex = idx
            if shouldAnimateVisuals {
                clock.activeLyricIndex = idx
            } else if clock.lyric.activeLyricIndex != idx {
                // Keep floating desktop/menubar lyrics synced at ~0.2 Hz without waking occluded main-window clock observers!
                clock.lyric.activeLyricIndex = idx
            }
            if showMenuBarLyrics {
                onUpdateMenuBarLyric?(currentLyricLineText)
            }
        }
    }

    public var currentLyricLineText: String? {
        guard let idx = clock.lyric.activeLyricIndex, idx < parsedLyrics.lines.count else { return nil }
        return parsedLyrics.lines[idx].text
    }

    public var currentLyricTranslationText: String? {
        guard let idx = clock.lyric.activeLyricIndex, idx < parsedLyrics.lines.count else { return nil }
        return parsedLyrics.lines[idx].translation
    }

    public func fetchOnlineLyricsForCurrentTrack(writeToFile: Bool) async {
        guard var track = currentTrack else { return }
        showTemporaryBanner("正在在线检索《\(track.title)》歌词与封面...")
        let cands = await batchTagEngine.searchOnline(for: track)
        guard let best = cands.first(where: { $0.bestLyrics != nil }) ?? cands.first else {
            showTemporaryBanner("未找到在线歌词匹配")
            return
        }
        if let lyr = best.bestLyrics {
            rawCurrentLyricsText = lyr
            rebuildDisplayedLyrics()
            track.embeddedLyrics = lyr
            var prop = BatchTagProposal(track: track)
            prop.proposedLyrics = lyr
            prop.proposedCoverURL = best.coverURL
            let res = await batchTagEngine.commitProposals([prop], writeToAudioFiles: writeToFile)
            if res.succeeded > 0 {
                currentTrack = database.fetchTrack(id: track.id) ?? track
                showTemporaryBanner(writeToFile ? "已保存歌词与封面" : "已保存歌词至曲库")
            }
        }
    }

    // MARK: - Right Slide-Over Panel (Queue / Comments) & Plugins

    public var primaryCommentsPlugin: InstalledPlugin? {
        installedPlugins.first { $0.isEnabled && $0.manifest.extensionPoints.contains(.inspectorTab) }
    }

    public func toggleQueuePanel() {
        if activeRightPanel == .queue {
            activeRightPanel = nil
        } else {
            activeRightPanel = .queue
            pluginHost.unloadIdleContexts(olderThan: 10)
        }
    }

    public func toggleCommentsPanel(pluginId: String? = nil) {
        guard let pid = pluginId ?? primaryCommentsPlugin?.id else { return }
        if activeRightPanel == .comments(pid) {
            activeRightPanel = nil
            pluginHost.unloadIdleContexts(olderThan: 10)
        } else {
            activeRightPanel = .comments(pid)
            loadCommentsForCurrentTrack(pluginId: pid)
        }
    }

    public func closeRightPanel() {
        activeRightPanel = nil
        pluginHost.unloadIdleContexts(olderThan: 10)
    }

    public func refreshPlugins() {
        installedPlugins = pluginHost.listPlugins()
        batchTagEngine.registerPluginScrapers(pluginHost.makeMetadataScrapers())
        if case .comments(let pid) = activeRightPanel,
           !installedPlugins.contains(where: { $0.id == pid && $0.isEnabled }) {
            activeRightPanel = nil
            commentFeed = .empty
        }
    }

    public func setPluginEnabled(_ id: String, enabled: Bool) {
        pluginHost.setPluginEnabled(id, enabled: enabled)
        refreshPlugins()
    }

    public func loadCommentsForCurrentTrack(pluginId: String = "netease-comments", overrideSongId: String? = nil, page: Int = 1) {
        guard let track = currentTrack else {
            commentFeed = .empty
            return
        }
        isLoadingComments = true
        commentError = nil
        Task {
            do {
                let feed = try await pluginHost.fetchComments(
                    pluginId: pluginId,
                    trackId: track.id,
                    title: track.title,
                    artist: track.artist,
                    album: track.album,
                    duration: track.duration,
                    overrideSongId: overrideSongId,
                    page: page
                )
                self.commentFeed = feed
            } catch {
                self.commentError = error.localizedDescription
            }
            self.isLoadingComments = false
        }
    }

    // MARK: - Remote Sources & Reachability

    public func refreshRemoteSources() {
        remoteSources = remoteManager.allConfigs()
        syncFilterOnlineSources()
    }

    public func toggleRemoteSourceInLibrary(_ source: RemoteSourceConfig) {
        var updated = source
        updated.includeInUnifiedLibrary.toggle()
        remoteManager.upsert(updated, secret: nil)
        refreshRemoteSources()
        refreshLibraryState()
        showTemporaryBanner(updated.includeInUnifiedLibrary ? "已将「\(updated.name)」并入统一曲库" : "「\(updated.name)」已设为仅目录浏览")
    }

    public func removeRemoteSource(_ source: RemoteSourceConfig) {
        remoteManager.remove(id: source.id)
        database.deleteTracks(forSourceId: source.id)
        librarySession.clearRemoteBrowseState(forSourceId: source.id)
        if destination == .remoteSource(source.id) {
            destination = .allTracks
        }
        refreshRemoteSources()
        refreshLibraryState()
        showTemporaryBanner("已移除远端音源「\(source.name)」")
    }

    public func probeAllRemoteSources() async {
        let cfgs = remoteManager.allConfigs()
        guard !cfgs.isEmpty else { return }
        let res = await reachabilityMonitor.probeAll(cfgs)
        sourceReachability = res
        refreshLibraryState()
    }

    public func isTrackPrefixCached(_ track: TrackRecord) -> Bool {
        guard track.originType == .remote else { return true }
        return streamCache.hasCachedPrefix(sourceId: track.id, minChunks: 1)
    }

    public func clearPlayQueueWithUndo() {
        guard !playQueue.isEmpty else { return }
        lastClearedPlayQueue = playQueue
        lastClearedQueueIndex = queueIndex
        playQueue = []
        queueIndex = -1
        showTemporaryBanner("已清空播放队列（可在空列表撤销恢复）")
    }

    public func restoreLastClearedPlayQueue() {
        guard !lastClearedPlayQueue.isEmpty else { return }
        playQueue = lastClearedPlayQueue
        queueIndex = min(lastClearedQueueIndex, max(-1, playQueue.count - 1))
        lastClearedPlayQueue = []
        lastClearedQueueIndex = -1
        showTemporaryBanner("已恢复播放队列（\(playQueue.count) 首）")
    }

    public func showTemporaryBanner(_ msg: String) {
        statusBanner = msg
        lastBannerTask?.cancel()
        lastBannerTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled {
                self.statusBanner = nil
            }
        }
    }
}
