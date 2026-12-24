import SwiftUI
import TapeAmpLibrary

// ============================================================================
// 1996 Game Boy Pocket 3D Molded Warm-Gray ABS Collector Cartridge Card
// - Authentic classic warm-gray matte ABS molded plastic (#E2DEC9 -> #BCB7A8)
// - 0 Hz static vector molding (top-right 14.5% x 10.5% power-lock notch,
//   4 grip grooves, recessed "TAPE BOY POCKET" pill nameplate, dual side grip
//   channels, sunken square glossy sticker well with "MGB-HIRES" stamp, and
//   bottom sunken molded downward arrow)
// - Pocket emerald-green (#2EC27E / #1E7A50 / #15803D) active ring & hover play
// - Isolated per-card hover state for butter-smooth 60fps scrolling over 2,200+ albums
// ============================================================================

public struct GBPocketCartridgeCard: View {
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
        let base = "\(album.albumArtist) · \(album.trackCount)首"
        return album.year > 0 ? "\(base) · \(album.year)" : base
    }

    public var body: some View {
        VStack(spacing: 7) {
            cartridgeShell
                .offset(y: isHovered ? -3 : 0)
                .animation(.easeOut(duration: 0.16), value: isHovered)

            // External minimal 2-line caption BELOW the cartridge (crisp on FSTN LCD well)
            VStack(spacing: 2) {
                Text(album.album)
                    .font(.system(size: 11.5, weight: isCurrent ? .heavy : .bold))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(subtitleText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("插入卡带播放", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑标签 / 在线刮削...", action: onScrapeAlbum)
        }
    }

    // MARK: - 6-Layer 0 Hz Static Warm-Gray ABS Molded Cartridge

    private var cartridgeShell: some View {
        let shellShape = GameBoyCartridgeShape(cornerRadius: 5.5)

        return Color.clear
            .aspectRatio(0.88, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let grooveStartX = w * 0.055
                    let grooveEndX = w * 0.818 // stops cleanly before 14.5% top-right notch
                    let grooveWidth = max(8, grooveEndX - grooveStartX)
                    let grooveMidX = grooveStartX + grooveWidth * 0.5
                    let grooveHeight = max(1.1, h * 0.0095)
                    let grooveCatchlightH = max(0.8, h * 0.0065)
                    let grooveYFractions: [CGFloat] = [0.028, 0.051, 0.074, 0.097]

                    let pillW = w * 0.76
                    let pillH = max(11.5, h * 0.086)
                    let pillY = h * 0.168

                    let channelW = max(5.0, w * 0.055)
                    let channelH = h * 0.630
                    let centerY = h * 0.550

                    let wellSide = min(w * 0.728, h * 0.630)
                    let stickerSide = max(24, wellSide - 4)

                    let triW = w * 0.142
                    let triH = h * 0.054
                    let triY = h * 0.926

                    ZStack {
                        // Layer 1 & 2: Authentic Classic Warm-Gray Matte ABS Molded Shell + Specular Bevel
                        shellShape
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color(hex: "#E2DEC9"), location: 0.0),
                                        .init(color: Color(hex: "#DBD7CA"), location: 0.24),
                                        .init(color: Color(hex: "#D5D1C3"), location: 0.62),
                                        .init(color: Color(hex: "#BCB7A8"), location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                        // Subtle diagonal studio matte falloff
                        shellShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isHovered ? 0.18 : 0.11),
                                        Color.clear,
                                        Color(hex: "#7A7568").opacity(0.14)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )

                        // Inner molded top specular bevel & bottom rim shadow
                        shellShape
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isHovered ? 0.84 : 0.72),
                                        Color.white.opacity(0.16),
                                        Color(hex: "#6B6659").opacity(0.68)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 2.0
                            )

                        // Layer 3: Top 4 Horizontal Molded Grip Grooves (stopping before top-right notch)
                        ForEach(0..<4, id: \.self) { idx in
                            let y = h * grooveYFractions[idx]
                            Capsule(style: .continuous)
                                .fill(Color(hex: "#7A7568").opacity(0.84))
                                .frame(width: grooveWidth, height: grooveHeight)
                                .position(x: grooveMidX, y: y)

                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.78))
                                .frame(width: grooveWidth, height: grooveCatchlightH)
                                .position(x: grooveMidX, y: y + grooveHeight * 0.85)
                        }

                        // Layer 4A: Centered Recessed Pill Nameplate Embossed "TAPE BOY POCKET"
                        ZStack {
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: "#B8B3A4"), Color(hex: "#D5D1C3")],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [
                                                    Color(hex: "#7A7568").opacity(0.80),
                                                    Color.white.opacity(0.78)
                                                ],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.9
                                        )
                                )

                            Text("TAPE BOY POCKET")
                                .font(.system(size: max(5.6, w * 0.052), weight: .heavy, design: .rounded))
                                .italic()
                                .tracking(0.30)
                                .foregroundColor(Color(hex: "#6E695C").opacity(0.90))
                                .shadow(color: Color.white.opacity(0.74), radius: 0, x: 0, y: 0.6)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                                .padding(.horizontal, 6)
                        }
                        .frame(width: pillW, height: pillH)
                        .position(x: w * 0.5, y: pillY)

                        // Layer 4B: Left & Right Vertical Side Grip Channels
                        sideGripChannel(width: channelW, height: channelH)
                            .position(x: w * 0.062, y: centerY)

                        sideGripChannel(width: channelW, height: channelH)
                            .position(x: w * 0.938, y: centerY)

                        // Layer 5: Central Sunken Square Sticker Well + Glossy Artwork + Sheen + "MGB-HIRES"
                        ZStack {
                            // Sunken outer plastic bezel well
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(hex: "#8F8A7D").opacity(0.85),
                                            Color(hex: "#C8C3B5").opacity(0.78)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [
                                                    Color(hex: "#6B6659").opacity(0.82),
                                                    Color.white.opacity(0.76)
                                                ],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            lineWidth: 1.0
                                        )
                                )
                                .frame(width: wellSide, height: wellSide)

                            // Glossy printed album cover sticker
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

                                // Subtle diagonal glossy paper sheen (0 Hz static)
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.28), location: 0.0),
                                        .init(color: Color.white.opacity(0.10), location: 0.24),
                                        .init(color: Color.clear, location: 0.37),
                                        .init(color: Color.white.opacity(0.05), location: 0.74),
                                        .init(color: Color.clear, location: 1.0)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                .allowsHitTesting(false)

                                // Hairline sticker paper edge shading
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.24), lineWidth: 0.7)
                                    .allowsHitTesting(false)

                                // Retro catalog stamp badge ("MGB-HIRES")
                                VStack {
                                    Spacer(minLength: 0)
                                    HStack {
                                        Spacer(minLength: 0)
                                        Text("MGB-HIRES")
                                            .font(.system(size: max(5.4, w * 0.044), weight: .heavy, design: .monospaced))
                                            .tracking(0.3)
                                            .foregroundColor(Color(hex: "#E6F4EC"))
                                            .padding(.horizontal, 3.5)
                                            .padding(.vertical, 1.4)
                                            .background(Color(hex: "#141A16").opacity(0.76))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                                    }
                                }
                                .padding(3.5)
                                .allowsHitTesting(false)

                                // Hover circular Pocket emerald play button over center of sticker
                                if isHovered {
                                    Color.black.opacity(0.25)
                                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                        .allowsHitTesting(false)

                                    let btnSide = max(30, stickerSide * 0.36)
                                    Button(action: onPlay) {
                                        Circle()
                                            .fill(
                                                LinearGradient(
                                                    colors: [Color(hex: "#2EC27E"), Color(hex: "#15803D")],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: btnSide, height: btnSide)
                                            .overlay(
                                                Circle()
                                                    .strokeBorder(Color.white.opacity(0.52), lineWidth: 1.0)
                                            )
                                            .overlay(
                                                Image(systemName: "play.fill")
                                                    .font(.system(size: max(11, btnSide * 0.38), weight: .bold))
                                                    .foregroundColor(.white)
                                                    .offset(x: 1)
                                            )
                                            .shadow(color: Color.black.opacity(0.42), radius: 6, x: 0, y: 2)
                                    }
                                    .buttonStyle(.plain)
                                    .help("插入卡带播放")
                                    .transition(.opacity.combined(with: .scale(scale: 0.90)))
                                }
                            }
                            .frame(width: stickerSide, height: stickerSide)
                        }
                        .position(x: w * 0.5, y: centerY)

                        // Layer 6: Bottom Centered Sunken Molded Triangle Arrow (▼)
                        ZStack {
                            GBPocketCartridgeDownArrow()
                                .stroke(Color.white.opacity(0.72), lineWidth: 0.9)
                                .offset(y: 0.7)

                            GBPocketCartridgeDownArrow()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: "#898477"), Color(hex: "#B8B3A4")],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )

                            GBPocketCartridgeDownArrow()
                                .stroke(Color(hex: "#6B6659").opacity(0.65), lineWidth: 0.7)
                        }
                        .frame(width: triW, height: triH)
                        .position(x: w * 0.5, y: triY)
                        .allowsHitTesting(false)
                    }
                    .frame(width: w, height: h)
                    .clipShape(shellShape)
                    .overlay {
                        if isCurrent {
                            shellShape
                                .stroke(
                                    LinearGradient(
                                        colors: [Color(hex: "#2EC27E"), Color(hex: "#1E7A50"), Color(hex: "#15803D")],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.8
                                )
                        } else {
                            shellShape
                                .stroke(
                                    Color(hex: "#7A7568").opacity(isHovered ? 0.72 : 0.52),
                                    lineWidth: 0.85
                                )
                        }
                    }
                    .shadow(
                        color: isCurrent ? Color(hex: "#2EC27E").opacity(0.45) : .clear,
                        radius: isCurrent ? 7 : 0,
                        x: 0,
                        y: 0
                    )
                    .shadow(
                        color: Color.black.opacity(isHovered ? 0.36 : 0.22),
                        radius: isHovered ? 10 : 5,
                        x: 0,
                        y: isHovered ? 6 : 3
                    )
                }
            }
    }

    private func sideGripChannel(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.6, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(hex: "#A5A092").opacity(0.75),
                        Color(hex: "#CFCBC0").opacity(0.58)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color(hex: "#7A7568").opacity(0.70),
                                Color.white.opacity(0.62)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )
            .frame(width: width, height: height)
            .allowsHitTesting(false)
    }
}

/// Molded downward insertion indicator arrow (▼) recessed into the lower ABS shell.
private struct GBPocketCartridgeDownArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
