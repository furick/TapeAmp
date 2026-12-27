import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Option C Hardware Material & Dual-Bay Peripheral Kit
// - Pure 0 Hz Static Procedural Textures (Matte ABS / Brushed Aluminum / Translucent PCB)
// - Zero macOS System-Blue Segmented Controls (Embossed Tactile Keycaps + Micro LEDs)
// - Persistent Upper Live Sub-Screen (Queue / Lyrics / Comments) + Toggleable Lower Library Bay
// - Molded Mechanical Hinge Connector & CNC Corner Resize Grip
// ============================================================================

public enum HardwareSurfaceTexture: Sendable, Equatable {
    case none
    case matteABS
    case brushedAluminum
    case translucentAcrylicPCB
}

public struct HardwareMaterialProfile: Sendable {
    public let isHardware: Bool
    public let texture: HardwareSurfaceTexture
    public let shellBase: Color
    public let shellSecondary: Color
    public let shellTopBevel: Color
    public let shellBottomShadow: Color
    public let seamColor: Color
    public let bezelDarkFrame: Color
    public let screenBg: Color
    public let screenSidebarBg: Color
    public let screenPrimaryText: Color
    public let screenSecondaryText: Color
    public let screenActiveBg: Color
    public let screenActiveText: Color
    public let isLCDMonochrome: Bool
    public let lcdPixelGridOpacity: Double
    public let keycapBg: Color
    public let keycapActiveBg: Color
    public let keycapText: Color
    public let keycapActiveText: Color
    public let keycapBorder: Color
    public let ledAccent: Color
    public let toggleLedAccent: Color
    public let isShellLight: Bool

    public static let modernNone = HardwareMaterialProfile(
        isHardware: false,
        texture: .none,
        shellBase: .clear,
        shellSecondary: .clear,
        shellTopBevel: .clear,
        shellBottomShadow: .clear,
        seamColor: .clear,
        bezelDarkFrame: .clear,
        screenBg: .clear,
        screenSidebarBg: .clear,
        screenPrimaryText: .primary,
        screenSecondaryText: .secondary,
        screenActiveBg: Color(hex: "#f43f5e").opacity(0.18),
        screenActiveText: Color(hex: "#f43f5e"),
        isLCDMonochrome: false,
        lcdPixelGridOpacity: 0,
        keycapBg: Color.primary.opacity(0.06),
        keycapActiveBg: Color(hex: "#f43f5e").opacity(0.18),
        keycapText: .secondary,
        keycapActiveText: Color(hex: "#f43f5e"),
        keycapBorder: Color.primary.opacity(0.10),
        ledAccent: Color(hex: "#f43f5e"),
        toggleLedAccent: Color(hex: "#22c55e"),
        isShellLight: false
    )

    public static func resolve(
        skin: SkinKind,
        walkmanColorway: WalkmanColorway = .dayBlueSilver,
        cdPlayerStyle: CDPlayerStyle = .cd100,
        ipodClassicFinish: IPodClassicFinish = .silverDay
    ) -> HardwareMaterialProfile {
        switch skin {
        case .gbDMG01:
            // Authentic 1989 Warm-Gray Matte ABS + 4-Shade Spinach-Green Dot-Matrix LCD (#9BBC0F / #0F380F)
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .matteABS,
                shellBase: Color(hex: "#DDD9CD"),
                shellSecondary: Color(hex: "#CFCAC0"),
                shellTopBevel: Color.white.opacity(0.72),
                shellBottomShadow: Color(hex: "#9A9486").opacity(0.65),
                seamColor: Color(hex: "#8E897C").opacity(0.55),
                bezelDarkFrame: Color(hex: "#595C62"),
                screenBg: Color(hex: "#9BBC0F"),
                screenSidebarBg: Color(hex: "#8BAC0F"),
                screenPrimaryText: Color(hex: "#0F380F"),
                screenSecondaryText: Color(hex: "#264B22"),
                screenActiveBg: Color(hex: "#0F380F"),
                screenActiveText: Color(hex: "#9BBC0F"),
                isLCDMonochrome: true,
                lcdPixelGridOpacity: 0.055,
                keycapBg: Color(hex: "#E6E2D7"),
                keycapActiveBg: Color(hex: "#D5D0C3"),
                keycapText: Color(hex: "#383631"),
                keycapActiveText: Color(hex: "#1C1B18"),
                keycapBorder: Color(hex: "#9E998B").opacity(0.70),
                ledAccent: Color(hex: "#C92263"),
                toggleLedAccent: Color(hex: "#4ADE80"),
                isShellLight: true
            )

        case .gbPocketGreen:
            // 1996 Retro Forest-Green Matte ABS + High-Contrast Silver-Olive FSTN Monochrome LCD
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .matteABS,
                shellBase: Color(hex: "#22654A"),
                shellSecondary: Color(hex: "#19503A"),
                shellTopBevel: Color(hex: "#6EE7B7").opacity(0.28),
                shellBottomShadow: Color.black.opacity(0.42),
                seamColor: Color.black.opacity(0.45),
                bezelDarkFrame: Color(hex: "#2B3630"),
                screenBg: Color(hex: "#C5D1B7"),
                screenSidebarBg: Color(hex: "#B4C2A5"),
                screenPrimaryText: Color(hex: "#162418"),
                screenSecondaryText: Color(hex: "#334A36"),
                screenActiveBg: Color(hex: "#162418"),
                screenActiveText: Color(hex: "#C5D1B7"),
                isLCDMonochrome: true,
                lcdPixelGridOpacity: 0.045,
                keycapBg: Color(hex: "#1F6347"),
                keycapActiveBg: Color(hex: "#14422F"),
                keycapText: Color(hex: "#F0FDF4"),
                keycapActiveText: Color(hex: "#FFFFFF"),
                keycapBorder: Color(hex: "#0D2F21").opacity(0.88),
                ledAccent: Color(hex: "#6EE7B7"),
                toggleLedAccent: Color(hex: "#4ADE80"),
                isShellLight: false
            )

        case .gbcAtomicPurple:
            // 1998 Atomic Purple Translucent Polycarbonate Shell + Subtle PCB Trace Etch + 15-bit TFT
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .translucentAcrylicPCB,
                shellBase: Color(hex: "#312452"),
                shellSecondary: Color(hex: "#23193D"),
                shellTopBevel: Color(hex: "#DDD6FE").opacity(0.32),
                shellBottomShadow: Color.black.opacity(0.50),
                seamColor: Color(hex: "#A78BFA").opacity(0.26),
                bezelDarkFrame: Color(hex: "#171326"),
                screenBg: Color(hex: "#161229"),
                screenSidebarBg: Color(hex: "#1D1736"),
                screenPrimaryText: Color(hex: "#F5F3FF"),
                screenSecondaryText: Color(hex: "#C4B5FD").opacity(0.78),
                screenActiveBg: Color(hex: "#7C3AED").opacity(0.38),
                screenActiveText: Color(hex: "#EDE9FE"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0.02,
                keycapBg: Color(hex: "#3F3068"),
                keycapActiveBg: Color(hex: "#5B4396"),
                keycapText: Color(hex: "#DDD6FE"),
                keycapActiveText: Color.white,
                keycapBorder: Color(hex: "#C4B5FD").opacity(0.28),
                ledAccent: Color(hex: "#C4B5FD"),
                toggleLedAccent: Color(hex: "#A78BFA"),
                isShellLight: false
            )

        case .cdMuji:
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .matteABS,
                shellBase: Color(hex: "#F3F1EC"),
                shellSecondary: Color(hex: "#E6E3DC"),
                shellTopBevel: Color.white.opacity(0.85),
                shellBottomShadow: Color.black.opacity(0.14),
                seamColor: Color.black.opacity(0.12),
                bezelDarkFrame: Color(hex: "#D5D1C8"),
                screenBg: Color(hex: "#FAF9F6"),
                screenSidebarBg: Color(hex: "#EFECE5"),
                screenPrimaryText: Color(hex: "#1E293B"),
                screenSecondaryText: Color(hex: "#64748B"),
                screenActiveBg: Color(hex: "#D97706").opacity(0.16),
                screenActiveText: Color(hex: "#B45309"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0,
                keycapBg: Color(hex: "#FAF8F4"),
                keycapActiveBg: Color(hex: "#EAE6DD"),
                keycapText: Color(hex: "#475569"),
                keycapActiveText: Color(hex: "#0F172A"),
                keycapBorder: Color.black.opacity(0.14),
                ledAccent: Color(hex: "#D97706"),
                toggleLedAccent: Color(hex: "#D97706"),
                isShellLight: true
            )

        case .cd100:
            // 1982 Champagne Brushed-Silver Aluminum + Crisp Dark Glass Emerald VFD Screen
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .brushedAluminum,
                shellBase: Color(hex: "#D8DCE2"),
                shellSecondary: Color(hex: "#C5CBD4"),
                shellTopBevel: Color.white.opacity(0.80),
                shellBottomShadow: Color(hex: "#7A8290").opacity(0.45),
                seamColor: Color(hex: "#64748B").opacity(0.35),
                bezelDarkFrame: Color(hex: "#2B313B"),
                screenBg: Color(hex: "#10171B"),
                screenSidebarBg: Color(hex: "#151F24"),
                screenPrimaryText: Color(hex: "#D1FAE5"),
                screenSecondaryText: Color(hex: "#6EE7B7").opacity(0.72),
                screenActiveBg: Color(hex: "#16A34A").opacity(0.28),
                screenActiveText: Color(hex: "#4ADE80"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0.025,
                keycapBg: Color(hex: "#E4E7EC"),
                keycapActiveBg: Color(hex: "#CBD2DC"),
                keycapText: Color(hex: "#334155"),
                keycapActiveText: Color(hex: "#0F172A"),
                keycapBorder: Color(hex: "#8A94A6").opacity(0.65),
                ledAccent: Color(hex: "#16A34A"),
                toggleLedAccent: Color(hex: "#22C55E"),
                isShellLight: true
            )

        case .cdDiscman:
            // Brushed Titanium-Silver Discman Aluminum + Crisp Cool-Silver Console matching `skin_cd_discman_shell`
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .brushedAluminum,
                shellBase: Color(hex: "#D6DAE0"),
                shellSecondary: Color(hex: "#C4C9D2"),
                shellTopBevel: Color.white.opacity(0.84),
                shellBottomShadow: Color(hex: "#78808D").opacity(0.42),
                seamColor: Color(hex: "#64748B").opacity(0.36),
                bezelDarkFrame: Color(hex: "#9FA7B4"),
                screenBg: Color(hex: "#F1F4F8"),
                screenSidebarBg: Color(hex: "#E4E8EF"),
                screenPrimaryText: Color(hex: "#0F172A"),
                screenSecondaryText: Color(hex: "#475569"),
                screenActiveBg: Color(hex: "#0284C7").opacity(0.16),
                screenActiveText: Color(hex: "#0369A1"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0,
                keycapBg: Color(hex: "#ECEFF4"),
                keycapActiveBg: Color(hex: "#D0D6E0"),
                keycapText: Color(hex: "#334155"),
                keycapActiveText: Color(hex: "#0369A1"),
                keycapBorder: Color(hex: "#8E98A8").opacity(0.58),
                ledAccent: Color(hex: "#0284C7"),
                toggleLedAccent: Color(hex: "#0284C7"),
                isShellLight: true
            )

        case .cassetteDeck:
            if walkmanColorway.isDay {
                let accent = walkmanColorway == .dayBlueSilver ? Color(hex: "#2563EB") : Color(hex: "#EA580C")
                return HardwareMaterialProfile(
                    isHardware: true,
                    texture: .brushedAluminum,
                    shellBase: Color(hex: "#DFE4EC"),
                    shellSecondary: Color(hex: "#CFD6E1"),
                    shellTopBevel: Color.white.opacity(0.84),
                    shellBottomShadow: Color(hex: "#7A8699").opacity(0.40),
                    seamColor: Color(hex: "#64748B").opacity(0.30),
                    bezelDarkFrame: Color(hex: "#AEB8C7"),
                    screenBg: Color(hex: "#F2F5FA"),
                    screenSidebarBg: Color(hex: "#E5EAF2"),
                    screenPrimaryText: Color(hex: "#0F172A"),
                    screenSecondaryText: Color(hex: "#475569"),
                    screenActiveBg: accent.opacity(0.16),
                    screenActiveText: accent,
                    isLCDMonochrome: false,
                    lcdPixelGridOpacity: 0,
                    keycapBg: Color(hex: "#EEF2F7"),
                    keycapActiveBg: Color(hex: "#D4DCE8"),
                    keycapText: Color(hex: "#334155"),
                    keycapActiveText: accent,
                    keycapBorder: Color(hex: "#94A3B8").opacity(0.55),
                    ledAccent: accent,
                    toggleLedAccent: accent,
                    isShellLight: true
                )
            } else {
                let accent = walkmanColorway == .nightBlackGold ? Color(hex: "#F59E0B") : Color(hex: "#38BDF8")
                return HardwareMaterialProfile(
                    isHardware: true,
                    texture: walkmanColorway == .nightTranslucent ? .translucentAcrylicPCB : .brushedAluminum,
                    shellBase: Color(hex: "#1F242E"),
                    shellSecondary: Color(hex: "#151922"),
                    shellTopBevel: Color.white.opacity(0.16),
                    shellBottomShadow: Color.black.opacity(0.55),
                    seamColor: Color.white.opacity(0.10),
                    bezelDarkFrame: Color(hex: "#0C0F14"),
                    screenBg: Color(hex: "#12161F"),
                    screenSidebarBg: Color(hex: "#181D28"),
                    screenPrimaryText: Color(hex: "#F8FAFC"),
                    screenSecondaryText: Color(hex: "#94A3B8"),
                    screenActiveBg: accent.opacity(0.20),
                    screenActiveText: accent,
                    isLCDMonochrome: false,
                    lcdPixelGridOpacity: 0.015,
                    keycapBg: Color(hex: "#2A303D"),
                    keycapActiveBg: Color(hex: "#1A1F29"),
                    keycapText: Color(hex: "#CBD5E1"),
                    keycapActiveText: accent,
                    keycapBorder: Color.white.opacity(0.14),
                    ledAccent: accent,
                    toggleLedAccent: accent,
                    isShellLight: false
                )
            }

        case .ipodClassic:
            if ipodClassicFinish.isDay {
                return HardwareMaterialProfile(
                    isHardware: true,
                    texture: .brushedAluminum,
                    shellBase: Color(hex: "#E1E2E6"),
                    shellSecondary: Color(hex: "#CFD2D8"),
                    shellTopBevel: Color.white.opacity(0.86),
                    shellBottomShadow: Color(hex: "#7C828E").opacity(0.42),
                    seamColor: Color(hex: "#6B7280").opacity(0.32),
                    bezelDarkFrame: Color(hex: "#B5BAC3"),
                    screenBg: Color(hex: "#F5F7FB"),
                    screenSidebarBg: Color(hex: "#E8ECF3"),
                    screenPrimaryText: Color(hex: "#111827"),
                    screenSecondaryText: Color(hex: "#4B5563"),
                    screenActiveBg: Color(hex: "#1D72E8").opacity(0.16),
                    screenActiveText: Color(hex: "#1D72E8"),
                    isLCDMonochrome: false,
                    lcdPixelGridOpacity: 0,
                    keycapBg: Color(hex: "#F2F3F6"),
                    keycapActiveBg: Color(hex: "#D6DAE2"),
                    keycapText: Color(hex: "#374151"),
                    keycapActiveText: Color(hex: "#1D72E8"),
                    keycapBorder: Color(hex: "#9CA3AF").opacity(0.55),
                    ledAccent: Color(hex: "#1D72E8"),
                    toggleLedAccent: Color(hex: "#22C55E"),
                    isShellLight: true
                )
            } else {
                return HardwareMaterialProfile(
                    isHardware: true,
                    texture: .brushedAluminum,
                    shellBase: Color(hex: "#1E2026"),
                    shellSecondary: Color(hex: "#14161B"),
                    shellTopBevel: Color.white.opacity(0.15),
                    shellBottomShadow: Color.black.opacity(0.62),
                    seamColor: Color.white.opacity(0.10),
                    bezelDarkFrame: Color(hex: "#0B0D11"),
                    screenBg: Color(hex: "#10131A"),
                    screenSidebarBg: Color(hex: "#161A23"),
                    screenPrimaryText: Color(hex: "#F8FAFC"),
                    screenSecondaryText: Color(hex: "#94A3B8"),
                    screenActiveBg: Color(hex: "#38BDF8").opacity(0.20),
                    screenActiveText: Color(hex: "#38BDF8"),
                    isLCDMonochrome: false,
                    lcdPixelGridOpacity: 0,
                    keycapBg: Color(hex: "#272A32"),
                    keycapActiveBg: Color(hex: "#181A20"),
                    keycapText: Color(hex: "#CBD5E1"),
                    keycapActiveText: Color(hex: "#38BDF8"),
                    keycapBorder: Color.white.opacity(0.14),
                    ledAccent: Color(hex: "#38BDF8"),
                    toggleLedAccent: Color(hex: "#38BDF8"),
                    isShellLight: false
                )
            }

        case .ipodNano:
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .brushedAluminum,
                shellBase: Color(hex: "#0C86C6"),
                shellSecondary: Color(hex: "#076396"),
                shellTopBevel: Color(hex: "#7DD3FC").opacity(0.45),
                shellBottomShadow: Color.black.opacity(0.45),
                seamColor: Color(hex: "#022C47").opacity(0.68),
                bezelDarkFrame: Color(hex: "#0A1929"),
                screenBg: Color(hex: "#0D1724"),
                screenSidebarBg: Color(hex: "#122133"),
                screenPrimaryText: Color(hex: "#F0F9FF"),
                screenSecondaryText: Color(hex: "#93C5FD"),
                screenActiveBg: Color(hex: "#38BDF8").opacity(0.22),
                screenActiveText: Color(hex: "#7DD3FC"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0,
                keycapBg: Color(hex: "#0A6EA6"),
                keycapActiveBg: Color(hex: "#064870"),
                keycapText: Color(hex: "#FFFFFF"),
                keycapActiveText: Color.white,
                keycapBorder: Color(hex: "#033B5C").opacity(0.85),
                ledAccent: Color(hex: "#7DD3FC"),
                toggleLedAccent: Color(hex: "#4ADE80"),
                isShellLight: false
            )

        case .ipodShuffle:
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .brushedAluminum,
                shellBase: Color(hex: "#DDDFE4"),
                shellSecondary: Color(hex: "#CBCED5"),
                shellTopBevel: Color.white.opacity(0.88),
                shellBottomShadow: Color(hex: "#787E8B").opacity(0.42),
                seamColor: Color(hex: "#6B7280").opacity(0.32),
                bezelDarkFrame: Color(hex: "#B3B8C2"),
                screenBg: Color(hex: "#F4F5F8"),
                screenSidebarBg: Color(hex: "#E7E9EF"),
                screenPrimaryText: Color(hex: "#111827"),
                screenSecondaryText: Color(hex: "#4B5563"),
                screenActiveBg: Color(hex: "#111827").opacity(0.12),
                screenActiveText: Color(hex: "#111827"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0,
                keycapBg: Color(hex: "#F0F1F4"),
                keycapActiveBg: Color(hex: "#D4D7DF"),
                keycapText: Color(hex: "#374151"),
                keycapActiveText: Color(hex: "#111827"),
                keycapBorder: Color(hex: "#9CA3AF").opacity(0.55),
                ledAccent: Color(hex: "#16A34A"),
                toggleLedAccent: Color(hex: "#22C55E"),
                isShellLight: true
            )

        case .hifiStudio:
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .brushedAluminum,
                shellBase: Color(hex: "#1C2029"),
                shellSecondary: Color(hex: "#141820"),
                shellTopBevel: Color.white.opacity(0.18),
                shellBottomShadow: Color.black.opacity(0.60),
                seamColor: Color.white.opacity(0.11),
                bezelDarkFrame: Color(hex: "#0A0D13"),
                screenBg: Color(hex: "#0F141D"),
                screenSidebarBg: Color(hex: "#151B26"),
                screenPrimaryText: Color(hex: "#F1F5F9"),
                screenSecondaryText: Color(hex: "#94A3B8"),
                screenActiveBg: Color(hex: "#38BDF8").opacity(0.18),
                screenActiveText: Color(hex: "#38BDF8"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0,
                keycapBg: Color(hex: "#262C38"),
                keycapActiveBg: Color(hex: "#181C25"),
                keycapText: Color(hex: "#CBD5E1"),
                keycapActiveText: Color(hex: "#38BDF8"),
                keycapBorder: Color.white.opacity(0.14),
                ledAccent: Color(hex: "#F59E0B"),
                toggleLedAccent: Color(hex: "#38BDF8"),
                isShellLight: false
            )

        default:
            return .modernNone
        }
    }
}

// ============================================================================
// 1. Static 0 Hz Procedural Hardware Surface Texture Canvas
// ============================================================================

public struct HardwareSurfaceBackdrop: View {
    public let material: HardwareMaterialProfile
    public var cornerRadius: CGFloat = 14

    public init(material: HardwareMaterialProfile, cornerRadius: CGFloat = 14) {
        self.material = material
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [material.shellBase, material.shellSecondary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            switch material.texture {
            case .matteABS:
                Canvas { ctx, size in
                    // Ultra-subtle deterministic pebble-grain dots (cached statically via drawingGroup)
                    let step: CGFloat = 6
                    var seed: UInt64 = 0x517CC1B727220A95
                    for y in stride(from: 2.0, to: size.height, by: step) {
                        for x in stride(from: 2.0, to: size.width, by: step) {
                            seed = seed &* 6364136223846793005 &+ 1442695040888963407
                            let v = Double((seed >> 48) & 0xFF) / 255.0
                            if v > 0.72 {
                                let rect = CGRect(x: x, y: y, width: 1.2, height: 1.2)
                                let col: Color = material.isShellLight
                                    ? Color.black.opacity((v - 0.72) * 0.085)
                                    : Color.white.opacity((v - 0.72) * 0.065)
                                ctx.fill(Path(rect), with: .color(col))
                            }
                        }
                    }
                }
                .drawingGroup(opaque: false)
                .allowsHitTesting(false)

            case .brushedAluminum:
                Canvas { ctx, size in
                    for y in stride(from: 1.5, to: size.height, by: 2.5) {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: size.width, y: y))
                        let isHighlight = Int(y) % 5 == 0
                        let col: Color = material.isShellLight
                            ? (isHighlight ? Color.white.opacity(0.24) : Color.black.opacity(0.025))
                            : (isHighlight ? Color.white.opacity(0.032) : Color.black.opacity(0.05))
                        ctx.stroke(p, with: .color(col), lineWidth: 0.7)
                    }
                }
                .drawingGroup(opaque: false)
                .allowsHitTesting(false)

            case .translucentAcrylicPCB:
                Canvas { ctx, size in
                    // Delicate translucent geometric PCB copper traces under smoky polycarbonate
                    let traceCol = Color(hex: "#C4B5FD").opacity(0.065)
                    let viaCol = Color(hex: "#DDD6FE").opacity(0.09)
                    for i in 0..<8 {
                        let y = size.height * (0.12 + CGFloat(i) * 0.11)
                        var p = Path()
                        p.move(to: CGPoint(x: 12, y: y))
                        p.addLine(to: CGPoint(x: size.width * 0.35 + CGFloat(i * 18), y: y))
                        p.addLine(to: CGPoint(x: size.width * 0.42 + CGFloat(i * 18), y: y + 14))
                        p.addLine(to: CGPoint(x: size.width - 14, y: y + 14))
                        ctx.stroke(p, with: .color(traceCol), lineWidth: 1.0)
                        let via = CGRect(x: size.width * 0.35 + CGFloat(i * 18) - 2.5, y: y - 2.5, width: 5, height: 5)
                        ctx.stroke(Path(ellipseIn: via), with: .color(viaCol), lineWidth: 0.9)
                    }
                }
                .drawingGroup(opaque: false)
                .allowsHitTesting(false)

            case .none:
                EmptyView()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [material.shellTopBevel, material.shellBottomShadow],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
        )
    }
}

// ============================================================================
// 2. Recessed Hardware Screen Well (DMG Olive LCD / Pocket FSTN / VFD / OLED)
// ============================================================================

public struct HardwareRecessedScreenWell<Content: View>: View {
    public let material: HardwareMaterialProfile
    public var cornerRadius: CGFloat = 8
    @ViewBuilder public let content: () -> Content

    public init(material: HardwareMaterialProfile, cornerRadius: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.material = material
        self.cornerRadius = cornerRadius
        self.content = content
    }

    public var body: some View {
        ZStack {
            material.screenBg

            // Optional ultra-fine static dot-matrix pixel grid for DMG-01 / Pocket LCD
            if material.lcdPixelGridOpacity > 0.001 {
                Canvas { ctx, size in
                    let step: CGFloat = 3.0
                    let ink = material.isLCDMonochrome
                        ? Color.black.opacity(material.lcdPixelGridOpacity)
                        : Color.white.opacity(material.lcdPixelGridOpacity)
                    for y in stride(from: 0.0, to: size.height, by: step) {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(p, with: .color(ink), lineWidth: 0.5)
                    }
                }
                .drawingGroup(opaque: false)
                .allowsHitTesting(false)
            }

            content()

            // Subtle top-left recessed LCD inner shadow
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.black.opacity(material.isLCDMonochrome ? 0.24 : 0.34), lineWidth: 2.0)
                .blur(radius: 1.4)
                .offset(x: 0.5, y: 1.0)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .padding(3.5)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius + 3, style: .continuous)
                .fill(material.bezelDarkFrame)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius + 3, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.black.opacity(0.28), material.shellTopBevel.opacity(0.6)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
    }
}

// ============================================================================
// 3. Tactile Hardware Keycaps, Micro Utility Circles, Toggle & Segmented Controls
// ============================================================================

/// Larger rectangular embossed tactile function keycap (used for bottom `[队列] [歌词] [热评]`).
public struct HardwareTactileKeycap: View {
    public let title: String
    public let isActive: Bool
    public let material: HardwareMaterialProfile
    public var showLED: Bool = true
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        title: String,
        isActive: Bool,
        material: HardwareMaterialProfile,
        showLED: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isActive = isActive
        self.material = material
        self.showLED = showLED
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: isActive ? .bold : .medium))
                    .foregroundColor(isActive ? material.keycapActiveText : material.keycapText)
                    .lineLimit(1)
                if showLED && isActive {
                    Circle()
                        .fill(material.toggleLedAccent)
                        .frame(width: 5, height: 5)
                        .shadow(color: material.toggleLedAccent.opacity(0.85), radius: 3)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? material.keycapActiveBg : (isHovered ? material.keycapBg.opacity(1.06) : material.keycapBg))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isActive
                                ? [Color.black.opacity(0.22), material.shellTopBevel.opacity(0.45)]
                                : [material.shellTopBevel.opacity(0.85), material.keycapBorder],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.0
                    )
            )
            .shadow(
                color: Color.black.opacity(isActive ? 0.06 : (material.isShellLight ? 0.16 : 0.34)),
                radius: isActive ? 0.5 : 2,
                y: isActive ? 0.5 : 1.5
            )
            .offset(y: isActive ? 0.8 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
    }
}

/// Dedicated top-bezel Hardware Toggle Switch (`[ 曲库 ● ]`).
public struct HardwareToggleSwitch: View {
    public let title: String
    public let isOn: Bool
    public let material: HardwareMaterialProfile
    public let action: () -> Void

    @State private var isHovered = false

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5.5) {
                Text(title)
                    .font(.system(size: 11, weight: isOn ? .bold : .semibold))
                    .foregroundColor(isOn ? material.keycapActiveText : material.keycapText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Circle()
                    .fill(isOn ? material.toggleLedAccent : material.keycapText.opacity(0.24))
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: isOn ? material.toggleLedAccent.opacity(0.9) : .clear, radius: 3.5)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isOn ? material.keycapActiveBg : (isHovered ? material.keycapBg.opacity(1.06) : material.keycapBg))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isOn
                                ? [Color.black.opacity(0.24), material.shellTopBevel.opacity(0.45)]
                                : [material.shellTopBevel.opacity(0.85), material.keycapBorder],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.95
                    )
            )
            .shadow(color: Color.black.opacity(isOn ? 0.05 : 0.14), radius: isOn ? 0.5 : 1.5, y: isOn ? 0.4 : 1.2)
            .offset(y: isOn ? 0.6 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
    }
}

/// Fast, borderless-window-safe SwiftUI hover tooltip bubble (native `.help()` often delays >1.5s or fails inside borderless panels).
/// Strictly 0 Hz at rest; cancels its 110ms dwell task immediately on hover exit or view disappearance.
private struct HardwareHoverTooltipModifier: ViewModifier {
    let text: String
    let isHovered: Bool
    let alignment: Alignment
    let suppressed: Bool
    let yOffset: CGFloat

    @State private var showBubble: Bool = false
    @State private var dwellTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: alignment) {
                if showBubble && !suppressed && !text.isEmpty {
                    Text(text)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(0.86))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7)
                                )
                        )
                        .shadow(color: .black.opacity(0.38), radius: 6, y: 3)
                        .offset(y: yOffset)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .zIndex(showBubble && !suppressed ? 80 : 0)
            .onChange(of: isHovered) { _, hovered in
                dwellTask?.cancel()
                dwellTask = nil
                if hovered && !suppressed && !text.isEmpty {
                    dwellTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 110_000_000)
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            showBubble = true
                        }
                    }
                } else if showBubble {
                    withAnimation(.easeOut(duration: 0.08)) {
                        showBubble = false
                    }
                }
            }
            .onChange(of: suppressed) { _, isSuppressed in
                if isSuppressed {
                    dwellTask?.cancel()
                    dwellTask = nil
                    showBubble = false
                }
            }
            .onDisappear {
                dwellTask?.cancel()
                dwellTask = nil
                showBubble = false
            }
    }
}

/// Tactile top-bezel navigation/morphology pill (`[|< 收起]`, `[📚 曲库]`, `[⤡]`) with icon + optional label and zero fake LEDs.
public struct HardwareBezelActionPill: View {
    public let systemName: String
    public let title: String?
    public let isActive: Bool
    public let material: HardwareMaterialProfile
    public let helpText: String
    public let tooltipText: String?
    public let tooltipAlignment: Alignment
    public let suppressTooltip: Bool
    public let accessibilityLabelText: String
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        systemName: String,
        title: String? = nil,
        isActive: Bool = false,
        material: HardwareMaterialProfile,
        helpText: String,
        tooltipText: String? = nil,
        tooltipAlignment: Alignment = .bottom,
        suppressTooltip: Bool = false,
        accessibilityLabelText: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.title = title
        self.isActive = isActive
        self.material = material
        self.helpText = helpText
        self.tooltipText = tooltipText
        self.tooltipAlignment = tooltipAlignment
        self.suppressTooltip = suppressTooltip
        self.accessibilityLabelText = accessibilityLabelText ?? title ?? helpText
        self.action = action
    }

    public var body: some View {
        let fg: Color = isActive
            ? material.keycapActiveText
            : (isHovered ? material.keycapActiveText : material.keycapText.opacity(material.isShellLight ? 0.92 : 0.96))

        Button(action: action) {
            HStack(spacing: title == nil ? 0 : 4) {
                Image(systemName: systemName)
                    .font(.system(size: title == nil ? 10 : 9.5, weight: .semibold))
                if let title {
                    Text(title)
                        .font(.system(size: 10.5, weight: isActive ? .bold : .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundColor(fg)
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 24, minHeight: 24)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? material.keycapActiveBg : (isHovered ? material.keycapBg.opacity(1.08) : material.keycapBg))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isActive
                                ? [Color.black.opacity(0.24), material.shellTopBevel.opacity(0.45)]
                                : [material.shellTopBevel.opacity(0.85), material.keycapBorder],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.95
                    )
            )
            .shadow(color: Color.black.opacity(isActive ? 0.05 : 0.14), radius: isActive ? 0.5 : 1.4, y: isActive ? 0.4 : 1.0)
            .offset(y: isActive ? 0.5 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .modifier(
            HardwareHoverTooltipModifier(
                text: tooltipText ?? helpText,
                isHovered: isHovered,
                alignment: tooltipAlignment,
                suppressed: suppressTooltip,
                yOffset: 27
            )
        )
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText)
    }
}

/// Small circular recessed utility icon button for the top bezel (`♡`, `EQ`, `🎨`, `📌`, `×`).
/// Clearly smaller and rounder than the bottom rectangular function keycaps!
public struct HardwareMicroCircleButton: View {
    public let systemName: String?
    public let textGlyph: String?
    public let isActive: Bool
    public let activeColor: Color?
    public let isDisabled: Bool
    public let material: HardwareMaterialProfile
    public var diameter: CGFloat = 24
    public let helpText: String
    public let tooltipText: String?
    public let tooltipAlignment: Alignment
    public let suppressTooltip: Bool
    public let accessibilityLabelText: String?
    public let accessibilityValueText: String?
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        systemName: String? = nil,
        textGlyph: String? = nil,
        isActive: Bool = false,
        activeColor: Color? = nil,
        isDisabled: Bool = false,
        material: HardwareMaterialProfile,
        diameter: CGFloat = 24,
        helpText: String,
        tooltipText: String? = nil,
        tooltipAlignment: Alignment = .bottom,
        suppressTooltip: Bool = false,
        accessibilityLabelText: String? = nil,
        accessibilityValueText: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.textGlyph = textGlyph
        self.isActive = isActive
        self.activeColor = activeColor
        self.isDisabled = isDisabled
        self.material = material
        self.diameter = diameter
        self.helpText = helpText
        self.tooltipText = tooltipText
        self.tooltipAlignment = tooltipAlignment
        self.suppressTooltip = suppressTooltip
        self.accessibilityLabelText = accessibilityLabelText
        self.accessibilityValueText = accessibilityValueText
        self.action = action
    }

    public var body: some View {
        let baseOpacity: Double = material.isShellLight ? 0.88 : 0.94
        let fg: Color = isDisabled
            ? material.keycapText.opacity(0.36)
            : (isActive
                ? (activeColor ?? material.ledAccent)
                : (isHovered ? material.keycapActiveText : material.keycapText.opacity(baseOpacity)))

        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        isActive && !isDisabled
                            ? material.keycapActiveBg
                            : (isHovered && !isDisabled ? material.keycapBg.opacity(1.08) : material.keycapBg)
                    )
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: isActive && !isDisabled
                                ? [Color.black.opacity(0.24), material.shellTopBevel.opacity(0.45)]
                                : [material.shellTopBevel.opacity(0.82), material.keycapBorder],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )

                if let glyph = textGlyph {
                    Text(glyph)
                        .font(.system(size: 10, weight: isActive ? .bold : .semibold))
                        .foregroundColor(fg)
                } else if let icon = systemName {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(fg)
                }
            }
            .frame(width: diameter, height: diameter)
            .opacity(isDisabled ? 0.62 : 1.0)
            .shadow(color: Color.black.opacity(isActive || isDisabled ? 0.05 : 0.14), radius: 1.2, y: 0.9)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .modifier(
            HardwareHoverTooltipModifier(
                text: tooltipText ?? helpText,
                isHovered: isHovered,
                alignment: tooltipAlignment,
                suppressed: suppressTooltip,
                yOffset: diameter + 3
            )
        )
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText ?? helpText)
        .accessibilityValue(accessibilityValueText ?? (isActive ? "已开启" : ""))
    }
}

/// Hardware-native Segmented Control replacing default macOS blue `.pickerStyle(.segmented)` inside sub-screens!
public struct HardwareTactileSegmentedControl<Value: Hashable>: View {
    public let options: [(label: String, value: Value)]
    @Binding public var selection: Value
    public let palette: SkinPalette
    public var compactHeight: CGFloat = 20

    public init(
        options: [(label: String, value: Value)],
        selection: Binding<Value>,
        palette: SkinPalette,
        compactHeight: CGFloat = 20
    ) {
        self.options = options
        self._selection = selection
        self.palette = palette
        self.compactHeight = compactHeight
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                let active = selection == opt.value
                Button(action: { selection = opt.value }) {
                    Text(opt.label)
                        .font(.system(size: 10, weight: active ? .bold : .medium))
                        .foregroundColor(
                            active
                                ? (palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                                : palette.secondaryText
                        )
                        .padding(.horizontal, 7)
                        .frame(height: compactHeight)
                        .background(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .fill(
                                    active
                                        ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.18))
                                        : Color.clear
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.isLCDMonochrome ? Color.black.opacity(0.10) : palette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(palette.border, lineWidth: 0.7)
        )
    }
}

// ============================================================================
// 4. Authentic Game Boy Cartridge Silhouette, Hover Side Pull-Tab & AppKit Resize Grip
// ============================================================================

/// Classic Nintendo Game Boy cartridge silhouette featuring the iconic 14.5% × 10.5% top-right power-switch notch.
public struct GameBoyCartridgeShape: Shape {
    public var cornerRadius: CGFloat = 5.5

    public init(cornerRadius: CGFloat = 5.5) {
        self.cornerRadius = cornerRadius
    }

    public func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(cornerRadius, min(w, h) * 0.12)
        let notchW = w * 0.145
        let notchH = h * 0.105
        let nr = min(2.2, notchW * 0.18)

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        // Top edge to top-right power-lock notch
        p.addLine(to: CGPoint(x: rect.maxX - notchW - nr, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - notchW, y: rect.minY + nr),
            control: CGPoint(x: rect.maxX - notchW, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - notchW, y: rect.minY + notchH - nr))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - notchW + nr, y: rect.minY + notchH),
            control: CGPoint(x: rect.maxX - notchW, y: rect.minY + notchH)
        )
        p.addLine(to: CGPoint(x: rect.maxX - nr, y: rect.minY + notchH))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + notchH + nr),
            control: CGPoint(x: rect.maxX, y: rect.minY + notchH)
        )
        // Right edge down to bottom-right molded corner
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        // Bottom edge to bottom-left molded corner
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        // Left edge back to top-left corner
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

/// Whole-chassis hover-revealed top micro-dock shown ONLY in Solo Bare Hardware mode.
/// 100% invisible (`opacity = 0`) at rest so bare hardware silhouettes stay pure;
/// mirrors the Expanded Companion Top Bezel's exact 1-click zero-overflow spatial grammar:
/// `[ >| 侧栏 ] [ 📚 曲库 ] [ ⤡ ] | ( ♡ ) ( EQ ) ( 🎨 ) ( 📌 ) | ( × )`.
public struct HardwareSoloHoverDock: View {
    @ObservedObject public var store: TapeAmpStore
    public let palette: SkinPalette
    public let chassisWidth: CGFloat
    public let isChassisHovered: Bool

    @State private var isDockHovered: Bool = false
    @State private var showSkinPopover: Bool = false
    @State private var hoveredDockID: String? = nil

    private var mat: HardwareMaterialProfile { palette.material }
    private var isCompactWidth: Bool { chassisWidth < 268 }
    private var showInlineFavorite: Bool { chassisWidth >= 305 }
    private var iconDiameter: CGFloat { isCompactWidth ? 22 : 23 }
    private var isVisible: Bool { isChassisHovered || isDockHovered || showSkinPopover }

    public init(
        store: TapeAmpStore,
        palette: SkinPalette,
        chassisWidth: CGFloat,
        isChassisHovered: Bool
    ) {
        self.store = store
        self.palette = palette
        self.chassisWidth = chassisWidth
        self.isChassisHovered = isChassisHovered
    }

    public var body: some View {
        let isFav = store.currentTrack?.isFavorite == true

        HStack(spacing: isCompactWidth ? 2.5 : 3.5) {
            // Group 1 (Left — All 3 Window Morphologies, mirrored 1:1 with Expanded Top Bezel)
            dockActionPill(
                id: "expand",
                icon: "chevron.right.to.line",
                label: isCompactWidth ? nil : "侧栏",
                isActive: false,
                helpText: "展开侧栏（队列 / 歌词 / 热评）",
                tooltipText: "展开侧栏",
                tooltipAlignment: .bottomLeading,
                accessibilityLabelText: "展开侧栏"
            ) {
                store.isHardwarePeripheralHidden = false
            }

            dockActionPill(
                id: "library",
                icon: "books.vertical",
                label: isCompactWidth ? nil : "曲库",
                isActive: store.isHardwareLibraryExpanded,
                helpText: store.isHardwareLibraryExpanded ? "关闭曲库 (⌘L)" : "打开完整曲库管理 (⌘L)",
                tooltipText: "打开曲库 ⌘L",
                tooltipAlignment: .bottomLeading,
                accessibilityLabelText: "打开曲库"
            ) {
                store.isHardwareLibraryExpanded.toggle()
            }

            dockActionPill(
                id: "mini",
                icon: "pip.enter",
                label: nil,
                isActive: false,
                helpText: "迷你模式 (⌘⇧M)",
                tooltipText: "迷你模式 ⌘⇧M",
                tooltipAlignment: .bottom,
                accessibilityLabelText: "切换迷你模式"
            ) {
                store.onToggleMiniPlayer?()
            }

            dockDivider

            // Group 2 (Middle — Direct Stateful Deck Controls, Zero Hidden Menus)
            if showInlineFavorite {
                dockIconButton(
                    id: "favorite",
                    icon: isFav ? "heart.fill" : "heart",
                    isActive: isFav,
                    activeColor: Color(hex: "#F43F5E"),
                    isDisabled: store.currentTrack == nil,
                    helpText: store.currentTrack == nil
                        ? "暂无正在播放的歌曲"
                        : (isFav ? "取消红心收藏" : "红心收藏当前歌曲"),
                    tooltipText: store.currentTrack == nil
                        ? "暂无播放歌曲"
                        : (isFav ? "取消红心" : "红心收藏"),
                    tooltipAlignment: .bottom,
                    accessibilityLabelText: isFav ? "取消红心收藏" : "红心收藏当前歌曲"
                ) {
                    if let cur = store.currentTrack {
                        store.toggleFavorite(for: cur)
                    }
                }
            }

            dockIconButton(
                id: "eq",
                icon: "slider.horizontal.3",
                isActive: store.isEQEnabled,
                activeColor: mat.ledAccent,
                helpText: store.isEQEnabled
                    ? "均衡器已开启：\(store.activeEQShortLabel) (⌘,)"
                    : "均衡器与音频设置 (⌘,)",
                tooltipText: store.isEQEnabled
                    ? "均衡器 · \(store.activeEQShortLabel)"
                    : "均衡器 ⌘,",
                tooltipAlignment: .bottom,
                accessibilityLabelText: "均衡器与音频设置"
            ) {
                store.showAudioSettingsSheet = true
            }

            dockIconButton(
                id: "skin",
                icon: "paintpalette",
                isActive: showSkinPopover,
                activeColor: mat.ledAccent,
                helpText: "切换皮肤外观与同系列机型 (⌘⇧T)",
                tooltipText: "切换皮肤 ⌘⇧T",
                tooltipAlignment: .bottomTrailing,
                suppressTooltip: showSkinPopover,
                accessibilityLabelText: "切换皮肤外观"
            ) {
                showSkinPopover.toggle()
            }
            .popover(isPresented: $showSkinPopover, arrowEdge: .bottom) {
                SkinSwitcherPopoverView(store: store, palette: palette) {
                    showSkinPopover = false
                }
            }

            dockIconButton(
                id: "pin",
                icon: store.isHardwareDeckPinnedOnTop ? "pin.fill" : "pin",
                isActive: store.isHardwareDeckPinnedOnTop,
                activeColor: mat.ledAccent,
                helpText: store.isHardwareDeckPinnedOnTop ? "取消机身置顶" : "机身始终置顶",
                tooltipText: store.isHardwareDeckPinnedOnTop ? "取消置顶" : "机身置顶",
                tooltipAlignment: .bottomTrailing,
                accessibilityLabelText: store.isHardwareDeckPinnedOnTop ? "取消机身置顶" : "机身始终置顶"
            ) {
                store.isHardwareDeckPinnedOnTop.toggle()
            }

            dockDivider

            // Group 3 (Far Right — Isolated Safe Close Window)
            dockIconButton(
                id: "close",
                icon: "xmark",
                isActive: false,
                helpText: "关闭窗口（后台继续播放）",
                tooltipText: "关闭窗口（后台播放）",
                tooltipAlignment: .bottomTrailing,
                accessibilityLabelText: "关闭窗口"
            ) {
                store.onCloseMainWindow?()
            }
        }
        .padding(.horizontal, isCompactWidth ? 5 : 6.5)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(mat.isShellLight ? Color(hex: "#F5F4F0").opacity(0.96) : Color(hex: "#161922").opacity(0.95))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(mat.isShellLight ? Color.black.opacity(0.14) : Color.white.opacity(0.18), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.32), radius: 10, x: 0, y: 4)
        .opacity(isVisible ? 1.0 : 0.0)
        .offset(y: isVisible ? 0 : -4)
        .allowsHitTesting(isVisible)
        .animation(.easeOut(duration: 0.16), value: isVisible)
        .onHover { isDockHovered = $0 }
        .onChange(of: store.librarySkinPopoverToggleToken) { _, _ in
            if store.activeSkin.isSingleWindowHardware && store.isHardwarePeripheralHidden {
                showSkinPopover.toggle()
            }
        }
    }

    private var dockDivider: some View {
        Rectangle()
            .fill(mat.isShellLight ? Color.black.opacity(0.16) : Color.white.opacity(0.20))
            .frame(width: 1, height: 14)
            .padding(.horizontal, isCompactWidth ? 1 : 1.5)
    }

    private func dockActionPill(
        id: String,
        icon: String,
        label: String?,
        isActive: Bool,
        helpText: String,
        tooltipText: String,
        tooltipAlignment: Alignment,
        accessibilityLabelText: String,
        action: @escaping () -> Void
    ) -> some View {
        let fg: Color = isActive
            ? mat.ledAccent
            : (mat.isShellLight ? Color(hex: "#1E242B") : Color.white.opacity(0.94))
        let bg: Color = isActive
            ? mat.ledAccent.opacity(0.16)
            : (mat.isShellLight ? Color.black.opacity(0.06) : Color.white.opacity(0.10))
        return Button(action: action) {
            HStack(spacing: label == nil ? 0 : 3.5) {
                Image(systemName: icon)
                    .font(.system(size: isCompactWidth ? 9.5 : 10, weight: .semibold))
                if let label {
                    Text(label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundColor(fg)
            .padding(.horizontal, label == nil ? 0 : 6.5)
            .frame(minWidth: iconDiameter, minHeight: iconDiameter)
            .background(Capsule(style: .continuous).fill(bg))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isIn in
            if isIn { hoveredDockID = id }
            else if hoveredDockID == id { hoveredDockID = nil }
        }
        .modifier(
            HardwareHoverTooltipModifier(
                text: tooltipText,
                isHovered: hoveredDockID == id,
                alignment: tooltipAlignment,
                suppressed: false,
                yOffset: iconDiameter + 6
            )
        )
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText)
    }

    private func dockIconButton(
        id: String,
        icon: String,
        isActive: Bool,
        activeColor: Color? = nil,
        isDisabled: Bool = false,
        helpText: String,
        tooltipText: String,
        tooltipAlignment: Alignment,
        suppressTooltip: Bool = false,
        accessibilityLabelText: String,
        action: @escaping () -> Void
    ) -> some View {
        let resolvedAccent = activeColor ?? mat.ledAccent
        let fg: Color = isDisabled
            ? (mat.isShellLight ? Color.black.opacity(0.28) : Color.white.opacity(0.32))
            : (isActive
                ? resolvedAccent
                : (mat.isShellLight ? Color(hex: "#272D35") : Color.white.opacity(0.92)))
        return Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: isCompactWidth ? 9.5 : 10, weight: .semibold))
                .foregroundColor(fg)
                .frame(width: iconDiameter, height: iconDiameter)
                .background(
                    Circle()
                        .fill(isActive && !isDisabled ? resolvedAccent.opacity(0.18) : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .focusEffectDisabled()
        .onHover { isIn in
            if isIn { hoveredDockID = id }
            else if hoveredDockID == id { hoveredDockID = nil }
        }
        .modifier(
            HardwareHoverTooltipModifier(
                text: tooltipText,
                isHovered: hoveredDockID == id,
                alignment: tooltipAlignment,
                suppressed: suppressTooltip,
                yOffset: iconDiameter + 6
            )
        )
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText)
    }
}

/// Legacy side-edge pull tab retained only for API compatibility.
public struct HardwareSideEdgePullTab: View {
    public let material: HardwareMaterialProfile
    public let onExpandPeripheral: () -> Void

    @State private var isHovered = false

    public var body: some View {
        Button(action: onExpandPeripheral) {
            Color.clear.frame(width: 1, height: 1)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(false)
    }
}

// ============================================================================
// 5. Fixed-Width Companion Console (Queue / Lyrics / Comments Sub-Screen)
//    - Fixed compact width (324pt) — zero horizontal button teleporting!
//    - Full Library (`⌘L`) opens in its own roomy, resizable native macOS window!
//    - Grouped, clearly labeled top bezel (`<= 4` control groups, `>= 24-26pt` targets).
// ============================================================================

public struct HardwareDualBayPeripheralView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    public let palette: SkinPalette

    @State private var showSkinPopover: Bool = false

    private var mat: HardwareMaterialProfile { palette.material }

    private var commentsPluginID: String? {
        store.primaryCommentsPlugin?.id
    }

    @MainActor
    public init(store: TapeAmpStore, palette: SkinPalette) {
        self.store = store
        self.session = store.librarySession
        self.palette = palette
    }

    public var body: some View {
        let compactSize = store.activeSkin.compactPeripheralSize

        VStack(spacing: 0) {
            // 1. TOP BEZEL: Fixed-origin grouped controls (elevated zIndex so downward hover tooltips float over sub-screen!)
            topUtilityBezel
                .padding(.horizontal, 11)
                .padding(.top, 9)
                .padding(.bottom, 8)
                .zIndex(60)

            // 2. FULL-HEIGHT SUB-SCREEN (`队列 / 歌词 / 热评`) + 3 Embossed Keycaps
            VStack(spacing: 8) {
                HardwareRecessedScreenWell(material: mat, cornerRadius: 7) {
                    upperSubScreenContent()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 6) {
                    HardwareTactileKeycap(
                        title: "队列",
                        isActive: store.hardwareSubTab == .queue,
                        material: mat
                    ) {
                        store.hardwareSubTab = .queue
                    }

                    HardwareTactileKeycap(
                        title: "歌词",
                        isActive: store.hardwareSubTab == .lyrics,
                        material: mat
                    ) {
                        store.hardwareSubTab = .lyrics
                    }

                    if let pid = commentsPluginID {
                        HardwareTactileKeycap(
                            title: "热评",
                            isActive: store.hardwareSubTab == .comments,
                            material: mat
                        ) {
                            store.hardwareSubTab = .comments
                            store.loadCommentsForCurrentTrack(pluginId: pid)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 0, maxWidth: compactSize.width, minHeight: 0, maxHeight: compactSize.height, alignment: .topLeading)
        .background(HardwareSurfaceBackdrop(material: mat, cornerRadius: 15))
        .shadow(color: .black.opacity(mat.isShellLight ? 0.22 : 0.42), radius: 16, x: 0, y: 9)
        .shadow(color: .black.opacity(0.14), radius: 4, x: 0, y: 2)
        .onChange(of: store.primaryCommentsPlugin?.id) { _, newID in
            if newID == nil && store.hardwareSubTab == .comments {
                store.hardwareSubTab = .lyrics
            }
        }
        .onChange(of: store.librarySkinPopoverToggleToken) { _, _ in
            if store.activeSkin.isSingleWindowHardware && !store.isHardwarePeripheralHidden {
                showSkinPopover.toggle()
            }
        }
        .onChange(of: store.queueSearchFocusToken) { _, _ in
            if store.activeSkin.isSingleWindowHardware && !store.isHardwarePeripheralHidden {
                store.hardwareSubTab = .queue
            }
        }
    }

    // MARK: - Top Bezel (Direct 1-Click 3-Zone Grammar — Zero Hidden Menus, Mirrored 1:1 with Solo Hover Dock)
    // Zone 1 (Left, rounded keycaps = Window Morphology): [ |< 收起 ] [ 📚 曲库 ] [ ⤡ 迷你 ]
    // Zone 2 (Right-Center, circular buttons = Stateful Deck Tools): ( ♡ ) ( EQ ) ( 🎨 ) ( 📌 )
    // Zone 3 (Far Right, isolated safe exit): | ( × )

    private var topUtilityBezel: some View {
        let isFav = store.currentTrack?.isFavorite == true

        return HStack(spacing: 5) {
            // Zone 1 (Left, hugging chassis hinge seam): All 3 Window Morphology transitions together
            HStack(spacing: 4.5) {
                HardwareBezelActionPill(
                    systemName: "chevron.left.to.line",
                    title: "收起",
                    isActive: false,
                    material: mat,
                    helpText: "收起侧栏，仅保留机身（悬停机身顶部可展开）",
                    tooltipText: "收起侧栏（悬停机身可展开）",
                    tooltipAlignment: .bottomLeading,
                    accessibilityLabelText: "收起侧栏"
                ) {
                    showSkinPopover = false
                    store.isHardwarePeripheralHidden = true
                }

                HardwareBezelActionPill(
                    systemName: "books.vertical",
                    title: "曲库",
                    isActive: store.isHardwareLibraryExpanded,
                    material: mat,
                    helpText: store.isHardwareLibraryExpanded ? "关闭曲库返回播放机 (⌘L)" : "打开完整曲库管理 (⌘L)",
                    tooltipText: "打开曲库 ⌘L",
                    tooltipAlignment: .bottomLeading,
                    accessibilityLabelText: "打开曲库"
                ) {
                    showSkinPopover = false
                    store.isHardwareLibraryExpanded.toggle()
                }

                HardwareBezelActionPill(
                    systemName: "pip.enter",
                    title: nil,
                    isActive: false,
                    material: mat,
                    helpText: "迷你模式 (⌘⇧M)",
                    tooltipText: "迷你模式 ⌘⇧M",
                    tooltipAlignment: .bottom,
                    accessibilityLabelText: "切换迷你模式"
                ) {
                    showSkinPopover = false
                    store.onToggleMiniPlayer?()
                }
            }

            Spacer(minLength: 8)

            // Zone 2 (Right-Center — 4 Direct Stateful Deck Controls, Every Button 1-Click & Honest)
            HStack(spacing: 4.5) {
                HardwareMicroCircleButton(
                    systemName: isFav ? "heart.fill" : "heart",
                    isActive: isFav,
                    activeColor: Color(hex: "#F43F5E"),
                    isDisabled: store.currentTrack == nil,
                    material: mat,
                    diameter: 24,
                    helpText: store.currentTrack == nil
                        ? "暂无正在播放的歌曲"
                        : (isFav ? "取消红心收藏" : "红心收藏当前歌曲"),
                    tooltipText: store.currentTrack == nil
                        ? "暂无播放歌曲"
                        : (isFav ? "取消红心" : "红心收藏"),
                    tooltipAlignment: .bottom,
                    accessibilityLabelText: isFav ? "取消红心收藏" : "红心收藏当前歌曲",
                    accessibilityValueText: isFav ? "已收藏" : "未收藏"
                ) {
                    if let cur = store.currentTrack {
                        store.toggleFavorite(for: cur)
                    }
                }

                HardwareMicroCircleButton(
                    systemName: "slider.horizontal.3",
                    isActive: store.isEQEnabled,
                    activeColor: mat.ledAccent,
                    material: mat,
                    diameter: 24,
                    helpText: store.isEQEnabled
                        ? "均衡器已开启：\(store.activeEQShortLabel) (⌘,)"
                        : "均衡器与音频设置 (⌘,)",
                    tooltipText: store.isEQEnabled
                        ? "均衡器 · \(store.activeEQShortLabel)"
                        : "均衡器与音频 ⌘,",
                    tooltipAlignment: .bottom,
                    accessibilityLabelText: "均衡器与音频设置",
                    accessibilityValueText: store.isEQEnabled ? "已开启 \(store.activeEQShortLabel)" : "直通"
                ) {
                    showSkinPopover = false
                    store.showAudioSettingsSheet = true
                }

                HardwareMicroCircleButton(
                    systemName: "paintpalette",
                    isActive: showSkinPopover,
                    activeColor: mat.ledAccent,
                    material: mat,
                    diameter: 24,
                    helpText: "切换皮肤外观与同系列机型 (⌘⇧T)",
                    tooltipText: "切换皮肤 ⌘⇧T",
                    tooltipAlignment: .bottomTrailing,
                    suppressTooltip: showSkinPopover,
                    accessibilityLabelText: "切换皮肤外观"
                ) {
                    showSkinPopover.toggle()
                    store.showFilterPopover = false
                }
                .popover(isPresented: $showSkinPopover, arrowEdge: .bottom) {
                    SkinSwitcherPopoverView(store: store, palette: palette) {
                        showSkinPopover = false
                    }
                }

                HardwareMicroCircleButton(
                    systemName: store.isHardwareDeckPinnedOnTop ? "pin.fill" : "pin",
                    isActive: store.isHardwareDeckPinnedOnTop,
                    activeColor: mat.ledAccent,
                    material: mat,
                    diameter: 24,
                    helpText: store.isHardwareDeckPinnedOnTop ? "取消机身置顶" : "机身始终置顶",
                    tooltipText: store.isHardwareDeckPinnedOnTop ? "取消置顶" : "机身置顶",
                    tooltipAlignment: .bottomTrailing,
                    accessibilityLabelText: "机身始终置顶",
                    accessibilityValueText: store.isHardwareDeckPinnedOnTop ? "已置顶" : "未置顶"
                ) {
                    store.isHardwareDeckPinnedOnTop.toggle()
                }
            }

            bezelDivider

            // Zone 3 (Far Right — Isolated Safe Close; Minimize remains available via ⌘M)
            HardwareMicroCircleButton(
                systemName: "xmark",
                material: mat,
                diameter: 24,
                helpText: "关闭窗口（后台继续播放）",
                tooltipText: "关闭窗口（后台播放）",
                tooltipAlignment: .bottomTrailing,
                accessibilityLabelText: "关闭窗口"
            ) {
                showSkinPopover = false
                store.onCloseMainWindow?()
            }
        }
    }

    private var bezelDivider: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(mat.seamColor)
                .frame(width: 1, height: 14)
            Rectangle()
                .fill(mat.shellTopBevel.opacity(mat.isShellLight ? 0.65 : 0.25))
                .frame(width: 0.75, height: 14)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Persistent Full-Height Sub-Screen Content

    @ViewBuilder
    private func upperSubScreenContent() -> some View {
        switch store.hardwareSubTab {
        case .queue:
            PlayQueueDrawerView(store: store, palette: palette, compactHeader: false)
        case .lyrics:
            SyncedLyricsView(store: store, palette: palette, immersive: false, compactDualBay: false)
        case .comments:
            if let pid = commentsPluginID {
                NetEaseCommentsPanelView(store: store, pluginId: pid, palette: palette)
            } else {
                SyncedLyricsView(store: store, palette: palette, immersive: false, compactDualBay: false)
            }
        }
    }
}
