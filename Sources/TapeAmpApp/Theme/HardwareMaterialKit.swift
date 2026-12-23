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
                seamColor: Color.black.opacity(0.38),
                bezelDarkFrame: Color(hex: "#2B3630"),
                screenBg: Color(hex: "#C5D1B7"),
                screenSidebarBg: Color(hex: "#B4C2A5"),
                screenPrimaryText: Color(hex: "#162418"),
                screenSecondaryText: Color(hex: "#334A36"),
                screenActiveBg: Color(hex: "#162418"),
                screenActiveText: Color(hex: "#C5D1B7"),
                isLCDMonochrome: true,
                lcdPixelGridOpacity: 0.045,
                keycapBg: Color(hex: "#2B7A5A"),
                keycapActiveBg: Color(hex: "#184A35"),
                keycapText: Color(hex: "#D1FAE5"),
                keycapActiveText: Color(hex: "#FFFFFF"),
                keycapBorder: Color(hex: "#103727").opacity(0.85),
                ledAccent: Color(hex: "#2EC27E"),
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
            return HardwareMaterialProfile(
                isHardware: true,
                texture: .brushedAluminum,
                shellBase: Color(hex: "#222732"),
                shellSecondary: Color(hex: "#181C24"),
                shellTopBevel: Color.white.opacity(0.16),
                shellBottomShadow: Color.black.opacity(0.55),
                seamColor: Color.white.opacity(0.10),
                bezelDarkFrame: Color(hex: "#0F131A"),
                screenBg: Color(hex: "#121721"),
                screenSidebarBg: Color(hex: "#181F2C"),
                screenPrimaryText: Color(hex: "#E2E8F0"),
                screenSecondaryText: Color(hex: "#94A3B8"),
                screenActiveBg: Color(hex: "#38BDF8").opacity(0.20),
                screenActiveText: Color(hex: "#38BDF8"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0.015,
                keycapBg: Color(hex: "#2B3240"),
                keycapActiveBg: Color(hex: "#1C222D"),
                keycapText: Color(hex: "#CBD5E1"),
                keycapActiveText: Color(hex: "#38BDF8"),
                keycapBorder: Color.white.opacity(0.14),
                ledAccent: Color(hex: "#38BDF8"),
                toggleLedAccent: Color(hex: "#38BDF8"),
                isShellLight: false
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
                seamColor: Color(hex: "#03456B").opacity(0.55),
                bezelDarkFrame: Color(hex: "#0A1929"),
                screenBg: Color(hex: "#0D1724"),
                screenSidebarBg: Color(hex: "#122133"),
                screenPrimaryText: Color(hex: "#F0F9FF"),
                screenSecondaryText: Color(hex: "#93C5FD"),
                screenActiveBg: Color(hex: "#38BDF8").opacity(0.22),
                screenActiveText: Color(hex: "#7DD3FC"),
                isLCDMonochrome: false,
                lcdPixelGridOpacity: 0,
                keycapBg: Color(hex: "#1094D8"),
                keycapActiveBg: Color(hex: "#075B8A"),
                keycapText: Color(hex: "#E0F2FE"),
                keycapActiveText: Color.white,
                keycapBorder: Color(hex: "#05476E").opacity(0.80),
                ledAccent: Color(hex: "#38BDF8"),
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
        .onHover { isHovered = $0 }
    }
}

/// Small circular recessed utility icon button for the top bezel (`♡`, `词`, `🎨`, `↙`, `—`, `×`).
/// Clearly smaller and rounder than the bottom rectangular function keycaps!
public struct HardwareMicroCircleButton: View {
    public let systemName: String?
    public let textGlyph: String?
    public let isActive: Bool
    public let activeColor: Color?
    public let material: HardwareMaterialProfile
    public var diameter: CGFloat = 22
    public let helpText: String
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        systemName: String? = nil,
        textGlyph: String? = nil,
        isActive: Bool = false,
        activeColor: Color? = nil,
        material: HardwareMaterialProfile,
        diameter: CGFloat = 22,
        helpText: String,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.textGlyph = textGlyph
        self.isActive = isActive
        self.activeColor = activeColor
        self.material = material
        self.diameter = diameter
        self.helpText = helpText
        self.action = action
    }

    public var body: some View {
        let fg: Color = isActive
            ? (activeColor ?? material.ledAccent)
            : (isHovered ? material.keycapActiveText : material.keycapText.opacity(0.82))

        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isActive ? material.keycapActiveBg : (isHovered ? material.keycapBg.opacity(1.06) : material.keycapBg))
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: isActive
                                ? [Color.black.opacity(0.24), material.shellTopBevel.opacity(0.4)]
                                : [material.shellTopBevel.opacity(0.8), material.keycapBorder],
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
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(fg)
                }
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: Color.black.opacity(isActive ? 0.05 : 0.14), radius: 1.2, y: 0.9)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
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

/// Hover-revealed minimalist edge pull-tab overlay shown ONLY in Solo Bare Hardware mode.
/// Invisible (`opacity = 0`) at rest so curved Discman / GBC bare silhouettes stay 100% pure with zero dead width!
public struct HardwareSideEdgePullTab: View {
    public let material: HardwareMaterialProfile
    public let onExpandPeripheral: () -> Void

    @State private var isHovered = false

    public var body: some View {
        Button(action: onExpandPeripheral) {
            ZStack(alignment: .trailing) {
                Color.clear
                    .frame(width: 24, height: 112)

                VStack(spacing: 4) {
                    Circle()
                        .fill(material.ledAccent)
                        .frame(width: 4.5, height: 4.5)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(material.keycapActiveText)
                }
                .frame(width: 18, height: 48)
                .background(
                    Capsule(style: .continuous)
                        .fill(material.shellBase.opacity(0.95))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(material.seamColor, lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(0.26), radius: 5, x: 0, y: 2)
                .opacity(isHovered ? 0.98 : 0.0)
                .scaleEffect(isHovered ? 1.0 : 0.88)
                .padding(.trailing, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        .help("展开伴随副屏与曲库控制台 (⌘L)")
    }
}

/// AppKit mouse catcher with `mouseDownCanMoveWindow = false` so dragging the corner resize grip inside a
/// `BorderlessKeyableWindow` (`isMovableByWindowBackground = true`) never gets hijacked by window dragging.
private final class NonWindowDraggableCornerResizeNSView: NSView {
    var onDragDelta: ((CGFloat, CGFloat) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var trackingAreaRef: NSTrackingArea?
    private var lastScreenPoint: NSPoint?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingAreaRef {
            removeTrackingArea(old)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        lastScreenPoint = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        if let prev = lastScreenPoint {
            let dx = cur.x - prev.x
            let dy = prev.y - cur.y // moving downward increases height
            if abs(dx) > 0.25 || abs(dy) > 0.25 {
                onDragDelta?(dx, dy)
            }
        }
        lastScreenPoint = cur
    }

    override func mouseUp(with event: NSEvent) {
        lastScreenPoint = nil
    }
}

private struct NonWindowDraggableCornerResizeOverlay: NSViewRepresentable {
    let onDragDelta: (CGFloat, CGFloat) -> Void
    let onHoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> NonWindowDraggableCornerResizeNSView {
        let v = NonWindowDraggableCornerResizeNSView()
        v.onDragDelta = onDragDelta
        v.onHoverChanged = onHoverChanged
        return v
    }

    func updateNSView(_ nsView: NonWindowDraggableCornerResizeNSView, context: Context) {
        nsView.onDragDelta = onDragDelta
        nsView.onHoverChanged = onHoverChanged
    }
}

/// Machined diagonal 3-groove corner resize handle for resizing the expanded Option 2A Library console smoothly.
public struct HardwareCornerResizeHandle: View {
    public let material: HardwareMaterialProfile
    public let onDragDelta: (CGFloat, CGFloat) -> Void

    @State private var isHovered = false

    public var body: some View {
        Canvas { ctx, size in
            let col = material.keycapText.opacity(isHovered ? 0.78 : 0.40)
            for idx in 0..<3 {
                let offset = CGFloat(idx) * 4.2
                var p = Path()
                p.move(to: CGPoint(x: size.width - 3 - offset, y: size.height - 2))
                p.addLine(to: CGPoint(x: size.width - 2, y: size.height - 3 - offset))
                ctx.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
            }
        }
        .frame(width: 20, height: 20)
        .overlay(
            NonWindowDraggableCornerResizeOverlay(
                onDragDelta: onDragDelta,
                onHoverChanged: { isHovered = $0 }
            )
        )
        .help("拖拽右下角调整曲库控制台尺寸")
    }
}

// ============================================================================
// 5. Option 2A Unified Companion Console (Full-Height Sub-Screen + Horizontal
//    Dual-Column Wide Library Expansion — Zero Vertical Compression!)
// ============================================================================

public struct HardwareDualBayPeripheralView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    @State private var showSkinPopover: Bool = false
    @FocusState private var isLibrarySearchFocused: Bool

    private var mat: HardwareMaterialProfile { palette.material }

    private var commentsPluginID: String? {
        store.primaryCommentsPlugin?.id
    }

    private var currentVisibleLibraryTracks: [TrackRecord] {
        switch store.destination {
        case .allTracks:
            return store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? store.allFilteredTracks
                : store.tracks
        case .playHistory:
            return store.playHistory.map(\.track)
        default:
            return store.tracks
        }
    }

    public init(store: TapeAmpStore, palette: SkinPalette) {
        self.store = store
        self.palette = palette
    }

    public var body: some View {
        let isLibOpen = store.isHardwareLibraryExpanded
        let screenW = store.activeHardwareScreenWidth
        let baseExpanded = store.activeSkin.expandedLibraryPeripheralSize(forScreenWidth: screenW)
        let expandedTargetW = max(780, baseExpanded.width + store.hardwareLibraryExtraWidth)
        let expandedTargetH = max(468, baseExpanded.height + store.hardwareLibraryExtraHeight)
        let compactSize = store.activeSkin.compactPeripheralSize
        let targetW: CGFloat = isLibOpen ? expandedTargetW : compactSize.width
        let targetH: CGFloat = isLibOpen ? expandedTargetH : compactSize.height
        let subColW = store.activeSkin.hardwareSubScreenColumnWidth(forScreenWidth: screenW)

        VStack(spacing: 0) {
            // 1. TOP BEZEL: Status LED + Standalone [曲库 ●] Toggle + Console Label (Expanded) + Circular Utility Micro-Icons
            topUtilityBezel(isLibOpen: isLibOpen)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)

            // 2. FULL-HEIGHT HORIZONTAL DUAL-COLUMN BODY (Zero vertical compression on expand!)
            HStack(alignment: .top, spacing: 10) {
                // LEFT COLUMN: Persistent Full-Height Live Sub-Screen (`队列 / 歌词 / 热评`) + 3 Embossed Keycaps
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
                .frame(width: isLibOpen ? subColW : nil)
                .frame(maxWidth: isLibOpen ? subColW : .infinity, maxHeight: .infinity)

                // RIGHT COLUMN: Wide Full-Height Library Bay (Unfolds horizontally beside 2pt CNC vertical seam!)
                if isLibOpen {
                    // Crisp machined 2pt vertical seam separating companion sub-screen and library workspace
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.black.opacity(mat.isShellLight ? 0.16 : 0.45)).frame(width: 1)
                        Rectangle().fill(mat.shellTopBevel.opacity(0.62)).frame(width: 1)
                    }
                    .padding(.vertical, 2)

                    VStack(spacing: 7) {
                        lowerLibraryToolbar

                        HardwareRecessedScreenWell(material: mat, cornerRadius: 8) {
                            LibraryWindowView(store: store, presentation: .attachedHardwareWing)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: targetW, height: targetH)
        .background(HardwareSurfaceBackdrop(material: mat, cornerRadius: 15))
        .overlay(alignment: .bottomTrailing) {
            if isLibOpen {
                HardwareCornerResizeHandle(material: mat) { dx, dy in
                    store.onHardwareWindowResizeDelta?(dx, dy)
                }
                .padding(3)
            }
        }
        .shadow(color: .black.opacity(mat.isShellLight ? 0.22 : 0.42), radius: 16, x: 0, y: 9)
        .shadow(color: .black.opacity(0.14), radius: 4, x: 0, y: 2)
        .onChange(of: store.primaryCommentsPlugin?.id) { _, newID in
            if newID == nil && store.hardwareSubTab == .comments {
                store.hardwareSubTab = .lyrics
            }
        }
        .onChange(of: store.searchFocusToken) { _, _ in
            if store.activeSkin.isSingleWindowHardware {
                if store.isHardwarePeripheralHidden {
                    store.isHardwarePeripheralHidden = false
                }
                if !store.isHardwareLibraryExpanded {
                    store.isHardwareLibraryExpanded = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isLibrarySearchFocused = true
                }
            }
        }
        .onChange(of: store.librarySkinPopoverToggleToken) { _, _ in
            if store.activeSkin.isSingleWindowHardware {
                showSkinPopover.toggle()
            }
        }
    }

    // MARK: - Top Bezel (LED + [曲库 ●] Toggle + Console Subtitle + Micro Utility Circles)

    private func topUtilityBezel(isLibOpen: Bool) -> some View {
        HStack(spacing: 6) {
            // Physical Power / Playback Status LED
            Circle()
                .fill(store.playbackState == .playing ? mat.ledAccent : mat.ledAccent.opacity(0.45))
                .frame(width: 6.5, height: 6.5)
                .shadow(color: store.playbackState == .playing ? mat.ledAccent.opacity(0.85) : .clear, radius: 4)

            // Standalone [曲库 ●] Hardware Toggle Button
            HardwareToggleSwitch(
                title: "曲库",
                isOn: isLibOpen,
                material: mat
            ) {
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.isHardwareLibraryExpanded.toggle()
                }
            }
            .help(isLibOpen ? "收起右侧宽幅曲库工作台 (⌘L)" : "向右展开宽幅曲库工作台 (⌘L)")

            if isLibOpen {
                Text(SkinRegistry.shared.descriptor(for: store.activeSkin).consoleLabel(store: store))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundColor(mat.keycapText.opacity(0.68))
                    .lineLimit(1)
                    .padding(.leading, 4)
            }

            Spacer(minLength: 4)

            // Distinct small circular utility icon buttons (Heart, Desktop Lyrics, Skin, Mini, Collapse-to-Solo, |, Min, Close)
            HStack(spacing: 4) {
                let isFav = store.currentTrack?.isFavorite == true
                HardwareMicroCircleButton(
                    systemName: isFav ? "heart.fill" : "heart",
                    isActive: isFav,
                    activeColor: Color(hex: "#E11D48"),
                    material: mat,
                    diameter: 21,
                    helpText: isFav ? "取消红心收藏" : "红心收藏当前歌曲"
                ) {
                    if let cur = store.currentTrack {
                        store.toggleFavorite(for: cur)
                    }
                }

                HardwareMicroCircleButton(
                    textGlyph: "词",
                    isActive: store.showDesktopLyrics,
                    activeColor: mat.ledAccent,
                    material: mat,
                    diameter: 21,
                    helpText: store.showDesktopLyrics ? "关闭桌面悬浮歌词" : "开启桌面悬浮歌词"
                ) {
                    store.showDesktopLyrics.toggle()
                }

                HardwareMicroCircleButton(
                    systemName: "paintpalette",
                    isActive: showSkinPopover,
                    activeColor: mat.ledAccent,
                    material: mat,
                    diameter: 21,
                    helpText: "切换皮肤外观与同系列机型 (⌘⇧T)"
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
                    systemName: "pip",
                    material: mat,
                    diameter: 21,
                    helpText: "切换迷你模式 (⌘⇧M)"
                ) {
                    store.onToggleMiniPlayer?()
                }

                HardwareMicroCircleButton(
                    systemName: "sidebar.right",
                    material: mat,
                    diameter: 21,
                    helpText: "收起右侧伴随副屏，切入极简纯裸机态"
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.isHardwarePeripheralHidden = true
                    }
                }

                Rectangle()
                    .fill(mat.seamColor)
                    .frame(width: 1, height: 12)
                    .padding(.horizontal, 1)

                HardwareMicroCircleButton(
                    systemName: "minus",
                    material: mat,
                    diameter: 18,
                    helpText: "最小化窗口"
                ) {
                    store.onMinimizeMainWindow?()
                }

                HardwareMicroCircleButton(
                    systemName: "xmark",
                    material: mat,
                    diameter: 18,
                    helpText: "关闭窗口（后台继续播放）"
                ) {
                    store.onCloseMainWindow?()
                }
            }
        }
    }

    // MARK: - Persistent Full-Height Left Sub-Screen Content (NEVER Crushed!)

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

    // MARK: - Lower Library Bay Molded Search / Filter / Scrape Bar

    private var lowerLibraryToolbar: some View {
        HStack(spacing: 7) {
            // Recessed Hardware Search Slot
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(mat.keycapText.opacity(0.75))
                TextField("搜索歌曲、歌手、专辑…", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(mat.keycapActiveText)
                    .focused($isLibrarySearchFocused)
                    .onChange(of: store.searchQuery) { _, _ in
                        store.reloadTracksForCurrentDestination()
                    }
                if !store.searchQuery.isEmpty {
                    Button(action: {
                        store.searchQuery = ""
                        store.reloadTracksForCurrentDestination()
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(mat.keycapText.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(mat.isShellLight ? Color.black.opacity(0.065) : Color.black.opacity(0.28))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(mat.seamColor, lineWidth: 0.8)
            )

            // Filter & Sort Hardware Keycap
            Button(action: {
                store.showFilterPopover.toggle()
                showSkinPopover = false
            }) {
                HStack(spacing: 4) {
                    if store.libraryFilter.hasActiveFilters {
                        Circle().fill(mat.ledAccent).frame(width: 5, height: 5)
                    }
                    Text("筛选")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(mat.keycapActiveText)
                }
                .padding(.horizontal, 9)
                .frame(height: 25)
                .background(RoundedRectangle(cornerRadius: 6).fill(mat.keycapBg))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(mat.keycapBorder, lineWidth: 0.9))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .popover(isPresented: $store.showFilterPopover, arrowEdge: .bottom) {
                LibraryFilterPopoverView(store: store, palette: palette)
            }
            .help("筛选与排序")

            // Unified Scrape Hardware Keycap
            Button(action: triggerHardwareLibraryScrape) {
                HStack(spacing: 4) {
                    Image(systemName: "tag")
                        .font(.system(size: 10, weight: .semibold))
                    Text("刮削")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(mat.keycapActiveText)
                .padding(.horizontal, 9)
                .frame(height: 25)
                .background(RoundedRectangle(cornerRadius: 6).fill(mat.keycapBg))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(mat.keycapBorder, lineWidth: 0.9))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(currentVisibleLibraryTracks.isEmpty && store.selectedTrackIDs.isEmpty)
            .help("编辑标签与在线刮削（已选曲目优先，未选处理当前列表）")

            // Add Local Folder Micro Key
            Button(action: { store.pickAndImportLocalFolder() }) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(mat.keycapActiveText)
                    .frame(width: 26, height: 25)
                    .background(RoundedRectangle(cornerRadius: 6).fill(mat.keycapBg))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(mat.keycapBorder, lineWidth: 0.9))
            }
            .buttonStyle(.plain)
            .help("添加本地音乐目录")
        }
    }

    private func triggerHardwareLibraryScrape() {
        if !store.selectedTrackIDs.isEmpty {
            let inView = currentVisibleLibraryTracks.filter { store.selectedTrackIDs.contains($0.id) }
            if !inView.isEmpty {
                store.openBatchTagStudio(for: inView)
                return
            }
            store.openBatchTagStudio(trackIDs: Array(store.selectedTrackIDs))
            return
        }
        let batch = Array(currentVisibleLibraryTracks.prefix(200))
        guard !batch.isEmpty else { return }
        store.openBatchTagStudio(for: batch)
    }
}
