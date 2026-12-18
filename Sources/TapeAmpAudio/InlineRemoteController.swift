import Foundation
import MediaPlayer
import AppKit

public enum RemoteMediaAction: Equatable, Sendable {
    case togglePlayPause
    case play
    case pause
    case nextTrack
    case previousTrack
    case seek(TimeInterval)
}

/// Pure, deterministic EarPods / wired headset multi-click gesture state machine:
/// - Single click  -> Play / Pause
/// - Double click  -> Next Track
/// - Triple click  -> Previous Track
/// Automatically deduplicates against OS-translated native next/previous commands so AirPods/F7-F9 never double-trigger.
public final class MultiClickGestureRecognizer: @unchecked Sendable {
    public var clickWindowSeconds: TimeInterval
    public var isMultiClickEnabled: Bool

    private let lock = NSLock()
    private var clickCount: Int = 0
    private var pendingWorkItem: DispatchWorkItem?
    private let queue: DispatchQueue
    private let onAction: @Sendable (RemoteMediaAction) -> Void

    public init(
        clickWindowSeconds: TimeInterval = 0.35,
        isMultiClickEnabled: Bool = true,
        queue: DispatchQueue = .main,
        onAction: @escaping @Sendable (RemoteMediaAction) -> Void
    ) {
        self.clickWindowSeconds = max(0.18, min(0.65, clickWindowSeconds))
        self.isMultiClickEnabled = isMultiClickEnabled
        self.queue = queue
        self.onAction = onAction
    }

    /// Feed a single-button Play/Pause pulse (e.g. EarPods center button or Play key).
    public func handlePlayPausePulse() {
        lock.lock()
        let enabled = isMultiClickEnabled
        let window = clickWindowSeconds
        if !enabled {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
            clickCount = 0
            lock.unlock()
            onAction(.togglePlayPause)
            return
        }

        clickCount += 1
        pendingWorkItem?.cancel()

        if clickCount >= 3 {
            // Triple click reached immediately -> Previous Track with zero extra wait!
            clickCount = 0
            pendingWorkItem = nil
            lock.unlock()
            onAction(.previousTrack)
            return
        }

        let item = DispatchWorkItem { [weak self] in
            self?.flushClicks()
        }
        pendingWorkItem = item
        lock.unlock()
        queue.asyncAfter(deadline: .now() + window, execute: item)
    }

    /// Feed an OS-translated native Next / Previous command (AirPods, F7/F9, or OS-decoded EarPods).
    public func handleNativeCommand(_ action: RemoteMediaAction) {
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        clickCount = 0
        lock.unlock()
        onAction(action)
    }

    private func flushClicks() {
        lock.lock()
        let count = clickCount
        clickCount = 0
        pendingWorkItem = nil
        lock.unlock()

        switch count {
        case 1:
            onAction(.togglePlayPause)
        case 2:
            onAction(.nextTrack)
        case 3...:
            onAction(.previousTrack)
        default:
            break
        }
    }
}

/// Integrates macOS Control Center (MPNowPlayingInfoCenter), keyboard media keys, AirPods,
/// and wired EarPods / CTIA inline remotes (1x Play/Pause, 2x Next, 3x Previous).
public final class InlineRemoteController: @unchecked Sendable {
    public let recognizer: MultiClickGestureRecognizer
    private var isInstalled = false

    public init(
        clickWindowSeconds: TimeInterval = 0.35,
        isMultiClickEnabled: Bool = true,
        onAction: @escaping @Sendable (RemoteMediaAction) -> Void
    ) {
        self.recognizer = MultiClickGestureRecognizer(
            clickWindowSeconds: clickWindowSeconds,
            isMultiClickEnabled: isMultiClickEnabled,
            onAction: onAction
        )
    }

    public func install() {
        guard !isInstalled else { return }
        isInstalled = true

        let center = MPRemoteCommandCenter.shared()

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.recognizer.handlePlayPausePulse()
            return .success
        }

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.recognizer.handlePlayPausePulse()
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.recognizer.handlePlayPausePulse()
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.recognizer.handleNativeCommand(.nextTrack)
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.recognizer.handleNativeCommand(.previousTrack)
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self?.recognizer.handleNativeCommand(.seek(posEvent.positionTime))
            return .success
        }
    }

    /// Updates macOS Control Center / Lock Screen Now Playing widget.
    public func updateNowPlaying(
        title: String,
        artist: String,
        album: String,
        duration: Double,
        elapsed: Double,
        isPlaying: Bool,
        artworkData: Data?
    ) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyAlbumTitle: album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let data = artworkData, let img = NSImage(data: data) {
            let art = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            info[MPMediaItemPropertyArtwork] = art
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    public func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }
}
