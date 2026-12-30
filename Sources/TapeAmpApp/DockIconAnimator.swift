import AppKit
import Combine
import CoreGraphics
import Foundation
import SwiftUI
import TapeAmpAudio

/// Manages TapeAmp's dynamic macOS Dock icon:
/// 1. Automatic macOS Light/Dark Day-Night switching (`Icon_CassetteDay` ↔ `Icon_CassetteNight`) driven by
///    `TapeAmpStore.observedOSColorScheme` (native AppKit KVO — 0% idle CPU).
/// 2. Low-power 6-frame dual-hub slow rotation while playing (`5 fps`, 60° 6-tooth symmetry, lazy single-variant cache),
///    dropping immediately to `0 Hz` (frozen at the current hub angle) when paused, stopped, screen-asleep, or screen-locked.
@MainActor
public final class DockIconAnimator {
    /// Exact normalized top-left hub centers & inner 6-tooth gear radius synchronized with `scripts/generate_icon.swift`
    /// (`opticalScale = 1.09`, `offsetY = +9 / 1024`).
    public static let leftHubCenterNormalized = CGPoint(x: 0.31072, y: 0.48608)
    public static let rightHubCenterNormalized = CGPoint(x: 0.68752, y: 0.48619)
    public static let hubRadiusNormalized: CGFloat = 0.05269

    /// 6-tooth cassette hubs repeat seamlessly every 60°: 6 frames × 10° = full tooth cycle (~8.3 RPM at 5 fps).
    public static let frameCount: Int = 6
    public static let degreesPerFrame: CGFloat = 10.0
    public static let tickInterval: TimeInterval = 0.20
    public static let timerTolerance: TimeInterval = 0.06
    public static let animatedFramePixelSize: Int = 256

    private weak var store: TapeAmpStore?
    private var cancellables = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private var timer: Timer?
    private var isDisplayAsleep: Bool = false
    private var isScreenLocked: Bool = false

    private var activeResourceName: String?
    private var staticBaseImage: NSImage?
    private var cachedFrames: [NSImage] = []
    private var currentFrameIndex: Int = 0

    public var isAnimating: Bool {
        timer != nil
    }

    public init(store: TapeAmpStore) {
        self.store = store
        bindStoreObservers(store)
        bindSystemPowerObservers()
        refreshIconAndTimerState(forceApplyStatic: true)
    }

    public func stop() {
        stopTimer()
        cancellables.removeAll()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers {
            distCenter.removeObserver(obs)
        }
        distributedObservers.removeAll()
        cachedFrames.removeAll()
        staticBaseImage = nil
        activeResourceName = nil
    }

    /// Releases the 6 pre-rendered animation frames when TapeAmp enters background low-memory mode while paused/stopped.
    public func purgeAnimationFramesIfIdle() {
        guard timer == nil else { return }
        if !cachedFrames.isEmpty {
            cachedFrames.removeAll()
        }
    }

    private func bindStoreObservers(_ store: TapeAmpStore) {
        store.$playbackState
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.refreshIconAndTimerState(forceApplyStatic: false)
            }
            .store(in: &cancellables)

        store.$observedOSColorScheme
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.refreshIconAndTimerState(forceApplyStatic: false)
            }
            .store(in: &cancellables)

        store.$appIconStyle
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.refreshIconAndTimerState(forceApplyStatic: false)
            }
            .store(in: &cancellables)
    }

    private func bindSystemPowerObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isDisplayAsleep = true
                    self?.refreshIconAndTimerState(forceApplyStatic: false)
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isDisplayAsleep = false
                    self?.refreshIconAndTimerState(forceApplyStatic: false)
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = true
                    self?.refreshIconAndTimerState(forceApplyStatic: false)
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = false
                    self?.refreshIconAndTimerState(forceApplyStatic: false)
                }
            }
        )

        let distCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = true
                    self?.refreshIconAndTimerState(forceApplyStatic: false)
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = false
                    self?.refreshIconAndTimerState(forceApplyStatic: false)
                }
            }
        )
    }

    private func refreshIconAndTimerState(forceApplyStatic: Bool) {
        guard let store else {
            stopTimer()
            return
        }

        let style = store.appIconStyle
        let scheme = store.observedOSColorScheme
        let targetResource = style.resourceBaseName(for: scheme)
        let variantChanged = (activeResourceName != targetResource)

        if variantChanged {
            activeResourceName = targetResource
            cachedFrames.removeAll() // Zero-retention: never retain both Day and Night frame rings in RAM.
            staticBaseImage = style.loadNSImage(for: scheme)
        }

        let shouldSpin = (store.playbackState == .playing)
            && style.supportsHubAnimation
            && !isDisplayAsleep
            && !isScreenLocked

        if shouldSpin {
            ensureFramesBuiltIfNeeded()
            if !cachedFrames.isEmpty {
                if variantChanged || forceApplyStatic {
                    NSApp.applicationIconImage = cachedFrames[currentFrameIndex % cachedFrames.count]
                }
                startTimerIfNeeded()
                return
            }
        }

        // Paused, stopped, screen asleep/locked, or non-animated Easter Egg: strictly 0 Hz!
        stopTimer()

        if variantChanged || forceApplyStatic {
            if !style.supportsHubAnimation {
                if let img = staticBaseImage {
                    NSApp.applicationIconImage = img
                }
            } else if !cachedFrames.isEmpty {
                NSApp.applicationIconImage = cachedFrames[currentFrameIndex % cachedFrames.count]
            } else if let img = staticBaseImage {
                NSApp.applicationIconImage = img
            }
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil, !cachedFrames.isEmpty else { return }
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceFrame()
            }
        }
        t.tolerance = Self.timerTolerance
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func advanceFrame() {
        guard !cachedFrames.isEmpty else {
            stopTimer()
            return
        }
        currentFrameIndex = (currentFrameIndex + 1) % cachedFrames.count
        NSApp.applicationIconImage = cachedFrames[currentFrameIndex]
    }

    private func ensureFramesBuiltIfNeeded() {
        guard cachedFrames.isEmpty, let base = staticBaseImage else { return }
        guard let cgBase = base.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        cachedFrames = Self.buildRotatedHubFrames(from: cgBase, pixelSize: Self.animatedFramePixelSize)
    }

    /// Pre-renders 6 counter-clockwise rotated 6-tooth hub frames (0°, 10°, 20°, 30°, 40°, 50°)
    /// for seamless continuous cassette playback motion in the macOS Dock.
    public static func buildRotatedHubFrames(from base: CGImage, pixelSize: Int) -> [NSImage] {
        var frames: [NSImage] = []
        frames.reserveCapacity(frameCount)
        let logicalSize = NSSize(width: CGFloat(pixelSize) / 2.0, height: CGFloat(pixelSize) / 2.0)

        for idx in 0..<frameCount {
            let angleDeg = CGFloat(idx) * degreesPerFrame
            if let cgFrame = renderRotatedHubFrame(from: base, angleDeg: angleDeg, pixelSize: pixelSize) {
                frames.append(NSImage(cgImage: cgFrame, size: logicalSize))
            }
        }
        return frames
    }

    public static func renderRotatedHubFrame(from base: CGImage, angleDeg: CGFloat, pixelSize: Int) -> CGImage? {
        let side = CGFloat(pixelSize)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: pixelSize * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let fullRect = CGRect(x: 0, y: 0, width: side, height: side)
        ctx.draw(base, in: fullRect)

        guard abs(angleDeg) > 0.001 else {
            return ctx.makeImage()
        }

        // Positive angle in CGContext (bottom-left Y-up) rotates hubs counter-clockwise — authentic Side-A tape transport.
        let radians = angleDeg * .pi / 180.0
        let rPx = hubRadiusNormalized * side

        for centerNorm in [leftHubCenterNormalized, rightHubCenterNormalized] {
            let cx = centerNorm.x * side
            let cy = (1.0 - centerNorm.y) * side
            let circleRect = CGRect(x: cx - rPx, y: cy - rPx, width: rPx * 2, height: rPx * 2)

            ctx.saveGState()
            ctx.addEllipse(in: circleRect)
            ctx.clip()
            ctx.setBlendMode(.copy)
            ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 0, 0])!)
            ctx.fill(circleRect)
            ctx.setBlendMode(.normal)
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: radians)
            ctx.translateBy(x: -cx, y: -cy)
            ctx.draw(base, in: fullRect)
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }
}
