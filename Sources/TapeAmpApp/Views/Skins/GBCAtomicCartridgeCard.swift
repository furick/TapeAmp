import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// Game Boy Color Atomic Purple 3D Molded Translucent Cartridge Card (0 Hz Static)
// - Vertical collector silhouette via GameBoyCartridgeShape(cornerRadius: 5.5)
// - Translucent smoked Atomic Purple polycarbonate shell with subtle visible
//   interior PCB silhouette, metallic silver CR2025 coin-cell battery, and
//   bottom vertical gold edge-connector pins (100% static vector shapes, 0 Hz)
// - Top 4 molded grip grooves, centered embossed `TAPE BOY COLOR` oval plate,
//   side grip channels, sunken glossy artwork well + `CGB-FLAC` stamp, bottom ▼
// - Isolated per-card hover state for smooth 2,200+ album grid scrolling
// ============================================================================

public struct GBCAtomicCartridgeCard: View {
    public let album: AlbumSummary
    public let isCurrent: Bool
    public let palette: SkinPalette
    public let onPlay: () -> Void
    public let onSelect: () -> Void
    public let onScrapeAlbum: () -> Void

    @State private var isHovered: Bool = false

    public init(
        album: AlbumSummary,
        isCurrent: Bool,
        palette: SkinPalette,
        onPlay: @escaping () -> Void,
        onSelect: @escaping () -> Void,
        onScrapeAlbum: @escaping () -> Void
    ) {
        self.album = album
        self.isCurrent = isCurrent
        self.palette = palette
        self.onPlay = onPlay
        self.onSelect = onSelect
        self.onScrapeAlbum = onScrapeAlbum
    }

    private var subtitleText: String {
        if album.year > 0 {
            return "\(album.albumArtist) · \(album.trackCount)首 · \(album.year)"
        }
        return "\(album.albumArtist) · \(album.trackCount)首"
    }

    public var body: some View {
        VStack(spacing: 7) {
            cartridgeBody
                .offset(y: isHovered ? -3 : 0)
                .animation(.easeOut(duration: 0.16), value: isHovered)

            // Minimal 2-line external caption below the cartridge shell
            VStack(spacing: 2) {
                Text(album.album)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)

                Text(subtitleText)
                    .font(.system(size: 9.5))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("插入卡带播放", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑标签 / 在线刮削...", action: onScrapeAlbum)
        }
    }

    // MARK: - 3D Translucent Smoked Atomic Purple Cartridge Shell

    private var cartridgeBody: some View {
        let shape = GameBoyCartridgeShape(cornerRadius: 5.5)

        return Color.clear
            .aspectRatio(0.88, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let wellSide = w * 0.74
                    let stickerSide = max(24, wellSide - 5.0)
                    let stickerCenterY = h * 0.228 + wellSide * 0.5
                    let bottomBandTop = h * 0.228 + wellSide
                    let arrowCenterY = bottomBandTop + (h - bottomBandTop) * 0.5

                    ZStack {
                        // 1. Translucent Smoked Atomic Purple Polycarbonate Shell
                        shape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(hex: "#58448C"),
                                        Color(hex: "#433172"),
                                        Color(hex: "#36275E")
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )

                        // 2. Subtle Static 0 Hz Interior PCB + CR2025 Battery + Gold Edge Pins
                        GBCInteriorPCBVectorLayer()
                            .clipShape(shape)
                            .allowsHitTesting(false)

                        // 3. Smoked Polycarbonate Translucent Veil & Molded Perimeter Thickness
                        shape
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(hex: "#58448C").opacity(0.10),
                                        Color(hex: "#36275E").opacity(0.28)
                                    ],
                                    center: .center,
                                    startRadius: w * 0.18,
                                    endRadius: h * 0.65
                                )
                            )
                            .allowsHitTesting(false)

                        // 4. Top 4 Horizontal Molded Grip Grooves (cleanly stopping before top-right notch)
                        //    + Left/Right Vertical Side Grip Channels
                        GBCMoldedGripDetailsLayer()
                            .clipShape(shape)
                            .allowsHitTesting(false)

                        // 5. Centered Recessed Oval Nameplate (`TAPE BOY COLOR`)
                        ovalNameplate(width: w * 0.58, height: max(14, h * 0.122), fontSize: max(5.2, w * 0.044))
                            .position(x: w * 0.46, y: h * 0.114)
                            .allowsHitTesting(false)

                        // 6. Central Sunken Square Sticker Well + Glossy Artwork + `CGB-FLAC` Stamp
                        sunkenStickerWell(
                            wellSide: wellSide,
                            stickerSide: stickerSide,
                            cartridgeWidth: w
                        )
                        .position(x: w * 0.5, y: stickerCenterY)

                        // 7. Bottom Centered Sunken Translucent Triangle Arrow (▼)
                        sunkenDirectionArrow(width: w * 0.155, height: max(6.5, h * 0.052))
                            .position(x: w * 0.5, y: arrowCenterY)
                            .allowsHitTesting(false)

                        // 8. Crisp Translucent Lavender Specular Bevel Edge
                        shape
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(hex: "#C4B5FD").opacity(0.45),
                                        Color(hex: "#7C64B8").opacity(0.24),
                                        Color(hex: "#170E2E").opacity(0.85)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.15
                            )
                            .allowsHitTesting(false)

                        // 9. Active Playing State: Luminous Lavender Outer Border
                        if isCurrent {
                            shape
                                .stroke(Color(hex: "#DDD6FE"), lineWidth: 1.8)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: w, height: h)
                }
            }
            .shadow(
                color: isCurrent
                    ? Color(hex: "#DDD6FE").opacity(isHovered ? 0.52 : 0.36)
                    : (isHovered ? Color(hex: "#7C3AED").opacity(0.48) : Color.black.opacity(0.42)),
                radius: isCurrent ? (isHovered ? 12 : 8.5) : (isHovered ? 11 : 5),
                x: 0,
                y: isHovered ? 5 : 3
            )
            .shadow(
                color: isCurrent
                    ? Color(hex: "#8B5CF6").opacity(0.42)
                    : (isHovered ? Color.black.opacity(0.45) : Color.clear),
                radius: isCurrent ? 14 : 6,
                x: 0,
                y: isHovered ? 6 : 3
            )
    }

    // MARK: - Molded Subcomponents

    private func ovalNameplate(width: CGFloat, height: CGFloat, fontSize: CGFloat) -> some View {
        ZStack {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: "#2B1E4E").opacity(0.92),
                            Color(hex: "#3E2D6B").opacity(0.88)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(hex: "#140B29").opacity(0.88),
                            Color(hex: "#C4B5FD").opacity(0.36)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )

            Text("TAPE BOY COLOR")
                .font(.system(size: fontSize, weight: .heavy, design: .rounded))
                .italic()
                .tracking(0.4)
                .foregroundColor(Color(hex: "#DDD6FE").opacity(0.86))
                .shadow(color: Color(hex: "#120A26").opacity(0.8), radius: 0.4, x: 0, y: -0.5)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 5)
        }
        .frame(width: width, height: height)
    }

    private func sunkenStickerWell(wellSide: CGFloat, stickerSide: CGFloat, cartridgeWidth: CGFloat) -> some View {
        ZStack {
            // Sunken recessed dark smoked-purple sticker pocket
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(Color(hex: "#190F32").opacity(0.88))
                .overlay(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color(hex: "#100822").opacity(0.95),
                                    Color(hex: "#C4B5FD").opacity(0.36)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                )

            // Glossy Printed Album Artwork Sticker
            ZStack {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 96,
                    cornerRadius: 3
                )
                .scaleEffect(stickerSide / 96.0)
                .frame(width: stickerSide, height: stickerSide)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))

                // Static Diagonal Glossy Laminated Sticker Sheen (0 Hz)
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.24), location: 0.0),
                        .init(color: Color.white.opacity(0.08), location: 0.26),
                        .init(color: Color.clear, location: 0.43),
                        .init(color: Color.white.opacity(0.06), location: 0.78),
                        .init(color: Color.clear, location: 1.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .allowsHitTesting(false)

                // Subtle printed sticker paper border highlight
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    .allowsHitTesting(false)

                // Bottom-right Vintage Catalog Code Stamp (`CGB-FLAC`)
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        Text("CGB-FLAC")
                            .font(.system(size: max(5.2, cartridgeWidth * 0.043), weight: .heavy, design: .monospaced))
                            .tracking(0.25)
                            .foregroundColor(Color(hex: "#EDE9FE").opacity(0.94))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(Color(hex: "#150C2B").opacity(0.82))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .stroke(Color(hex: "#C4B5FD").opacity(0.34), lineWidth: 0.5)
                            )
                            .padding(3.5)
                    }
                }
                .allowsHitTesting(false)

                // Hover Circular Lavender/Violet Play Button over Center of Sticker
                if isHovered {
                    Color(hex: "#150C2B")
                        .opacity(0.28)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .allowsHitTesting(false)

                    Button(action: onPlay) {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: "#DDD6FE"), Color(hex: "#A78BFA"), Color(hex: "#7C3AED")],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 34, height: 34)
                                .overlay(
                                    Circle()
                                        .stroke(Color(hex: "#F5F3FF").opacity(0.88), lineWidth: 1.1)
                                )
                                .shadow(color: Color(hex: "#7C3AED").opacity(0.68), radius: 8, y: 2)

                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(hex: "#160D2B"))
                                .offset(x: 1.2)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("插入卡带播放")
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .frame(width: stickerSide, height: stickerSide)
        }
        .frame(width: wellSide, height: wellSide)
    }

    private func sunkenDirectionArrow(width: CGFloat, height: CGFloat) -> some View {
        let arrow = GBCCartridgeDownArrowShape()
        return ZStack {
            arrow
                .fill(Color(hex: "#1B1136").opacity(0.74))
            arrow
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(hex: "#120A26").opacity(0.88),
                            Color(hex: "#C4B5FD").opacity(0.38)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
        }
        .frame(width: width, height: height)
    }
}

// ============================================================================
// Static 0 Hz Translucent Interior PCB, CR2025 Battery & Gold Edge Connector
// ============================================================================

private struct GBCInteriorPCBVectorLayer: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height

            // 1. Subtle recessed dark PCB board silhouette inside the smoked shell
            let pcbRect = CGRect(
                x: w * 0.085,
                y: h * 0.135,
                width: w * 0.83,
                height: h * 0.825
            )
            let pcbPath = Path(roundedRect: pcbRect, cornerRadius: 3.5)
            ctx.fill(pcbPath, with: .color(Color(hex: "#19122F").opacity(0.44)))
            ctx.stroke(pcbPath, with: .color(Color(hex: "#8B74C8").opacity(0.18)), lineWidth: 0.75)

            // Faint teal-slate solder mask sheen + delicate orthogonal PCB traces & vias
            let traceColor = Color(hex: "#A78BFA").opacity(0.13)
            let viaColor = Color(hex: "#C4B5FD").opacity(0.18)
            let traceYFractions: [CGFloat] = [0.22, 0.34, 0.56, 0.72, 0.82]
            for (idx, yf) in traceYFractions.enumerated() {
                let y = h * yf
                var trace = Path()
                trace.move(to: CGPoint(x: pcbRect.minX + 3, y: y))
                let jogX = w * (0.28 + CGFloat(idx % 3) * 0.18)
                trace.addLine(to: CGPoint(x: jogX, y: y))
                trace.addLine(to: CGPoint(x: jogX + 7, y: y + 6))
                trace.addLine(to: CGPoint(x: pcbRect.maxX - 3, y: y + 6))
                ctx.stroke(trace, with: .color(traceColor), lineWidth: 0.8)

                let viaRect = CGRect(x: jogX - 1.6, y: y - 1.6, width: 3.2, height: 3.2)
                ctx.stroke(Path(ellipseIn: viaRect), with: .color(viaColor), lineWidth: 0.7)
            }

            // Faint dark ROM / MBC IC chip silhouette behind lower-left PCB margin
            let chipRect = CGRect(x: w * 0.11, y: h * 0.66, width: w * 0.24, height: h * 0.16)
            ctx.fill(Path(roundedRect: chipRect, cornerRadius: 2), with: .color(Color(hex: "#0F0A1F").opacity(0.36)))

            // 2. Subtle metallic silver CR2025 coin-cell battery near upper-right interior
            //    Positioned cleanly below top-right power-switch notch so its arc peeks through smoked plastic
            let batteryDiameter = w * 0.235
            let batteryCenter = CGPoint(x: w * 0.785, y: h * 0.215)
            let batteryRect = CGRect(
                x: batteryCenter.x - batteryDiameter * 0.5,
                y: batteryCenter.y - batteryDiameter * 0.5,
                width: batteryDiameter,
                height: batteryDiameter
            )

            // Battery solder clip tab
            let tabRect = CGRect(
                x: batteryCenter.x - batteryDiameter * 0.14,
                y: batteryRect.minY - batteryDiameter * 0.14,
                width: batteryDiameter * 0.28,
                height: batteryDiameter * 0.42
            )
            ctx.fill(
                Path(roundedRect: tabRect, cornerRadius: 1.5),
                with: .color(Color(hex: "#CBD5E1").opacity(0.22))
            )

            // Metallic silver CR2025 disc
            let batteryPath = Path(ellipseIn: batteryRect)
            ctx.fill(
                batteryPath,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(hex: "#F1F5F9").opacity(0.36),
                        Color(hex: "#CBD5E1").opacity(0.28),
                        Color(hex: "#64748B").opacity(0.24)
                    ]),
                    center: CGPoint(x: batteryCenter.x - batteryDiameter * 0.15, y: batteryCenter.y - batteryDiameter * 0.15),
                    startRadius: 0,
                    endRadius: batteryDiameter * 0.62
                )
            )
            ctx.stroke(batteryPath, with: .color(Color(hex: "#E2E8F0").opacity(0.34)), lineWidth: 0.9)

            // Inner stamped metallic battery ring
            let innerRing = batteryRect.insetBy(dx: batteryDiameter * 0.17, dy: batteryDiameter * 0.17)
            ctx.stroke(Path(ellipseIn: innerRing), with: .color(Color(hex: "#F8FAFC").opacity(0.22)), lineWidth: 0.6)

            // 3. Faint vertical gold edge-connector pins along the bottom interior edge
            let pinCount = 18
            let pinBandLeft = w * 0.135
            let pinBandWidth = w * 0.73
            let pitch = pinBandWidth / CGFloat(pinCount)
            let pinW = max(1.4, pitch * 0.54)
            let pinTop = h * 0.878
            let pinHeight = h * 0.098
            let pinGradient = Gradient(colors: [
                Color(hex: "#FCD34D").opacity(0.26),
                Color(hex: "#D97706").opacity(0.16)
            ])

            for i in 0..<pinCount {
                let x = pinBandLeft + CGFloat(i) * pitch + (pitch - pinW) * 0.5
                let pinRect = CGRect(x: x, y: pinTop, width: pinW, height: pinHeight)
                ctx.fill(
                    Path(roundedRect: pinRect, cornerRadius: 0.7),
                    with: .linearGradient(
                        pinGradient,
                        startPoint: CGPoint(x: pinRect.midX, y: pinRect.minY),
                        endPoint: CGPoint(x: pinRect.midX, y: pinRect.maxY)
                    )
                )
            }
        }
        .drawingGroup(opaque: false)
    }
}

// ============================================================================
// Static 0 Hz Molded Grip Grooves & Side Grip Channels
// ============================================================================

private struct GBCMoldedGripDetailsLayer: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height

            // Top 4 horizontal molded translucent grip grooves (stopping cleanly before the 14.5% top-right notch)
            let grooveStartX = w * 0.052
            let grooveEndX = w * 0.818
            let grooveW = max(10, grooveEndX - grooveStartX)
            let grooveTopStart = h * 0.044
            let grooveStep = h * 0.038
            let grooveH = max(1.5, h * 0.012)

            for i in 0..<4 {
                let y = grooveTopStart + CGFloat(i) * grooveStep
                let shadowRect = CGRect(x: grooveStartX, y: y, width: grooveW, height: grooveH)
                ctx.fill(
                    Path(roundedRect: shadowRect, cornerRadius: grooveH * 0.5),
                    with: .color(Color(hex: "#170E2E").opacity(0.64))
                )

                let highlightRect = CGRect(x: grooveStartX + 0.5, y: y + grooveH, width: grooveW - 1.0, height: max(0.75, grooveH * 0.55))
                ctx.fill(
                    Path(roundedRect: highlightRect, cornerRadius: 0.5),
                    with: .color(Color(hex: "#C4B5FD").opacity(0.28))
                )
            }

            // Left & right vertical molded side grip channels
            let channelW = max(3.6, w * 0.042)
            let channelY = h * 0.215
            let channelH = h * 0.665
            let leftRect = CGRect(x: w * 0.034, y: channelY, width: channelW, height: channelH)
            let rightRect = CGRect(x: w - w * 0.034 - channelW, y: channelY, width: channelW, height: channelH)

            for rect in [leftRect, rightRect] {
                let channelPath = Path(roundedRect: rect, cornerRadius: 1.8)
                ctx.fill(channelPath, with: .color(Color(hex: "#1E1438").opacity(0.62)))
                ctx.stroke(
                    channelPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(hex: "#120A24").opacity(0.84),
                            Color(hex: "#C4B5FD").opacity(0.30)
                        ]),
                        startPoint: CGPoint(x: rect.minX, y: rect.minY),
                        endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                    ),
                    lineWidth: 0.75
                )
            }
        }
        .drawingGroup(opaque: false)
    }
}

// ============================================================================
// Sunken Bottom Direction Triangle Shape (▼)
// ============================================================================

private struct GBCCartridgeDownArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
