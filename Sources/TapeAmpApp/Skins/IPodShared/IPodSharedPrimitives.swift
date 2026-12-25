import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp iPod Shared Tactile Primitives (`Skins/IPodShared/`)
// - Whole-chassis hover scroll & trackpad interpreter (`IPodChassisScrollCatcher`)
//   strictly respecting macOS system scroll direction:
//     * 向上翻页 (scrollingDeltaY > 0) -> 逆时针 (-1, CCW)
//     * 向下翻页 (scrollingDeltaY < 0) -> 顺时针 (+1, CW)
// - Tactile Click Wheel motion controller & annulus-clipped encoder/comet/bead
//   overlay (`IPodWheelMotionController` + `IPodClickWheelMotionOverlay`) with
//   native Force Touch haptic micro-ticks and strict 0 Hz idle energy guard
// - True polar circular drag Click Wheel (`IPodClickWheelSurface`) &
//   Shuffle 5-way metallic pad (`IPodShufflePadSurface`)
// - Authentic 2007 Aqua OS status bar, blue-crystal bars, reflective artwork
// ============================================================================

public enum IPodWheelZone: Equatable, Sendable {
    case none
    case center
    case top      // MENU (Classic/Nano) or Volume + (Shuffle)
    case bottom   // Play/Pause (Classic/Nano) or Volume - (Shuffle)
    case left     // Previous
    case right    // Next
    case ringSpin // Active circular rotation drag on Click Wheel
}

// MARK: - 1. System-Direction Scroll Interpreter (Mouse Wheel + Trackpad)

/// Pure stateful interpreter converting macOS scroll events into Click Wheel steps & continuous degrees.
/// Direction rule (strictly follows macOS system scroll direction):
///   - 向上翻页 (`scrollingDeltaY > 0`) -> 逆时针 (negative step / negative angle delta)
///   - 向下翻页 (`scrollingDeltaY < 0`) -> 顺时针 (positive step / positive angle delta)
public struct IPodScrollDeltaInterpreter: Sendable {
    public var trackpadPointsPerStep: Double
    public var trackpadDegreesPerPoint: Double
    public var discreteDegreesPerStep: Double
    private var preciseAccumulator: Double = 0

    public init(
        trackpadPointsPerStep: Double = 18.0,
        trackpadDegreesPerPoint: Double = 1.45,
        discreteDegreesPerStep: Double = 26.0
    ) {
        self.trackpadPointsPerStep = trackpadPointsPerStep
        self.trackpadDegreesPerPoint = trackpadDegreesPerPoint
        self.discreteDegreesPerStep = discreteDegreesPerStep
    }

    public struct Output: Equatable, Sendable {
        /// Signed discrete wheel ticks: positive = clockwise (向下翻页), negative = counter-clockwise (向上翻页).
        public let steps: Int
        /// Continuous visual angular delta in degrees (positive = CW, negative = CCW); nil for discrete stepped mouse bursts.
        public let continuousAngleDeltaDeg: Double?
        /// True when produced by a stepped mouse wheel detent (so UI animates a crisp spring sweep).
        public let isDiscreteNotch: Bool
    }

    public mutating func resetAccumulator() {
        preciseAccumulator = 0
    }

    /// Processes a single scroll sample.
    /// - Parameters:
    ///   - scrollingDeltaY: macOS system-adjusted vertical delta (`> 0` = 向上翻页, `< 0` = 向下翻页).
    ///   - scrollingDeltaX: macOS system-adjusted horizontal delta (`> 0` = 向左翻页, `< 0` = 向右翻页).
    ///   - hasPreciseDeltas: true for trackpad / Magic Mouse, false for stepped mouse wheel.
    ///   - isMomentum: true during trackpad post-flick inertia phase.
    ///   - isGestureBegin: true on `.began` phase to start a crisp fresh gesture.
    public mutating func consume(
        scrollingDeltaY: Double,
        scrollingDeltaX: Double,
        hasPreciseDeltas: Bool,
        isMomentum: Bool = false,
        isGestureBegin: Bool = false
    ) -> Output? {
        if isGestureBegin {
            preciseAccumulator = 0
        }

        // Convert macOS scroll direction into Click Wheel clockwise-positive delta:
        //   向下翻页 (scrollingDeltaY < 0) => pageForward > 0 => Clockwise (+1)
        //   向上翻页 (scrollingDeltaY > 0) => pageForward < 0 => Counter-Clockwise (-1)
        let pageForward: Double
        if abs(scrollingDeltaY) >= abs(scrollingDeltaX) {
            pageForward = -scrollingDeltaY
        } else {
            pageForward = -scrollingDeltaX
        }

        guard abs(pageForward) > 0.0005 else { return nil }

        if hasPreciseDeltas {
            // Trackpad / Magic Mouse: smooth continuous visual rotation + dampened inertia
            let damped = isMomentum ? (pageForward * 0.55) : pageForward
            let angleDelta = damped * trackpadDegreesPerPoint
            preciseAccumulator += damped

            var emittedSteps = 0
            while preciseAccumulator >= trackpadPointsPerStep {
                preciseAccumulator -= trackpadPointsPerStep
                emittedSteps += 1
            }
            while preciseAccumulator <= -trackpadPointsPerStep {
                preciseAccumulator += trackpadPointsPerStep
                emittedSteps -= 1
            }

            return Output(
                steps: emittedSteps,
                continuousAngleDeltaDeg: angleDelta,
                isDiscreteNotch: false
            )
        } else {
            // Discrete mouse scroll wheel:
            // macOS often reports ±0.1 for a single slow detent; guarantee 1 physical notch = >= 1 crisp Click Wheel tick!
            preciseAccumulator = 0
            let mag = abs(pageForward)
            let count = max(1, min(4, Int(round(mag >= 1.0 ? mag : 1.0))))
            let signedSteps = pageForward > 0 ? count : -count
            return Output(
                steps: signedSteps,
                continuousAngleDeltaDeg: Double(signedSteps) * discreteDegreesPerStep,
                isDiscreteNotch: true
            )
        }
    }
}

// MARK: - 2. Tactile Click Wheel Motion Controller (Strict 0 Hz Idle Guard)

@MainActor
public final class IPodWheelMotionController: ObservableObject {
    /// Current luminous rotor angle in degrees (flipped screen coords: + = clockwise, - = counter-clockwise).
    @Published public var wheelAngleDeg: Double = -90.0
    /// Controls view mounting so the rotor smoothly fades to 0 before unmounting for strict 0 Hz idle.
    @Published public var isRotorMounted: Bool = false
    /// 0.0 at rest -> 1.0 while spinning/scrolling -> smoothly animates back to 0.0 before unmount.
    @Published public var activityOpacity: Double = 0.0
    /// Dynamic fluid speed energy (`0.0 ... 1.0`) controlling ribbon arc stretch, shimmer & trailing light beads.
    @Published public var spinIntensity: Double = 0.0
    /// +1 clockwise, -1 counter-clockwise (determines fluid ribbon tail direction).
    @Published public var spinDirection: Int = 1
    /// Brief tactile contact ripple pulse (0 -> 1) triggered on every discrete Click Wheel detent.
    @Published public var tickPulse: Double = 0.0
    /// Monotonic detent counter triggering fresh expanding fingertip micro-ripples.
    @Published public var rippleWave: Double = 0.0
    /// Active pressed cardinal/center button zone for subtle tactile press shadow.
    @Published public var activeZone: IPodWheelZone = .none

    private var fadeOutTask: Task<Void, Never>?
    private var energyDecayTask: Task<Void, Never>?
    private var pulseResetTask: Task<Void, Never>?
    private var lastHapticTime: TimeInterval = 0

    public init() {}

    /// Smooth continuous angular update from trackpad / Magic Mouse two-finger scroll.
    public func applyTrackpadScroll(angleDeltaDeg: Double, emittedSteps: Int) {
        if abs(angleDeltaDeg) > 0.01 {
            spinDirection = angleDeltaDeg >= 0 ? 1 : -1
            wheelAngleDeg += angleDeltaDeg
            boostSpinEnergy(by: min(1.0, abs(angleDeltaDeg) / 22.0))
        }
        revealActivity()
        if emittedSteps != 0 {
            fireDetentFeedback(direction: emittedSteps > 0 ? 1 : -1)
        }
    }

    /// Crisp spring sweep for stepped mouse scroll wheel notches.
    public func applyDiscreteNotch(steps: Int, degreesPerStep: Double = 26.0) {
        guard steps != 0 else { return }
        let dir = steps > 0 ? 1 : -1
        spinDirection = dir
        revealActivity()
        boostSpinEnergy(by: min(1.0, 0.36 + Double(abs(steps)) * 0.22))
        withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.78)) {
            wheelAngleDeg += Double(steps) * degreesPerStep
        }
        fireDetentFeedback(direction: dir)
    }

    /// Direct 1:1 cursor angle tracking during circular mouse drag on the Click Wheel.
    public func applyDirectDrag(angleRadians: Double, deltaRadians: Double, emittedSteps: Int) {
        if abs(deltaRadians) > 0.0001 {
            spinDirection = deltaRadians >= 0 ? 1 : -1
        }
        let targetDeg = angleRadians * 180.0 / .pi
        // Keep angle unwrapped near current wheelAngleDeg so SwiftUI never spins 360° across the ±180° seam
        let diff = atan2(sin((targetDeg - wheelAngleDeg) * .pi / 180.0), cos((targetDeg - wheelAngleDeg) * .pi / 180.0)) * 180.0 / .pi
        wheelAngleDeg += diff
        boostSpinEnergy(by: min(1.0, 0.28 + abs(diff) / 20.0))
        revealActivity()
        if emittedSteps != 0 {
            fireDetentFeedback(direction: emittedSteps > 0 ? 1 : -1)
        }
    }

    /// Subtle haptic feedback for physical button clicks (`MENU`, `⏮`, `⏭`, `⏯`, Center).
    public func fireButtonHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// Brief cardinal highlight pulse (used on Shuffle hover scroll to show `+` / `-` lighting up).
    public func flashZone(_ zone: IPodWheelZone) {
        activeZone = zone
        fadeOutTask?.cancel()
        fadeOutTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self.activeZone == zone {
                    self.activeZone = .none
                }
            }
        }
    }

    public func cancelAll() {
        fadeOutTask?.cancel()
        energyDecayTask?.cancel()
        pulseResetTask?.cancel()
    }

    private func boostSpinEnergy(by sample: Double) {
        let target = max(spinIntensity * 0.85, min(1.0, max(0.24, sample)))
        withAnimation(.easeOut(duration: 0.10)) {
            spinIntensity = target
        }
        energyDecayTask?.cancel()
        energyDecayTask = Task {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.36)) {
                    self.spinIntensity = 0.0
                }
            }
        }
    }

    private func revealActivity() {
        if !isRotorMounted {
            isRotorMounted = true
        }
        if activityOpacity < 0.99 {
            withAnimation(.easeOut(duration: 0.12)) {
                activityOpacity = 1.0
            }
        }
        fadeOutTask?.cancel()
        fadeOutTask = Task {
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.38)) {
                    self.activityOpacity = 0.0
                }
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self.activityOpacity <= 0.001 {
                    self.isRotorMounted = false
                    self.spinIntensity = 0.0
                }
            }
        }
    }

    private func fireDetentFeedback(direction: Int) {
        spinDirection = direction
        let now = Date.timeIntervalSinceReferenceDate
        if now - lastHapticTime >= 0.028 {
            lastHapticTime = now
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }

        tickPulse = 1.0
        rippleWave = 0.0
        withAnimation(.easeOut(duration: 0.26)) {
            rippleWave = 1.0
        }
        pulseResetTask?.cancel()
        pulseResetTask = Task {
            try? await Task.sleep(nanoseconds: 70_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.18)) {
                    self.tickPulse = 0.0
                }
            }
        }
    }
}

// MARK: - 3. Whole-Chassis Hover Scroll Monitor (`IPodChassisScrollCatcher`)

/// Transparent AppKit local `.scrollWheel` event monitor scoped STRICTLY to the iPod chassis frame:
/// - `hitTest` returns `nil`, so borderless window dragging, LCD clicks, Cover Flow taps, and
///   ProgressControlSlot drags pass through with ZERO interference!
/// - Fires whenever the pointer hovers ANYWHERE over the iPod chassis (screen, shell, or Click Wheel)
///   and scrolls with mouse wheel or trackpad — even before clicking to focus the window.
/// - Does NOT intercept scrolling when pointer is over the right Option 2A Companion Console,
///   popovers, menus, or modal sheets.
public struct IPodChassisScrollCatcher: NSViewRepresentable {
    public var isEnabled: Bool
    public var onScrollOutput: (IPodScrollDeltaInterpreter.Output) -> Void

    public init(
        isEnabled: Bool = true,
        onScrollOutput: @escaping (IPodScrollDeltaInterpreter.Output) -> Void
    ) {
        self.isEnabled = isEnabled
        self.onScrollOutput = onScrollOutput
    }

    public func makeNSView(context: Context) -> IPodChassisScrollCatcherNSView {
        let v = IPodChassisScrollCatcherNSView()
        v.isEnabled = isEnabled
        v.onScrollOutput = onScrollOutput
        return v
    }

    public func updateNSView(_ nsView: IPodChassisScrollCatcherNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onScrollOutput = onScrollOutput
    }
}

public final class IPodChassisScrollCatcherNSView: NSView {
    var isEnabled: Bool = true
    var onScrollOutput: ((IPodScrollDeltaInterpreter.Output) -> Void)?

    private var interpreter = IPodScrollDeltaInterpreter()
    private var monitor: Any?

    public override var isOpaque: Bool { false }
    public override var mouseDownCanMoveWindow: Bool { true }

    /// Never steal clicks or window-drag hits!
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            removeMonitor()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            removeMonitor()
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.isEnabled, !self.isHiddenOrHasHiddenAncestor,
                  let hostWindow = self.window,
                  hostWindow.isVisible,
                  hostWindow.attachedSheet == nil,
                  event.window === hostWindow else {
                return event
            }

            let localPoint = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(localPoint) else {
                return event
            }

            let out = self.interpreter.consume(
                scrollingDeltaY: Double(event.scrollingDeltaY),
                scrollingDeltaX: Double(event.scrollingDeltaX),
                hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                isMomentum: !event.momentumPhase.isEmpty,
                isGestureBegin: event.phase == .began
            )
            if let out {
                self.onScrollOutput?(out)
            }
            // Consume scroll event inside the iPod chassis so nothing beneath jumps
            return nil
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

// MARK: - 4. True Polar Click Wheel Surface (Classic & Nano)

/// Authentic AppKit polar Click Wheel surface:
/// - `hitTest` returns `nil` outside the circular wheel so the surrounding aluminum shell drags the borderless window smoothly!
/// - `mouseDownCanMoveWindow = false` inside the wheel so circular drags & clicks NEVER move the window.
/// - Dragging clockwise/counter-clockwise around the ring emits discrete rotation steps (`+1` / `-1`) AND continuous pointer angle.
/// - Tapping the 4 cardinal quadrants triggers `MENU`, `⏮`, `⏭`, `⏯`; tapping center triggers select (double-tap triggers secondary action).
public struct IPodClickWheelSurface: NSViewRepresentable {
    public var innerRadiusRatio: CGFloat
    public var degreesPerStep: Double
    public var onRotateStep: (Int) -> Void
    public var onDirectDragUpdate: ((Double, Double, Int) -> Void)?
    public var onTopClick: () -> Void
    public var onBottomClick: () -> Void
    public var onLeftClick: () -> Void
    public var onRightClick: () -> Void
    public var onCenterClick: () -> Void
    public var onCenterDoubleClick: (() -> Void)?
    public var onActiveZoneChanged: ((IPodWheelZone) -> Void)?

    public init(
        innerRadiusRatio: CGFloat,
        degreesPerStep: Double = 14.0,
        onRotateStep: @escaping (Int) -> Void,
        onDirectDragUpdate: ((Double, Double, Int) -> Void)? = nil,
        onTopClick: @escaping () -> Void,
        onBottomClick: @escaping () -> Void,
        onLeftClick: @escaping () -> Void,
        onRightClick: @escaping () -> Void,
        onCenterClick: @escaping () -> Void,
        onCenterDoubleClick: (() -> Void)? = nil,
        onActiveZoneChanged: ((IPodWheelZone) -> Void)? = nil
    ) {
        self.innerRadiusRatio = innerRadiusRatio
        self.degreesPerStep = degreesPerStep
        self.onRotateStep = onRotateStep
        self.onDirectDragUpdate = onDirectDragUpdate
        self.onTopClick = onTopClick
        self.onBottomClick = onBottomClick
        self.onLeftClick = onLeftClick
        self.onRightClick = onRightClick
        self.onCenterClick = onCenterClick
        self.onCenterDoubleClick = onCenterDoubleClick
        self.onActiveZoneChanged = onActiveZoneChanged
    }

    public func makeNSView(context: Context) -> IPodClickWheelNSView {
        let v = IPodClickWheelNSView()
        apply(to: v)
        return v
    }

    public func updateNSView(_ nsView: IPodClickWheelNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to v: IPodClickWheelNSView) {
        v.innerRadiusRatio = innerRadiusRatio
        v.degreesPerStep = degreesPerStep
        v.onRotateStep = onRotateStep
        v.onDirectDragUpdate = onDirectDragUpdate
        v.onTopClick = onTopClick
        v.onBottomClick = onBottomClick
        v.onLeftClick = onLeftClick
        v.onRightClick = onRightClick
        v.onCenterClick = onCenterClick
        v.onCenterDoubleClick = onCenterDoubleClick
        v.onActiveZoneChanged = onActiveZoneChanged
    }
}

public final class IPodClickWheelNSView: NSView {
    var innerRadiusRatio: CGFloat = 0.37
    var degreesPerStep: Double = 14.0
    var onRotateStep: ((Int) -> Void)?
    var onDirectDragUpdate: ((Double, Double, Int) -> Void)?
    var onTopClick: (() -> Void)?
    var onBottomClick: (() -> Void)?
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onCenterClick: (() -> Void)?
    var onCenterDoubleClick: (() -> Void)?
    var onActiveZoneChanged: ((IPodWheelZone) -> Void)?

    private var downPoint: NSPoint = .zero
    private var downZone: IPodWheelZone = .none
    private var isSpinning = false
    private var lastAngle: Double = 0
    private var accumulatedRadians: Double = 0
    private var lastCenterTapTime: TimeInterval = 0

    public override var isFlipped: Bool { true }
    public override var isOpaque: Bool { false }
    public override var mouseDownCanMoveWindow: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Pass-through clicks outside the circular wheel boundary so the surrounding aluminum shell can drag the window!
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let rx = max(1, bounds.width * 0.5)
        let ry = max(1, bounds.height * 0.5)
        let nx = (local.x - rx) / rx
        let ny = (local.y - ry) / ry
        return (nx * nx + ny * ny) <= 1.04 ? self : nil
    }

    private func classifyPoint(_ pt: NSPoint) -> (zone: IPodWheelZone, radiusNorm: Double, angle: Double) {
        let rx = max(1, bounds.width * 0.5)
        let ry = max(1, bounds.height * 0.5)
        let nx = Double((pt.x - rx) / rx)
        let ny = Double((pt.y - ry) / ry)
        let r = hypot(nx, ny)
        let angle = atan2(ny, nx) // Flipped coordinates: top = -pi/2, right = 0, bottom = +pi/2, left = +-pi
        if r <= Double(innerRadiusRatio) {
            return (.center, r, angle)
        }
        if r > 1.04 {
            return (.none, r, angle)
        }
        let deg = angle * 180.0 / .pi
        if deg >= -135 && deg < -45 {
            return (.top, r, angle)
        } else if deg >= -45 && deg < 45 {
            return (.right, r, angle)
        } else if deg >= 45 && deg < 135 {
            return (.bottom, r, angle)
        } else {
            return (.left, r, angle)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let info = classifyPoint(pt)
        downPoint = pt
        downZone = info.zone
        isSpinning = false
        lastAngle = info.angle
        accumulatedRadians = 0
        onActiveZoneChanged?(info.zone)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard downZone != .none, downZone != .center else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let travel = hypot(pt.x - downPoint.x, pt.y - downPoint.y)
        let info = classifyPoint(pt)
        guard info.radiusNorm > Double(innerRadiusRatio) * 0.65 else { return }

        if !isSpinning && travel >= 5.5 {
            isSpinning = true
            lastAngle = info.angle
            accumulatedRadians = 0
            onActiveZoneChanged?(.ringSpin)
        }

        if isSpinning {
            var delta = info.angle - lastAngle
            if delta > .pi { delta -= 2.0 * .pi }
            if delta < -.pi { delta += 2.0 * .pi }
            lastAngle = info.angle
            accumulatedRadians += delta

            let stepRad = max(0.08, degreesPerStep * .pi / 180.0)
            var emitted = 0
            while accumulatedRadians >= stepRad {
                accumulatedRadians -= stepRad
                emitted += 1
            }
            while accumulatedRadians <= -stepRad {
                accumulatedRadians += stepRad
                emitted -= 1
            }

            onDirectDragUpdate?(info.angle, delta, emitted)
            if emitted != 0 {
                onRotateStep?(emitted)
            }
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let endInfo = classifyPoint(pt)
        let wasSpinning = isSpinning
        let startedZone = downZone

        isSpinning = false
        downZone = .none
        onActiveZoneChanged?(.none)

        guard !wasSpinning else { return }

        switch startedZone {
        case .center where endInfo.zone == .center:
            let now = Date.timeIntervalSinceReferenceDate
            if let onDouble = onCenterDoubleClick, (now - lastCenterTapTime) <= NSEvent.doubleClickInterval {
                lastCenterTapTime = 0
                onDouble()
            } else {
                lastCenterTapTime = now
                onCenterClick?()
            }
        case .top where endInfo.zone == .top:
            onTopClick?()
        case .bottom where endInfo.zone == .bottom:
            onBottomClick?()
        case .left where endInfo.zone == .left:
            onLeftClick?()
        case .right where endInfo.zone == .right:
            onRightClick?()
        default:
            break
        }
    }
}

// MARK: - 5. Shuffle 5-Way Concentric Control Pad Surface

/// AppKit circular 5-way pad specifically calibrated for iPod Shuffle 4th Gen:
/// - Pass-through outside ring so aluminum body drags the window cleanly.
/// - Top `+` / Bottom `-` volume taps, Left `⏮` / Right `⏭` track taps, Center `⏯` play/pause (double-click favorite).
public struct IPodShufflePadSurface: NSViewRepresentable {
    public var innerRadiusRatio: CGFloat
    public var onVolumeStep: (Float) -> Void
    public var onPrevious: () -> Void
    public var onNext: () -> Void
    public var onPlayPause: () -> Void
    public var onCenterDoubleClick: (() -> Void)?
    public var onActiveZoneChanged: ((IPodWheelZone) -> Void)?

    public init(
        innerRadiusRatio: CGFloat = 0.625,
        onVolumeStep: @escaping (Float) -> Void,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onPlayPause: @escaping () -> Void,
        onCenterDoubleClick: (() -> Void)? = nil,
        onActiveZoneChanged: ((IPodWheelZone) -> Void)? = nil
    ) {
        self.innerRadiusRatio = innerRadiusRatio
        self.onVolumeStep = onVolumeStep
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.onPlayPause = onPlayPause
        self.onCenterDoubleClick = onCenterDoubleClick
        self.onActiveZoneChanged = onActiveZoneChanged
    }

    public func makeNSView(context: Context) -> IPodShufflePadNSView {
        let v = IPodShufflePadNSView()
        apply(to: v)
        return v
    }

    public func updateNSView(_ nsView: IPodShufflePadNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to v: IPodShufflePadNSView) {
        v.innerRadiusRatio = innerRadiusRatio
        v.onVolumeStep = onVolumeStep
        v.onPrevious = onPrevious
        v.onNext = onNext
        v.onPlayPause = onPlayPause
        v.onCenterDoubleClick = onCenterDoubleClick
        v.onActiveZoneChanged = onActiveZoneChanged
    }
}

public final class IPodShufflePadNSView: NSView {
    var innerRadiusRatio: CGFloat = 0.625
    var onVolumeStep: ((Float) -> Void)?
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onCenterDoubleClick: (() -> Void)?
    var onActiveZoneChanged: ((IPodWheelZone) -> Void)?

    private var downZone: IPodWheelZone = .none
    private var lastCenterTapTime: TimeInterval = 0

    public override var isFlipped: Bool { true }
    public override var isOpaque: Bool { false }
    public override var mouseDownCanMoveWindow: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let rx = max(1, bounds.width * 0.5)
        let ry = max(1, bounds.height * 0.5)
        let nx = (local.x - rx) / rx
        let ny = (local.y - ry) / ry
        return (nx * nx + ny * ny) <= 1.03 ? self : nil
    }

    private func classify(_ pt: NSPoint) -> IPodWheelZone {
        let rx = max(1, bounds.width * 0.5)
        let ry = max(1, bounds.height * 0.5)
        let nx = Double((pt.x - rx) / rx)
        let ny = Double((pt.y - ry) / ry)
        let r = hypot(nx, ny)
        if r <= Double(innerRadiusRatio) { return .center }
        if r > 1.03 { return .none }
        let deg = atan2(ny, nx) * 180.0 / .pi
        if deg >= -135 && deg < -45 { return .top }
        if deg >= -45 && deg < 45 { return .right }
        if deg >= 45 && deg < 135 { return .bottom }
        return .left
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        downZone = classify(pt)
        onActiveZoneChanged?(downZone)
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let endZone = classify(pt)
        let started = downZone
        downZone = .none
        onActiveZoneChanged?(.none)
        guard started == endZone else { return }

        switch started {
        case .center:
            let now = Date.timeIntervalSinceReferenceDate
            if let onDouble = onCenterDoubleClick, (now - lastCenterTapTime) <= NSEvent.doubleClickInterval {
                lastCenterTapTime = 0
                onDouble()
            } else {
                lastCenterTapTime = now
                onPlayPause?()
            }
        case .top:
            onVolumeStep?(0.06)
        case .bottom:
            onVolumeStep?(-0.06)
        case .left:
            onPrevious?()
        case .right:
            onNext?()
        default:
            break
        }
    }
}

// MARK: - 6. Click Wheel Precision Rotary Motion & Tactile Press Overlay

/// Annulus mask strictly confining Click Wheel rotary effects to the ring between `innerRatio` and `1.0`.
public struct IPodWheelAnnulusShape: Shape {
    public let innerRatio: CGFloat

    public init(innerRatio: CGFloat) {
        self.innerRatio = innerRatio
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let d = min(rect.width, rect.height)
        let outer = CGRect(x: rect.midX - d * 0.5, y: rect.midY - d * 0.5, width: d, height: d)
        let innerD = d * innerRatio
        let inner = CGRect(x: rect.midX - innerD * 0.5, y: rect.midY - innerD * 0.5, width: innerD, height: innerD)
        path.addEllipse(in: outer)
        path.addEllipse(in: inner)
        return path
    }
}

/// Fluid Capacitive Light-Ribbon & Breathing Ripple overlay for iPod Click Wheel (strictly 0 Hz at rest):
/// - Zero stiff clock ticks, zero hard-edged radar wedges!
/// - Velocity-responsive silk light ribbon gliding along the wheel's capacitive ring with soft round caps & glow
/// - Organic luminous fingertip pearl + expanding concentric micro-ripple on every detent
/// - Whisper-soft orbiting light droplets trailing behind the fingertip + local chamfer refraction glint
public struct IPodClickWheelMotionOverlay: View {
    @ObservedObject public var motion: IPodWheelMotionController
    public let innerRatio: CGFloat
    public let isDarkWheel: Bool
    public let accentColor: Color

    public init(
        motion: IPodWheelMotionController,
        innerRatio: CGFloat,
        isDarkWheel: Bool,
        accentColor: Color = Color(hex: "#1d72e8")
    ) {
        self.motion = motion
        self.innerRatio = innerRatio
        self.isDarkWheel = isDarkWheel
        self.accentColor = accentColor
    }

    public var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let minDim = min(w, h)
            let centerD = minDim * innerRatio
            let ink = isDarkWheel ? Color.white : Color.black

            ZStack {
                // Fluid Capacitive Light-Trail (GPU-rotated via `.rotationEffect`; completely unmounted & 0 Hz at rest!)
                if motion.isRotorMounted {
                    let ringTrackR = minDim * (innerRatio + 1.0) * 0.25
                    let trackDiameter = ringTrackR * 2.0
                    let ringThickness = max(6, minDim * (1.0 - innerRatio) * 0.5)
                    let isCW = motion.spinDirection >= 0
                    let energy = max(0.0, min(1.0, motion.spinIntensity))

                    // Ribbon gracefully stretches with rotational speed (0.14 = ~50° gentle -> 0.42 = ~150° rapid flick).
                    // Place leading tip at 0.90 (CW) / 0.10 (CCW) and pre-rotate ±36° so the rounded stroke cap NEVER
                    // touches AngularGradient's 0.0/1.0 wrap seam — guaranteeing 100% seamless silk edges!
                    let ribbonSpan: CGFloat = 0.14 + CGFloat(energy) * 0.28
                    let leadLoc: CGFloat = isCW ? 0.90 : 0.10
                    let preRotateDeg: Double = isCW ? 36.0 : -36.0
                    let trimStart: CGFloat = isCW ? (leadLoc - ribbonSpan) : leadLoc
                    let trimEnd: CGFloat = isCW ? leadLoc : (leadLoc + ribbonSpan)

                    let rimSpan: CGFloat = 0.10 + CGFloat(energy) * 0.16
                    let rimStart: CGFloat = isCW ? (leadLoc - rimSpan) : leadLoc
                    let rimEnd: CGFloat = isCW ? leadLoc : (leadLoc + rimSpan)

                    let coreColor = isDarkWheel ? Color(hex: "#e0f2fe") : Color(hex: "#ffffff")
                    let midGlowColor = isDarkWheel ? Color(hex: "#38bdf8") : Color(hex: "#38bdf8")
                    let tailTintColor = isDarkWheel ? Color(hex: "#818cf8") : accentColor

                    let ribbonGradient = AngularGradient(
                        gradient: Gradient(stops: isCW
                            ? [
                                .init(color: .clear, location: max(0.0, leadLoc - ribbonSpan - 0.02)),
                                .init(color: tailTintColor.opacity(isDarkWheel ? 0.20 : 0.14), location: max(0.0, leadLoc - ribbonSpan * 0.68)),
                                .init(color: midGlowColor.opacity(isDarkWheel ? 0.60 : 0.44), location: max(0.0, leadLoc - ribbonSpan * 0.24)),
                                .init(color: coreColor.opacity(isDarkWheel ? 0.94 : 0.88), location: leadLoc),
                                .init(color: .clear, location: min(1.0, leadLoc + 0.045))
                            ]
                            : [
                                .init(color: .clear, location: max(0.0, leadLoc - 0.045)),
                                .init(color: coreColor.opacity(isDarkWheel ? 0.94 : 0.88), location: leadLoc),
                                .init(color: midGlowColor.opacity(isDarkWheel ? 0.60 : 0.44), location: min(1.0, leadLoc + ribbonSpan * 0.24)),
                                .init(color: tailTintColor.opacity(isDarkWheel ? 0.20 : 0.14), location: min(1.0, leadLoc + ribbonSpan * 0.68)),
                                .init(color: .clear, location: min(1.0, leadLoc + ribbonSpan + 0.02))
                            ]
                        ),
                        center: .center,
                        angle: .zero
                    )

                    ZStack {
                        // Layer 1: Soft diffused capacitive aura gliding under matte acrylic
                        Circle()
                            .trim(from: trimStart, to: trimEnd)
                            .stroke(
                                ribbonGradient,
                                style: StrokeStyle(
                                    lineWidth: ringThickness * (0.42 + CGFloat(energy) * 0.16),
                                    lineCap: .round
                                )
                            )
                            .frame(width: trackDiameter, height: trackDiameter)
                            .rotationEffect(.degrees(preRotateDeg))
                            .blur(radius: ringThickness * 0.24)
                            .opacity(isDarkWheel ? 0.86 : 0.72)

                        // Layer 2: Crisp silk core filament along mid-track (liquid light stream)
                        Circle()
                            .trim(from: trimStart, to: trimEnd)
                            .stroke(
                                ribbonGradient,
                                style: StrokeStyle(
                                    lineWidth: max(2.2, ringThickness * (0.12 + CGFloat(energy) * 0.05)),
                                    lineCap: .round
                                )
                            )
                            .frame(width: trackDiameter, height: trackDiameter)
                            .rotationEffect(.degrees(preRotateDeg))
                            .blur(radius: 1.0)
                            .opacity(isDarkWheel ? 0.95 : 0.88)

                        // Layer 3: Localized inner & outer chamfer refraction glints near the orbiting fingertip
                        Circle()
                            .trim(from: rimStart, to: rimEnd)
                            .stroke(
                                midGlowColor.opacity((isDarkWheel ? 0.55 : 0.40) + motion.tickPulse * 0.28),
                                style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                            )
                            .frame(width: centerD + 3, height: centerD + 3)
                            .rotationEffect(.degrees(preRotateDeg))
                            .blur(radius: 0.8)

                        Circle()
                            .trim(from: rimStart, to: rimEnd)
                            .stroke(
                                tailTintColor.opacity((isDarkWheel ? 0.42 : 0.30) + motion.tickPulse * 0.24),
                                style: StrokeStyle(lineWidth: 1.3, lineCap: .round)
                            )
                            .frame(width: minDim - 3, height: minDim - 3)
                            .rotationEffect(.degrees(preRotateDeg))
                            .blur(radius: 0.8)

                        // Layer 4: 3 delicate orbiting micro-sparkles drifting in the wake of the fingertip
                        ForEach(0..<3, id: \.self) { idx in
                            let lagDeg = (isCW ? -1.0 : 1.0) * (16.0 + Double(idx) * (13.0 + energy * 16.0))
                            let radialShift: CGFloat = (idx == 0 ? 0.14 : (idx == 1 ? -0.17 : 0.05)) * ringThickness
                            let dotD = max(2.2, ringThickness * (0.11 - CGFloat(idx) * 0.022))
                            let rad = lagDeg * .pi / 180.0
                            let r = ringTrackR + radialShift

                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            coreColor.opacity(0.92),
                                            midGlowColor.opacity(0.45),
                                            .clear
                                        ],
                                        center: .center,
                                        startRadius: 0,
                                        endRadius: dotD * 0.9
                                    )
                                )
                                .frame(width: dotD * 1.8, height: dotD * 1.8)
                                .offset(x: r * CGFloat(cos(rad)), y: r * CGFloat(sin(rad)))
                                .opacity((0.28 + energy * 0.62) * (1.0 - Double(idx) * 0.24))
                        }

                        // Layer 5: Organic fingertip pearlescent contact drop + expanding micro-ripple on every detent!
                        ZStack {
                            // Expanding concentric detent ripple
                            Circle()
                                .stroke(
                                    midGlowColor.opacity((1.0 - motion.rippleWave) * (isDarkWheel ? 0.65 : 0.52)),
                                    lineWidth: max(0.8, 1.8 * (1.0 - CGFloat(motion.rippleWave)))
                                )
                                .frame(
                                    width: ringThickness * (0.34 + CGFloat(motion.rippleWave) * 0.58),
                                    height: ringThickness * (0.34 + CGFloat(motion.rippleWave) * 0.58)
                                )
                                .blur(radius: 0.6)

                            // Soft backlit fingertip halo
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            coreColor.opacity(isDarkWheel ? 0.95 : 0.92),
                                            midGlowColor.opacity(isDarkWheel ? 0.55 : 0.42),
                                            accentColor.opacity(isDarkWheel ? 0.18 : 0.12),
                                            .clear
                                        ],
                                        center: .center,
                                        startRadius: 0.5,
                                        endRadius: ringThickness * 0.36
                                    )
                                )
                                .frame(width: ringThickness * 0.72, height: ringThickness * 0.72)
                                .scaleEffect(1.0 + CGFloat(motion.tickPulse) * 0.16)

                            // Tiny specular pearl core
                            Circle()
                                .fill(coreColor.opacity(isDarkWheel ? 0.95 : 0.98))
                                .frame(width: max(4.0, ringThickness * 0.16), height: max(4.0, ringThickness * 0.16))
                                .shadow(color: midGlowColor.opacity(0.85), radius: 3.5)
                        }
                        .offset(x: ringTrackR, y: 0)
                    }
                    .rotationEffect(.degrees(motion.wheelAngleDeg))
                    .frame(width: minDim, height: minDim)
                    .clipShape(IPodWheelAnnulusShape(innerRatio: innerRatio), style: FillStyle(eoFill: true))
                    .opacity(motion.activityOpacity)
                }

                // Cardinal & Center Button Tactile Press Depression
                if motion.activeZone == .center {
                    Circle()
                        .fill(ink.opacity(isDarkWheel ? 0.20 : 0.15))
                        .overlay(
                            Circle()
                                .stroke(accentColor.opacity(0.35), lineWidth: 1.2)
                        )
                        .frame(width: centerD, height: centerD)
                } else if motion.activeZone == .top || motion.activeZone == .bottom || motion.activeZone == .left || motion.activeZone == .right {
                    let offsetDist = minDim * (innerRatio + 1.0) * 0.25
                    let offset: CGSize = {
                        switch motion.activeZone {
                        case .top: return CGSize(width: 0, height: -offsetDist)
                        case .bottom: return CGSize(width: 0, height: offsetDist)
                        case .left: return CGSize(width: -offsetDist, height: 0)
                        case .right: return CGSize(width: offsetDist, height: 0)
                        default: return .zero
                        }
                    }()
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [ink.opacity(isDarkWheel ? 0.24 : 0.17), .clear],
                                center: .center,
                                startRadius: 1,
                                endRadius: minDim * 0.22
                            )
                        )
                        .frame(width: minDim * 0.44, height: minDim * 0.44)
                        .offset(offset)
                        .clipShape(IPodWheelAnnulusShape(innerRatio: innerRatio), style: FillStyle(eoFill: true))
                }
            }
            .frame(width: w, height: h)
        }
        .allowsHitTesting(false)
    }
}

/// Simple cardinal/center tactile press overlay for Shuffle's 5-way metallic pad.
public struct IPodWheelTactileFeedbackOverlay: View {
    public let activeZone: IPodWheelZone
    public let innerRatio: CGFloat
    public let isDarkWheel: Bool

    public init(activeZone: IPodWheelZone, innerRatio: CGFloat, isDarkWheel: Bool) {
        self.activeZone = activeZone
        self.innerRatio = innerRatio
        self.isDarkWheel = isDarkWheel
    }

    public var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let minDim = min(w, h)
            let centerD = minDim * innerRatio
            let ink = isDarkWheel ? Color.white : Color.black

            ZStack {
                if activeZone == .center {
                    Circle()
                        .fill(ink.opacity(isDarkWheel ? 0.18 : 0.14))
                        .frame(width: centerD, height: centerD)
                } else if activeZone == .top || activeZone == .bottom || activeZone == .left || activeZone == .right {
                    let offsetDist = minDim * (innerRatio + 1.0) * 0.25
                    let offset: CGSize = {
                        switch activeZone {
                        case .top: return CGSize(width: 0, height: -offsetDist)
                        case .bottom: return CGSize(width: 0, height: offsetDist)
                        case .left: return CGSize(width: -offsetDist, height: 0)
                        case .right: return CGSize(width: offsetDist, height: 0)
                        default: return .zero
                        }
                    }()
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [ink.opacity(isDarkWheel ? 0.22 : 0.16), .clear],
                                center: .center,
                                startRadius: 1,
                                endRadius: minDim * 0.22
                            )
                        )
                        .frame(width: minDim * 0.44, height: minDim * 0.44)
                        .offset(offset)
                        .clipShape(IPodWheelAnnulusShape(innerRatio: innerRatio), style: FillStyle(eoFill: true))
                }
            }
            .frame(width: w, height: h)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 7. Classic 2007 iPod OS Status Bar & Glossy Blue-Crystal Meters

public struct IPodOSStatusBar: View {
    public let title: String
    public let isPlaying: Bool
    public let isDark: Bool
    public let specTag: String?
    public let compact: Bool

    public init(title: String, isPlaying: Bool, isDark: Bool, specTag: String? = nil, compact: Bool = false) {
        self.title = title
        self.isPlaying = isPlaying
        self.isDark = isDark
        self.specTag = specTag
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isPlaying ? "play.fill" : "pause.fill")
                .font(.system(size: compact ? 6.5 : 7.5, weight: .bold))
                .foregroundColor(isDark ? Color(hex: "#38bdf8") : Color(hex: "#1d72e8"))

            Text(title)
                .font(.system(size: compact ? 8.5 : 9.5, weight: .bold))
                .foregroundColor(isDark ? Color(hex: "#f1f5f9") : Color(hex: "#111827"))
                .lineLimit(1)

            Spacer(minLength: 2)

            if let specTag, !specTag.isEmpty, !compact {
                Text(specTag)
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(isDark ? Color(hex: "#94a3b8") : Color(hex: "#4b5563"))
                    .lineLimit(1)
            }

            // Iconic glossy green battery pill
            HStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#86efac"), Color(hex: "#22c55e"), Color(hex: "#15803d")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: compact ? 11 : 14, height: compact ? 6 : 7)
                    .overlay(
                        RoundedRectangle(cornerRadius: 1.5)
                            .stroke(isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.45), lineWidth: 0.7)
                    )
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(isDark ? Color.white.opacity(0.55) : Color.black.opacity(0.5))
                    .frame(width: 1.4, height: compact ? 3 : 3.6)
            }
        }
        .padding(.horizontal, compact ? 5 : 7)
        .frame(height: compact ? 15 : 18)
        .background(
            LinearGradient(
                colors: isDark
                    ? [Color(hex: "#334155"), Color(hex: "#1e293b"), Color(hex: "#0f172a")]
                    : [Color(hex: "#ffffff"), Color(hex: "#e5e9f0"), Color(hex: "#cfd6e1")],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.22))
                .frame(height: 0.75)
        }
    }
}

/// Glossy 2007 Aqua blue-crystal progress / volume bar with optional scrub diamond cursor & safe volume limit mark.
public struct IPodCrystalMeterBar: View {
    public let value: Double // 0...1
    public let showScrubDiamond: Bool
    public let isDark: Bool
    public let height: CGFloat
    public let warningTint: Bool
    public let limitMark: Double?

    public init(
        value: Double,
        showScrubDiamond: Bool = false,
        isDark: Bool = false,
        height: CGFloat = 7,
        warningTint: Bool = false,
        limitMark: Double? = nil
    ) {
        self.value = value
        self.showScrubDiamond = showScrubDiamond
        self.isDark = isDark
        self.height = height
        self.warningTint = warningTint
        self.limitMark = limitMark
    }

    public var body: some View {
        let clamped = max(0.0, min(1.0, value))
        let fillColors: [Color] = warningTint
            ? [Color(hex: "#fde68a"), Color(hex: "#f59e0b"), Color(hex: "#d97706")]
            : [Color(hex: "#7dd3fc"), Color(hex: "#2563eb"), Color(hex: "#1d4ed8")]
        GeometryReader { geo in
            let w = geo.size.width
            let fillW = max(0, w * CGFloat(clamped))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.35)
                    .fill(
                        LinearGradient(
                            colors: isDark
                                ? [Color(hex: "#0f172a"), Color(hex: "#1e293b")]
                                : [Color(hex: "#d5dbe4"), Color(hex: "#f3f6fa")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: height * 0.35)
                            .stroke(
                                warningTint
                                    ? Color(hex: "#f59e0b").opacity(0.70)
                                    : (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.22)),
                                lineWidth: warningTint ? 0.8 : 0.6
                            )
                    )

                if !showScrubDiamond {
                    RoundedRectangle(cornerRadius: height * 0.35)
                        .fill(
                            LinearGradient(
                                colors: fillColors,
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            VStack(spacing: 0) {
                                Color.white.opacity(0.45).frame(height: max(1.5, height * 0.32))
                                Spacer(minLength: 0)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: height * 0.35))
                        )
                        .frame(width: fillW)
                } else {
                    RoundedRectangle(cornerRadius: height * 0.35)
                        .fill(Color(hex: "#2563eb").opacity(0.28))
                        .frame(width: fillW)

                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#bae6fd"), Color(hex: "#1d72e8")],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(Rectangle().stroke(Color.white.opacity(0.8), lineWidth: 0.7))
                        .frame(width: height + 1.5, height: height + 1.5)
                        .rotationEffect(.degrees(45))
                        .position(x: max(height * 0.6, min(w - height * 0.6, fillW)), y: height * 0.5)
                }

                if let mark = limitMark, mark > 0.05, mark < 0.95, !showScrubDiamond {
                    Rectangle()
                        .fill(warningTint ? Color.white.opacity(0.9) : Color(hex: "#f59e0b").opacity(0.88))
                        .frame(width: 1.5, height: height + 1.0)
                        .offset(x: max(0, min(w - 1.5, w * CGFloat(mark) - 0.75)))
                }
            }
        }
        .frame(height: height)
    }
}

/// Compact amber LCD alert banner shown only when volume hits the active safe limit.
public struct IPodVolumeLimitBanner: View {
    public let limitPercent: Int
    public let compact: Bool

    public init(limitPercent: Int, compact: Bool = false) {
        self.limitPercent = limitPercent
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: compact ? 4 : 5) {
            Image(systemName: "ear.trianglebadge.exclamationmark")
                .font(.system(size: compact ? 8.5 : 10, weight: .bold))
                .foregroundColor(Color(hex: "#f59e0b"))

            VStack(alignment: .leading, spacing: 0.5) {
                Text("音量保护上限 \(limitPercent)%")
                    .font(.system(size: compact ? 8.5 : 9.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if !compact {
                    Text("右键或菜单可调整或关闭")
                        .font(.system(size: 7.5, weight: .medium))
                        .foregroundColor(Color(hex: "#fde68a").opacity(0.9))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 3.5 : 4.5)
        .background(
            RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                .fill(Color(hex: "#0b111c").opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                .stroke(Color(hex: "#f59e0b").opacity(0.78), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.4), radius: 4, y: 1.5)
        .allowsHitTesting(false)
    }
}

/// Shared right-click submenu for choosing `60% / 70% / 80% / 关闭` across all iPod skins.
public struct IPodVolumeLimitContextMenu: View {
    @ObservedObject var store: TapeAmpStore
    public var onChanged: ((IPodVolumeLimitOption) -> Void)?

    public init(store: TapeAmpStore, onChanged: ((IPodVolumeLimitOption) -> Void)? = nil) {
        self.store = store
        self.onChanged = onChanged
    }

    public var body: some View {
        Menu("音量保护（\(store.ipodVolumeLimit.shortStatusLabel)）") {
            ForEach(IPodVolumeLimitOption.allCases, id: \.self) { opt in
                Button {
                    store.ipodVolumeLimit = opt
                    onChanged?(opt)
                } label: {
                    if store.ipodVolumeLimit == opt {
                        Label(opt.menuTitle, systemImage: "checkmark")
                    } else {
                        Text(opt.menuTitle)
                    }
                }
            }
        }
    }
}

/// Classic 2007 reflective album cover art (zero animation overhead, 0 Hz static).
public struct IPodReflectiveCoverView: View {
    public let artwork: NSImage?
    public let size: CGFloat
    public let reflectionHeight: CGFloat
    public let tilted3D: Bool
    public let isDark: Bool

    public init(
        artwork: NSImage?,
        size: CGFloat,
        reflectionHeight: CGFloat = 14,
        tilted3D: Bool = false,
        isDark: Bool = false
    ) {
        self.artwork = artwork
        self.size = size
        self.reflectionHeight = reflectionHeight
        self.tilted3D = tilted3D
        self.isDark = isDark
    }

    @ViewBuilder
    private var artContent: some View {
        if let artwork {
            Image(nsImage: artwork)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipped()
        } else {
            ZStack {
                LinearGradient(
                    colors: isDark
                        ? [Color(hex: "#1e293b"), Color(hex: "#0f172a")]
                        : [Color(hex: "#cbd5e1"), Color(hex: "#94a3b8")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
            }
            .frame(width: size, height: size)
        }
    }

    public var body: some View {
        VStack(spacing: 1) {
            artContent
                .overlay(
                    Rectangle()
                        .stroke(Color.black.opacity(isDark ? 0.55 : 0.22), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(0.24), radius: 3, y: 1.5)

            if reflectionHeight > 0 {
                artContent
                    .scaleEffect(x: 1, y: -1)
                    .frame(width: size, height: reflectionHeight, alignment: .top)
                    .clipped()
                    .opacity(0.28)
                    .mask(
                        LinearGradient(
                            colors: [.black, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        }
        .rotation3DEffect(
            .degrees(tilted3D ? 16 : 0),
            axis: (x: 0, y: 1, z: 0),
            perspective: 0.45
        )
    }
}

/// Subtle LCD top glass diagonal sheen + recessed inner shadow (strictly 0 Hz).
public struct IPodLCDGlassFinishOverlay: View {
    public let cornerRadius: CGFloat
    public init(cornerRadius: CGFloat = 2) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.11), location: 0.0),
                    .init(color: Color.white.opacity(0.03), location: 0.38),
                    .init(color: Color.clear, location: 0.41),
                    .init(color: Color.clear, location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(Color.black.opacity(0.42), lineWidth: 1.0)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .allowsHitTesting(false)
    }
}

/// Strictly 0 Hz guarded 12-band compact audio spectrum view (used on Nano spectrum mode).
public struct IPodLiveMicroSpectrumView: View {
    @ObservedObject var store: TapeAmpStore
    public let accent: Color
    public let height: CGFloat

    public init(store: TapeAmpStore, accent: Color = Color(hex: "#38bdf8"), height: CGFloat = 46) {
        self.store = store
        self.accent = accent
        self.height = height
    }

    public var body: some View {
        if store.shouldAnimateVisuals && store.playbackState == .playing {
            IPodLiveMicroSpectrumActive(clock: store.clock, accent: accent, height: height)
        } else {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<12, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(accent.opacity(0.24))
                        .frame(maxWidth: .infinity)
                        .frame(height: 3)
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }
}

private struct IPodLiveMicroSpectrumActive: View {
    @ObservedObject var clock: PlaybackClockStore
    let accent: Color
    let height: CGFloat

    var body: some View {
        let bands = clock.meterSnapshot.spectrumBands
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<12, id: \.self) { idx in
                let srcIdx = min(max(0, bands.count - 1), Int(Double(idx) * Double(max(1, bands.count)) / 12.0))
                let level = bands.isEmpty ? 0.05 : Double(max(0.05, min(1.0, bands[srcIdx])))
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#bae6fd"), accent, Color(hex: "#1d4ed8")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, CGFloat(level) * height))
            }
        }
        .frame(height: height, alignment: .bottom)
    }
}

/// Clean monospaced MM:SS / H:MM:SS clock formatter shared across all 3 iPod skins.
public func ipodFormatClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%d:%02d", m, s)
}
