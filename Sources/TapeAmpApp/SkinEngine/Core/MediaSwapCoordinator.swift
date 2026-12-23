import Foundation
import SwiftUI

// ============================================================================
// SkinEngine Core: MediaSwapCoordinator
// Unified headless state machine for physical media swap animations
// (Walkman cassette swap, MUJI/Discman/CD100 disc swap, Game Boy cartridge swap)
// and auto-fading Volume OSD. Strictly 0 Hz when idle — uses only one-shot
// cancellable `Task.sleep` transitions and cancels cleanly on `onDisappear`.
// ============================================================================

public enum MediaSwapPhase: Equatable, Sendable {
    case idle
    case ejecting(previousAlbum: String)
    case inserting(nextAlbum: String)
    case seated(album: String)
}

@MainActor
public final class MediaSwapCoordinator: ObservableObject {
    @Published public private(set) var phase: MediaSwapPhase = .idle
    @Published public private(set) var isSwapping: Bool = false
    @Published public private(set) var volumeOSDValue: Float? = nil
    @Published public private(set) var volumeOSDVisible: Bool = false
    @Published public private(set) var lastObservedAlbumKey: String = ""

    private var swapTask: Task<Void, Never>?
    private var volumeOSDTask: Task<Void, Never>?
    private var lastSwapTimestamp: CFAbsoluteTime = 0
    private var lastSwappedTargetAlbum: String = ""

    public init() {}

    public var isEjecting: Bool {
        if case .ejecting = phase { return true }
        return false
    }

    public var isInserting: Bool {
        if case .inserting = phase { return true }
        return false
    }

    public var isSeated: Bool {
        if case .seated = phase { return true }
        return false
    }

    /// Seeds the initial album key (e.g. inside `onAppear`) without triggering a swap animation.
    public func seedAlbum(_ albumKey: String?) {
        lastObservedAlbumKey = albumKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Observes track album changes and triggers a physical media swap ONLY when switching
    /// between two distinct non-empty albums (debounced against duplicate swap triggers).
    public func observeTrackAlbumChange(
        _ albumKey: String?,
        ejectDuration: Double = 0.22,
        insertDuration: Double = 0.34,
        seatedHoldDuration: Double = 0.16
    ) {
        let nextKey = albumKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let previousKey = lastObservedAlbumKey
        lastObservedAlbumKey = nextKey

        guard !previousKey.isEmpty, !nextKey.isEmpty, nextKey != previousKey else {
            return
        }

        triggerSwap(
            to: nextKey,
            from: previousKey,
            ejectDuration: ejectDuration,
            insertDuration: insertDuration,
            seatedHoldDuration: seatedHoldDuration
        )
    }

    /// Explicitly triggers a physical media swap sequence:
    /// `.ejecting(previousAlbum:)` -> `.inserting(nextAlbum:)` -> `.seated(album:)` -> `.idle`.
    public func triggerSwap(
        to album: String,
        ejectDuration: Double = 0.22,
        insertDuration: Double = 0.34
    ) {
        triggerSwap(
            to: album,
            from: lastObservedAlbumKey,
            ejectDuration: ejectDuration,
            insertDuration: insertDuration,
            seatedHoldDuration: 0.16
        )
    }

    public func triggerSwap(
        to album: String,
        from previousAlbum: String,
        ejectDuration: Double = 0.22,
        insertDuration: Double = 0.34,
        seatedHoldDuration: Double = 0.16
    ) {
        let normalizedTarget = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = CFAbsoluteTimeGetCurrent()
        // Deduplicate back-to-back triggers fired from both `currentTrack.album` and `hardwareSwapTrigger`
        if normalizedTarget == lastSwappedTargetAlbum && (now - lastSwapTimestamp) < 0.14 {
            return
        }
        lastSwapTimestamp = now
        lastSwappedTargetAlbum = normalizedTarget
        if !normalizedTarget.isEmpty {
            lastObservedAlbumKey = normalizedTarget
        }

        swapTask?.cancel()
        isSwapping = true
        phase = .ejecting(previousAlbum: previousAlbum)

        let ejectNS = UInt64(max(0.01, ejectDuration) * 1_000_000_000)
        let insertNS = UInt64(max(0.01, insertDuration) * 1_000_000_000)
        let seatedNS = UInt64(max(0.0, seatedHoldDuration) * 1_000_000_000)

        swapTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: ejectNS)
            guard !Task.isCancelled, let self else { return }
            self.phase = .inserting(nextAlbum: normalizedTarget)

            try? await Task.sleep(nanoseconds: insertNS)
            guard !Task.isCancelled else { return }
            self.phase = .seated(album: normalizedTarget)

            if seatedNS > 0 {
                try? await Task.sleep(nanoseconds: seatedNS)
                guard !Task.isCancelled else { return }
            }
            self.phase = .idle
            self.isSwapping = false
            self.swapTask = nil
        }
    }

    /// Displays an auto-fading Volume OSD readout for `autoHideAfter` seconds (0 Hz when hidden).
    public func showVolumeOSD(_ volume: Float, autoHideAfter: Double = 1.6) {
        let clamped = max(0, min(1, volume))
        volumeOSDValue = clamped
        volumeOSDVisible = true

        volumeOSDTask?.cancel()
        let hideNS = UInt64(max(0.1, autoHideAfter) * 1_000_000_000)
        volumeOSDTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: hideNS)
            guard !Task.isCancelled, let self else { return }
            self.volumeOSDVisible = false
            self.volumeOSDTask = nil
        }
    }

    /// Cancels all in-flight swap and OSD tasks immediately (call from `.onDisappear`).
    public func cancelAll() {
        swapTask?.cancel()
        swapTask = nil
        volumeOSDTask?.cancel()
        volumeOSDTask = nil
        if phase != .idle {
            phase = .idle
        }
        if isSwapping {
            isSwapping = false
        }
        if volumeOSDVisible {
            volumeOSDVisible = false
        }
    }
}
