import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// TapeAmp CD Skins Shared Render Primitives (`Skins/CDShared/`)
// Pure visual, optical, mechanical, and headless-dock primitives shared across
// the 3 independent CD player skins (MUJI CPD-4, Discman D-50, Philips CD100).
// - Strict 0 Hz idle / occlusion guard on spinning optical discs
// - Zero family-switcher UI (each CD deck is an authentic standalone machine!)
// - Headless `ProgressControlSlot`, `VolumeControlSlot`, and `DeckCommandBus`
// - Dedicated AppKit MUJI pull-cord mouse/drag catcher (`CDMujiPullCordMouseCatcher`)
// ============================================================================

// MARK: - 1. Isolated 60fps Spinning Album CD Leaf View (STRICT 0 Hz Occlusion Guard!)

@MainActor
final class CDDiscRotationTracker {
    var accumulatedDegrees: Double = 0.0
    var lastFrameTimestamp: TimeInterval?

    func currentAngle(at date: Date, isSpinning: Bool, degreesPerSecond: Double) -> Double {
        guard isSpinning else {
            lastFrameTimestamp = nil
            return accumulatedDegrees
        }
        let now = date.timeIntervalSinceReferenceDate
        if let prev = lastFrameTimestamp {
            let dt = min(0.05, max(0.0, now - prev)) // Clamp dt so returning from sleep/occlusion never jumps!
            accumulatedDegrees = (accumulatedDegrees + degreesPerSecond * dt).truncatingRemainder(dividingBy: 360.0)
        }
        lastFrameTimestamp = now
        return accumulatedDegrees
    }

    func pauseWithoutJump() {
        lastFrameTimestamp = nil
    }
}

public struct CDOpticalAnnulusShape: Shape {
    public let holeRatio: CGFloat

    public init(holeRatio: CGFloat) {
        self.holeRatio = holeRatio
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let outer = min(rect.width, rect.height)
        let outerRect = CGRect(
            x: rect.midX - outer * 0.5,
            y: rect.midY - outer * 0.5,
            width: outer,
            height: outer
        )
        let inner = outer * holeRatio
        let innerRect = CGRect(
            x: rect.midX - inner * 0.5,
            y: rect.midY - inner * 0.5,
            width: inner,
            height: inner
        )
        path.addEllipse(in: outerRect)
        path.addEllipse(in: innerRect)
        return path
    }
}

public struct CDSpinningAlbumDiscView: View {
    public let artwork: NSImage?
    public let albumTitle: String
    public let diameter: CGFloat
    public let shouldSpin: Bool
    public let angularSpeedDegPerSec: Double
    public let isLidOpen: Bool
    public let holeRatio: CGFloat

    @State private var tracker = CDDiscRotationTracker()

    public init(
        artwork: NSImage?,
        albumTitle: String,
        diameter: CGFloat,
        shouldSpin: Bool,
        angularSpeedDegPerSec: Double,
        isLidOpen: Bool,
        holeRatio: CGFloat
    ) {
        self.artwork = artwork
        self.albumTitle = albumTitle
        self.diameter = diameter
        self.shouldSpin = shouldSpin
        self.angularSpeedDegPerSec = angularSpeedDegPerSec
        self.isLidOpen = isLidOpen
        self.holeRatio = holeRatio
    }

    public var body: some View {
        let clampedDiameter = max(24, diameter)
        let ringShape = CDOpticalAnnulusShape(holeRatio: holeRatio)

        ZStack {
            // Rotating printed disc surface — strictly 0 Hz when paused, occluded, hidden, or swapping!
            TimelineView(.animation(paused: !shouldSpin)) { timeline in
                let angle = tracker.currentAngle(
                    at: timeline.date,
                    isSpinning: shouldSpin,
                    degreesPerSecond: angularSpeedDegPerSec
                )

                ZStack {
                    if let img = artwork {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: clampedDiameter, height: clampedDiameter)
                    } else {
                        defaultSilverCDArt(diameter: clampedDiameter)
                    }

                    // Subtle concentric optical data-track micro-grooves rotating with disc
                    Circle()
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        .frame(width: clampedDiameter * 0.94, height: clampedDiameter * 0.94)
                    Circle()
                        .strokeBorder(Color.black.opacity(0.14), lineWidth: 0.7)
                        .frame(width: clampedDiameter * 0.42, height: clampedDiameter * 0.42)
                }
                .frame(width: clampedDiameter, height: clampedDiameter)
                .clipShape(ringShape, style: FillStyle(eoFill: true))
                .drawingGroup()
                .rotationEffect(.degrees(angle))
            }

            // Stationary realistic prismatic rainbow iridescence (reduced when lid is open for HD artwork clarity!)
            let sheenOpacity: Double = isLidOpen ? 0.14 : 0.25
            AngularGradient(
                stops: [
                    .init(color: Color.white.opacity(sheenOpacity * 1.15), location: 0.00),
                    .init(color: Color(hex: "#38bdf8").opacity(sheenOpacity * 0.85), location: 0.09),
                    .init(color: Color(hex: "#c084fc").opacity(sheenOpacity * 0.75), location: 0.16),
                    .init(color: Color.clear, location: 0.26),
                    .init(color: Color.clear, location: 0.46),
                    .init(color: Color(hex: "#fde047").opacity(sheenOpacity * 0.75), location: 0.54),
                    .init(color: Color(hex: "#34d399").opacity(sheenOpacity * 0.80), location: 0.61),
                    .init(color: Color.white.opacity(sheenOpacity * 1.10), location: 0.67),
                    .init(color: Color.clear, location: 0.78),
                    .init(color: Color.white.opacity(sheenOpacity * 1.15), location: 1.00)
                ],
                center: .center,
                angle: .degrees(-28)
            )
            .frame(width: clampedDiameter, height: clampedDiameter)
            .clipShape(ringShape, style: FillStyle(eoFill: true))
            .blendMode(.screen)

            // Outer chamfered polycarbonate rim sheen
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.68), Color.white.opacity(0.14), Color.black.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.0, clampedDiameter * 0.007)
                )
                .frame(width: clampedDiameter, height: clampedDiameter)

            // Clear acrylic inner clamping ring + silver mirror band + metallic center hole edge
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                Color.white.opacity(0.55),
                                Color(hex: "#94a3b8").opacity(0.45),
                                Color.white.opacity(0.68),
                                Color(hex: "#64748b").opacity(0.40),
                                Color.white.opacity(0.55)
                            ],
                            center: .center
                        ),
                        lineWidth: max(2.5, clampedDiameter * 0.048)
                    )
                    .frame(width: clampedDiameter * 0.345, height: clampedDiameter * 0.345)

                Circle()
                    .strokeBorder(Color.white.opacity(0.42), lineWidth: max(2.0, clampedDiameter * 0.056))
                    .frame(width: clampedDiameter * 0.256, height: clampedDiameter * 0.256)

                Circle()
                    .strokeBorder(Color.black.opacity(0.45), lineWidth: 1.0)
                    .frame(width: clampedDiameter * holeRatio + 1, height: clampedDiameter * holeRatio + 1)
            }
        }
        .frame(width: clampedDiameter, height: clampedDiameter)
        .onChange(of: shouldSpin) { _, spinning in
            if !spinning {
                tracker.pauseWithoutJump()
            }
        }
    }

    private func defaultSilverCDArt(diameter: CGFloat) -> some View {
        ZStack {
            AngularGradient(
                colors: [
                    Color(hex: "#e2e8f0"),
                    Color(hex: "#cbd5e1"),
                    Color(hex: "#f8fafc"),
                    Color(hex: "#94a3b8"),
                    Color(hex: "#e2e8f0")
                ],
                center: .center
            )
            Circle()
                .strokeBorder(Color.black.opacity(0.08), lineWidth: diameter * 0.08)
                .frame(width: diameter * 0.68, height: diameter * 0.68)

            VStack(spacing: 2) {
                Text("COMPACT DISC")
                    .font(.system(size: max(6.5, diameter * 0.036), weight: .black, design: .monospaced))
                    .foregroundColor(Color(hex: "#334155"))
                Text(albumTitle)
                    .font(.system(size: max(6.5, diameter * 0.038), weight: .semibold))
                    .foregroundColor(Color(hex: "#475569"))
                    .lineLimit(1)
                    .frame(maxWidth: diameter * 0.56)
            }
            .offset(y: -diameter * 0.24)

            Text("DIGITAL AUDIO · LOSSLESS")
                .font(.system(size: max(5.5, diameter * 0.028), weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: "#475569").opacity(0.8))
                .offset(y: diameter * 0.26)
        }
    }
}

// MARK: - 2. Mechanical Spindles, Status LEDs & Optical Laser Pickup

public struct CDMujiThreeBallSpindleView: View {
    public let diameter: CGFloat

    public init(diameter: CGFloat) {
        self.diameter = diameter
    }

    public var body: some View {
        let d = max(14, diameter)
        ZStack {
            // Brushed machined aluminum cylindrical center spindle
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#94a3b8")],
                        center: .topLeading,
                        startRadius: 1,
                        endRadius: d * 0.65
                    )
                )
                .overlay(Circle().stroke(Color.black.opacity(0.28), lineWidth: 0.9))
                .frame(width: d, height: d)

            // Recessed center motor shaft dot
            Circle()
                .fill(Color(hex: "#475569"))
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 0.6))
                .frame(width: d * 0.34, height: d * 0.34)

            // 3 Iconic Stainless Steel Clamping Ball Bearings at 120° intervals
            ForEach(0..<3, id: \.self) { idx in
                let rad = Double(idx) * (2.0 * .pi / 3.0) - (.pi / 2.0)
                let dist = d * 0.37
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white, Color(hex: "#cbd5e1"), Color(hex: "#64748b")],
                            center: .topLeading,
                            startRadius: 0.3,
                            endRadius: d * 0.14
                        )
                    )
                    .frame(width: max(3.5, d * 0.22), height: max(3.5, d * 0.22))
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.6)
                    .offset(x: CGFloat(cos(rad)) * dist, y: CGFloat(sin(rad)) * dist)
            }
        }
        .shadow(color: .black.opacity(0.26), radius: 2.5, y: 1)
    }
}

public struct CDCompactSpindleHub: View {
    public let diameter: CGFloat
    public let darkMetal: Bool

    public init(diameter: CGFloat, darkMetal: Bool) {
        self.diameter = diameter
        self.darkMetal = darkMetal
    }

    public var body: some View {
        let d = max(12, diameter)
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: darkMetal
                            ? [Color(hex: "#475569"), Color(hex: "#1e293b"), Color(hex: "#0f172a")]
                            : [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#64748b")],
                        center: .topLeading,
                        startRadius: 1,
                        endRadius: d * 0.62
                    )
                )
                .overlay(Circle().stroke(Color.white.opacity(darkMetal ? 0.22 : 0.65), lineWidth: 0.8))
                .frame(width: d, height: d)

            Circle()
                .fill(Color.black.opacity(darkMetal ? 0.65 : 0.35))
                .frame(width: d * 0.34, height: d * 0.34)
        }
    }
}

public struct CDStatusIndicatorLED: View {
    public let isActive: Bool
    public let isStandby: Bool
    public let activeColor: Color
    public let diameter: CGFloat

    public init(isActive: Bool, isStandby: Bool, activeColor: Color, diameter: CGFloat) {
        self.isActive = isActive
        self.isStandby = isStandby
        self.activeColor = activeColor
        self.diameter = diameter
    }

    public var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [activeColor.opacity(0.85), activeColor.opacity(0.28), Color.clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: diameter * 1.75
                        )
                    )
                    .frame(width: diameter * 3.5, height: diameter * 3.5)
            }
            Circle()
                .fill(
                    isActive
                        ? activeColor
                        : (isStandby ? Color(hex: "#f59e0b").opacity(0.65) : Color(hex: "#94a3b8").opacity(0.45))
                )
                .overlay(
                    Circle()
                        .fill(Color.white.opacity(isActive ? 0.72 : 0.25))
                        .frame(width: diameter * 0.35, height: diameter * 0.35)
                        .offset(x: -diameter * 0.16, y: -diameter * 0.16)
                )
                .frame(width: diameter, height: diameter)
        }
    }
}

public struct CDOpticalLaserBayHint: View {
    public let diameter: CGFloat
    public let isActive: Bool

    public init(diameter: CGFloat, isActive: Bool) {
        self.diameter = diameter
        self.isActive = isActive
    }

    public var body: some View {
        let d = max(24, diameter)
        ZStack {
            // Subtle optical sled slot beneath the lower-right disc radius
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.black.opacity(0.72))
                .frame(width: d * 0.11, height: d * 0.28)
                .rotationEffect(.degrees(-28))
                .offset(x: d * 0.14, y: d * 0.16)

            // Crisp optical blue laser lens dot (visible when disc lifts during swap or through clear inner ring!)
            ZStack {
                if isActive {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(hex: "#38bdf8").opacity(0.9), Color(hex: "#0284c7").opacity(0.25), Color.clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: max(6, d * 0.055)
                            )
                        )
                        .frame(width: max(12, d * 0.11), height: max(12, d * 0.11))
                }
                Circle()
                    .fill(isActive ? Color(hex: "#7dd3fc") : Color(hex: "#1e3a5f"))
                    .frame(width: max(4, d * 0.028), height: max(4, d * 0.028))
            }
            .offset(x: d * 0.13, y: d * 0.14)
        }
        .frame(width: d, height: d)
    }
}

// MARK: - 3. 3D Hinged Flip-Up Lid Modifier & Interactive Lid Tap Target

/// Animatable 3D hinge modifier (-106° around top hinge) that fades smoothly past -88°
/// so 0% of the spinning album cover or laser optics are obstructed once opened!
public struct CDFlipLid3DEffect: ViewModifier, Animatable {
    public var openProgress: Double // 0.0 = closed, 1.0 = flipped -106° open

    public init(openProgress: Double) {
        self.openProgress = openProgress
    }

    public var animatableData: Double {
        get { openProgress }
        set { openProgress = newValue }
    }

    public func body(content: Content) -> some View {
        let angle = -106.0 * openProgress
        let opacity: Double = {
            if angle >= -88.0 { return 1.0 }
            let past = (-88.0 - angle) / 16.0
            return max(0.0, 1.0 - past)
        }()

        return content
            .rotation3DEffect(
                .degrees(angle),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                anchorZ: 0,
                perspective: 0.45
            )
            .opacity(opacity)
    }
}

public struct CDLidInteractiveTarget: View {
    public let tooltip: String
    public let isCircle: Bool
    public let onSingleTap: (() -> Void)?
    public let onDoubleTap: (() -> Void)?

    @State private var isHovered: Bool = false
    @State private var isCursorPushed: Bool = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    public init(
        tooltip: String,
        isCircle: Bool,
        onSingleTap: (() -> Void)?,
        onDoubleTap: (() -> Void)?
    ) {
        self.tooltip = tooltip
        self.isCircle = isCircle
        self.onSingleTap = onSingleTap
        self.onDoubleTap = onDoubleTap
    }

    public var body: some View {
        Group {
            if isCircle {
                Circle()
                    .fill(Color.clear)
                    .contentShape(Circle())
            } else {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
            }
        }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            if onDoubleTap != nil, lastTapTime > 0, (now - lastTapTime) <= NSEvent.doubleClickInterval {
                lastTapTime = 0
                onDoubleTap?()
            } else {
                lastTapTime = now
                onSingleTap?()
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
            if hovering && !isCursorPushed {
                NSCursor.pointingHand.push()
                isCursorPushed = true
            } else if !hovering && isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .onDisappear {
            if isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .overlay(alignment: .top) {
            if isHovered {
                Text(tooltip)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .offset(y: -22)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - 4. Dedicated MUJI Elastic Pull-Cord & AppKit Mouse Catcher

public struct CDMujiElasticPullCordView: View {
    public static let extraStretchAllowance: CGFloat = 68
    /// macOS WindowServer treats borderless `isOpaque == false` window pixels with `alpha < 0.05`
    /// as click-through to the desktop wallpaper (which triggers "Click wallpaper to reveal desktop"
    /// and sweeps/hides the entire UI!). Keep the pull-cord hit capsule decisively above `0.05`.
    public static let minimumWindowServerHitAlpha: CGFloat = 0.08
    public static let hitTargetWidth: CGFloat = 40

    public let cordRestLength: CGFloat
    public let zoneHeight: CGFloat
    public let isPlaying: Bool
    public let onPullToggle: () -> Void

    @State private var pullY: CGFloat = 0.0
    @State private var pullX: CGFloat = 0.0
    @State private var isHovered: Bool = false
    @State private var isPulling: Bool = false
    @State private var crossedThreshold: Bool = false

    private let visualCanvasWidth: CGFloat = 96

    public init(
        cordRestLength: CGFloat = 44,
        zoneHeight: CGFloat = 72,
        isPlaying: Bool,
        onPullToggle: @escaping () -> Void
    ) {
        self.cordRestLength = cordRestLength
        self.zoneHeight = zoneHeight
        self.isPlaying = isPlaying
        self.onPullToggle = onPullToggle
    }

    public var body: some View {
        let totalLen = cordRestLength + max(0, pullY)
        let canvasW: CGFloat = visualCanvasWidth
        let canvasH: CGFloat = cordRestLength + Self.extraStretchAllowance

        // Interactive AppKit hit-catcher sits 100% INSIDE the VStack layout zone above the micro dock,
        // painting a subtle frosted capsule with `alpha >= minimumWindowServerHitAlpha` (0.08) so macOS
        // WindowServer NEVER passes pull-cord clicks through to the desktop wallpaper, and returning
        // `mouseDownCanMoveWindow = false` so pulling never drags the borderless window.
        // Visual cord + handle + tooltip render in an unclipped top-aligned overlay so stretching smoothly
        // extends downward past the resting zone without clipping.
        CDMujiPullCordMouseCatcher(
            onHoverChanged: { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            },
            onDragChanged: { dx, dy in
                isPulling = true
                let dampedY = min(54, max(0, dy) * 0.65)
                let dampedX = max(-18, min(18, dx * 0.28))
                pullY = dampedY
                pullX = dampedX
                if !crossedThreshold && dampedY >= 14 {
                    crossedThreshold = true
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                }
            },
            onDragEnded: { dx, dy in
                isPulling = false
                let isQuickTap = hypot(dx, dy) < 8
                let shouldToggle = isQuickTap || crossedThreshold
                crossedThreshold = false

                if isQuickTap {
                    // Crisp downward tug + bouncy spring return on single click
                    withAnimation(.easeOut(duration: 0.09)) {
                        pullY = 22
                        pullX = 0
                    }
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                    onPullToggle()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.48)) {
                            pullY = 0
                            pullX = 0
                        }
                    }
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.48)) {
                        pullY = 0
                        pullX = 0
                    }
                    if shouldToggle {
                        onPullToggle()
                    }
                }
            }
        )
        .frame(width: Self.hitTargetWidth, height: zoneHeight)
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                // Flexible 3-layer shaded matte white MUJI power cord + wall shadow
                Canvas { ctx, size in
                    let start = CGPoint(x: size.width * 0.5, y: 0)
                    let end = CGPoint(x: size.width * 0.5 + pullX, y: totalLen)
                    let ctrl = CGPoint(x: size.width * 0.5 + pullX * 0.28, y: totalLen * 0.52)

                    var shadowPath = Path()
                    shadowPath.move(to: CGPoint(x: start.x + 3.5, y: start.y + 1))
                    shadowPath.addQuadCurve(
                        to: CGPoint(x: end.x + 4.5, y: end.y + 2),
                        control: CGPoint(x: ctrl.x + 4.0, y: ctrl.y + 1.5)
                    )
                    ctx.stroke(
                        shadowPath,
                        with: .color(Color.black.opacity(0.14)),
                        style: StrokeStyle(lineWidth: 5.2, lineCap: .round)
                    )

                    var cordPath = Path()
                    cordPath.move(to: start)
                    cordPath.addQuadCurve(to: end, control: ctrl)

                    // Outer subtle matte contour
                    ctx.stroke(
                        cordPath,
                        with: .color(Color(hex: "#c9c6be")),
                        style: StrokeStyle(lineWidth: 5.4, lineCap: .round)
                    )
                    // Core MUJI off-white matte power cord
                    ctx.stroke(
                        cordPath,
                        with: .color(Color(hex: "#f7f6f2")),
                        style: StrokeStyle(lineWidth: 4.0, lineCap: .round)
                    )
                    // Subtle top-left specular thread highlight
                    var hiPath = Path()
                    hiPath.move(to: CGPoint(x: start.x - 0.8, y: start.y))
                    hiPath.addQuadCurve(
                        to: CGPoint(x: end.x - 0.8, y: end.y),
                        control: CGPoint(x: ctrl.x - 0.8, y: ctrl.y)
                    )
                    ctx.stroke(
                        hiPath,
                        with: .color(Color.white.opacity(0.85)),
                        style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
                    )
                }
                .frame(width: canvasW, height: canvasH)

                // Strain-relief grommet at exit from bottom of MUJI casing
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#e5e3dc"), Color(hex: "#f8f7f3"), Color(hex: "#d2cfc6")],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 9, height: 10)
                    .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(Color.black.opacity(0.12), lineWidth: 0.6))

                // Tactile Cylindrical Pull Weight / Switch Handle at cord tip
                let highlightActive = isHovered || isPulling || crossedThreshold
                ZStack {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#ffffff"), Color(hex: "#f1efe9"), Color(hex: "#dcd9d0")],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    crossedThreshold
                                        ? Color(hex: "#d97706")
                                        : (highlightActive ? Color(hex: "#d97706").opacity(0.75) : Color.black.opacity(0.14)),
                                    lineWidth: crossedThreshold ? 1.6 : (highlightActive ? 1.2 : 0.7)
                                )
                        )
                        .frame(width: 11, height: 22)
                        .shadow(
                            color: crossedThreshold ? Color(hex: "#d97706").opacity(0.35) : .black.opacity(0.18),
                            radius: crossedThreshold ? 5 : 3,
                            x: 1.5,
                            y: 2
                        )

                    Circle()
                        .fill(isPlaying ? Color(hex: "#22c55e") : Color(hex: "#94a3b8").opacity(0.55))
                        .frame(width: 3.5, height: 3.5)
                }
                .scaleEffect(isPulling ? 1.06 : (isHovered ? 1.03 : 1.0))
                .offset(x: pullX, y: totalLen - 6)

                // Crisp hover/pull tooltip beside the cord handle
                if isHovered || isPulling {
                    let tipText: String = {
                        if crossedThreshold {
                            return isPlaying ? "松开 · 暂停播放" : "松开 · 开始播放"
                        }
                        return isPlaying ? "下拉或点击 · 暂停" : "下拉或点击 · 播放"
                    }()
                    Text(tipText)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.black.opacity(0.84)))
                        .shadow(color: .black.opacity(0.32), radius: 4, y: 2)
                        .offset(x: pullX + 76, y: totalLen - 4)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .frame(width: canvasW, height: canvasH, alignment: .top)
            .allowsHitTesting(false)
        }
    }
}

/// Dedicated AppKit mouse/drag catcher for the MUJI pull-cord:
/// blocks `NSWindow.isMovableByWindowBackground`, accepts first-mouse clicks,
/// and tracks screen-space drag deltas smoothly even if the pointer stretches past the cord bounds.
public struct CDMujiPullCordMouseCatcher: NSViewRepresentable {
    public let onHoverChanged: (Bool) -> Void
    public let onDragChanged: (CGFloat, CGFloat) -> Void
    public let onDragEnded: (CGFloat, CGFloat) -> Void

    public init(
        onHoverChanged: @escaping (Bool) -> Void,
        onDragChanged: @escaping (CGFloat, CGFloat) -> Void,
        onDragEnded: @escaping (CGFloat, CGFloat) -> Void
    ) {
        self.onHoverChanged = onHoverChanged
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    public func makeNSView(context: Context) -> CDMujiPullCordNSView {
        let view = CDMujiPullCordNSView()
        view.onHoverChanged = onHoverChanged
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        return view
    }

    public func updateNSView(_ nsView: CDMujiPullCordNSView, context: Context) {
        nsView.onHoverChanged = onHoverChanged
        nsView.onDragChanged = onDragChanged
        nsView.onDragEnded = onDragEnded
    }
}

public final class CDMujiPullCordNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onDragChanged: ((CGFloat, CGFloat) -> Void)?
    var onDragEnded: ((CGFloat, CGFloat) -> Void)?

    private var hoverArea: NSTrackingArea?
    private var isDragging = false
    private var isMouseInside = false
    private var dragStartScreen: NSPoint = .zero

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    public override var mouseDownCanMoveWindow: Bool { false }
    public override var isOpaque: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func hitCapsulePath(in rect: NSRect) -> NSBezierPath {
        let inset = rect.insetBy(dx: 1, dy: 1)
        let radius = min(inset.width, inset.height) * 0.5
        return NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        let local = convert(point, from: superview)
        return hitCapsulePath(in: bounds).contains(local) ? self : nil
    }

    public override func draw(_ dirtyRect: NSRect) {
        // Paint a subtle translucent capsule decisively above macOS WindowServer's ~0.05 click-through
        // alpha threshold so clicking anywhere inside the pull-cord zone is ALWAYS captured by TapeAmp
        // and NEVER leaks through to the desktop wallpaper ("Click wallpaper to reveal desktop").
        let active = isMouseInside || isDragging
        let fillAlpha = max(CDMujiElasticPullCordView.minimumWindowServerHitAlpha, active ? 0.20 : 0.085)
        let path = hitCapsulePath(in: bounds)
        NSColor(calibratedWhite: 0.92, alpha: fillAlpha).setFill()
        path.fill()
        if active {
            NSColor(calibratedWhite: 0.15, alpha: 0.14).setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && isDragging {
            isDragging = false
            isMouseInside = false
            onHoverChanged?(false)
        }
        needsDisplay = true
    }

    public override func layout() {
        super.layout()
        needsDisplay = true
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    private func updateHover(for event: NSEvent) {
        let localPt = convert(event.locationInWindow, from: nil)
        let inside = hitCapsulePath(in: bounds).contains(localPt)
        if inside != isMouseInside {
            isMouseInside = inside
            needsDisplay = true
            onHoverChanged?(inside)
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        updateHover(for: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        updateHover(for: event)
    }

    public override func mouseExited(with event: NSEvent) {
        if isMouseInside {
            isMouseInside = false
            needsDisplay = true
        }
        if !isDragging {
            onHoverChanged?(false)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let localPt = convert(event.locationInWindow, from: nil)
        guard hitCapsulePath(in: bounds).contains(localPt) else { return }
        isDragging = true
        isMouseInside = true
        dragStartScreen = NSEvent.mouseLocation
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        NSCursor.closedHand.set()
        onDragChanged?(0, 0)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartScreen.x
        let dy = dragStartScreen.y - current.y // AppKit screen Y is upward; pulling down yields dy > 0
        onDragChanged?(dx, dy)
    }

    public override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartScreen.x
        let dy = dragStartScreen.y - current.y
        window?.invalidateCursorRects(for: self)
        let localPt = convert(event.locationInWindow, from: nil)
        let inside = hitCapsulePath(in: bounds).contains(localPt)
        isMouseInside = inside
        needsDisplay = true
        if inside {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
            onHoverChanged?(false)
        }
        onDragEnded?(dx, dy)
    }
}

// MARK: - 5. Hardware-Matched Micro Control Dock (Stage 1 Headless Slots · ZERO Family Switcher!)

/// Standalone CD micro control dock fitting cleanly inside the 432px bare hardware chassis.
/// Uses Stage 1 `ProgressControlSlot`, `VolumeControlSlot`, and `DeckCommandBus` exclusively.
public struct CDDeckMicroControlDock: View {
    @ObservedObject public var store: TapeAmpStore
    public let material: HardwareMaterialProfile
    public let accentColor: Color
    public let isDarkDesk: Bool
    public let onVolumeChanged: ((Float) -> Void)?

    public init(
        store: TapeAmpStore,
        material: HardwareMaterialProfile,
        accentColor: Color,
        isDarkDesk: Bool,
        onVolumeChanged: ((Float) -> Void)? = nil
    ) {
        self.store = store
        self.material = material
        self.accentColor = accentColor
        self.isDarkDesk = isDarkDesk
        self.onVolumeChanged = onVolumeChanged
    }

    public var body: some View {
        let bus = store.commandBus
        let trackBg: Color = material.isShellLight ? Color.black.opacity(0.14) : Color.white.opacity(0.16)

        VStack(spacing: 4) {
            // Row 1: Isolated Headless Progress Scrubber (ONLY ProgressControlSlot observes clock!)
            CDProgressScrubberBar(
                clock: store.clock,
                commandBus: bus,
                accent: accentColor,
                trackBg: trackBg,
                textColor: material.keycapText
            )

            // Row 2: Pure Standalone Playback Controls (Zero family switcher!)
            HStack(spacing: 5) {
                // Prev / Play-Pause / Next micro transport cluster
                HStack(spacing: 2) {
                    Button(action: { bus.previousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(material.keycapActiveText.opacity(0.85))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("上一曲")

                    Button(action: { bus.playPause() }) {
                        Image(systemName: bus.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(accentColor)
                            .frame(width: 22, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(bus.isPlaying ? "暂停" : "播放")

                    Button(action: { bus.nextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(material.keycapActiveText.opacity(0.85))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("下一曲")
                }
                .padding(.horizontal, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(material.keycapBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(material.keycapBorder, lineWidth: 0.75)
                        )
                )

                // Shuffle & Repeat
                HStack(spacing: 2) {
                    Button(action: { bus.toggleShuffle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(bus.isShuffled ? accentColor : material.keycapText.opacity(0.75))
                            .frame(width: 19, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(bus.isShuffled ? "随机播放：开启" : "随机播放：关闭")

                    Button(action: { bus.cycleRepeatMode() }) {
                        Image(systemName: bus.repeatMode.icon)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(bus.repeatMode == .off ? material.keycapText.opacity(0.75) : accentColor)
                            .frame(width: 19, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("循环模式：\(bus.repeatMode.rawValue)")
                }

                // Favorite heart (only shown in Solo Bare Hardware mode to avoid duplicating the Companion top bezel!)
                if store.isHardwarePeripheralHidden {
                    Button(action: { bus.toggleFavorite() }) {
                        Image(systemName: bus.isCurrentTrackFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(bus.isCurrentTrackFavorite ? Color(hex: "#f43f5e") : material.keycapText.opacity(0.78))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(bus.currentTrack == nil)
                    .help(bus.isCurrentTrackFavorite ? "取消红心收藏" : "红心收藏")
                }

                // Compact EQ / DAC Icon Button
                Button(action: { bus.openEQ() }) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(bus.isEQEnabled ? accentColor : material.keycapText.opacity(0.85))
                            .frame(width: 22, height: 20)

                        if bus.isEQEnabled {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 4, height: 4)
                                .shadow(color: accentColor.opacity(0.85), radius: 2)
                                .offset(x: -2, y: 2)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(bus.isEQEnabled ? material.keycapActiveBg : material.keycapBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .stroke(bus.isEQEnabled ? accentColor.opacity(0.55) : material.keycapBorder, lineWidth: 0.75)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(bus.isEQEnabled ? "均衡器：\(store.activeEQShortLabel)（点击设置）" : "均衡器与高解析 DAC 设置")

                // Desktop lyrics toggle ([词]) — shown only in Solo mode to prevent duplication beside Companion bezel
                if store.isHardwarePeripheralHidden {
                    CDDesktopLyricsButton(
                        store: store,
                        accent: accentColor,
                        secondaryText: material.keycapText
                    )
                }

                Spacer(minLength: 4)

                // Headless 1:1 CoreAudio Volume Slider + Mute (zero window drag, scroll-wheel ready!)
                CDHeadlessVolumeCluster(
                    store: store,
                    accent: accentColor,
                    secondaryText: material.keycapText,
                    sliderWidth: 74,
                    onVolumeChanged: onVolumeChanged
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(HardwareSurfaceBackdrop(material: material, cornerRadius: 10))
        .shadow(color: .black.opacity(isDarkDesk ? 0.38 : 0.20), radius: 11, x: 0, y: 6)
        .shadow(color: .black.opacity(isDarkDesk ? 0.18 : 0.10), radius: 2.5, x: 0, y: 1.5)
    }
}

/// Isolated headless scrubber leaf wrapping Stage 1 `ProgressControlSlot`.
/// ONLY this tiny leaf observes `PlaybackClockStore` (0 Hz impact on parent deck & siblings).
private struct CDProgressScrubberBar: View {
    @ObservedObject var clock: PlaybackClockStore
    let commandBus: DeckCommandBus
    let accent: Color
    let trackBg: Color
    let textColor: Color

    @State private var displayedTime: Double? = nil

    var body: some View {
        HStack(spacing: 7) {
            Text(cdFormatClock(displayedTime ?? clock.currentTime))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(textColor)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)

            ProgressControlSlot(
                clock: clock,
                commandBus: commandBus,
                inset: 5.25
            ) { state in
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let active = state.isHovered || state.isDragging
                    let knobD: CGFloat = active ? 10.5 : 7.5
                    let travel = max(1, w - knobD)
                    let knobX = state.progress * travel
                    let fillW: CGFloat = state.progress <= 0.001 ? 0 : (state.progress >= 0.999 ? w : knobX + knobD * 0.5)

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(trackBg)
                            .frame(height: active ? 4.5 : 3.2)

                        Capsule()
                            .fill(accent)
                            .frame(width: max(0, fillW), height: active ? 4.5 : 3.2)

                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().stroke(accent.opacity(0.65), lineWidth: 0.8))
                            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                            .frame(width: knobD, height: knobD)
                            .offset(x: knobX)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        if let preview = state.previewTime, let hoverFrac = state.hoverProgress, active {
                            let badgeX = max(18, min(w - 18, hoverFrac * w))
                            Text(cdFormatClock(preview))
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .monospacedDigit()
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.black.opacity(0.84)))
                                .position(x: badgeX, y: -9)
                                .allowsHitTesting(false)
                        }
                    }
                    .onChange(of: state.currentTime) { _, newTime in
                        displayedTime = newTime
                    }
                }
                .frame(height: 16)
            }

            Text(cdFormatClock(clock.duration))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(textColor.opacity(0.85))
                .monospacedDigit()
                .frame(width: 34, alignment: .leading)
        }
    }
}

/// Composite mute button + non-window-draggable full-travel volume track powered by Stage 1 `VolumeControlSlot`.
private struct CDHeadlessVolumeCluster: View {
    @ObservedObject var store: TapeAmpStore
    let accent: Color
    let secondaryText: Color
    var sliderWidth: CGFloat = 74
    let onVolumeChanged: ((Float) -> Void)?

    @State private var isTrackHovered: Bool = false
    @State private var isTrackDragging: Bool = false

    var body: some View {
        VolumeControlSlot(
            commandBus: store.commandBus,
            interactiveTrack: false,
            onVolumeChanged: onVolumeChanged
        ) { state in
            let active = isTrackHovered || isTrackDragging
            let clamped = Double(state.volume)

            HStack(spacing: 5) {
                Button(action: state.toggleMute) {
                    Image(systemName: state.speakerSymbolName)
                        .font(.system(size: 11))
                        .foregroundColor(state.isMuted ? Color(hex: "#f43f5e") : secondaryText)
                        .frame(width: 16, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("音量 \(state.percentage)%（点击静音 / 恢复）")

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let knobD: CGFloat = active ? 10 : 8
                    let travel = max(1, w - knobD)
                    let knobX = clamped * travel
                    let fillW: CGFloat = clamped <= 0.001 ? 0 : (clamped >= 0.999 ? w : knobX + knobD * 0.5)

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(secondaryText.opacity(0.24))
                            .frame(height: 4)
                        Capsule()
                            .fill(accent)
                            .frame(width: max(0, fillW), height: 4)
                        Circle()
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.3), radius: 1.8, y: 0.8)
                            .frame(width: knobD, height: knobD)
                            .offset(x: knobX)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(
                        VolumeTrackInteractionOverlay(
                            store: store,
                            inset: knobD * 0.5,
                            enableScrollWheel: true,
                            onHoverChanged: { isTrackHovered = $0 },
                            onDraggingChanged: { isTrackDragging = $0 },
                            onVolumeChanged: onVolumeChanged
                        )
                    )
                }
                .frame(width: sliderWidth, height: 18)
                .help("调节系统音量 \(state.percentage)%")
            }
        }
    }
}

public struct CDDesktopLyricsButton: View {
    @ObservedObject public var store: TapeAmpStore
    public let accent: Color
    public let secondaryText: Color

    public init(store: TapeAmpStore, accent: Color, secondaryText: Color) {
        self.store = store
        self.accent = accent
        self.secondaryText = secondaryText
    }

    public var body: some View {
        let bus = store.commandBus
        let active = bus.showDesktopLyrics
        Button(action: { bus.toggleDesktopLyrics() }) {
            Text("词")
                .font(.system(size: 10.5, weight: active ? .bold : .medium))
                .foregroundColor(active ? accent : secondaryText)
                .frame(width: 22, height: 20)
                .background(active ? accent.opacity(0.15) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(active ? accent.opacity(0.75) : secondaryText.opacity(0.45), lineWidth: 1.0)
                )
                .cornerRadius(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(active ? "关闭桌面歌词（右键更多选项）" : "开启桌面歌词（右键更多选项）")
        .contextMenu {
            Toggle("桌面悬浮歌词", isOn: $store.showDesktopLyrics)
            Toggle("锁定桌面歌词穿透", isOn: $store.desktopLyricsLocked)
                .disabled(!store.showDesktopLyrics)
            Divider()
            Toggle("顶部菜单栏歌词", isOn: $store.showMenuBarLyrics)
        }
    }
}

/// Auto-fading Volume OSD pill driven by `MediaSwapCoordinator` (strictly 0 Hz when hidden).
public struct CDVolumeOSDBadge: View {
    @ObservedObject public var coordinator: MediaSwapCoordinator
    public let accentColor: Color
    public let isDark: Bool

    public init(coordinator: MediaSwapCoordinator, accentColor: Color, isDark: Bool) {
        self.coordinator = coordinator
        self.accentColor = accentColor
        self.isDark = isDark
    }

    public var body: some View {
        if coordinator.volumeOSDVisible, let vol = coordinator.volumeOSDValue {
            let clamped = max(0, min(1, Double(vol)))
            let pct = Int((clamped * 100).rounded())
            let symbol: String = {
                if clamped <= 0.001 { return "speaker.slash.fill" }
                if clamped < 0.34 { return "speaker.wave.1.fill" }
                if clamped < 0.68 { return "speaker.wave.2.fill" }
                return "speaker.wave.3.fill"
            }()

            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(clamped <= 0.001 ? Color(hex: "#f43f5e") : accentColor)
                    .frame(width: 14)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                        Capsule()
                            .fill(accentColor)
                            .frame(width: max(0, geo.size.width * clamped))
                    }
                }
                .frame(width: 58, height: 4)

                Text(String(format: "%3d%%", pct))
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.black.opacity(isDark ? 0.86 : 0.78))
                    .overlay(Capsule().stroke(accentColor.opacity(0.45), lineWidth: 0.8))
            )
            .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
            .allowsHitTesting(false)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
        }
    }
}

/// Static 0 Hz chassis shadow backdrop matching the exact PNG alpha silhouette (or fallback plate)
/// so drop shadows stay cleanly beneath the chassis without double-shadowing 3D lids or tooltips.
public struct CDHardwareChassisShadowBackdrop<FallbackShape: View>: View {
    public let plateImage: NSImage?
    public let isDarkDesk: Bool
    @ViewBuilder public let fallbackSilhouette: () -> FallbackShape

    public init(
        plateImage: NSImage?,
        isDarkDesk: Bool,
        @ViewBuilder fallbackSilhouette: @escaping () -> FallbackShape
    ) {
        self.plateImage = plateImage
        self.isDarkDesk = isDarkDesk
        self.fallbackSilhouette = fallbackSilhouette
    }

    public var body: some View {
        Group {
            if let img = plateImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                fallbackSilhouette()
            }
        }
        .shadow(
            color: Color.black.opacity(isDarkDesk ? 0.38 : 0.20),
            radius: 14,
            x: 0,
            y: 8
        )
        .shadow(
            color: Color.black.opacity(isDarkDesk ? 0.18 : 0.10),
            radius: 3.5,
            x: 0,
            y: 2
        )
        .allowsHitTesting(false)
    }
}

// MARK: - 6. Shared Mini CD Capsule Shell (Headless ProgressControlSlot + DeckCommandBus)

public struct CDMiniCapsuleShell: View {
    @ObservedObject public var store: TapeAmpStore
    public let modelTitle: String
    public let fallbackDiscLabel: String
    public let accentColor: Color
    public let bgSurface: Color
    public let isDark: Bool

    public init(
        store: TapeAmpStore,
        modelTitle: String,
        fallbackDiscLabel: String,
        accentColor: Color,
        bgSurface: Color,
        isDark: Bool
    ) {
        self.store = store
        self.modelTitle = modelTitle
        self.fallbackDiscLabel = fallbackDiscLabel
        self.accentColor = accentColor
        self.bgSurface = bgSurface
        self.isDark = isDark
    }

    private var primaryText: Color {
        isDark ? Color(hex: "#f8fafc") : Color(hex: "#1e293b")
    }

    private var secondaryText: Color {
        isDark ? Color(hex: "#94a3b8") : Color(hex: "#64748b")
    }

    private var borderLine: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    public var body: some View {
        let bus = store.commandBus

        VStack(spacing: 0) {
            // Top-Edge Interactive Draggable Progress Hairline (Stage 1 ProgressControlSlot)
            ProgressControlSlot(
                clock: store.clock,
                commandBus: bus,
                inset: 0,
                seekDuringDrag: true
            ) { state in
                GeometryReader { geo in
                    let h: CGFloat = (state.isHovered || state.isDragging) ? 5.0 : 2.8
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(borderLine)
                            .frame(height: h)
                        Rectangle()
                            .fill(accentColor)
                            .frame(width: geo.size.width * state.progress, height: h)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(height: 6)

            HStack(spacing: 10) {
                // Spinning Circular Album CD (Strict 0 Hz when paused/occluded!)
                Button(action: { bus.playPause() }) {
                    ZStack {
                        CDSpinningAlbumDiscView(
                            artwork: store.currentArtworkImage,
                            albumTitle: store.currentTrack?.album ?? fallbackDiscLabel,
                            diameter: 54,
                            shouldSpin: store.shouldAnimateVisuals,
                            angularSpeedDegPerSec: 52.0,
                            isLidOpen: true,
                            holeRatio: 0.175
                        )
                        CDCompactSpindleHub(diameter: 10, darkMetal: isDark)
                    }
                    .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.18), radius: 5, y: 2)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(bus.isPlaying ? "暂停播放" : "开始播放")

                // Track Info + Isolated Live Clock
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.currentTrack?.title ?? modelTitle)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(primaryText)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(store.currentTrack?.artist ?? modelTitle)
                            .font(.system(size: 10.5))
                            .foregroundColor(secondaryText)
                            .lineLimit(1)

                        CDMiniClockReadout(clock: store.clock, color: accentColor)
                    }
                }
                .frame(minWidth: 72, alignment: .leading)

                Spacer(minLength: 4)

                // Compact Capsule Controls: Heart, Prev/Play-Pause/Next, [词], Mute, Restore
                HStack(spacing: 6) {
                    if bus.currentTrack != nil {
                        Button(action: { bus.toggleFavorite() }) {
                            Image(systemName: bus.isCurrentTrackFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 12))
                                .foregroundColor(bus.isCurrentTrackFavorite ? Color(hex: "#f43f5e") : secondaryText)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(bus.isCurrentTrackFavorite ? "取消红心收藏" : "红心收藏")
                    }

                    Button(action: { bus.previousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(primaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一曲")

                    Button(action: { bus.playPause() }) {
                        Image(systemName: bus.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 25))
                            .foregroundColor(accentColor)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(bus.isPlaying ? "暂停" : "播放")

                    Button(action: { bus.nextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(primaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一曲")

                    CDDesktopLyricsButton(
                        store: store,
                        accent: accentColor,
                        secondaryText: secondaryText
                    )

                    Button(action: { bus.toggleMute() }) {
                        Image(systemName: bus.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundColor(bus.isMuted ? Color(hex: "#f43f5e") : secondaryText)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(bus.isMuted ? "恢复音量" : "静音")

                    Rectangle()
                        .fill(borderLine)
                        .frame(width: 1, height: 18)

                    Button(action: { bus.toggleMiniPlayer() }) {
                        Image(systemName: "pip.exit")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(primaryText.opacity(0.82))
                            .frame(width: 24, height: 24)
                            .background(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("还原主窗口 (⌘⇧M)")
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(bgSurface)
        .preferredColorScheme(isDark ? .dark : .light)
        .ignoresSafeArea()
    }
}

private struct CDMiniClockReadout: View {
    @ObservedObject var clock: PlaybackClockStore
    let color: Color

    var body: some View {
        Text(cdFormatClock(clock.currentTime))
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundColor(color.opacity(0.9))
            .monospacedDigit()
            .fixedSize()
    }
}

// MARK: - 7. Shared Normalized Geometry & Formatting Helpers

public func cdNormalizedDiscRect(center: CGPoint, diameterRatioW: CGFloat, aspectRatio: CGFloat) -> CGRect {
    let safeAspect = max(0.1, aspectRatio)
    let w = diameterRatioW
    let h = diameterRatioW * safeAspect
    return CGRect(x: center.x - w * 0.5, y: center.y - h * 0.5, width: w, height: h)
}

public func cdFormatClock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    return String(format: "%02d:%02d", total / 60, total % 60)
}

public func cdCompactSpecLabel(track: TrackRecord?, format: AudioStreamFormat?) -> String {
    if let fmt = format {
        if fmt.isDSD && fmt.dsdMultiplier > 0 {
            return "DSD\(fmt.dsdMultiplier)"
        }
        let khz = fmt.sampleRate % 1000 == 0
            ? "\(fmt.sampleRate / 1000)"
            : String(format: "%.1f", Double(fmt.sampleRate) / 1000.0)
        return "\(fmt.bitsPerSample)/\(khz)"
    }
    if let trk = track {
        if trk.format == "DSF" || trk.format == "DFF" {
            let mult = max(64, Int((Double(trk.sampleRate) / 44100.0).rounded()))
            return "DSD\(mult)"
        }
        let khz = trk.sampleRate % 1000 == 0
            ? "\(trk.sampleRate / 1000)"
            : String(format: "%.1f", Double(trk.sampleRate) / 1000.0)
        return "\(trk.bitDepth)/\(khz)"
    }
    return "16/44.1"
}
