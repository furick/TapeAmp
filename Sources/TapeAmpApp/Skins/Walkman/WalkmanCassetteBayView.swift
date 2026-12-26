import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// Walkman HD Plate — Recessed Mechanical Cassette Bay, Realistic Cassette Shell,
// Isolated 0 Hz-Guarded Twin Rotating Reels, Glass Specular Overlay & Power LED
// ============================================================================

/// Immutable display snapshot for the cassette currently seated in the bay.
/// Held steady during `.ejecting` so the outgoing album slides out before the incoming
/// album's cassette glides in during `.inserting`.
struct WalkmanCassetteDisplayInfo {
    var artwork: NSImage?
    var primaryColor: Color
    var title: String
    var subtitle: String
    var specTag: String
    var albumKey: String

    static let empty = WalkmanCassetteDisplayInfo(
        artwork: nil,
        primaryColor: Color(red: 0.16, green: 0.22, blue: 0.34),
        title: "未装入磁带",
        subtitle: "拖入音频或打开曲库装带",
        specTag: "SIDE A · CrO₂",
        albumKey: ""
    )

    @MainActor
    static func from(store: TapeAmpStore) -> WalkmanCassetteDisplayInfo {
        guard let track = store.currentTrack else {
            return .empty
        }
        let subtitle: String
        if !track.artist.isEmpty && !track.album.isEmpty {
            subtitle = "\(track.artist) · \(track.album)"
        } else if !track.artist.isEmpty {
            subtitle = track.artist
        } else {
            subtitle = track.album
        }
        return WalkmanCassetteDisplayInfo(
            artwork: store.currentArtworkImage,
            primaryColor: store.ambientPrimaryColor,
            title: track.title.isEmpty ? "未命名曲目" : track.title,
            subtitle: subtitle,
            specTag: makeSpecTag(for: track),
            albumKey: track.album
        )
    }

    static func makeSpecTag(for track: TrackRecord) -> String {
        if track.format == "DSF" || track.format == "DFF" {
            let mult = max(64, Int((Double(track.sampleRate) / 44100.0).rounded()))
            return "SIDE A · DSD\(mult)"
        }
        let sr = max(8000, track.sampleRate)
        let khz = sr % 1000 == 0
            ? "\(sr / 1000)"
            : String(format: "%.1f", Double(sr) / 1000.0)
        return "SIDE A · \(track.bitDepth)/\(khz)"
    }
}

// MARK: - 1. Complete Recessed Cassette Bay (Sits BEHIND the Cutout HD Plate)

struct WalkmanCassetteBayView: View {
    let clock: PlaybackClockStore
    let displayInfo: WalkmanCassetteDisplayInfo
    let isDay: Bool
    let isPlaying: Bool
    let shouldAnimate: Bool
    let isSwapping: Bool
    let isDoorDetached: Bool
    let headEngaged: Bool

    var body: some View {
        GeometryReader { geo in
            let w = max(60, geo.size.width)
            let h = max(40, geo.size.height)

            ZStack {
                // Rear static mechanical anodized deck chamber + retractable Permalloy head carriage
                WalkmanMechanicalWellView(isDay: isDay, headEngaged: headEngaged)
                    .frame(width: w, height: h)

                // When the 3D hinged door is closed & seated, the cassette sits recessed BEHIND the HD cutout bezel
                // for razor-sharp edge depth. When the door flips open or swaps, the cassette rides inside the
                // unclipped 3D hinged door pocket in `overlayLayer` so it visibly rises out of the angled lid!
                if !isDoorDetached {
                    WalkmanCassetteShellView(
                        clock: clock,
                        displayInfo: displayInfo,
                        isDay: isDay,
                        isPlaying: isPlaying,
                        shouldAnimate: shouldAnimate,
                        isSwapping: isSwapping
                    )
                    .frame(width: w * 0.935, height: h * 0.915)
                    .offset(y: -h * 0.012)
                    .shadow(color: .black.opacity(0.62), radius: 7, x: 0, y: 4)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 2. Static Mechanical Recessed Interior Well (0 Hz Offscreen Cached)

struct WalkmanMechanicalWellView: View {
    let isDay: Bool
    var headEngaged: Bool = true

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let w = size.width
                let h = size.height

                // 1. Deep anodized gunmetal chamber floor
                let floorRect = CGRect(origin: .zero, size: size)
                ctx.fill(
                    Path(floorRect),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(hex: "#090c11"),
                            Color(hex: "#131923"),
                            Color(hex: "#0d1118"),
                            Color(hex: "#07090d")
                        ]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )

                // Subtle horizontal brushed-gunmetal backplate lines
                for y in stride(from: 4.0, to: h, by: 4.0) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: w, y: y))
                    ctx.stroke(line, with: .color(.white.opacity(0.018)), lineWidth: 0.6)
                }

                // 2. Left & right vertical cassette guide rails
                let railW = w * 0.028
                let leftRail = CGRect(x: w * 0.012, y: h * 0.05, width: railW, height: h * 0.86)
                let rightRail = CGRect(x: w - w * 0.012 - railW, y: h * 0.05, width: railW, height: h * 0.86)
                for rail in [leftRail, rightRail] {
                    ctx.fill(Path(roundedRect: rail, cornerRadius: 2), with: .color(Color(hex: "#1d2430")))
                    ctx.stroke(Path(roundedRect: rail, cornerRadius: 2), with: .color(.white.opacity(0.08)), lineWidth: 0.7)
                }

                // 3. Recessed motor plate & twin brass-ringed drive spindles (exposed cleanly when door opens!)
                let plateRect = CGRect(x: w * 0.14, y: h * 0.24, width: w * 0.72, height: h * 0.50)
                ctx.fill(
                    Path(roundedRect: plateRect, cornerRadius: 8),
                    with: .color(Color.black.opacity(0.32))
                )
                ctx.stroke(
                    Path(roundedRect: plateRect, cornerRadius: 8),
                    with: .color(Color.white.opacity(0.06)),
                    lineWidth: 0.8
                )

                let spindleY = h * 0.525
                let spindleCenters = [CGPoint(x: w * 0.305, y: spindleY), CGPoint(x: w * 0.695, y: spindleY)]
                let spindleOuterR = min(w, h) * 0.095
                let spindleInnerR = spindleOuterR * 0.48
                for c in spindleCenters {
                    let outerRect = CGRect(x: c.x - spindleOuterR, y: c.y - spindleOuterR, width: spindleOuterR * 2, height: spindleOuterR * 2)
                    ctx.fill(
                        Path(ellipseIn: outerRect),
                        with: .radialGradient(
                            Gradient(colors: [Color(hex: "#333d4d"), Color(hex: "#1a202b"), Color(hex: "#0c1017")]),
                            center: c,
                            startRadius: 2,
                            endRadius: spindleOuterR
                        )
                    )
                    ctx.stroke(Path(ellipseIn: outerRect), with: .color(Color(hex: isDay ? "#64748b" : "#b8964c").opacity(0.45)), lineWidth: 1.0)

                    let innerRect = CGRect(x: c.x - spindleInnerR, y: c.y - spindleInnerR, width: spindleInnerR * 2, height: spindleInnerR * 2)
                    ctx.fill(Path(ellipseIn: innerRect), with: .color(Color(hex: "#94a3b8").opacity(0.82)))
                    for i in 0..<6 {
                        let angle = Double(i) * (.pi / 3.0)
                        let cosA = CGFloat(cos(angle))
                        let sinA = CGFloat(sin(angle))
                        var tooth = Path()
                        tooth.move(to: CGPoint(x: c.x + cosA * spindleInnerR * 0.6, y: c.y + sinA * spindleInnerR * 0.6))
                        tooth.addLine(to: CGPoint(x: c.x + cosA * spindleInnerR * 1.18, y: c.y + sinA * spindleInnerR * 1.18))
                        ctx.stroke(tooth, with: .color(Color(hex: "#e2e8f0").opacity(0.92)), lineWidth: 1.5)
                    }
                    let shaftR = spindleInnerR * 0.35
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: c.x - shaftR, y: c.y - shaftR, width: shaftR * 2, height: shaftR * 2)),
                        with: .color(Color(hex: "#0f172a"))
                    )
                }
            }
            .drawingGroup()

            // 4. Lower Retractable Mechanical Head Carriage: Permalloy Stereo Head + Twin Pinch Rollers
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let carriageY = h * 0.855
                let carriageH = h * 0.145
                let carriageRect = CGRect(x: w * 0.05, y: carriageY, width: w * 0.90, height: carriageH)
                ctx.fill(
                    Path(roundedRect: carriageRect, cornerRadius: 4),
                    with: .linearGradient(
                        Gradient(colors: [Color(hex: "#181d26"), Color(hex: "#0b0e14")]),
                        startPoint: CGPoint(x: 0, y: carriageY),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )
                ctx.stroke(Path(roundedRect: carriageRect, cornerRadius: 4), with: .color(.white.opacity(0.08)), lineWidth: 0.7)

                let rollerR = min(w, h) * 0.048
                let rollerY = carriageY + carriageH * 0.50
                for rx in [w * 0.24, w * 0.76] {
                    let rRect = CGRect(x: rx - rollerR, y: rollerY - rollerR, width: rollerR * 2, height: rollerR * 2)
                    ctx.fill(Path(ellipseIn: rRect), with: .color(Color(hex: "#1e2024")))
                    ctx.stroke(Path(ellipseIn: rRect), with: .color(.white.opacity(0.16)), lineWidth: 0.9)
                    let hubR = rollerR * 0.44
                    let hubRect = CGRect(x: rx - hubR, y: rollerY - hubR, width: hubR * 2, height: hubR * 2)
                    ctx.fill(
                        Path(ellipseIn: hubRect),
                        with: .color(isDay ? Color(hex: "#cbd5e1") : Color(hex: "#d4af37").opacity(0.88))
                    )
                    let pinR = rollerR * 0.16
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: rx - pinR, y: rollerY - pinR, width: pinR * 2, height: pinR * 2)),
                        with: .color(Color(hex: "#0f172a"))
                    )
                }

                let headW = w * 0.18
                let headH = carriageH * 0.76
                let headRect = CGRect(x: (w - headW) * 0.5, y: carriageY + carriageH * 0.12, width: headW, height: headH)
                ctx.fill(
                    Path(roundedRect: headRect, cornerRadius: 3),
                    with: .linearGradient(
                        Gradient(colors: [Color(hex: "#e2e8f0"), Color(hex: "#94a3b8"), Color(hex: "#475569")]),
                        startPoint: CGPoint(x: headRect.minX, y: headRect.minY),
                        endPoint: CGPoint(x: headRect.maxX, y: headRect.maxY)
                    )
                )
                ctx.stroke(Path(roundedRect: headRect, cornerRadius: 3), with: .color(.white.opacity(0.48)), lineWidth: 0.7)

                let slitW = headW * 0.10
                let slitH = headH * 0.54
                for offsetMul: CGFloat in [-0.18, 0.18] {
                    let sx = w * 0.5 + headW * offsetMul - slitW * 0.5
                    let sy = headRect.midY - slitH * 0.5
                    ctx.fill(Path(CGRect(x: sx, y: sy, width: slitW, height: slitH)), with: .color(Color(hex: "#0f172a")))
                }
                let coilW = w * 0.022
                for cx in [headRect.minX - coilW - 3, headRect.maxX + 3] {
                    let cRect = CGRect(x: cx, y: headRect.minY + 2, width: coilW, height: headH - 4)
                    ctx.fill(Path(roundedRect: cRect, cornerRadius: 1.5), with: .color(Color(hex: "#b45309").opacity(0.88)))
                }
            }
            .drawingGroup()
            .offset(y: headEngaged ? 0 : 6)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: headEngaged)
        }
    }
}

// MARK: - 3. Realistic Smoked-Acrylic Compact Cassette Shell

struct WalkmanCassetteShellView: View {
    let clock: PlaybackClockStore
    let displayInfo: WalkmanCassetteDisplayInfo
    let isDay: Bool
    let isPlaying: Bool
    let shouldAnimate: Bool
    let isSwapping: Bool

    var body: some View {
        GeometryReader { geo in
            let w = max(60, geo.size.width)
            let h = max(40, geo.size.height)
            let cornerR = min(w, h) * 0.052
            let accent = isDay ? Color(hex: "#3b82f6") : Color(hex: "#d4af37")

            ZStack {
                // 3A. Translucent Smoked Polycarbonate Cassette Housing
                RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: isDay ? "#262d38" : "#1d1c1e").opacity(0.90),
                                Color(hex: isDay ? "#171c24" : "#111013").opacity(0.94),
                                Color(hex: isDay ? "#10141b" : "#0b0a0c").opacity(0.96)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        // Delicate album-color polycarbonate internal tint
                        RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                            .fill(displayInfo.primaryColor.opacity(isDay ? 0.16 : 0.13))
                    )
                    .overlay(
                        // Subtle molded acrylic rim bevel
                        RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDay ? 0.34 : 0.24),
                                        Color.white.opacity(0.08),
                                        Color.black.opacity(0.65)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    )

                // 3B. Inner Molded Polycarbonate Perimeter Frame Groove
                RoundedRectangle(cornerRadius: cornerR * 0.72, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8)
                    .padding(5)

                // 3C. 45°-Chamfered Upper Cassette Label Sticker + Embedded Tape Window
                cassetteStickerView(width: w * 0.88, height: h * 0.67, accent: accent)
                    .frame(width: w * 0.88, height: h * 0.67)
                    .position(x: w * 0.5, y: h * 0.405)

                // 3D. Classic Trapezoidal Bottom Head-Bridge Bulge & Alignment Apertures
                cassetteLowerBridge(width: w, height: h)

                // 3E. 5 Precision Micro Philips Screws (4 corners + bottom center)
                cassetteMicroScrews(width: w, height: h)
            }
            .frame(width: w, height: h)
        }
    }

    private func cassetteStickerView(width: CGFloat, height: CGFloat, accent: Color) -> some View {
        let chamfer = min(width, height) * 0.072
        let shape = WalkmanChamferedLabelShape(chamfer: chamfer)
        let artSize = height * 0.335
        let tapeWinW = width * 0.84
        let tapeWinH = height * 0.44

        return ZStack {
            // Sticker base: restrained studio charcoal paper/foil tinted softly by album primary color
            ZStack {
                LinearGradient(
                    colors: isDay
                        ? [Color(hex: "#f1f4f8"), Color(hex: "#dfe5ee")]
                        : [Color(hex: "#1c1b1e"), Color(hex: "#121114")],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Soft album artwork ambient wash behind label
                if let art = displayInfo.artwork {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width, height: height)
                        .blur(radius: 18)
                        .opacity(isDay ? 0.16 : 0.24)
                }

                // Tinted editorial top header band
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [
                            displayInfo.primaryColor.opacity(isDay ? 0.20 : 0.34),
                            displayInfo.primaryColor.opacity(0.04)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: height * 0.48)
                    Spacer(minLength: 0)
                }

                // Subtle classic cassette horizontal ruled accent stripes
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(accent.opacity(isDay ? 0.72 : 0.62))
                        .frame(height: 1.5)
                    Rectangle()
                        .fill(accent.opacity(isDay ? 0.24 : 0.20))
                        .frame(height: 1)
                        .padding(.top, 2)
                    Spacer().frame(height: height * 0.49)
                }
            }
            .clipShape(shape)
            .overlay(
                shape.stroke(
                    isDay ? Color.black.opacity(0.18) : Color(hex: "#d4af37").opacity(0.28),
                    lineWidth: 0.8
                )
            )

            // Foreground Label Layout: Header Artwork + Track Metadata + Central Tape Window
            VStack(spacing: height * 0.055) {
                HStack(spacing: 9) {
                    // Square Album Cover Sticker Print
                    Group {
                        if let art = displayInfo.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                LinearGradient(
                                    colors: [
                                        displayInfo.primaryColor.opacity(0.85),
                                        Color(hex: "#0f172a")
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                Image(systemName: "recordingtape")
                                    .font(.system(size: max(12, artSize * 0.38), weight: .semibold))
                                    .foregroundColor(.white.opacity(0.76))
                            }
                        }
                    }
                    .frame(width: artSize, height: artSize)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(isDay ? Color.black.opacity(0.22) : Color.white.opacity(0.22), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 2.5, y: 1)

                    // Restrained Track & Spec Label Typography
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(displayInfo.specTag)
                                .font(.system(size: 8.2, weight: .bold, design: .monospaced))
                                .foregroundColor(isDay ? Color(hex: "#1e3a8a") : Color(hex: "#e5c16c"))
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Text("TYPE II")
                                .font(.system(size: 7.4, weight: .semibold, design: .monospaced))
                                .foregroundColor(isDay ? Color(hex: "#475569") : Color.white.opacity(0.46))
                                .lineLimit(1)
                        }

                        Text(displayInfo.title)
                            .font(.system(size: 12.2, weight: .bold, design: .rounded))
                            .foregroundColor(isDay ? Color(hex: "#0f172a") : Color(hex: "#f8fafc"))
                            .lineLimit(1)

                        Text(displayInfo.subtitle)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(isDay ? Color(hex: "#334155") : Color.white.opacity(0.66))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, width * 0.075)
                .padding(.top, height * 0.07)

                // Central Transparent Tape Viewing Window + Twin Rotating Spools (0 Hz Isolated Leaf!)
                ZStack(alignment: .top) {
                    WalkmanLiveTapeReelsView(
                        clock: clock,
                        isDay: isDay,
                        isPlaying: isPlaying,
                        shouldAnimate: shouldAnimate,
                        isSwapping: isSwapping
                    )
                    .frame(width: tapeWinW, height: tapeWinH)
                    .clipShape(RoundedRectangle(cornerRadius: tapeWinH * 0.22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: tapeWinH * 0.22, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(0.75),
                                        Color.white.opacity(isDay ? 0.35 : 0.18)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.1
                            )
                    )

                    // Tiny printed tape-gauge scale (`0 · 50 · 100`) along top of window
                    HStack(spacing: 0) {
                        Text("0")
                        Spacer()
                        Text("·")
                        Spacer()
                        Text("50")
                        Spacer()
                        Text("·")
                        Spacer()
                        Text("100")
                    }
                    .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.44))
                    .frame(width: tapeWinW * 0.44)
                    .padding(.top, 2.5)
                }

                Spacer(minLength: 0)
            }
            .frame(width: width, height: height)
            .clipShape(shape)
        }
    }

    private func cassetteLowerBridge(width: CGFloat, height: CGFloat) -> some View {
        let bridgeW = width * 0.66
        let bridgeH = height * 0.205
        let bridgeShape = WalkmanCassetteBridgeShape()

        return ZStack {
            bridgeShape
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: isDay ? "#1c222b" : "#161618").opacity(0.95),
                            Color(hex: "#0a0c10").opacity(0.98)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    bridgeShape.stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                )

            // 4 Authentic Cassette Lower Alignment Holes (2 round capstan + 2 rectangular guide slots)
            HStack(spacing: bridgeW * 0.11) {
                Circle()
                    .fill(Color.black.opacity(0.82))
                    .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
                    .frame(width: bridgeH * 0.38, height: bridgeH * 0.38)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.black.opacity(0.82))
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.14), lineWidth: 0.6))
                    .frame(width: bridgeH * 0.42, height: bridgeH * 0.32)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.black.opacity(0.82))
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.14), lineWidth: 0.6))
                    .frame(width: bridgeH * 0.42, height: bridgeH * 0.32)

                Circle()
                    .fill(Color.black.opacity(0.82))
                    .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
                    .frame(width: bridgeH * 0.38, height: bridgeH * 0.38)
            }
            .offset(y: bridgeH * 0.08)
        }
        .frame(width: bridgeW, height: bridgeH)
        .position(x: width * 0.5, y: height - bridgeH * 0.5)
    }

    private func cassetteMicroScrews(width: CGFloat, height: CGFloat) -> some View {
        let insetX = width * 0.042
        let insetY = height * 0.068
        let pts: [CGPoint] = [
            CGPoint(x: insetX, y: insetY),
            CGPoint(x: width - insetX, y: insetY),
            CGPoint(x: insetX, y: height - insetY),
            CGPoint(x: width - insetX, y: height - insetY),
            CGPoint(x: width * 0.5, y: height - insetY * 1.15)
        ]
        return ForEach(Array(pts.enumerated()), id: \.offset) { _, pt in
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: isDay
                                ? [Color(hex: "#cbd5e1"), Color(hex: "#475569")]
                                : [Color(hex: "#d6ba78"), Color(hex: "#4a3e24")],
                            center: .topLeading,
                            startRadius: 0.5,
                            endRadius: 4
                        )
                    )
                    .frame(width: 5.5, height: 5.5)
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 3.2, height: 0.7)
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 0.7, height: 3.2)
            }
            .position(pt)
        }
    }
}

// MARK: - 4. Isolated 30 Hz Twin Rotating Cassette Reels Leaf View (STRICT 0 Hz IDLE GUARD!)

@MainActor
private final class WalkmanDualReelRotationTracker {
    var leftAngleRad: Double = 0.0
    var rightAngleRad: Double = 0.42
    var lastFrameTimestamp: TimeInterval?

    func advance(
        at date: Date,
        isSpinning: Bool,
        leftRadiusFrac: Double,
        rightRadiusFrac: Double
    ) -> (left: Double, right: Double) {
        guard isSpinning else {
            lastFrameTimestamp = nil
            return (leftAngleRad, rightAngleRad)
        }
        let now = date.timeIntervalSinceReferenceDate
        if let prev = lastFrameTimestamp {
            let dt = min(0.05, max(0.0, now - prev)) // Clamp dt so resume/wake never jumps!
            // Constant linear tape speed physics: smaller reel spins proportionally faster
            let baseLinearSpeed = 1.65
            let leftOmega = baseLinearSpeed / max(0.45, leftRadiusFrac)
            let rightOmega = baseLinearSpeed / max(0.45, rightRadiusFrac)
            leftAngleRad = (leftAngleRad - leftOmega * dt).truncatingRemainder(dividingBy: .pi * 2.0)
            rightAngleRad = (rightAngleRad - rightOmega * dt).truncatingRemainder(dividingBy: .pi * 2.0)
        }
        lastFrameTimestamp = now
        return (leftAngleRad, rightAngleRad)
    }

    func pauseWithoutJump() {
        lastFrameTimestamp = nil
    }
}

/// Strictly isolated leaf view observing ONLY `PlaybackClockStore`.
/// Runs at 30 Hz ONLY when `shouldAnimate && isPlaying && !isSwapping`; 0 Hz otherwise!
struct WalkmanLiveTapeReelsView: View {
    @ObservedObject var clock: PlaybackClockStore
    let isDay: Bool
    let isPlaying: Bool
    let shouldAnimate: Bool
    let isSwapping: Bool

    @State private var tracker = WalkmanDualReelRotationTracker()

    private var shouldSpin: Bool {
        shouldAnimate && isPlaying && !isSwapping
    }

    private var normalizedProgress: Double {
        guard clock.duration > 0 else { return 0.28 }
        return max(0.0, min(1.0, clock.currentTime / clock.duration))
    }

    var body: some View {
        let progress = normalizedProgress
        // Constant-area tape reel physics: left supply reel shrinks, right take-up reel grows
        let minFrac = 0.56
        let maxFrac = 1.00
        let leftFrac = sqrt(minFrac * minFrac + (1.0 - progress) * (maxFrac * maxFrac - minFrac * minFrac))
        let rightFrac = sqrt(minFrac * minFrac + progress * (maxFrac * maxFrac - minFrac * minFrac))

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldSpin)) { timeline in
            let angles = tracker.advance(
                at: timeline.date,
                isSpinning: shouldSpin,
                leftRadiusFrac: leftFrac,
                rightRadiusFrac: rightFrac
            )

            Canvas { ctx, size in
                WalkmanTapeReelRenderer.draw(
                    in: &ctx,
                    size: size,
                    leftFrac: leftFrac,
                    rightFrac: rightFrac,
                    leftAngleRad: angles.left,
                    rightAngleRad: angles.right,
                    isDay: isDay,
                    isCompactMini: false
                )
            }
        }
        .onChange(of: shouldSpin) { _, spinning in
            if !spinning {
                tracker.pauseWithoutJump()
            }
        }
    }
}

/// Compact mini-player sibling of `WalkmanLiveTapeReelsView` with the exact same 0 Hz idle guard.
struct WalkmanMiniTwinSpoolsView: View {
    @ObservedObject var clock: PlaybackClockStore
    let isDay: Bool
    let isPlaying: Bool
    let shouldAnimate: Bool

    @State private var tracker = WalkmanDualReelRotationTracker()

    private var shouldSpin: Bool {
        shouldAnimate && isPlaying
    }

    private var normalizedProgress: Double {
        guard clock.duration > 0 else { return 0.28 }
        return max(0.0, min(1.0, clock.currentTime / clock.duration))
    }

    var body: some View {
        let progress = normalizedProgress
        let minFrac = 0.58
        let maxFrac = 1.00
        let leftFrac = sqrt(minFrac * minFrac + (1.0 - progress) * (maxFrac * maxFrac - minFrac * minFrac))
        let rightFrac = sqrt(minFrac * minFrac + progress * (maxFrac * maxFrac - minFrac * minFrac))

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldSpin)) { timeline in
            let angles = tracker.advance(
                at: timeline.date,
                isSpinning: shouldSpin,
                leftRadiusFrac: leftFrac,
                rightRadiusFrac: rightFrac
            )

            Canvas { ctx, size in
                WalkmanTapeReelRenderer.draw(
                    in: &ctx,
                    size: size,
                    leftFrac: leftFrac,
                    rightFrac: rightFrac,
                    leftAngleRad: angles.left,
                    rightAngleRad: angles.right,
                    isDay: isDay,
                    isCompactMini: true
                )
            }
        }
        .onChange(of: shouldSpin) { _, spinning in
            if !spinning {
                tracker.pauseWithoutJump()
            }
        }
    }
}

/// Shared precision Canvas renderer for twin magnetic tape packs & 6-tooth cassette hubs.
private enum WalkmanTapeReelRenderer {
    static func draw(
        in ctx: inout GraphicsContext,
        size: CGSize,
        leftFrac: Double,
        rightFrac: Double,
        leftAngleRad: Double,
        rightAngleRad: Double,
        isDay: Bool,
        isCompactMini: Bool
    ) {
        let w = size.width
        let h = size.height

        // 1. Dark recessed viewing window interior
        ctx.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [Color(hex: "#06080c"), Color(hex: "#0e131b"), Color(hex: "#07090d")]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: h)
            )
        )

        // Subtle center mechanical viewing bridge behind tape path
        let bridgeRect = CGRect(x: w * 0.36, y: h * 0.24, width: w * 0.28, height: h * 0.52)
        ctx.fill(
            Path(roundedRect: bridgeRect, cornerRadius: 4),
            with: .color(Color.white.opacity(0.035))
        )

        let leftCenter = CGPoint(x: w * (isCompactMini ? 0.24 : 0.245), y: h * 0.52)
        let rightCenter = CGPoint(x: w * (isCompactMini ? 0.76 : 0.755), y: h * 0.52)

        let maxTapeR = min(w * 0.24, h * (isCompactMini ? 0.52 : 0.74))
        let hubOuterR = maxTapeR * 0.45
        let leftTapeR = max(hubOuterR * 1.08, maxTapeR * CGFloat(leftFrac))
        let rightTapeR = max(hubOuterR * 1.08, maxTapeR * CGFloat(rightFrac))

        // 2. Magnetic tape ribbon taut strand connecting lower tangents of both packs
        var ribbon = Path()
        ribbon.move(to: CGPoint(x: leftCenter.x, y: min(h - 2, leftCenter.y + leftTapeR * 0.88)))
        ribbon.addLine(to: CGPoint(x: rightCenter.x, y: min(h - 2, rightCenter.y + rightTapeR * 0.88)))
        ctx.stroke(ribbon, with: .color(Color(hex: "#4b2c1d").opacity(0.90)), lineWidth: isCompactMini ? 1.5 : 2.2)

        // 3. Draw Left & Right Ferric-Brown Magnetic Tape Packs + Rotating 6-Tooth Hubs
        drawSingleReel(
            in: &ctx,
            center: leftCenter,
            tapeRadius: leftTapeR,
            hubRadius: hubOuterR,
            angleRad: leftAngleRad,
            isDay: isDay,
            isCompactMini: isCompactMini
        )
        drawSingleReel(
            in: &ctx,
            center: rightCenter,
            tapeRadius: rightTapeR,
            hubRadius: hubOuterR,
            angleRad: rightAngleRad,
            isDay: isDay,
            isCompactMini: isCompactMini
        )

        // 4. Subtle top edge recessed interior shadow inside tape window
        let topShadow = CGRect(x: 0, y: 0, width: w, height: h * 0.22)
        ctx.fill(
            Path(topShadow),
            with: .linearGradient(
                Gradient(colors: [Color.black.opacity(0.55), Color.clear]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: topShadow.height)
            )
        )
    }

    private static func drawSingleReel(
        in ctx: inout GraphicsContext,
        center: CGPoint,
        tapeRadius: CGFloat,
        hubRadius: CGFloat,
        angleRad: Double,
        isDay: Bool,
        isCompactMini: Bool
    ) {
        // Magnetic ferric-oxide brown tape roll
        let tapeRect = CGRect(
            x: center.x - tapeRadius,
            y: center.y - tapeRadius,
            width: tapeRadius * 2,
            height: tapeRadius * 2
        )
        ctx.fill(
            Path(ellipseIn: tapeRect),
            with: .radialGradient(
                Gradient(colors: [
                    Color(hex: "#46291b"),
                    Color(hex: "#2d1910"),
                    Color(hex: "#1c100a")
                ]),
                center: center,
                startRadius: hubRadius * 0.9,
                endRadius: tapeRadius
            )
        )

        // Subtle concentric wound magnetic tape grooves
        let grooveStep: CGFloat = isCompactMini ? 3.2 : 3.8
        var r = hubRadius + grooveStep
        while r < tapeRadius - 1.2 {
            let gRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            ctx.stroke(Path(ellipseIn: gRect), with: .color(Color(hex: "#784932").opacity(0.24)), lineWidth: 0.6)
            r += grooveStep
        }

        // Outer magnetic tape rim specular highlight
        ctx.stroke(Path(ellipseIn: tapeRect), with: .color(Color(hex: "#8b5a3c").opacity(0.45)), lineWidth: 0.9)

        // White / metallic ivory spool hub flange
        let hubColor = isDay ? Color(hex: "#f1f5f9") : Color(hex: "#e7dec8")
        let hubInnerShadow = isDay ? Color(hex: "#94a3b8") : Color(hex: "#9c8759")
        let hubRect = CGRect(
            x: center.x - hubRadius,
            y: center.y - hubRadius,
            width: hubRadius * 2,
            height: hubRadius * 2
        )
        ctx.fill(
            Path(ellipseIn: hubRect),
            with: .radialGradient(
                Gradient(colors: [hubColor, hubInnerShadow]),
                center: CGPoint(x: center.x - hubRadius * 0.2, y: center.y - hubRadius * 0.2),
                startRadius: 1,
                endRadius: hubRadius
            )
        )
        ctx.stroke(Path(ellipseIn: hubRect), with: .color(Color.black.opacity(0.45)), lineWidth: 0.9)

        // 3 radial rotating spoke windows on flange so rotation reads crisply at a glance
        let spokeInnerR = hubRadius * 0.56
        let spokeOuterR = hubRadius * 0.88
        for i in 0..<3 {
            let a = angleRad + Double(i) * (2.0 * .pi / 3.0)
            var spoke = Path()
            spoke.move(to: CGPoint(x: center.x + CGFloat(cos(a)) * spokeInnerR, y: center.y + CGFloat(sin(a)) * spokeInnerR))
            spoke.addLine(to: CGPoint(x: center.x + CGFloat(cos(a)) * spokeOuterR, y: center.y + CGFloat(sin(a)) * spokeOuterR))
            ctx.stroke(spoke, with: .color(Color(hex: "#1e293b").opacity(0.75)), lineWidth: isCompactMini ? 1.5 : 2.1)
        }

        // Dark central spline cavity
        let cavityR = hubRadius * 0.52
        let cavityRect = CGRect(
            x: center.x - cavityR,
            y: center.y - cavityR,
            width: cavityR * 2,
            height: cavityR * 2
        )
        ctx.fill(Path(ellipseIn: cavityRect), with: .color(Color(hex: "#0c1017")))

        // 6 Rotating White/Metallic Inward Gear Teeth
        let toothInnerR = cavityR * 0.52
        let toothOuterR = cavityR * 1.04
        for i in 0..<6 {
            let a = angleRad + Double(i) * (.pi / 3.0)
            var tooth = Path()
            tooth.move(to: CGPoint(x: center.x + CGFloat(cos(a)) * toothInnerR, y: center.y + CGFloat(sin(a)) * toothInnerR))
            tooth.addLine(to: CGPoint(x: center.x + CGFloat(cos(a)) * toothOuterR, y: center.y + CGFloat(sin(a)) * toothOuterR))
            ctx.stroke(
                tooth,
                with: .color(hubColor),
                style: StrokeStyle(lineWidth: isCompactMini ? 1.6 : 2.2, lineCap: .round)
            )
        }

        // Center metallic drive shaft pin
        let pinR = cavityR * 0.26
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - pinR, y: center.y - pinR, width: pinR * 2, height: pinR * 2)),
            with: .color(Color(hex: "#64748b").opacity(0.85))
        )
    }
}

// MARK: - 5. Top-Layer 3D Hinged Translucent Cassette Door & Specular Glass

/// Iconic Walkman bottom-hinged 3D flip-open cassette door!
/// - When closed (`doorAngleDeg == 0` and `!isDoorDetached`), renders flush acrylic glass reflection + recessed bezel shadow.
/// - When flipping open (`doorAngleDeg` up to `-38°`), tilts outward toward the viewer around `.bottom`, exposing
///   brushed metallic door cheeks, top latch bezel, realistic cast shadow, and carrying the smoked-acrylic cassette
///   shell inside the door pocket so cassettes visibly glide UP OUT of the tilted open lid and DROP IN on swap!
struct WalkmanCassetteGlassOverlay: View {
    let clock: PlaybackClockStore
    let displayInfo: WalkmanCassetteDisplayInfo
    let isDay: Bool
    let isPlaying: Bool
    let shouldAnimate: Bool
    let isSwapping: Bool
    let isDoorDetached: Bool
    let doorAngleDeg: Double
    let cassetteSlideYRatio: CGFloat
    let cassetteOpacity: Double

    var body: some View {
        let openFactor = max(0.0, min(1.0, abs(doorAngleDeg) / 38.0))

        GeometryReader { geo in
            let w = max(20, geo.size.width)
            let h = max(20, geo.size.height)
            let cornerR = max(4, min(w, h) * 0.032)
            let clipShape = RoundedRectangle(cornerRadius: cornerR, style: .continuous)

            ZStack {
                // Soft inner recessed inset shadow along top & sides (fades softly as lid opens outward)
                if openFactor < 0.95 {
                    ZStack {
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: [Color.black.opacity(0.46), Color.black.opacity(0.14), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: h * 0.12)
                            Spacer(minLength: 0)
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.24)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: h * 0.07)
                        }

                        HStack(spacing: 0) {
                            LinearGradient(
                                colors: [Color.black.opacity(0.32), Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: w * 0.05)
                            Spacer(minLength: 0)
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.28)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: w * 0.05)
                        }
                    }
                    .clipShape(clipShape)
                    .opacity(1.0 - openFactor * 0.72)
                }

                // 3D Bottom-Hinged Translucent Door Pocket + Riding Cassette Shell
                ZStack {
                    // 1) Metallic 3D door pocket side cheeks & inner cassette cradle rails (visible as lid swings open)
                    if openFactor > 0.02 {
                        let cheekTop = isDay ? Color(hex: "#cbd5e1") : Color(hex: "#4b4638")
                        let cheekBot = isDay ? Color(hex: "#64748b") : Color(hex: "#1c1914")
                        let cheekW = max(5.0, w * 0.022)

                        HStack(spacing: 0) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(LinearGradient(colors: [cheekTop, cheekBot], startPoint: .top, endPoint: .bottom))
                                .frame(width: cheekW, height: h * 0.94)
                                .shadow(color: .black.opacity(0.45), radius: 3, x: -1, y: 2)
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(LinearGradient(colors: [cheekTop, cheekBot], startPoint: .top, endPoint: .bottom))
                                .frame(width: cheekW, height: h * 0.94)
                                .shadow(color: .black.opacity(0.45), radius: 3, x: 1, y: 2)
                        }
                        .padding(.horizontal, 1)
                        .opacity(openFactor)
                    }

                    // 2) Riding Cassette Shell (slides smoothly UP & OUT / DOWN & IN of the tilted open door pocket!)
                    if isDoorDetached {
                        WalkmanCassetteShellView(
                            clock: clock,
                            displayInfo: displayInfo,
                            isDay: isDay,
                            isPlaying: isPlaying && openFactor < 0.12,
                            shouldAnimate: shouldAnimate && openFactor < 0.12,
                            isSwapping: isSwapping
                        )
                        .frame(width: w * 0.935, height: h * 0.915)
                        .offset(y: -h * 0.012 + h * cassetteSlideYRatio)
                        .opacity(cassetteOpacity)
                        .shadow(color: .black.opacity(0.58), radius: 8, x: 0, y: 5)
                    }

                    // 3) Clear Acrylic Front Viewing Glass + Dynamic Perspective Glare + Metallic Top Latch Lip
                    ZStack {
                        // Subtle translucent acrylic body tint (slightly more pronounced as lid tilts into room light)
                        clipShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity((isDay ? 0.04 : 0.025) + openFactor * 0.09),
                                        Color.clear,
                                        Color.black.opacity(openFactor * 0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                        // Diagonal realistic clear glass/acrylic specular reflection sheen
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity((isDay ? 0.16 : 0.11) + openFactor * 0.12), location: 0.00),
                                .init(color: Color.white.opacity((isDay ? 0.06 : 0.04) + openFactor * 0.04), location: 0.24),
                                .init(color: Color.white.opacity((isDay ? 0.14 : 0.09) + openFactor * 0.10), location: 0.31),
                                .init(color: Color.clear, location: 0.34),
                                .init(color: Color.clear, location: 0.68),
                                .init(color: Color.white.opacity((isDay ? 0.05 : 0.035) + openFactor * 0.06), location: 0.80),
                                .init(color: Color.clear, location: 0.84)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        // Machined top metallic lip edge & crisp acrylic frame when door swings open
                        if openFactor > 0.02 {
                            VStack(spacing: 0) {
                                Rectangle()
                                    .fill(
                                        LinearGradient(
                                            colors: isDay
                                                ? [Color(hex: "#f8fafc").opacity(0.92), Color(hex: "#94a3b8").opacity(0.88)]
                                                : [Color(hex: "#f5e3a8").opacity(0.85), Color(hex: "#8a6d28").opacity(0.85)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(height: 3.2)
                                Spacer(minLength: 0)
                            }
                            .opacity(openFactor)
                        }

                        // Acrylic door outer bevel rim
                        clipShape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        isDay
                                            ? Color.white.opacity(0.28 + openFactor * 0.55)
                                            : Color(hex: "#d4af37").opacity(0.18 + openFactor * 0.55),
                                        Color.white.opacity(0.10 + openFactor * 0.18),
                                        Color.black.opacity(0.35 + openFactor * 0.25)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.0 + openFactor * 1.1
                            )
                    }
                    .clipShape(clipShape)
                }
                .rotation3DEffect(
                    .degrees(doorAngleDeg),
                    axis: (x: 1, y: 0, z: 0),
                    anchor: .bottom,
                    perspective: 0.42
                )
                .shadow(
                    color: Color.black.opacity(openFactor * 0.54),
                    radius: 4 + openFactor * 14,
                    x: 0,
                    y: openFactor * 14
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 6. Upper-Left Operation / Power LED Indicator (Vintage 1979 Warm Ruby, 0 Hz Idle)

struct WalkmanStatusLEDView: View {
    let playbackState: PlaybackState
    let isDay: Bool
    let diameter: CGFloat

    /// One-shot power-on warm-up envelope (`0.0` dark -> gentle analog startup glow -> `1.0` steady, then 0 Hz).
    @State private var powerOnFactor: Double = 0.0
    @State private var startupSurge: Double = 0.0
    @State private var startupTask: Task<Void, Never>?

    private var targetSteadyLevel: Double {
        switch playbackState {
        case .playing, .buffering:
            return 1.0
        case .paused:
            return 0.68
        case .stopped:
            return 0.56
        }
    }

    var body: some View {
        let d = max(6.5, diameter)
        let effectiveLevel = min(1.08, powerOnFactor * targetSteadyLevel + startupSurge)

        // Authentic 1979 GaAsP warm ruby-crimson LED — soft & easy on the eyes, never neon/glaring.
        let unlitRuby = Color(hex: "#451113")
        let warmCrimson = isDay ? Color(hex: "#dc2626") : Color(hex: "#e12d2d")
        let softAmberCore = isDay ? Color(hex: "#fca5a5") : Color(hex: "#fdba74")
        let haloColor = Color(hex: "#dc2626")

        let haloOpacity = max(0, min(0.42, effectiveLevel * (isDay ? 0.34 : 0.40)))
        let coreOpacity = max(0, min(1.0, effectiveLevel))

        ZStack {
            // Restrained close-range soft halo (never glaring or oversized)
            if haloOpacity > 0.01 {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                haloColor.opacity(haloOpacity),
                                haloColor.opacity(haloOpacity * 0.30),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: d * 0.25,
                            endRadius: d * 1.25
                        )
                    )
                    .frame(width: d * 2.5, height: d * 2.5)
            }

            // Recessed ruby glass jewel body
            ZStack {
                Circle()
                    .fill(unlitRuby)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                softAmberCore.opacity(0.85 * coreOpacity),
                                warmCrimson.opacity(0.95 * coreOpacity),
                                Color(hex: "#7f1d1d").opacity(0.92 * coreOpacity)
                            ],
                            center: UnitPoint(x: 0.42, y: 0.40),
                            startRadius: 0,
                            endRadius: d * 0.55
                        )
                    )

                // Subtle specular glass highlight (stays crisp even while warming up)
                Circle()
                    .fill(Color.white.opacity(0.18 + 0.38 * coreOpacity))
                    .frame(width: d * 0.32, height: d * 0.32)
                    .offset(x: -d * 0.16, y: -d * 0.16)
            }
            .overlay(
                Circle()
                    .stroke(Color.black.opacity(0.48), lineWidth: 0.7)
            )
            .frame(width: d, height: d)
        }
        .animation(.easeInOut(duration: 0.26), value: playbackState)
        .allowsHitTesting(false)
        .onAppear {
            triggerPowerOnSequence()
        }
        .onDisappear {
            startupTask?.cancel()
            startupTask = nil
        }
    }

    private func triggerPowerOnSequence() {
        startupTask?.cancel()
        powerOnFactor = 0.0
        startupSurge = 0.0
        startupTask = Task { @MainActor in
            // Brief 90ms relay click delay before analog rail charges
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.42)) {
                powerOnFactor = 1.0
                startupSurge = 0.22
            }
            // Gently settle from warm power-on bloom down to calm steady glow (then strictly 0 Hz!)
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.36)) {
                startupSurge = 0.0
            }
            startupTask = nil
        }
    }
}

// MARK: - Custom Cassette Geometry Shapes

private struct WalkmanChamferedLabelShape: Shape {
    let chamfer: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = min(chamfer, min(rect.width, rect.height) * 0.25)
        let r: CGFloat = 4
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - c, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + c))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
        p.closeSubpath()
        return p
    }
}

private struct WalkmanCassetteBridgeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.width * 0.075
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
