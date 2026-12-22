import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// 1989 Game Boy DMG-01 3D Molded Warm-Gray ABS Cartridge Card
// - Strictly 0 Hz static molded plastic craftsmanship (6 physical layers)
// - Reuses `GameBoyCartridgeShape(cornerRadius: 5.5)` with 14.5% × 10.5% notch
// - Strictly downsampled `AsyncArtworkView` via `ArtworkCache` (.wall bucket)
// - Per-card isolated `@State private var isHovered` for 60fps 2,200+ album scrolling
// ============================================================================

public struct GBDMG01CartridgeCard: View {
    public let album: AlbumSummary
    public let isCurrent: Bool
    public let palette: SkinPalette
    public let onPlay: () -> Void
    public let onSelect: () -> Void
    public let onScrapeAlbum: () -> Void

    @State private var isHovered: Bool = false

    private enum MoldedPalette {
        static let shellTop = Color(hex: "#E2DEC9")
        static let shellUpper = Color(hex: "#DBD7CA")
        static let shellLower = Color(hex: "#CBC6B8")
        static let shellBottom = Color(hex: "#BCB7A8")

        static let grooveShadow = Color(hex: "#7A7568")
        static let recessDark = Color(hex: "#9B9688")
        static let recessMid = Color(hex: "#B5B0A2")
        static let recessLight = Color(hex: "#CFCAC0")
        static let outerRim = Color(hex: "#5E5A4F")

        static let embossedInk = Color(hex: "#6B665A")
        static let activeBurgundy = Color(hex: "#C92263")
        static let stampFill = Color(hex: "#161614")
        static let stampText = Color(hex: "#F2EFE4")
        static let lcdCastShadow = Color(hex: "#0F380F")
    }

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
        var parts: [String] = []
        if !album.albumArtist.isEmpty {
            parts.append(album.albumArtist)
        }
        parts.append("\(album.trackCount)首")
        if album.year > 0 {
            parts.append(String(album.year))
        }
        return parts.joined(separator: " · ")
    }

    public var body: some View {
        VStack(spacing: 6) {
            // Vertical collector proportion (~126 × 143pt inside 3-column adaptive grid)
            Color.clear
                .aspectRatio(0.88, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        cartridgeBody(size: geo.size)
                    }
                }
                .offset(y: isHovered ? -3 : 0)
                .animation(.easeOut(duration: 0.16), value: isHovered)

            // External minimal 2-line caption BELOW the cartridge plastic
            VStack(spacing: 1.5) {
                HStack(spacing: 4) {
                    if isCurrent {
                        Circle()
                            .fill(MoldedPalette.activeBurgundy)
                            .frame(width: 5, height: 5)
                    }
                    Text(album.album)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .center)

                Text(subtitleText)
                    .font(.system(size: 9.5))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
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

    // MARK: - 6-Layer 0 Hz Static Molded Plastic Cartridge Assembly

    @ViewBuilder
    private func cartridgeBody(size: CGSize) -> some View {
        let w = size.width
        let h = size.height
        let shape = GameBoyCartridgeShape(cornerRadius: 5.5)

        let topPad = h * 0.036
        let groovesLeft = w * 0.055
        let groovesRightClearance = w * 0.195 // Stops cleanly left of the 14.5% top-right power-lock notch
        let groovesWidth = max(24, w - groovesLeft - groovesRightClearance)
        let grooveSpacing = max(1.3, h * 0.010)
        let groovesHeight = 4.0 * 1.9 + 3.0 * grooveSpacing

        let pillGap = max(2.8, h * 0.022)
        let pillWidth = w * 0.68
        let pillHeight = max(11.0, h * 0.086)

        let wellGap = max(3.2, h * 0.025)
        let wellOuterSide = floor(min(w * 0.725, h * 0.62))
        let wellInset: CGFloat = 2.2
        let stickerSide = max(56, wellOuterSide - wellInset * 2.0)

        let channelWidth = max(4.4, w * 0.044)
        let channelInset = max(4.0, w * 0.036)
        let channelHeight = wellOuterSide * 0.94

        let wellTopY = topPad + groovesHeight + pillGap + pillHeight + wellGap
        let wellCenterY = wellTopY + wellOuterSide * 0.5
        let bottomZoneTop = wellTopY + wellOuterSide
        let bottomZoneCenterY = bottomZoneTop + max(6, (h - bottomZoneTop) * 0.5)
        let arrowWidth = max(12, w * 0.145)
        let arrowHeight = max(5.5, h * 0.048)

        ZStack(alignment: .topLeading) {
            // LAYER 1: Warm-gray matte ABS molded plastic silhouette with top-right 14.5% × 10.5% power-lock notch
            shape
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: MoldedPalette.shellTop, location: 0.0),
                            .init(color: MoldedPalette.shellUpper, location: 0.32),
                            .init(color: MoldedPalette.shellLower, location: 0.74),
                            .init(color: MoldedPalette.shellBottom, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                // Subtle matte desk-light directional falloff across ABS face
                .overlay(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.14),
                            Color.clear,
                            Color.black.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(shape)
                    .allowsHitTesting(false)
                )
                // Inner molded chamfer highlight (top-left bright catchlight -> bottom-right shade)
                .overlay(
                    shape
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.80),
                                    Color.white.opacity(0.18),
                                    MoldedPalette.grooveShadow.opacity(0.55)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.8
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)
                )

            // LAYER 2: Top 4 horizontal molded grip grooves (dark shadow #7A7568 + crisp white lower catchlight)
            // Stops cleanly to the left of the top-right power-lock notch
            VStack(spacing: grooveSpacing) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(spacing: 0) {
                        Capsule()
                            .fill(MoldedPalette.grooveShadow.opacity(0.76))
                            .frame(height: 1.05)
                        Capsule()
                            .fill(Color.white.opacity(0.80))
                            .frame(height: 0.85)
                    }
                }
            }
            .frame(width: groovesWidth, alignment: .leading)
            .offset(x: groovesLeft, y: topPad)
            .allowsHitTesting(false)

            // LAYER 3: Centered recessed pill nameplate with subtle embossed italic `TAPE BOY` micro-text
            ZStack {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [MoldedPalette.recessLight, MoldedPalette.shellUpper],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        MoldedPalette.grooveShadow.opacity(0.72),
                                        Color.white.opacity(0.82)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.95
                            )
                    )

                Text("TAPE BOY")
                    .font(.system(size: max(6.0, w * 0.056), weight: .heavy, design: .rounded))
                    .italic()
                    .tracking(0.85)
                    .foregroundColor(MoldedPalette.embossedInk.opacity(0.88))
                    .shadow(color: Color.white.opacity(0.74), radius: 0, x: 0, y: 0.65)
                    .lineLimit(1)
            }
            .frame(width: pillWidth, height: pillHeight)
            .position(x: w * 0.5, y: topPad + groovesHeight + pillGap + pillHeight * 0.5)
            .allowsHitTesting(false)

            // LAYER 4: Left & right vertical recessed grip channels catching a 1px plastic edge highlight
            verticalGripChannel(width: channelWidth, height: channelHeight, isLeading: true)
                .position(x: channelInset + channelWidth * 0.5, y: wellCenterY)
                .allowsHitTesting(false)

            verticalGripChannel(width: channelWidth, height: channelHeight, isLeading: false)
                .position(x: w - channelInset - channelWidth * 0.5, y: wellCenterY)
                .allowsHitTesting(false)

            // LAYER 5: Central sunken square sticker well + glossy AsyncArtworkView + diagonal sheen + DMG-PCM stamp
            ZStack {
                // Sunken plastic recess lip around the sticker
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [MoldedPalette.recessDark, MoldedPalette.recessMid],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        MoldedPalette.grooveShadow.opacity(0.85),
                                        Color.white.opacity(0.85)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )

                // Glossy square album artwork sticker (strictly ArtworkCache .wall downsampled!)
                ZStack {
                    AsyncArtworkView(
                        artworkKey: album.sampleArtworkKey,
                        localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                        remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                        size: stickerSide,
                        cornerRadius: 3
                    )

                    // Subtle diagonal glossy paper sheen overlay
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.24), location: 0.0),
                            .init(color: Color.white.opacity(0.07), location: 0.24),
                            .init(color: Color.clear, location: 0.45),
                            .init(color: Color.white.opacity(0.05), location: 0.78),
                            .init(color: Color.black.opacity(0.11), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(Color.white.opacity(0.24), lineWidth: 0.5)
                    )
                    .allowsHitTesting(false)

                    // Active playback micro-badge (top-left, zero overlap with center play button or DMG-PCM stamp)
                    if isCurrent {
                        HStack(spacing: 2.5) {
                            Circle()
                                .fill(Color(hex: "#FFF5F7"))
                                .frame(width: 3.5, height: 3.5)
                            Text("PLAYING")
                                .font(.system(size: 5.8, weight: .black, design: .monospaced))
                                .tracking(0.3)
                                .foregroundColor(Color(hex: "#FFF5F7"))
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.8)
                        .background(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(MoldedPalette.activeBurgundy.opacity(0.94))
                        )
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(3.5)
                        .allowsHitTesting(false)
                    }

                    // Retro bottom-right catalog stamp (`DMG-PCM`)
                    Text("DMG-PCM")
                        .font(.system(size: 6.0, weight: .heavy, design: .monospaced))
                        .tracking(0.35)
                        .foregroundColor(MoldedPalette.stampText)
                        .padding(.horizontal, 3.8)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(MoldedPalette.stampFill.opacity(0.76))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .stroke(Color.white.opacity(0.20), lineWidth: 0.5)
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(3.5)
                        .allowsHitTesting(false)

                    // Hover circular play button centered over the artwork sticker
                    if isHovered {
                        Button(action: onPlay) {
                            Circle()
                                .fill(MoldedPalette.activeBurgundy)
                                .frame(width: 32, height: 32)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white.opacity(0.38), lineWidth: 1.0)
                                )
                                .overlay(
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                        .offset(x: 1)
                                )
                                .shadow(color: .black.opacity(0.42), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .help("插入卡带播放")
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                    }
                }
                .frame(width: stickerSide, height: stickerSide)
            }
            .frame(width: wellOuterSide, height: wellOuterSide)
            .position(x: w * 0.5, y: wellCenterY)

            // LAYER 6: Bottom centered sunken injection-molded triangle arrow (▼)
            CartridgeInsertionArrowShape()
                .fill(
                    LinearGradient(
                        colors: [MoldedPalette.grooveShadow.opacity(0.85), MoldedPalette.recessMid],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    CartridgeInsertionArrowShape()
                        .stroke(MoldedPalette.grooveShadow.opacity(0.60), lineWidth: 0.65)
                )
                .shadow(color: Color.white.opacity(0.82), radius: 0, x: 0, y: 0.85)
                .frame(width: arrowWidth, height: arrowHeight)
                .position(x: w * 0.5, y: bottomZoneCenterY)
                .allowsHitTesting(false)
        }
        .frame(width: w, height: h)
        .overlay(
            shape
                .stroke(
                    isCurrent
                        ? MoldedPalette.activeBurgundy
                        : MoldedPalette.outerRim.opacity(isHovered ? 0.62 : 0.44),
                    lineWidth: isCurrent ? 1.8 : 0.85
                )
                .allowsHitTesting(false)
        )
        .shadow(
            color: isCurrent ? MoldedPalette.activeBurgundy.opacity(0.42) : .clear,
            radius: isCurrent ? 6.5 : 0,
            x: 0,
            y: isCurrent ? 1 : 0
        )
        .shadow(
            color: MoldedPalette.lcdCastShadow.opacity(isHovered ? 0.36 : 0.24),
            radius: isHovered ? 9.5 : 4.5,
            x: 0,
            y: isHovered ? 6.5 : 2.5
        )
    }

    // MARK: - Molded Side Grip Channel Helper

    private func verticalGripChannel(width: CGFloat, height: CGFloat, isLeading: Bool) -> some View {
        RoundedRectangle(cornerRadius: 1.8, style: .continuous)
            .fill(
                LinearGradient(
                    colors: isLeading
                        ? [MoldedPalette.recessDark.opacity(0.88), MoldedPalette.recessLight.opacity(0.75)]
                        : [MoldedPalette.recessLight.opacity(0.75), MoldedPalette.recessDark.opacity(0.88)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                MoldedPalette.grooveShadow.opacity(0.74),
                                Color.white.opacity(0.84)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
            )
            .frame(width: width, height: height)
    }
}

/// Injection-molded downward insertion indicator triangle (`▼`) for Game Boy cartridges.
private struct CartridgeInsertionArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
