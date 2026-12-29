import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// Walkman HD Plate — Recessed Mechanical Cassette Bay, Museum-Grade Cassette Shell,
// Watchmaker-Precision 0 Hz-Guarded Twin Rotating Reels, Optical Glass & Power LED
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
    var tapeGradeLabel: String
    var biasLabel: String
    var isLoaded: Bool
    var albumKey: String

    static let empty = WalkmanCassetteDisplayInfo(
        artwork: nil,
        primaryColor: Color(red: 0.16, green: 0.28, blue: 0.46),
        title: "未装入磁带",
        subtitle: "拖入音频或打开曲库装带",
        specTag: "C-90 · CrO₂",
        tapeGradeLabel: "TYPE II",
        biasLabel: "70µs EQ",
        isLoaded: false,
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
        let grade = makeTapeGrade(for: track)
        return WalkmanCassetteDisplayInfo(
            artwork: store.currentArtworkImage,
            primaryColor: store.ambientPrimaryColor,
            title: track.title.isEmpty ? "未命名曲目" : track.title,
            subtitle: subtitle,
            specTag: makeSpecTag(for: track),
            tapeGradeLabel: grade.grade,
            biasLabel: grade.bias,
            isLoaded: true,
            albumKey: track.album
        )
    }

    static func makeSpecTag(for track: TrackRecord) -> String {
        if track.format == "DSF" || track.format == "DFF" {
            let mult = max(64, Int((Double(track.sampleRate) / 44100.0).rounded()))
            return "DSD\(mult) · METAL"
        }
        let sr = max(8000, track.sampleRate)
        let khz = sr % 1000 == 0
            ? "\(sr / 1000)"
            : String(format: "%.1f", Double(sr) / 1000.0)
        if track.bitDepth >= 24 || sr > 48000 {
            return "\(track.bitDepth)/\(khz) · METAL"
        }
        return "\(track.bitDepth)/\(khz) · CrO₂"
    }

    private static func makeTapeGrade(for track: TrackRecord) -> (grade: String, bias: String) {
        if track.format == "DSF" || track.format == "DFF" || track.bitDepth >= 24 || track.sampleRate > 48000 {
            return ("TYPE IV", "70µs EQ")
        }
        let fmt = track.format.uppercased()
        if fmt == "FLAC" || fmt == "ALAC" || fmt == "WAV" || fmt == "AIFF" || fmt == "APE" || fmt == "WV" {
            return ("TYPE II", "70µs EQ")
        }
        return ("TYPE I", "120µs EQ")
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
                if !isDoorDetached && displayInfo.isLoaded {
                    WalkmanCassetteShellView(
                        clock: clock,
                        displayInfo: displayInfo,
                        isDay: isDay,
                        isPlaying: isPlaying,
                        shouldAnimate: shouldAnimate,
                        isSwapping: isSwapping
                    )
                    .frame(width: w * 0.962, height: h * 0.954)
                    .offset(y: h * 0.002)
                    .shadow(color: .black.opacity(0.72), radius: 6, x: 0, y: 3)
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

                // 1. Deep anodized gunmetal chassis floor with top-left studio lighting falloff
                let floorRect = CGRect(origin: .zero, size: size)
                ctx.fill(
                    Path(floorRect),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(hex: "#080a0f"),
                            Color(hex: "#121720"),
                            Color(hex: "#0d1118"),
                            Color(hex: "#06080c")
                        ]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )

                // Subtle horizontal brushed anodized backplate hairlines
                for y in stride(from: 3.0, to: h, by: 3.5) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: w, y: y))
                    ctx.stroke(line, with: .color(.white.opacity(0.02)), lineWidth: 0.55)
                }

                // 2. Left & right machined steel cassette guide rails
                let railW = w * 0.024
                let leftRail = CGRect(x: w * 0.008, y: h * 0.04, width: railW, height: h * 0.88)
                let rightRail = CGRect(x: w - w * 0.008 - railW, y: h * 0.04, width: railW, height: h * 0.88)
                for rail in [leftRail, rightRail] {
                    ctx.fill(
                        Path(roundedRect: rail, cornerRadius: 1.5),
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: "#27303f"), Color(hex: "#151a24")]),
                            startPoint: CGPoint(x: rail.minX, y: rail.minY),
                            endPoint: CGPoint(x: rail.maxX, y: rail.maxY)
                        )
                    )
                    ctx.stroke(Path(roundedRect: rail, cornerRadius: 1.5), with: .color(.white.opacity(0.11)), lineWidth: 0.6)
                }

                // 3. Recessed aluminum sub-deck motor plate & twin machined brass/steel drive spindles
                let plateRect = CGRect(x: w * 0.12, y: h * 0.22, width: w * 0.76, height: h * 0.54)
                ctx.fill(
                    Path(roundedRect: plateRect, cornerRadius: 8),
                    with: .linearGradient(
                        Gradient(colors: [Color(hex: "#181e28"), Color(hex: "#0d1118")]),
                        startPoint: CGPoint(x: 0, y: plateRect.minY),
                        endPoint: CGPoint(x: 0, y: plateRect.maxY)
                    )
                )
                ctx.stroke(
                    Path(roundedRect: plateRect, cornerRadius: 8),
                    with: .color(Color.white.opacity(0.08)),
                    lineWidth: 0.8
                )

                // Subtle brass flywheel shadow rings visible through plate cutouts
                let spindleY = h * 0.535
                let spindleCenters = [CGPoint(x: w * 0.295, y: spindleY), CGPoint(x: w * 0.705, y: spindleY)]
                let spindleOuterR = min(w, h) * 0.102
                let spindleInnerR = spindleOuterR * 0.48
                for c in spindleCenters {
                    let wellR = spindleOuterR * 1.24
                    let wellRect = CGRect(x: c.x - wellR, y: c.y - wellR, width: wellR * 2, height: wellR * 2)
                    ctx.fill(Path(ellipseIn: wellRect), with: .color(Color.black.opacity(0.45)))

                    let outerRect = CGRect(x: c.x - spindleOuterR, y: c.y - spindleOuterR, width: spindleOuterR * 2, height: spindleOuterR * 2)
                    ctx.fill(
                        Path(ellipseIn: outerRect),
                        with: .radialGradient(
                            Gradient(colors: [Color(hex: "#3a4557"), Color(hex: "#1c222e"), Color(hex: "#0b0f16")]),
                            center: CGPoint(x: c.x - spindleOuterR * 0.18, y: c.y - spindleOuterR * 0.18),
                            startRadius: 2,
                            endRadius: spindleOuterR
                        )
                    )
                    ctx.stroke(
                        Path(ellipseIn: outerRect),
                        with: .color(Color(hex: isDay ? "#8ea0b8" : "#c7a456").opacity(0.50)),
                        lineWidth: 1.0
                    )

                    let innerRect = CGRect(x: c.x - spindleInnerR, y: c.y - spindleInnerR, width: spindleInnerR * 2, height: spindleInnerR * 2)
                    ctx.fill(
                        Path(ellipseIn: innerRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                isDay ? Color(hex: "#e2e8f0") : Color(hex: "#ecd494"),
                                isDay ? Color(hex: "#64748b") : Color(hex: "#8a6d2f")
                            ]),
                            center: CGPoint(x: c.x - 1.5, y: c.y - 1.5),
                            startRadius: 0.5,
                            endRadius: spindleInnerR
                        )
                    )
                    for i in 0..<6 {
                        let angle = Double(i) * (.pi / 3.0)
                        let cosA = CGFloat(cos(angle))
                        let sinA = CGFloat(sin(angle))
                        var tooth = Path()
                        tooth.move(to: CGPoint(x: c.x + cosA * spindleInnerR * 0.55, y: c.y + sinA * spindleInnerR * 0.55))
                        tooth.addLine(to: CGPoint(x: c.x + cosA * spindleInnerR * 1.18, y: c.y + sinA * spindleInnerR * 1.18))
                        ctx.stroke(
                            tooth,
                            with: .color(isDay ? Color(hex: "#f1f5f9").opacity(0.92) : Color(hex: "#f5df9c").opacity(0.92)),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                        )
                    }
                    let shaftR = spindleInnerR * 0.34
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
                        Gradient(colors: [Color(hex: "#1a202a"), Color(hex: "#0b0e14")]),
                        startPoint: CGPoint(x: 0, y: carriageY),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )
                ctx.stroke(Path(roundedRect: carriageRect, cornerRadius: 4), with: .color(.white.opacity(0.09)), lineWidth: 0.7)

                let rollerR = min(w, h) * 0.048
                let rollerY = carriageY + carriageH * 0.50
                for rx in [w * 0.24, w * 0.76] {
                    let rRect = CGRect(x: rx - rollerR, y: rollerY - rollerR, width: rollerR * 2, height: rollerR * 2)
                    ctx.fill(Path(ellipseIn: rRect), with: .color(Color(hex: "#1f2228")))
                    ctx.stroke(Path(ellipseIn: rRect), with: .color(.white.opacity(0.18)), lineWidth: 0.9)
                    let hubR = rollerR * 0.44
                    let hubRect = CGRect(x: rx - hubR, y: rollerY - hubR, width: hubR * 2, height: hubR * 2)
                    ctx.fill(
                        Path(ellipseIn: hubRect),
                        with: .color(isDay ? Color(hex: "#d5dde8") : Color(hex: "#d6b25e").opacity(0.90))
                    )
                    let pinR = rollerR * 0.16
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: rx - pinR, y: rollerY - pinR, width: pinR * 2, height: pinR * 2)),
                        with: .color(Color(hex: "#0f172a"))
                    )
                }

                let headW = w * 0.18
                let headH = carriageH * 0.78
                let headRect = CGRect(x: (w - headW) * 0.5, y: carriageY + carriageH * 0.11, width: headW, height: headH)
                ctx.fill(
                    Path(roundedRect: headRect, cornerRadius: 3),
                    with: .linearGradient(
                        Gradient(colors: [Color(hex: "#edf2f7"), Color(hex: "#94a3b8"), Color(hex: "#475569")]),
                        startPoint: CGPoint(x: headRect.minX, y: headRect.minY),
                        endPoint: CGPoint(x: headRect.maxX, y: headRect.maxY)
                    )
                )
                ctx.stroke(Path(roundedRect: headRect, cornerRadius: 3), with: .color(.white.opacity(0.52)), lineWidth: 0.7)

                let slitW = headW * 0.10
                let slitH = headH * 0.56
                for offsetMul: CGFloat in [-0.18, 0.18] {
                    let sx = w * 0.5 + headW * offsetMul - slitW * 0.5
                    let sy = headRect.midY - slitH * 0.5
                    ctx.fill(Path(CGRect(x: sx, y: sy, width: slitW, height: slitH)), with: .color(Color(hex: "#0f172a")))
                }
                let coilW = w * 0.024
                for cx in [headRect.minX - coilW - 3, headRect.maxX + 3] {
                    let cRect = CGRect(x: cx, y: headRect.minY + 2, width: coilW, height: headH - 4)
                    ctx.fill(
                        Path(roundedRect: cRect, cornerRadius: 1.5),
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: "#d97706"), Color(hex: "#92400e")]),
                            startPoint: CGPoint(x: cRect.minX, y: cRect.minY),
                            endPoint: CGPoint(x: cRect.maxX, y: cRect.maxY)
                        )
                    )
                }
            }
            .drawingGroup()
            .offset(y: headEngaged ? 0 : 6)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: headEngaged)
        }
    }
}

// MARK: - 3. Museum-Grade Photorealistic Compact Cassette Shell (1979–1986 Sony/TDK Craft)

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
            let labelW = w * 0.904
            let labelH = h * 0.736

            ZStack {
                // 3A. Precision-Molded Smoked Polycarbonate Body, Internal Slip-Sheet,
                //     Side Grip Serrations, Guide Rollers, Sandblasted Lower Head Bridge & 5 Torqued Screws
                WalkmanCassetteChassisBodyCanvas(
                    isDay: isDay,
                    primaryTint: displayInfo.primaryColor
                )
                .frame(width: w, height: h)
                .drawingGroup()

                // 3B. 45°-Chamfered Archival Studio Cassette Label + Heroic Panoramic Tape Window
                cassetteLabelAndWindowView(width: labelW, height: labelH)
                    .frame(width: labelW, height: labelH)
                    .position(x: w * 0.5, y: h * 0.402)
            }
            .frame(width: w, height: h)
        }
    }

    private func cassetteLabelAndWindowView(width: CGFloat, height: CGFloat) -> some View {
        let chamfer = min(width, height) * 0.088
        let shape = WalkmanChamferedLabelShape(chamfer: chamfer)
        let headerH = height * 0.435
        let artSize = max(24, headerH * 0.77)
        let tapeWinW = width * 0.895
        let tapeWinH = height * 0.486
        let winCornerR = tapeWinH * 0.24

        // Harmonize edition graphic colors directly with the 1979 TPS-L2 Day (Cobalt+Vermilion) & Night (Gold+Amber)
        let cobaltStripe = Color(hex: "#214e82")
        let vermilionAccent = isDay ? Color(hex: "#d6522d") : Color(hex: "#d96b34")
        let goldFoil = Color(hex: "#cfa85b")
        let primaryInk = isDay ? Color(hex: "#141923") : Color(hex: "#f5efe2")
        let secondaryInk = isDay ? Color(hex: "#3d4656") : Color(hex: "#b5a88d")

        return ZStack {
            // 1. Static Archival Label Substrate (Offscreen GPU-Cached Paper/Brushed-Foil + Tri-Stripe Band)
            ZStack {
                WalkmanCassetteLabelSubstrateCanvas(
                    isDay: isDay,
                    albumTint: displayInfo.primaryColor,
                    cobaltStripe: cobaltStripe,
                    vermilionAccent: vermilionAccent,
                    goldFoil: goldFoil
                )

                // Ultra-subtle ambient color bleed from album art (never murky, never neon)
                if let art = displayInfo.artwork {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width, height: height)
                        .blur(radius: 22)
                        .saturation(0.75)
                        .opacity(isDay ? 0.08 : 0.14)
                }
            }
            .clipShape(shape)
            .overlay(
                // Die-cut thick paper sticker bevel (crisp top catchlight, grounded bottom shadow seam)
                shape.stroke(
                    LinearGradient(
                        colors: isDay
                            ? [Color.white.opacity(0.85), Color.black.opacity(0.16), Color.black.opacity(0.38)]
                            : [goldFoil.opacity(0.45), goldFoil.opacity(0.18), Color.black.opacity(0.70)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
            )
            .shadow(color: .black.opacity(0.48), radius: 1.2, x: 0, y: 0.9)

            // 2. Editorial Label Typography + Printed Artwork Stamp + Panoramic Tape Window
            VStack(spacing: height * 0.044) {
                // Upper Archival Index Band
                HStack(alignment: .center, spacing: 7.5) {
                    // Flush-Printed Cover Postage Stamp (feels laminated into the sticker, not floating)
                    ZStack {
                        if let art = displayInfo.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                LinearGradient(
                                    colors: isDay
                                        ? [Color(hex: "#214e82"), Color(hex: "#10233d")]
                                        : [Color(hex: "#2b251c"), Color(hex: "#12100d")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                Image(systemName: "recordingtape")
                                    .font(.system(size: max(11, artSize * 0.40), weight: .semibold))
                                    .foregroundColor(isDay ? .white.opacity(0.82) : goldFoil.opacity(0.85))
                            }
                        }

                        // Subtle laminated print top-left micro-sheen
                        LinearGradient(
                            colors: [Color.white.opacity(0.20), Color.clear, Color.black.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                    .frame(width: artSize, height: artSize)
                    .clipShape(RoundedRectangle(cornerRadius: 2.8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                            .strokeBorder(
                                isDay ? Color.black.opacity(0.26) : goldFoil.opacity(0.42),
                                lineWidth: 0.7
                            )
                    )

                    // Right Typography Block: Iconic Side "A" Stamp + Spec + Track Title + Artist/Album
                    VStack(alignment: .leading, spacing: 1.4) {
                        HStack(spacing: 4) {
                            // Classic inverted boxed "A" side index stamp (iconic Sony/TDK graphic motif)
                            Text("A")
                                .font(.system(size: 7.2, weight: .black, design: .monospaced))
                                .foregroundColor(isDay ? Color(hex: "#f5f1e8") : Color(hex: "#141316"))
                                .frame(width: 10.5, height: 10.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                                        .fill(isDay ? cobaltStripe : goldFoil)
                                )

                            Text(displayInfo.specTag)
                                .font(.system(size: 7.0, weight: .bold, design: .monospaced))
                                .tracking(0.1)
                                .foregroundColor(isDay ? Color(hex: "#1d3d66") : Color(hex: "#e3c57b"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)

                            Spacer(minLength: 3)

                            Text(displayInfo.biasLabel)
                                .font(.system(size: 6.4, weight: .semibold, design: .monospaced))
                                .tracking(0.1)
                                .foregroundColor(isDay ? Color(hex: "#596272") : Color(hex: "#9e9278"))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Text(displayInfo.title)
                            .font(.system(size: 11.2, weight: .bold, design: .default))
                            .tracking(-0.15)
                            .foregroundColor(primaryInk)
                            .lineLimit(1)

                        Text(displayInfo.subtitle)
                            .font(.system(size: 8.4, weight: .medium))
                            .foregroundColor(secondaryInk)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, width * 0.066)
                .padding(.top, height * 0.036)

                // Heroic Recessed Panoramic Tape Viewing Window + Sculpted Spools (0 Hz Idle Guard!)
                ZStack {
                    // Outer stepped molded polycarbonate bezel around panoramic window
                    RoundedRectangle(cornerRadius: winCornerR + 1.5, style: .continuous)
                        .fill(Color.black.opacity(0.68))
                        .frame(width: tapeWinW + 3, height: tapeWinH + 3)
                        .overlay(
                            RoundedRectangle(cornerRadius: winCornerR + 1.5, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.black.opacity(0.75),
                                            isDay ? Color.white.opacity(0.68) : goldFoil.opacity(0.36)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.85
                                )
                        )

                    // Live Isolated 30Hz/0Hz Twin Tape Packs & Sculpted 6-Tooth Hubs
                    WalkmanLiveTapeReelsView(
                        clock: clock,
                        isDay: isDay,
                        isPlaying: isPlaying,
                        shouldAnimate: shouldAnimate,
                        isSwapping: isSwapping,
                        isLoaded: displayInfo.isLoaded
                    )
                    .frame(width: tapeWinW, height: tapeWinH)
                    .clipShape(RoundedRectangle(cornerRadius: winCornerR, style: .continuous))

                    // Silkscreened Clear Acrylic Window Scale (`100 · 50 · 0`, ticks & micro optical glare)
                    WalkmanTapeWindowScaleOverlay(
                        isDay: isDay,
                        cornerRadius: winCornerR
                    )
                    .frame(width: tapeWinW, height: tapeWinH)
                    .drawingGroup()
                }

                Spacer(minLength: 0)
            }
            .frame(width: width, height: height)
            .clipShape(shape)
        }
    }
}

/// Static GPU-cached molded polycarbonate cassette housing:
/// translucent smoked margins, internal graphite PTFE slip-sheet, side grip serrations,
/// lower guide rollers, sandblasted trapezoidal head bridge, pressure pad & 5 individually torqued Phillips screws.
private struct WalkmanCassetteChassisBodyCanvas: View {
    let isDay: Bool
    let primaryTint: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let cornerR = min(w, h) * 0.048
            let shellPath = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: cornerR)

            // 1. Translucent smoked polycarbonate outer housing
            ctx.fill(
                shellPath,
                with: .linearGradient(
                    Gradient(colors: isDay
                        ? [Color(hex: "#2b323e"), Color(hex: "#191e27"), Color(hex: "#0e1218")]
                        : [Color(hex: "#231f1b"), Color(hex: "#151210"), Color(hex: "#0a0908")]
                    ),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w * 0.35, y: h)
                )
            )

            // Subtle internal polycarbonate album hue cast (very restrained)
            ctx.fill(shellPath, with: .color(primaryTint.opacity(isDay ? 0.09 : 0.08)))

            // 2. Internal folded graphite PTFE slip-sheet visible through smoked polycarbonate perimeter
            let slipInsetX = w * 0.042
            let slipInsetY = h * 0.052
            let slipRect = CGRect(
                x: slipInsetX,
                y: slipInsetY,
                width: w - slipInsetX * 2,
                height: h - slipInsetY * 2
            )
            ctx.fill(
                Path(roundedRect: slipRect, cornerRadius: cornerR * 0.65),
                with: .linearGradient(
                    Gradient(colors: [
                        Color.white.opacity(isDay ? 0.045 : 0.032),
                        Color.black.opacity(0.28),
                        Color.white.opacity(isDay ? 0.030 : 0.020)
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: h)
                )
            )
            ctx.stroke(
                Path(roundedRect: slipRect, cornerRadius: cornerR * 0.65),
                with: .color(Color.white.opacity(0.065)),
                lineWidth: 0.65
            )

            // 3. Left & right molded side grip serrations (classic Sony/TDK tactile edge ribs)
            let ribCount = 15
            let ribTop = h * 0.16
            let ribSpan = h * 0.56
            let ribStep = ribSpan / CGFloat(ribCount)
            let ribW = max(3.0, w * 0.022)
            for i in 0..<ribCount {
                let ry = ribTop + CGFloat(i) * ribStep
                for rx in [w * 0.012, w - w * 0.012 - ribW] {
                    var ridgeHi = Path()
                    ridgeHi.move(to: CGPoint(x: rx, y: ry))
                    ridgeHi.addLine(to: CGPoint(x: rx + ribW, y: ry))
                    ctx.stroke(ridgeHi, with: .color(Color.white.opacity(isDay ? 0.16 : 0.12)), lineWidth: 0.7)

                    var ridgeLo = Path()
                    ridgeLo.move(to: CGPoint(x: rx, y: ry + 1.0))
                    ridgeLo.addLine(to: CGPoint(x: rx + ribW, y: ry + 1.0))
                    ctx.stroke(ridgeLo, with: .color(Color.black.opacity(0.55)), lineWidth: 0.7)
                }
            }

            // 4. Twin translucent lower-corner flanged tape guide rollers (seen through smoked lower corners)
            let rollerR = min(w, h) * 0.044
            for gx in [w * 0.105, w * 0.895] {
                let gc = CGPoint(x: gx, y: h * 0.862)
                let outer = CGRect(x: gc.x - rollerR, y: gc.y - rollerR, width: rollerR * 2, height: rollerR * 2)
                ctx.fill(Path(ellipseIn: outer), with: .color(Color.black.opacity(0.52)))
                ctx.stroke(
                    Path(ellipseIn: outer),
                    with: .color(Color.white.opacity(isDay ? 0.16 : 0.13)),
                    lineWidth: 0.8
                )
                let pinR = rollerR * 0.36
                let pinRect = CGRect(x: gc.x - pinR, y: gc.y - pinR, width: pinR * 2, height: pinR * 2)
                ctx.fill(
                    Path(ellipseIn: pinRect),
                    with: .color(isDay ? Color(hex: "#94a3b8").opacity(0.65) : Color(hex: "#c4a35a").opacity(0.58))
                )
            }

            // 5. Outer molded polycarbonate rim bevel & subtle top-left studio catchlight
            ctx.stroke(
                shellPath,
                with: .linearGradient(
                    Gradient(colors: [
                        isDay ? Color.white.opacity(0.38) : Color(hex: "#e3c57b").opacity(0.32),
                        Color.white.opacity(0.08),
                        Color.black.opacity(0.75)
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: h)
                ),
                lineWidth: 1.2
            )

            // 6. Sculpted Sandblasted Trapezoidal Lower Head Bridge + Capstan Holes + Pressure Pad
            let bridgeW = w * 0.655
            let bridgeH = h * 0.195
            let bridgeRect = CGRect(x: (w - bridgeW) * 0.5, y: h - bridgeH, width: bridgeW, height: bridgeH)
            let bridgePath = WalkmanCassetteBridgeShape().path(in: bridgeRect)

            // Soft seam shadow cast by the raised trapezoidal head bridge
            var shadowCtx = ctx
            shadowCtx.addFilter(.shadow(color: .black.opacity(0.60), radius: 2.0, x: 0, y: -1.0))
            shadowCtx.fill(
                bridgePath,
                with: .linearGradient(
                    Gradient(colors: isDay
                        ? [Color(hex: "#252c38"), Color(hex: "#141820"), Color(hex: "#0a0d12")]
                        : [Color(hex: "#221e1a"), Color(hex: "#141210"), Color(hex: "#090808")]
                    ),
                    startPoint: CGPoint(x: bridgeRect.midX, y: bridgeRect.minY),
                    endPoint: CGPoint(x: bridgeRect.midX, y: bridgeRect.maxY)
                )
            )

            // Fine deterministic micro-stippled sandblast texture on raised bridge
            ctx.drawLayer { layerCtx in
                layerCtx.clip(to: bridgePath)
                var seed: UInt64 = 0x54415045414D50 // "TAPEAMP"
                for _ in 0..<110 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let fx = CGFloat((seed >> 16) & 0x3FF) / 1024.0
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let fy = CGFloat((seed >> 16) & 0x3FF) / 1024.0
                    let px = bridgeRect.minX + fx * bridgeRect.width
                    let py = bridgeRect.minY + fy * bridgeRect.height
                    layerCtx.fill(
                        Path(CGRect(x: px, y: py, width: 0.9, height: 0.9)),
                        with: .color(Color.white.opacity(0.032))
                    )
                }
            }

            // Crisp specular upper bevel highlight along bridge shoulder
            ctx.stroke(
                bridgePath,
                with: .linearGradient(
                    Gradient(colors: [
                        isDay ? Color.white.opacity(0.28) : Color(hex: "#d6b872").opacity(0.26),
                        Color.white.opacity(0.06),
                        Color.black.opacity(0.50)
                    ]),
                    startPoint: CGPoint(x: bridgeRect.midX, y: bridgeRect.minY),
                    endPoint: CGPoint(x: bridgeRect.midX, y: bridgeRect.maxY)
                ),
                lineWidth: 0.85
            )

            // Central bottom head aperture showing warm copper-bronze leaf spring & charcoal felt pressure pad
            let padWellW = bridgeW * 0.16
            let padWellH = bridgeH * 0.28
            let padWell = CGRect(
                x: bridgeRect.midX - padWellW * 0.5,
                y: bridgeRect.maxY - padWellH,
                width: padWellW,
                height: padWellH
            )
            ctx.fill(Path(roundedRect: padWell, cornerRadius: 1.2), with: .color(Color.black.opacity(0.88)))
            let copperStrip = CGRect(
                x: padWell.minX + 1.5,
                y: padWell.minY + 1.2,
                width: padWell.width - 3.0,
                height: max(1.4, padWell.height * 0.30)
            )
            ctx.fill(Path(copperStrip), with: .color(Color(hex: "#c27438").opacity(0.82)))
            let feltPad = CGRect(
                x: padWell.midX - padWell.width * 0.24,
                y: copperStrip.maxY,
                width: padWell.width * 0.48,
                height: max(1.8, padWell.height * 0.42)
            )
            ctx.fill(Path(roundedRect: feltPad, cornerRadius: 0.8), with: .color(Color(hex: "#4b4540")))

            // 4 Precision Mechanical Alignment Apertures (2 round capstan bores + 2 rectangular pin slots)
            let holeY = bridgeRect.minY + bridgeH * 0.52
            let capR = bridgeH * 0.205
            for cx in [bridgeRect.minX + bridgeW * 0.185, bridgeRect.maxX - bridgeW * 0.185] {
                let cRect = CGRect(x: cx - capR, y: holeY - capR, width: capR * 2, height: capR * 2)
                ctx.fill(Path(ellipseIn: cRect), with: .color(Color(hex: "#040508")))
                ctx.stroke(
                    Path(ellipseIn: cRect),
                    with: .linearGradient(
                        Gradient(colors: [Color.black.opacity(0.85), Color.white.opacity(0.24)]),
                        startPoint: CGPoint(x: cRect.minX, y: cRect.minY),
                        endPoint: CGPoint(x: cRect.maxX, y: cRect.maxY)
                    ),
                    lineWidth: 0.85
                )
            }
            let slotW = bridgeH * 0.42
            let slotH = bridgeH * 0.30
            for sx in [bridgeRect.minX + bridgeW * 0.345, bridgeRect.maxX - bridgeW * 0.345] {
                let sRect = CGRect(x: sx - slotW * 0.5, y: holeY - slotH * 0.5, width: slotW, height: slotH)
                ctx.fill(Path(roundedRect: sRect, cornerRadius: 1.8), with: .color(Color(hex: "#040508")))
                ctx.stroke(
                    Path(roundedRect: sRect, cornerRadius: 1.8),
                    with: .linearGradient(
                        Gradient(colors: [Color.black.opacity(0.80), Color.white.opacity(0.20)]),
                        startPoint: CGPoint(x: sRect.minX, y: sRect.minY),
                        endPoint: CGPoint(x: sRect.maxX, y: sRect.maxY)
                    ),
                    lineWidth: 0.7
                )
            }

            // 7. 5 Countersunk Precision Phillips Micro-Screws (subtly varied torque angles like real hardware!)
            let insetX = w * 0.037
            let insetY = h * 0.064
            let screwSpecs: [(CGPoint, Double)] = [
                (CGPoint(x: insetX, y: insetY), 0.24),
                (CGPoint(x: w - insetX, y: insetY), -0.45),
                (CGPoint(x: insetX, y: h - insetY), 0.66),
                (CGPoint(x: w - insetX, y: h - insetY), -0.31),
                (CGPoint(x: w * 0.5, y: bridgeRect.minY + bridgeH * 0.36), 0.16)
            ]
            let screwR: CGFloat = 2.85
            for (pt, angle) in screwSpecs {
                // Dark countersunk counterbore well
                let wellR = screwR + 1.05
                let wellRect = CGRect(x: pt.x - wellR, y: pt.y - wellR, width: wellR * 2, height: wellR * 2)
                ctx.fill(Path(ellipseIn: wellRect), with: .color(Color.black.opacity(0.68)))
                ctx.stroke(
                    Path(ellipseIn: wellRect),
                    with: .linearGradient(
                        Gradient(colors: [Color.black.opacity(0.85), Color.white.opacity(0.22)]),
                        startPoint: CGPoint(x: wellRect.minX, y: wellRect.minY),
                        endPoint: CGPoint(x: wellRect.maxX, y: wellRect.maxY)
                    ),
                    lineWidth: 0.6
                )

                // Conical machined stainless/brass head
                let headRect = CGRect(x: pt.x - screwR, y: pt.y - screwR, width: screwR * 2, height: screwR * 2)
                ctx.fill(
                    Path(ellipseIn: headRect),
                    with: .radialGradient(
                        Gradient(colors: isDay
                            ? [Color(hex: "#e2e8f0"), Color(hex: "#8b98a9"), Color(hex: "#3d4654")]
                            : [Color(hex: "#edd79a"), Color(hex: "#9e8145"), Color(hex: "#3f331c")]
                        ),
                        center: CGPoint(x: pt.x - 0.9, y: pt.y - 0.9),
                        startRadius: 0.3,
                        endRadius: screwR
                    )
                )

                // Individually angled Phillips cross-slot
                let arm = screwR * 0.62
                for offset in [0.0, Double.pi * 0.5] {
                    let a = angle + offset
                    let dx = CGFloat(cos(a)) * arm
                    let dy = CGFloat(sin(a)) * arm
                    var slot = Path()
                    slot.move(to: CGPoint(x: pt.x - dx, y: pt.y - dy))
                    slot.addLine(to: CGPoint(x: pt.x + dx, y: pt.y + dy))
                    ctx.stroke(slot, with: .color(Color.black.opacity(0.68)), lineWidth: 0.75)
                }
            }
        }
    }
}

/// Static GPU-cached vintage Sony/TDK archival paper (Day) & brushed graphite-gold foil (Night) label substrate.
private struct WalkmanCassetteLabelSubstrateCanvas: View {
    let isDay: Bool
    let albumTint: Color
    let cobaltStripe: Color
    let vermilionAccent: Color
    let goldFoil: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let fullRect = CGRect(origin: .zero, size: size)

            // 1. Base Archival Cream Paper (Day) / Brushed Graphite Metallic Foil (Night)
            ctx.fill(
                Path(fullRect),
                with: .linearGradient(
                    Gradient(colors: isDay
                        ? [Color(hex: "#f5f1e8"), Color(hex: "#ece6da"), Color(hex: "#dfd8c8")]
                        : [Color(hex: "#212024"), Color(hex: "#17161a"), Color(hex: "#111014")]
                    ),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )

            // 2. Subtle tactile horizontal paper fibers (Day) or fine brushed aluminum grain (Night)
            let lineStep: CGFloat = isDay ? 2.5 : 2.0
            for y in stride(from: 1.5, to: h, by: lineStep) {
                var hair = Path()
                hair.move(to: CGPoint(x: 0, y: y))
                hair.addLine(to: CGPoint(x: w, y: y))
                let alpha = (Int(y) % 2 == 0) ? (isDay ? 0.025 : 0.032) : (isDay ? 0.012 : 0.015)
                ctx.stroke(hair, with: .color(isDay ? Color.black.opacity(alpha) : Color.white.opacity(alpha)), lineWidth: 0.5)
            }

            // 3. Classic upper recordable index ruled lines behind title/artist
            let ruleStartX = w * 0.255
            let ruleEndX = w * 0.932
            for frac: CGFloat in [0.285, 0.422] {
                var rule = Path()
                rule.move(to: CGPoint(x: ruleStartX, y: h * frac))
                rule.addLine(to: CGPoint(x: ruleEndX, y: h * frac))
                ctx.stroke(
                    rule,
                    with: .color(isDay ? Color(hex: "#7c8899").opacity(0.24) : goldFoil.opacity(0.16)),
                    lineWidth: 0.55
                )
            }

            // 4. Lower edition graphic field (wraps gracefully behind & beside the panoramic tape window)
            let beltY = h * 0.464
            let lowerRect = CGRect(x: 0, y: beltY, width: w, height: h - beltY)
            ctx.fill(
                Path(lowerRect),
                with: .linearGradient(
                    Gradient(colors: isDay
                        ? [Color(hex: "#1c3352"), Color(hex: "#132238")]
                        : [Color(hex: "#131216"), Color(hex: "#0b0a0d")]
                    ),
                    startPoint: CGPoint(x: 0, y: beltY),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )

            // Delicate harmonized album color wash inside the dark lower graphic belt
            ctx.fill(
                Path(lowerRect),
                with: .linearGradient(
                    Gradient(colors: [albumTint.opacity(isDay ? 0.22 : 0.20), Color.clear]),
                    startPoint: CGPoint(x: 0, y: beltY),
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            // 5. Iconic 1979 TPS-L2 Tri-Stripe Accent Belt separating header from tape window
            let stripe1 = CGRect(x: 0, y: beltY - 2.6, width: w, height: 1.6)
            ctx.fill(Path(stripe1), with: .color(isDay ? cobaltStripe : goldFoil.opacity(0.85)))

            let stripe2 = CGRect(x: 0, y: beltY - 0.8, width: w, height: 1.3)
            ctx.fill(Path(stripe2), with: .color(vermilionAccent.opacity(isDay ? 0.92 : 0.88)))

            let stripe3 = CGRect(x: 0, y: beltY + 0.8, width: w, height: 0.7)
            ctx.fill(Path(stripe3), with: .color(isDay ? Color.white.opacity(0.28) : goldFoil.opacity(0.35)))

            // 6. Precision micro shoulder registration ticks flanking the lower window edges
            for sideX in [w * 0.025, w * 0.975] {
                for row in 0..<4 {
                    let ty = h * 0.56 + CGFloat(row) * (h * 0.085)
                    var tick = Path()
                    tick.move(to: CGPoint(x: sideX - 2.0, y: ty))
                    tick.addLine(to: CGPoint(x: sideX + 2.0, y: ty))
                    ctx.stroke(
                        tick,
                        with: .color(isDay ? Color.white.opacity(0.22) : goldFoil.opacity(0.28)),
                        lineWidth: 0.7
                    )
                }
            }
        }
        .drawingGroup()
    }
}

/// Silkscreened clear-window gauge marks (`100 · 50 · 0`, fine tick ruler & subtle optical glass rim)
/// printed on the inner clear acrylic pane directly over the rotating tape packs.
private struct WalkmanTapeWindowScaleOverlay: View {
    let isDay: Bool
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let scaleInk = isDay ? Color(hex: "#eef3f8").opacity(0.56) : Color(hex: "#edd9a3").opacity(0.52)
                let minorInk = isDay ? Color(hex: "#eef3f8").opacity(0.28) : Color(hex: "#edd9a3").opacity(0.26)

                // Center precision graduation ruler across top of transparent tape window
                let rulerLeft = w * 0.315
                let rulerRight = w * 0.685
                let rulerSpan = rulerRight - rulerLeft
                let baselineY = h * 0.225

                var baseLine = Path()
                baseLine.move(to: CGPoint(x: rulerLeft, y: baselineY))
                baseLine.addLine(to: CGPoint(x: rulerRight, y: baselineY))
                ctx.stroke(baseLine, with: .color(minorInk), lineWidth: 0.6)

                let tickCount = 12
                for i in 0...tickCount {
                    let t = CGFloat(i) / CGFloat(tickCount)
                    let x = rulerLeft + t * rulerSpan
                    let isMajor = (i == 0 || i == tickCount / 2 || i == tickCount)
                    let tickH: CGFloat = isMajor ? 4.4 : 2.3
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: baselineY))
                    tick.addLine(to: CGPoint(x: x, y: baselineY + tickH))
                    ctx.stroke(tick, with: .color(isMajor ? scaleInk : minorInk), lineWidth: isMajor ? 0.85 : 0.6)
                }

                // Mathematically exact silkscreened numerals (`100`, `50`, `0`) centered above each major tick
                let labelColor = isDay ? Color(hex: "#eef3f8").opacity(0.66) : Color(hex: "#edd9a3").opacity(0.62)
                let labelY = baselineY - 1.5
                for (text, xPos) in [("100", rulerLeft), ("50", w * 0.5), ("0", rulerRight)] {
                    let resolved = ctx.resolve(
                        Text(text)
                            .font(.system(size: 5.8, weight: .bold, design: .monospaced))
                            .foregroundColor(labelColor)
                    )
                    ctx.draw(resolved, at: CGPoint(x: xPos, y: labelY), anchor: .bottom)
                }

                // Tiny center diamond index reticle
                let midX = w * 0.5
                let diaY = h * 0.855
                var diamond = Path()
                diamond.move(to: CGPoint(x: midX, y: diaY - 2.3))
                diamond.addLine(to: CGPoint(x: midX + 2.1, y: diaY))
                diamond.addLine(to: CGPoint(x: midX, y: diaY + 2.3))
                diamond.addLine(to: CGPoint(x: midX - 2.1, y: diaY))
                diamond.closeSubpath()
                ctx.fill(diamond, with: .color(scaleInk))

                // Delicate horizontal acrylic window specular catchlight across upper third
                let sheenRect = CGRect(x: 0, y: 0, width: w, height: h * 0.34)
                ctx.fill(
                    Path(sheenRect),
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.065), Color.clear]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: sheenRect.height)
                    )
                )
            }

            // Inner recessed window acrylic rim stroke (crisp bottom polish catchlight)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.75),
                            Color.white.opacity(isDay ? 0.34 : 0.22)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
    }
}

// MARK: - 4. Isolated 30 Hz Twin Rotating Cassette Reels Leaf View (STRICT 0 Hz IDLE GUARD!)

@MainActor
private final class WalkmanDualReelRotationTracker {
    var leftAngleRad: Double = 0.22
    var rightAngleRad: Double = 1.08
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
    var isLoaded: Bool = true

    @State private var tracker = WalkmanDualReelRotationTracker()

    private var shouldSpin: Bool {
        shouldAnimate && isPlaying && !isSwapping && isLoaded
    }

    private var normalizedProgress: Double {
        guard isLoaded, clock.duration > 0 else { return 0.28 }
        return max(0.0, min(1.0, clock.currentTime / clock.duration))
    }

    var body: some View {
        let progress = normalizedProgress
        // Constant-area tape reel physics: left supply reel shrinks, right take-up reel grows
        let minFrac = 0.54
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

/// Shared watchmaker-precision Canvas renderer for anisotropic wound magnetic tape packs,
/// sculpted 6-tooth spline hubs, leader anchor clips & machined Walkman drive spindles.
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

        // 1. Deep recessed optical viewing chamber
        ctx.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [Color(hex: "#05070a"), Color(hex: "#0d1118"), Color(hex: "#06080c")]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: h)
            )
        )

        // Subtle machined aluminum backplate inspection cutout peeking between the twin reels
        let centerPlateW = w * 0.25
        let centerPlateH = h * 0.58
        let centerPlate = CGRect(
            x: (w - centerPlateW) * 0.5,
            y: (h - centerPlateH) * 0.5 + h * 0.04,
            width: centerPlateW,
            height: centerPlateH
        )
        ctx.fill(
            Path(roundedRect: centerPlate, cornerRadius: 3),
            with: .linearGradient(
                Gradient(colors: [Color.white.opacity(0.05), Color.white.opacity(0.018)]),
                startPoint: CGPoint(x: centerPlate.minX, y: centerPlate.minY),
                endPoint: CGPoint(x: centerPlate.minX, y: centerPlate.maxY)
            )
        )
        ctx.stroke(
            Path(roundedRect: centerPlate, cornerRadius: 3),
            with: .color(Color.white.opacity(0.045)),
            lineWidth: 0.6
        )

        let leftCenter = CGPoint(x: w * (isCompactMini ? 0.24 : 0.235), y: h * 0.54)
        let rightCenter = CGPoint(x: w * (isCompactMini ? 0.76 : 0.765), y: h * 0.54)

        let maxTapeR = min(w * 0.265, h * (isCompactMini ? 0.58 : 0.84))
        let hubOuterR = maxTapeR * 0.44
        let leftTapeR = max(hubOuterR * 1.12, maxTapeR * CGFloat(leftFrac))
        let rightTapeR = max(hubOuterR * 1.12, maxTapeR * CGFloat(rightFrac))

        // 2. Taut glossy magnetic tape ribbon connecting lower tangents across the deck
        let ribbonLeftY = min(h - 1.5, leftCenter.y + leftTapeR * 0.86)
        let ribbonRightY = min(h - 1.5, rightCenter.y + rightTapeR * 0.86)
        var ribbon = Path()
        ribbon.move(to: CGPoint(x: leftCenter.x, y: ribbonLeftY))
        ribbon.addLine(to: CGPoint(x: rightCenter.x, y: ribbonRightY))
        ctx.stroke(
            ribbon,
            with: .color(isDay ? Color(hex: "#4a291a") : Color(hex: "#3b271c")),
            lineWidth: isCompactMini ? 1.8 : 2.6
        )
        var ribbonSheen = Path()
        ribbonSheen.move(to: CGPoint(x: leftCenter.x, y: ribbonLeftY - 0.7))
        ribbonSheen.addLine(to: CGPoint(x: rightCenter.x, y: ribbonRightY - 0.7))
        ctx.stroke(
            ribbonSheen,
            with: .color(Color(hex: "#a87654").opacity(0.42)),
            lineWidth: 0.65
        )

        // 3. Draw Left & Right Anisotropic Glossy Magnetic Tape Packs + Precision Sculpted Hubs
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

        // 4. Deep recessed interior window edge shadows (top & bottom depth cavity)
        let topShadow = CGRect(x: 0, y: 0, width: w, height: h * 0.24)
        ctx.fill(
            Path(topShadow),
            with: .linearGradient(
                Gradient(colors: [Color.black.opacity(0.66), Color.black.opacity(0.18), Color.clear]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: topShadow.height)
            )
        )
        let botShadow = CGRect(x: 0, y: h * 0.84, width: w, height: h * 0.16)
        ctx.fill(
            Path(botShadow),
            with: .linearGradient(
                Gradient(colors: [Color.clear, Color.black.opacity(0.45)]),
                startPoint: CGPoint(x: 0, y: botShadow.minY),
                endPoint: CGPoint(x: 0, y: h)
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
        let tapeRect = CGRect(
            x: center.x - tapeRadius,
            y: center.y - tapeRadius,
            width: tapeRadius * 2,
            height: tapeRadius * 2
        )

        // A. Cast ambient shadow under magnetic tape pancake
        let dropRect = tapeRect.insetBy(dx: -1.5, dy: -1.5).offsetBy(dx: 0, dy: 1.5)
        ctx.fill(Path(ellipseIn: dropRect), with: .color(Color.black.opacity(0.55)))

        // B. Rich Ferric-Chrome Oxide Magnetic Tape Pack Base
        ctx.fill(
            Path(ellipseIn: tapeRect),
            with: .radialGradient(
                Gradient(colors: isDay
                    ? [Color(hex: "#4c2c1d"), Color(hex: "#2f1a10"), Color(hex: "#1c0f09")]
                    : [Color(hex: "#3a2920"), Color(hex: "#231914"), Color(hex: "#130e0c")]
                ),
                center: center,
                startRadius: hubRadius * 0.92,
                endRadius: tapeRadius
            )
        )

        // C. Anisotropic Conic Studio Specular Sheen (two opposing fan reflections like real glossy polyester tape!)
        let sheenHighlight = isDay ? Color(hex: "#b5825d").opacity(0.28) : Color(hex: "#d4a875").opacity(0.24)
        let sheenMid = isDay ? Color(hex: "#73462e").opacity(0.10) : Color(hex: "#7a5b3e").opacity(0.08)
        ctx.fill(
            Path(ellipseIn: tapeRect),
            with: .conicGradient(
                Gradient(stops: [
                    .init(color: Color.clear, location: 0.00),
                    .init(color: sheenMid, location: 0.08),
                    .init(color: sheenHighlight, location: 0.14),
                    .init(color: sheenMid, location: 0.21),
                    .init(color: Color.clear, location: 0.32),
                    .init(color: Color.clear, location: 0.50),
                    .init(color: sheenMid, location: 0.58),
                    .init(color: sheenHighlight.opacity(0.75), location: 0.64),
                    .init(color: sheenMid, location: 0.71),
                    .init(color: Color.clear, location: 0.82),
                    .init(color: Color.clear, location: 1.00)
                ]),
                center: center,
                angle: .degrees(-135)
            )
        )

        // D. Dense Micro-Concentric Polyester Tape Windings (1.9pt step for tactile wound-ribbon realism)
        let grooveStep: CGFloat = isCompactMini ? 2.4 : 2.1
        var r = hubRadius + 1.8
        var bandIdx = 0
        while r < tapeRadius - 0.8 {
            let gRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let isBrightLayer = (bandIdx % 3 == 0)
            let lineColor = isBrightLayer
                ? Color(hex: isDay ? "#8c5b3e" : "#9c7450").opacity(0.22)
                : Color.black.opacity(0.28)
            ctx.stroke(Path(ellipseIn: gRect), with: .color(lineColor), lineWidth: 0.55)
            r += grooveStep
            bandIdx += 1
        }

        // Outer magnetic tape rim edge catchlight
        ctx.stroke(
            Path(ellipseIn: tapeRect),
            with: .linearGradient(
                Gradient(colors: [
                    Color(hex: isDay ? "#a6714d" : "#bd9260").opacity(0.55),
                    Color.black.opacity(0.55)
                ]),
                startPoint: CGPoint(x: tapeRect.minX, y: tapeRect.minY),
                endPoint: CGPoint(x: tapeRect.maxX, y: tapeRect.maxY)
            ),
            lineWidth: 0.9
        )

        // E. Sculpted Precision Molded Cassette Spool Hub (Ceramic Ivory Day / Satin Champagne Aluminum Night)
        let hubLight = isDay ? Color(hex: "#f7f5f0") : Color(hex: "#eee2c5")
        let hubMid = isDay ? Color(hex: "#d6dbe3") : Color(hex: "#c4ad7a")
        let hubDark = isDay ? Color(hex: "#8b96a6") : Color(hex: "#78633b")
        let hubRect = CGRect(
            x: center.x - hubRadius,
            y: center.y - hubRadius,
            width: hubRadius * 2,
            height: hubRadius * 2
        )

        // Subtle recessed shadow separating tape pack from hub flange
        let hubSeatRect = hubRect.insetBy(dx: -1.1, dy: -1.1)
        ctx.fill(Path(ellipseIn: hubSeatRect), with: .color(Color.black.opacity(0.62)))

        // Molded outer flange ring
        ctx.fill(
            Path(ellipseIn: hubRect),
            with: .radialGradient(
                Gradient(colors: [hubLight, hubMid, hubDark]),
                center: CGPoint(x: center.x - hubRadius * 0.24, y: center.y - hubRadius * 0.24),
                startRadius: 1,
                endRadius: hubRadius
            )
        )
        ctx.stroke(Path(ellipseIn: hubRect), with: .color(Color.black.opacity(0.52)), lineWidth: 0.75)

        // Concentric precision molded collar groove on hub face
        let grooveR = hubRadius * 0.78
        ctx.stroke(
            Path(ellipseIn: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2)),
            with: .color(Color.black.opacity(0.20)),
            lineWidth: 0.6
        )

        // F. 3 Architectural Rotating Cutout Windows + 3 Fine Radial Timing Bars + 1 Iconic Leader Anchor Clip!
        let slotInnerR = hubRadius * 0.62
        let slotOuterR = hubRadius * 0.89
        let halfArc = 0.22 // radians
        for i in 0..<3 {
            let baseA = angleRad + Double(i) * (2.0 * .pi / 3.0)
            var windowArc = Path()
            windowArc.addArc(
                center: center,
                radius: slotOuterR,
                startAngle: .radians(baseA - halfArc),
                endAngle: .radians(baseA + halfArc),
                clockwise: false
            )
            windowArc.addArc(
                center: center,
                radius: slotInnerR,
                startAngle: .radians(baseA + halfArc),
                endAngle: .radians(baseA - halfArc),
                clockwise: true
            )
            windowArc.closeSubpath()
            ctx.fill(windowArc, with: .color(Color(hex: "#141923").opacity(0.84)))
            ctx.stroke(windowArc, with: .color(Color.white.opacity(0.28)), lineWidth: 0.45)

            // Alternate fine radial timing index mark halfway between windows
            let midA = baseA + (.pi / 3.0)
            var tick = Path()
            tick.move(to: CGPoint(x: center.x + CGFloat(cos(midA)) * (hubRadius * 0.66), y: center.y + CGFloat(sin(midA)) * (hubRadius * 0.66)))
            tick.addLine(to: CGPoint(x: center.x + CGFloat(cos(midA)) * (hubRadius * 0.88), y: center.y + CGFloat(sin(midA)) * (hubRadius * 0.88)))
            ctx.stroke(tick, with: .color(Color.black.opacity(0.32)), lineWidth: isCompactMini ? 0.8 : 1.05)
        }

        // Iconic Tape Leader Locking Clamp Wedge embedded at 0° on the outer hub perimeter (makes rotation pop!)
        let clipAngle = angleRad + (.pi / 3.0)
        let clipInnerR = hubRadius * 0.74
        let clipOuterR = hubRadius * 0.99
        let clipHalf = 0.14
        var clipPath = Path()
        clipPath.addArc(center: center, radius: clipOuterR, startAngle: .radians(clipAngle - clipHalf), endAngle: .radians(clipAngle + clipHalf), clockwise: false)
        clipPath.addArc(center: center, radius: clipInnerR, startAngle: .radians(clipAngle + clipHalf), endAngle: .radians(clipAngle - clipHalf), clockwise: true)
        clipPath.closeSubpath()
        ctx.fill(
            clipPath,
            with: .color(isDay ? Color(hex: "#d6522d").opacity(0.92) : Color(hex: "#e39b3b").opacity(0.92))
        )

        // G. Dark Recessed Central Spline Bore
        let cavityR = hubRadius * 0.56
        let cavityRect = CGRect(
            x: center.x - cavityR,
            y: center.y - cavityR,
            width: cavityR * 2,
            height: cavityR * 2
        )
        ctx.fill(
            Path(ellipseIn: cavityRect),
            with: .radialGradient(
                Gradient(colors: [Color(hex: "#080b10"), Color(hex: "#151b26")]),
                center: center,
                startRadius: 1,
                endRadius: cavityR
            )
        )
        ctx.stroke(Path(ellipseIn: cavityRect), with: .color(Color.black.opacity(0.75)), lineWidth: 0.75)

        // H. 6 Sculpted Trapezoidal Inward Gear Spline Teeth (radially shaded beveled polygons!)
        let toothBaseR = cavityR * 1.03
        let toothTipR = cavityR * 0.50
        let baseHalfA = 0.145
        let tipHalfA = 0.085
        for i in 0..<6 {
            let a = angleRad + Double(i) * (.pi / 3.0)
            var tooth = Path()
            tooth.move(to: CGPoint(x: center.x + CGFloat(cos(a - baseHalfA)) * toothBaseR, y: center.y + CGFloat(sin(a - baseHalfA)) * toothBaseR))
            tooth.addLine(to: CGPoint(x: center.x + CGFloat(cos(a - tipHalfA)) * toothTipR, y: center.y + CGFloat(sin(a - tipHalfA)) * toothTipR))
            tooth.addLine(to: CGPoint(x: center.x + CGFloat(cos(a + tipHalfA)) * toothTipR, y: center.y + CGFloat(sin(a + tipHalfA)) * toothTipR))
            tooth.addLine(to: CGPoint(x: center.x + CGFloat(cos(a + baseHalfA)) * toothBaseR, y: center.y + CGFloat(sin(a + baseHalfA)) * toothBaseR))
            tooth.closeSubpath()
            ctx.fill(
                tooth,
                with: .radialGradient(
                    Gradient(colors: [hubMid, hubLight]),
                    center: center,
                    startRadius: toothTipR,
                    endRadius: toothBaseR
                )
            )
            ctx.stroke(tooth, with: .color(Color.black.opacity(0.32)), lineWidth: 0.4)
        }

        // I. Machined Steel/Brass Walkman Drive Spindle Axle Rotating Inside Hub Bore
        let spindleR = cavityR * 0.36
        let spindleRect = CGRect(
            x: center.x - spindleR,
            y: center.y - spindleR,
            width: spindleR * 2,
            height: spindleR * 2
        )
        ctx.fill(
            Path(ellipseIn: spindleRect),
            with: .radialGradient(
                Gradient(colors: isDay
                    ? [Color(hex: "#e2e8f0"), Color(hex: "#64748b"), Color(hex: "#1e293b")]
                    : [Color(hex: "#f5df9c"), Color(hex: "#9e8042"), Color(hex: "#292114")]
                ),
                center: CGPoint(x: center.x - spindleR * 0.25, y: center.y - spindleR * 0.25),
                startRadius: 0.3,
                endRadius: spindleR
            )
        )
        ctx.stroke(
            Path(ellipseIn: spindleRect),
            with: .color(Color.white.opacity(isDay ? 0.30 : 0.24)),
            lineWidth: 0.45
        )
        let centerHoleR = spindleR * 0.34
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - centerHoleR, y: center.y - centerHoleR, width: centerHoleR * 2, height: centerHoleR * 2)),
            with: .color(Color(hex: "#080b10"))
        )
    }
}

// MARK: - 5. Top-Layer 3D Hinged Optical Translucent Cassette Door & Recessed Bezel AO

/// Iconic Walkman bottom-hinged 3D flip-open cassette door!
/// - When closed (`doorAngleDeg == 0` and `!isDoorDetached`), renders realistic directional bezel cast shadows
///   plus low-haze anti-reflective optical acrylic glass so the refined cassette inside stays tack-sharp.
/// - When flipping open (`doorAngleDeg` up to `-38°`), tilts outward toward the viewer around `.bottom`, exposing
///   brushed metallic door cheeks, top latch bezel, realistic cast shadow, and carrying the cassette shell
///   inside the door pocket so cassettes visibly glide UP OUT of the tilted open lid and DROP IN on swap!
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
                // Realistic deep bezel cast shadow (top-left studio light casting shadow from Walkman aluminum frame onto cassette)
                if openFactor < 0.95 {
                    ZStack {
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: [Color.black.opacity(0.62), Color.black.opacity(0.24), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: h * 0.145)
                            Spacer(minLength: 0)
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.30)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: h * 0.08)
                        }

                        HStack(spacing: 0) {
                            LinearGradient(
                                colors: [Color.black.opacity(0.42), Color.black.opacity(0.12), Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: w * 0.065)
                            Spacer(minLength: 0)
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.32)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: w * 0.05)
                        }
                    }
                    .clipShape(clipShape)
                    .opacity(1.0 - openFactor * 0.78)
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
                    if isDoorDetached && displayInfo.isLoaded {
                        WalkmanCassetteShellView(
                            clock: clock,
                            displayInfo: displayInfo,
                            isDay: isDay,
                            isPlaying: isPlaying && openFactor < 0.12,
                            shouldAnimate: shouldAnimate && openFactor < 0.12,
                            isSwapping: isSwapping
                        )
                        .frame(width: w * 0.962, height: h * 0.946)
                        .offset(y: -h * 0.004 + h * cassetteSlideYRatio)
                        .opacity(cassetteOpacity)
                        .shadow(color: .black.opacity(0.65), radius: 8, x: 0, y: 5)
                    }

                    // 3) Low-Haze Optical Acrylic Front Viewing Glass + Dynamic Open-Door Glare + Top Latch Lip
                    ZStack {
                        // Ultra-clean optical acrylic body (keeps closed cassette razor-sharp; brightens dynamically when opened)
                        clipShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity((isDay ? 0.022 : 0.014) + openFactor * 0.095),
                                        Color.clear,
                                        Color.black.opacity(openFactor * 0.11)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                        // Crisp narrow optical diagonal glass reflection (never milky or washed-out when closed!)
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity((isDay ? 0.075 : 0.055) + openFactor * 0.14), location: 0.00),
                                .init(color: Color.white.opacity((isDay ? 0.025 : 0.018) + openFactor * 0.05), location: 0.17),
                                .init(color: Color.white.opacity((isDay ? 0.085 : 0.060) + openFactor * 0.12), location: 0.215),
                                .init(color: Color.clear, location: 0.232),
                                .init(color: Color.clear, location: 0.76),
                                .init(color: Color.white.opacity((isDay ? 0.032 : 0.022) + openFactor * 0.065), location: 0.83),
                                .init(color: Color.clear, location: 0.855)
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
                                            ? Color.white.opacity(0.24 + openFactor * 0.55)
                                            : Color(hex: "#d4af37").opacity(0.18 + openFactor * 0.55),
                                        Color.white.opacity(0.08 + openFactor * 0.18),
                                        Color.black.opacity(0.42 + openFactor * 0.25)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.95 + openFactor * 1.1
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
        let r: CGFloat = 3.5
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
        let inset = rect.width * 0.078
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
