import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// SkinEngine Core: DeckCommandBus
// Single-source-of-truth @MainActor command facade wrapping `TapeAmpStore`.
// All skins dispatch user actions and read derived deck/companion/volume state
// through this bus instead of mutating raw `TapeAmpStore` flags directly.
// ============================================================================

@MainActor
public struct DeckCommandBus {
    public let store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    // MARK: - Derived Playback & Mode State

    public var isPlaying: Bool {
        store.playbackState == .playing
    }

    public var playbackState: PlaybackState {
        store.playbackState
    }

    public var currentTrack: TrackRecord? {
        store.currentTrack
    }

    public var isCurrentTrackFavorite: Bool {
        store.currentTrack?.isFavorite == true
    }

    public var repeatMode: RepeatMode {
        store.repeatMode
    }

    public var isShuffled: Bool {
        store.isShuffled
    }

    public var isEQEnabled: Bool {
        store.isEQEnabled
    }

    public var showDesktopLyrics: Bool {
        store.showDesktopLyrics
    }

    public var isMiniPlayerVisible: Bool {
        store.isMiniPlayerVisible
    }

    public var activeSkin: SkinKind {
        store.activeSkin
    }

    public var hardwareSubTab: HardwareSubTab {
        store.hardwareSubTab
    }

    public var supportsAppearanceMode: Bool {
        store.activeSkin.supportsAppearanceMode
    }

    // MARK: - Playback Commands

    public func playPause() {
        store.togglePlayPause()
    }

    public func previousTrack() {
        store.playPreviousTrack()
    }

    public func nextTrack() {
        store.playNextTrack(autoAdvance: false)
    }

    public func seek(to seconds: Double) {
        store.seek(to: seconds)
    }

    public func playTrack(_ track: TrackRecord, inQueue queue: [TrackRecord]? = nil, triggerSwap: Bool = false) {
        store.playTrack(track, inQueue: queue, triggerTapeSwap: triggerSwap)
    }

    public func playAlbum(_ album: AlbumSummary, shuffled: Bool = false, triggerSwap: Bool = true) {
        if !shuffled {
            store.playAlbum(album, triggerTapeSwap: triggerSwap)
            return
        }
        let albumTracks = store.database.fetchTracks(album: album.album, albumArtist: album.albumArtist)
        let queue = albumTracks.shuffled()
        guard let first = queue.first else { return }
        let isSwapSkin = SkinRegistry.shared.descriptor(for: store.activeSkin).supportsPhysicalMediaSwap
        store.playTrack(first, inQueue: queue, triggerTapeSwap: triggerSwap && isSwapSkin)
    }

    // MARK: - Modes & Toggles

    public func toggleFavorite() {
        guard let current = store.currentTrack else { return }
        store.toggleFavorite(for: current)
    }

    public func toggleFavorite(for track: TrackRecord) {
        store.toggleFavorite(for: track)
    }

    public func cycleRepeatMode() {
        store.cycleRepeatMode()
    }

    public func toggleShuffle() {
        store.isShuffled.toggle()
    }

    public func cycleCombinedPlaybackMode() {
        store.cycleCombinedPlaybackMode()
    }

    public func openEQ() {
        store.showAudioSettingsSheet = true
    }

    public func toggleDesktopLyrics() {
        store.showDesktopLyrics.toggle()
    }

    public func toggleMiniPlayer() {
        DispatchQueue.main.async {
            store.onToggleMiniPlayer?()
        }
    }

    public func openImmersiveLyrics() {
        if store.activeSkin.isModernDeck {
            withAnimation(.easeInOut(duration: 0.24)) {
                store.showImmersiveView = true
            }
        } else if store.activeSkin.isSingleWindowHardware {
            showCompanion()
            selectHardwareSubTab(.lyrics)
        }
    }

    public func openSkinSwitcher() {
        store.showFilterPopover = false
        if store.activeSkin.isSingleWindowHardware {
            if store.isHardwarePeripheralHidden {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.isHardwarePeripheralHidden = false
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    store.librarySkinPopoverToggleToken &+= 1
                }
            } else {
                store.librarySkinPopoverToggleToken &+= 1
            }
        } else if store.activeSkin.isModernDeck {
            store.librarySkinPopoverToggleToken &+= 1
        } else {
            store.showSkinPopover.toggle()
        }
    }

    // MARK: - Hardware Companion & Library (Single Source of Truth)

    /// True when the Library view is visibly presented for the active skin.
    /// For hardware skins, requires BOTH companion visible AND library bay expanded.
    public var isLibraryVisible: Bool {
        if store.activeSkin.isSingleWindowHardware {
            return !store.isHardwarePeripheralHidden && store.isHardwareLibraryExpanded
        }
        if store.activeSkin == .winampClassic {
            return store.isLibraryWindowVisible
        }
        return true
    }

    public func toggleLibrary() {
        if store.activeSkin.isSingleWindowHardware {
            withAnimation(.easeInOut(duration: 0.22)) {
                if store.isHardwarePeripheralHidden {
                    store.isHardwarePeripheralHidden = false
                    store.isHardwareLibraryExpanded = true
                } else {
                    store.isHardwareLibraryExpanded.toggle()
                }
            }
        } else {
            store.onToggleLibraryWindow?()
        }
    }

    public func openLibrary() {
        if store.activeSkin.isSingleWindowHardware {
            withAnimation(.easeInOut(duration: 0.22)) {
                if store.isHardwarePeripheralHidden {
                    store.isHardwarePeripheralHidden = false
                }
                if !store.isHardwareLibraryExpanded {
                    store.isHardwareLibraryExpanded = true
                }
            }
        } else {
            store.onOpenLibraryWindow?()
        }
    }

    public func closeLibrary() {
        if store.activeSkin.isSingleWindowHardware {
            if store.isHardwareLibraryExpanded {
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.isHardwareLibraryExpanded = false
                }
            }
        } else if store.activeSkin == .winampClassic && store.isLibraryWindowVisible {
            store.onToggleLibraryWindow?()
        }
    }

    public var isCompanionHidden: Bool {
        store.isHardwarePeripheralHidden
    }

    public func toggleCompanion() {
        withAnimation(.easeInOut(duration: 0.2)) {
            store.isHardwarePeripheralHidden.toggle()
        }
    }

    public func showCompanion() {
        guard store.isHardwarePeripheralHidden else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            store.isHardwarePeripheralHidden = false
        }
    }

    public func selectHardwareSubTab(_ tab: HardwareSubTab, revealCompanion: Bool = true) {
        if revealCompanion && store.isHardwarePeripheralHidden {
            withAnimation(.easeInOut(duration: 0.2)) {
                store.isHardwarePeripheralHidden = false
            }
        }
        store.hardwareSubTab = tab
        if tab == .comments, let pid = store.primaryCommentsPlugin?.id {
            store.loadCommentsForCurrentTrack(pluginId: pid)
        }
    }

    // MARK: - Volume (1:1 CoreAudio Parity)

    public var volume: Float {
        store.volume
    }

    public var isMuted: Bool {
        store.volume <= 0.001
    }

    /// Writes volume with 1:1 CoreAudio HAL parity via `TapeAmpStore.setVolume`.
    /// Passing `commit: true` ensures final hardware settle reconciliation after drag release.
    public func setVolume(_ value: Float, commit: Bool = true) {
        let clamped = max(0, min(1, value))
        if commit || abs(store.volume - clamped) > 0.0005 {
            store.setVolume(clamped)
        }
    }

    public func adjustVolume(delta: Float) {
        store.stepVolume(delta)
    }

    public func toggleMute() {
        store.toggleMute()
    }

    // MARK: - Appearance & Window Chrome

    /// Toggles Day/Night appearance on Day/Night-capable skins (e.g., Liquid Glass, Walkman).
    public func toggleAppearanceMode(systemScheme: ColorScheme? = nil) {
        guard store.activeSkin.supportsAppearanceMode else { return }
        let resolvedSystem: ColorScheme
        if let systemScheme {
            resolvedSystem = systemScheme
        } else {
            let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            resolvedSystem = (match == .darkAqua) ? .dark : .light
        }

        switch store.activeSkin {
        case .cassetteDeck:
            let nextMode: LibraryAppearanceMode = store.walkmanColorway.isDay ? .dark : .light
            store.setAppearanceMode(nextMode, systemScheme: resolvedSystem)
        case .ipodClassic:
            let nextMode: LibraryAppearanceMode = store.ipodClassicFinish.isDay ? .dark : .light
            store.setAppearanceMode(nextMode, systemScheme: resolvedSystem)
        case .liquidGlass:
            let currentlyDark = store.resolvedColorScheme(systemScheme: resolvedSystem) == .dark
            let nextMode: LibraryAppearanceMode = currentlyDark ? .light : .dark
            store.setAppearanceMode(nextMode, systemScheme: resolvedSystem)
        default:
            break
        }
    }

    public func setAppearanceMode(_ mode: LibraryAppearanceMode, systemScheme: ColorScheme) {
        store.setAppearanceMode(mode, systemScheme: systemScheme)
    }

    public func minimizeMainWindow() {
        DispatchQueue.main.async {
            store.onMinimizeMainWindow?()
        }
    }

    public func closeMainWindow() {
        DispatchQueue.main.async {
            store.onCloseMainWindow?()
        }
    }
}

public extension TapeAmpStore {
    var commandBus: DeckCommandBus {
        DeckCommandBus(store: self)
    }
}
