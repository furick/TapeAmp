import SwiftUI
import AppKit
import TapeAmpLibrary

/// All 7 TapeAmp native skins aligned with the finalized v2 interactive prototype.
public enum SkinKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case liquidLight = "液态琉璃 · 浅"
    case liquidDark = "液态琉璃 · 深"
    case ambientGlow = "封面流光"
    case minimalPure = "极简曜石"
    case hifiStudio = "HiFi 双 VU"
    case cassetteDeck = "Walkman 磁带机"
    case winampClassic = "Winamp 复古"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .liquidLight: return "通透现代日间毛玻璃"
        case .liquidDark: return "沉浸夜色暗黑玻璃"
        case .ambientGlow: return "随专辑封面主色动态渐变"
        case .minimalPure: return "零干扰纯黑专注排版"
        case .hifiStudio: return "拉丝金属与双 VU 电平表"
        case .cassetteDeck: return "翻盖磁带卡座与磁带架"
        case .winampClassic: return "五模块桌面磁吸自由拼搭"
        }
    }

    public var iconName: String {
        switch self {
        case .liquidLight: return "sun.max"
        case .liquidDark: return "moon.stars"
        case .ambientGlow: return "paintpalette"
        case .minimalPure: return "square.grid.2x2"
        case .hifiStudio: return "dial.high"
        case .cassetteDeck: return "recordingtape"
        case .winampClassic: return "waveform.badge.magnifyingglass"
        }
    }

    public var swatchColor: Color {
        switch self {
        case .liquidLight: return Color(hex: "#e11d48")
        case .liquidDark: return Color(hex: "#f43f5e")
        case .ambientGlow: return Color(hex: "#a855f7")
        case .minimalPure: return Color(hex: "#e2e8f0")
        case .hifiStudio: return Color(hex: "#38bdf8")
        case .cassetteDeck: return Color(hex: "#f97316")
        case .winampClassic: return Color(hex: "#22c55e")
        }
    }

    public var usesLiveMeters: Bool {
        self == .hifiStudio || self == .winampClassic || self == .cassetteDeck
    }

    public var isLightTheme: Bool {
        self == .liquidLight
    }

    public var isDarkPreferred: Bool {
        switch self {
        case .liquidLight: return false
        case .liquidDark, .ambientGlow, .hifiStudio, .minimalPure, .winampClassic: return true
        case .cassetteDeck: return false // Walkman adapts to day/night colorway dynamically
        }
    }

    /// Supports backward-compatible restoration from v1 persisted raw strings.
    public static func fromPersisted(_ raw: String) -> SkinKind {
        if let exact = SkinKind(rawValue: raw) { return exact }
        switch raw {
        case "液态琉璃": return .liquidDark
        case "复古发烧功放": return .hifiStudio
        case "Winamp 经典": return .winampClassic
        case "磁带随身听": return .cassetteDeck
        default: return .liquidDark
        }
    }
}

/// 4 Day/Night machined metal Walkman colorways (strictly zero Sony branding!).
public enum WalkmanColorway: String, CaseIterable, Identifiable, Codable, Sendable {
    case dayBlueSilver = "蓝银"
    case daySilver = "银白"
    case nightBlackGold = "黑金"
    case nightTranslucent = "半透"

    public var id: String { rawValue }

    public var isDay: Bool {
        self == .dayBlueSilver || self == .daySilver
    }

    public var badgeLabel: String {
        switch self {
        case .dayBlueSilver: return "☀ 蓝银"
        case .daySilver: return "☀ 银白"
        case .nightBlackGold: return "☾ 黑金"
        case .nightTranslucent: return "☾ 半透"
        }
    }

    public var modelCode: String {
        switch self {
        case .dayBlueSilver: return "WM-L2 · BLUE"
        case .daySilver: return "WM-EX · SILVER"
        case .nightBlackGold: return "WM-D6 · GOLD"
        case .nightTranslucent: return "WM-Q1 · SMOKE"
        }
    }
}

/// 3 collector's display modes for the Walkman right-side Cassette Rack.
public enum CassetteRackViewMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case cases = "专辑盒"
    case spines = "竖排带脊"
    case list = "清单"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .cases: return "square.grid.2x2"
        case .spines: return "books.vertical"
        case .list: return "list.bullet"
        }
    }
}

/// 3 selectable macOS Dock / App Icons (2 Teenage Engineering industrial editions + the beloved Easter Egg Tape Guy!).
public enum AppIconStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case industrialDark = "黑橘工业"
    case industrialSilver = "银橘工业"
    case tapeGuyEasterEgg = "彩蛋小人"

    public var id: String { rawValue }

    public var resourceBaseName: String {
        switch self {
        case .industrialDark: return "Icon_IndustrialDark"
        case .industrialSilver: return "Icon_IndustrialSilver"
        case .tapeGuyEasterEgg: return "Icon_TapeGuyEasterEgg"
        }
    }

    public var subtitle: String {
        switch self {
        case .industrialDark: return "默认旗舰"
        case .industrialSilver: return "阳极铝银"
        case .tapeGuyEasterEgg: return "初代橘帽"
        }
    }

    public func loadNSImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: resourceBaseName, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }
}

/// Exportable / Importable custom theme JSON specification.
public struct CustomThemeSpec: Codable, Sendable, Equatable {
    public var name: String
    public var baseSkin: SkinKind
    public var backgroundHex: String
    public var surfaceHex: String
    public var accentHex: String
    public var textHex: String

    public init(name: String, baseSkin: SkinKind = .minimalPure, backgroundHex: String = "#111318", surfaceHex: String = "#1C2029", accentHex: String = "#F59E0B", textHex: String = "#F8FAFC") {
        self.name = name
        self.baseSkin = baseSkin
        self.backgroundHex = backgroundHex
        self.surfaceHex = surfaceHex
        self.accentHex = accentHex
        self.textHex = textHex
    }
}

public struct SkinPalette {
    public let windowBackground: Color
    public let sidebarBackground: Color
    public let cardSurface: Color
    public let dockBackground: Color
    public let accent: Color
    public let secondaryAccent: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let border: Color
    public let useVibrancy: Bool
    public let isLight: Bool

    public static func resolve(
        skin: SkinKind,
        ambientPrimary: Color,
        ambientAccent: Color,
        custom: CustomThemeSpec? = nil
    ) -> SkinPalette {
        if let custom {
            return SkinPalette(
                windowBackground: Color(hex: custom.backgroundHex),
                sidebarBackground: Color(hex: custom.surfaceHex).opacity(0.92),
                cardSurface: Color(hex: custom.surfaceHex),
                dockBackground: Color(hex: custom.surfaceHex).opacity(0.96),
                accent: Color(hex: custom.accentHex),
                secondaryAccent: Color(hex: custom.accentHex).opacity(0.75),
                primaryText: Color(hex: custom.textHex),
                secondaryText: Color(hex: custom.textHex).opacity(0.65),
                border: Color(hex: custom.textHex).opacity(0.12),
                useVibrancy: false,
                isLight: false
            )
        }

        switch skin {
        case .liquidLight:
            return SkinPalette(
                windowBackground: Color(red: 0.965, green: 0.970, blue: 0.985),
                sidebarBackground: Color(red: 0.935, green: 0.945, blue: 0.968).opacity(0.85),
                cardSurface: Color.black.opacity(0.045),
                dockBackground: Color.white.opacity(0.88),
                accent: Color(hex: "#e11d48"),
                secondaryAccent: Color(hex: "#0284c7"),
                primaryText: Color(hex: "#0f172a"),
                secondaryText: Color(hex: "#64748b"),
                border: Color.black.opacity(0.08),
                useVibrancy: true,
                isLight: true
            )
        case .liquidDark:
            return SkinPalette(
                windowBackground: Color(red: 0.082, green: 0.090, blue: 0.114),
                sidebarBackground: Color(red: 0.064, green: 0.070, blue: 0.090),
                cardSurface: Color.white.opacity(0.055),
                dockBackground: Color(red: 0.072, green: 0.078, blue: 0.102).opacity(0.95),
                accent: Color(hex: "#f43f5e"),
                secondaryAccent: Color(hex: "#38bdf8"),
                primaryText: Color(hex: "#f1f5f9"),
                secondaryText: Color(hex: "#94a3b8"),
                border: Color.white.opacity(0.085),
                useVibrancy: false,
                isLight: false
            )
        case .ambientGlow:
            return SkinPalette(
                windowBackground: Color(red: 0.055, green: 0.062, blue: 0.086),
                sidebarBackground: Color.black.opacity(0.32),
                cardSurface: Color.white.opacity(0.07),
                dockBackground: Color.black.opacity(0.55),
                accent: ambientAccent,
                secondaryAccent: ambientPrimary,
                primaryText: Color.white,
                secondaryText: Color.white.opacity(0.66),
                border: Color.white.opacity(0.11),
                useVibrancy: false,
                isLight: false
            )
        case .minimalPure:
            return SkinPalette(
                windowBackground: Color(red: 0.055, green: 0.055, blue: 0.062),
                sidebarBackground: Color(red: 0.042, green: 0.042, blue: 0.048),
                cardSurface: Color.white.opacity(0.055),
                dockBackground: Color(red: 0.050, green: 0.050, blue: 0.058),
                accent: Color(hex: "#f5c542"),
                secondaryAccent: Color.white.opacity(0.82),
                primaryText: Color(hex: "#f8fafc"),
                secondaryText: Color(hex: "#8e8e96"),
                border: Color.white.opacity(0.08),
                useVibrancy: false,
                isLight: false
            )
        case .hifiStudio:
            return SkinPalette(
                windowBackground: Color(red: 0.095, green: 0.105, blue: 0.125),
                sidebarBackground: Color(red: 0.072, green: 0.080, blue: 0.096),
                cardSurface: Color(red: 0.145, green: 0.158, blue: 0.188),
                dockBackground: Color(red: 0.082, green: 0.090, blue: 0.112),
                accent: Color(hex: "#38bdf8"),
                secondaryAccent: Color(hex: "#f59e0b"),
                primaryText: Color(hex: "#f1f5f9"),
                secondaryText: Color(hex: "#94a3b8"),
                border: Color.white.opacity(0.12),
                useVibrancy: false,
                isLight: false
            )
        case .winampClassic:
            return SkinPalette(
                windowBackground: Color(red: 0.12, green: 0.13, blue: 0.17),
                sidebarBackground: Color(red: 0.085, green: 0.095, blue: 0.125),
                cardSurface: Color(red: 0.16, green: 0.18, blue: 0.24),
                dockBackground: Color(red: 0.09, green: 0.10, blue: 0.13),
                accent: Color(hex: "#00ff66"),
                secondaryAccent: Color(hex: "#fbbf24"),
                primaryText: Color(hex: "#d8f8e1"),
                secondaryText: Color(hex: "#8ca89a"),
                border: Color(red: 0.36, green: 0.40, blue: 0.50),
                useVibrancy: false,
                isLight: false
            )
        case .cassetteDeck:
            return SkinPalette(
                windowBackground: Color(red: 0.095, green: 0.105, blue: 0.125),
                sidebarBackground: Color(red: 0.075, green: 0.082, blue: 0.098),
                cardSurface: Color.white.opacity(0.06),
                dockBackground: Color(red: 0.085, green: 0.092, blue: 0.11),
                accent: ambientAccent,
                secondaryAccent: Color(hex: "#f97316"),
                primaryText: Color(hex: "#f8fafc"),
                secondaryText: Color(hex: "#94a3b8"),
                border: Color.white.opacity(0.11),
                useVibrancy: false,
                isLight: false
            )
        }
    }
}

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

/// Native macOS NSVisualEffectView wrapper for Liquid Glass vibrancy.
public struct VisualEffectBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material = .sidebar, blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

/// Ultra-fast dominant palette adapter delegating to ArtworkCache's verified smart extractor.
public enum DominantColorExtractor {
    public static func extract(from image: NSImage) -> (primary: Color, accent: Color) {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return (Color(red: 0.14, green: 0.22, blue: 0.34), Color(red: 0.94, green: 0.62, blue: 0.24))
        }
        let pal = ArtworkCache.extractDominantPalette(from: cg)
        return (
            Color(red: pal.primaryR, green: pal.primaryG, blue: pal.primaryB),
            Color(red: pal.accentR, green: pal.accentG, blue: pal.accentB)
        )
    }
}
