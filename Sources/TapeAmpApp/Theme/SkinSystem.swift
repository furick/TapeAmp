import SwiftUI
import AppKit
import TapeAmpLibrary

/// All TapeAmp native skins (2 Modern Single-Window + 12 Retro Hardware Skins = 14 Independent Top-Level Skins).
public enum SkinKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case liquidGlass = "液态琉璃"
    case ambientGlow = "封面流光"
    case hifiStudio = "HiFi 双 VU 功放"
    case cassetteDeck = "Walkman 磁带机"
    case ipodClassic = "iPod Classic"
    case ipodNano = "iPod Nano"
    case ipodShuffle = "iPod Shuffle"
    case cdMuji = "MUJI 壁挂 CD"
    case cdDiscman = "Discman 随身 CD"
    case cd100 = "CD100 1982 台机"
    case gbDMG01 = "GB DMG-01 砖头灰"
    case gbPocketGreen = "GB Pocket 绿薄机"
    case gbcAtomicPurple = "GBC 浅紫彩透"
    case winampClassic = "Winamp 复古"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .liquidGlass: return "通透现代毛玻璃 · 支持日/夜深浅切换"
        case .ambientGlow: return "随专辑封面主色动态渐变"
        case .hifiStudio: return "拉丝铝材前级、双模拟 VU 表与同风格曲库"
        case .cassetteDeck: return "高清镂空金属磁带机 · 支持银蓝日间 / 黑金夜间"
        case .ipodClassic: return "阳极铝转盘与 3D 封面流 · 支持阳极银 / 曜石黑"
        case .ipodNano: return "电光湖蓝修长铝壳 · 竖屏封面歌词与旋转转盘"
        case .ipodShuffle: return "无屏阳极银背夹方块 · 同心圆键与实体拨片"
        case .cdMuji: return "极简哑白壁挂拉绳 · 裸露光盘旋转"
        case .cdDiscman: return "1984 便携金属掀盖 · 暗夜冷蓝光驱"
        case .cd100: return "1982 经典香槟银台机 · 翡翠 VFD 屏"
        case .gbcAtomicPurple: return "全彩 15-bit TFT · 浅紫彩透高清底图"
        case .gbPocketGreen: return "黑白 FSTN · 复古草绿薄机高清底图"
        case .gbDMG01: return "菠菜绿 4 阶点阵 · 1989 砖头灰高清底图"
        case .winampClassic: return "经典六模块桌面磁吸 + 荧光绿媒体库"
        }
    }

    public var iconName: String {
        switch self {
        case .liquidGlass: return "sparkles.rectangle.stack"
        case .ambientGlow: return "paintpalette"
        case .hifiStudio: return "dial.high"
        case .cassetteDeck: return "recordingtape"
        case .ipodClassic, .ipodNano, .ipodShuffle: return "ipod"
        case .cdMuji, .cdDiscman, .cd100: return "opticaldisc"
        case .gbcAtomicPurple, .gbPocketGreen, .gbDMG01: return "gamecontroller"
        case .winampClassic: return "waveform.badge.magnifyingglass"
        }
    }

    public var swatchColor: Color {
        switch self {
        case .liquidGlass: return Color(hex: "#f43f5e")
        case .ambientGlow: return Color(hex: "#a855f7")
        case .hifiStudio: return Color(hex: "#38bdf8")
        case .cassetteDeck: return Color(hex: "#f97316")
        case .ipodClassic: return Color(hex: "#94a3b8")
        case .ipodNano: return Color(hex: "#0ea5e9")
        case .ipodShuffle: return Color(hex: "#cbd5e1")
        case .cdMuji: return Color(hex: "#d97706")
        case .cdDiscman: return Color(hex: "#38bdf8")
        case .cd100: return Color(hex: "#16a34a")
        case .gbcAtomicPurple: return Color(hex: "#c4b5fd")
        case .gbPocketGreen: return Color(hex: "#2ec27e")
        case .gbDMG01: return Color(hex: "#9bbc0f")
        case .winampClassic: return Color(hex: "#22c55e")
        }
    }

    public var usesLiveMeters: Bool {
        switch self {
        case .hifiStudio, .winampClassic, .ipodNano, .gbcAtomicPurple, .gbPocketGreen, .gbDMG01:
            return true
        default:
            return false
        }
    }

    public var isIPod: Bool {
        self == .ipodClassic || self == .ipodNano || self == .ipodShuffle
    }

    public var isHandheld: Bool {
        self == .gbcAtomicPurple || self == .gbPocketGreen || self == .gbDMG01
    }

    public var isCDPlayer: Bool {
        self == .cdMuji || self == .cdDiscman || self == .cd100
    }

    public var cdStyle: CDPlayerStyle? {
        switch self {
        case .cdMuji: return .muji
        case .cdDiscman: return .discman
        case .cd100: return .cd100
        default: return nil
        }
    }

    public var isModernDeck: Bool {
        self == .liquidGlass || self == .ambientGlow
    }

    /// True for the 9 skeuomorphic / retro hardware skins.
    public var usesIndependentPlayerWindow: Bool {
        !isModernDeck
    }

    /// True for the 8 hardware skins hosted inside the unified main window with a foldable right Library wing.
    public var isSingleWindowHardware: Bool {
        !isModernDeck && self != .winampClassic
    }

    /// Explicit Day/Night capability: only skins with true Light/Dark visual variants expose appearance switching.
    public var supportsAppearanceMode: Bool {
        switch self {
        case .liquidGlass, .cassetteDeck, .ipodClassic:
            return true
        case .ambientGlow, .hifiStudio, .ipodNano, .ipodShuffle, .cdMuji, .cdDiscman, .cd100, .gbcAtomicPurple, .gbPocketGreen, .gbDMG01, .winampClassic:
            return false
        }
    }

    public var isLightTheme: Bool {
        false
    }

    public var isDarkPreferred: Bool {
        switch self {
        case .cassetteDeck, .ipodClassic, .ipodShuffle, .cdMuji, .cdDiscman, .gbDMG01: return false
        default: return true
        }
    }

    /// Pure borderless bare-hardware chassis dimensions (excluding outer desktop shadow margin).
    public var soloHardwareChassisSize: CGSize {
        switch self {
        case .ipodClassic: return CGSize(width: 316, height: 527)
        case .ipodNano: return CGSize(width: 214, height: 542)
        case .ipodShuffle: return CGSize(width: 280, height: 267)
        case .gbDMG01: return CGSize(width: 318, height: 552)
        case .gbPocketGreen: return CGSize(width: 312, height: 538)
        case .gbcAtomicPurple: return CGSize(width: 312, height: 544)
        case .cdMuji, .cdDiscman, .cd100: return CGSize(width: 432, height: 468)
        case .cassetteDeck: return CGSize(width: 492, height: 516)
        case .hifiStudio: return CGSize(width: 492, height: 472)
        default: return CGSize(width: 460, height: 500)
        }
    }

    /// Compact companion console dimensions (fixed width — Library opens in its own roomy macOS window!).
    /// iPod Shuffle uses a graceful 446pt height so queue/lyrics show 6+ full rows beside the compact aluminum square.
    public var compactPeripheralSize: CGSize {
        if self == .ipodShuffle {
            return CGSize(width: 340, height: 446)
        }
        return CGSize(width: 340, height: soloHardwareChassisSize.height)
    }

    /// Fixed left sub-screen column width inside the expanded Option 2A horizontal dual-column console.
    public func hardwareSubScreenColumnWidth(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        let isNarrow = screenWidth <= 1460
        switch self {
        case .ipodClassic, .ipodNano, .ipodShuffle, .gbDMG01, .gbPocketGreen, .gbcAtomicPurple:
            return isNarrow ? 286 : 300
        case .cdMuji, .cdDiscman, .cd100:
            return isNarrow ? 276 : 292
        case .cassetteDeck, .hifiStudio:
            return isNarrow ? 266 : 282
        default:
            return 292
        }
    }

    /// Expanded Option 2A horizontal dual-column console dimensions (Full-height sub-screen left + wide Library right).
    public func expandedLibraryPeripheralSize(forScreenWidth screenWidth: CGFloat) -> CGSize {
        let isNarrow = screenWidth <= 1460
        let isWide = screenWidth >= 1640
        switch self {
        case .ipodClassic:
            return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 527)
        case .ipodNano:
            return CGSize(width: isNarrow ? 920 : (isWide ? 1000 : 968), height: 542)
        case .ipodShuffle:
            return CGSize(width: isNarrow ? 892 : (isWide ? 968 : 940), height: 504)
        case .gbDMG01:
            return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 552)
        case .gbPocketGreen:
            return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 538)
        case .gbcAtomicPurple:
            return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 544)
        case .cdMuji, .cdDiscman, .cd100:
            return CGSize(width: isNarrow ? 880 : (isWide ? 948 : 918), height: 520)
        case .cassetteDeck, .hifiStudio:
            return CGSize(width: isNarrow ? 848 : (isWide ? 940 : 896), height: 516)
        default:
            return CGSize(width: 900, height: 520)
        }
    }

    /// Default expanded Option 2A peripheral dimensions using the main screen width.
    public var expandedLibraryPeripheralSize: CGSize {
        expandedLibraryPeripheralSize(forScreenWidth: NSScreen.main?.visibleFrame.width ?? 1512)
    }

    /// Transparent outer shadow padding around borderless hardware modules so drop shadows never clip.
    public var hardwareShadowMargin: CGFloat { 16 }

    /// Architectural air gap between pure bare hardware chassis and right companion console (zero floating hinge!).
    public var hardwareCompanionGap: CGFloat { 12 }

    /// Subtle engraved model/console subtitle shown on the expanded top bezel.
    public func hardwareConsoleLabel(walkmanColorway: WalkmanColorway, cdPlayerStyle: CDPlayerStyle = .cd100) -> String {
        switch self {
        case .gbcAtomicPurple:
            return "GAME BOY COLOR · LINK CONSOLE"
        case .gbPocketGreen:
            return "GAME BOY POCKET · LINK CONSOLE"
        case .gbDMG01:
            return "DMG-01 · LINK CONSOLE"
        case .cassetteDeck:
            return "\(walkmanColorway.modelCode) · CONSOLE"
        case .ipodClassic:
            return "CLASSIC · DOCK CONSOLE"
        case .ipodNano:
            return "NANO · DOCK CONSOLE"
        case .ipodShuffle:
            return "SHUFFLE · DOCK CONSOLE"
        case .cdMuji:
            return "MUJI CPD-4 · CONSOLE"
        case .cdDiscman:
            return "DISCMAN D-50 · CONSOLE"
        case .cd100:
            return "CD100 · DECK CONSOLE"
        case .hifiStudio:
            return "REFERENCE DUAL-VU · CONSOLE"
        default:
            return "TAPEAMP · CONSOLE"
        }
    }

    /// Fixed left-side hardware chassis width when the foldable skin-themed Library wing is expanded beside it.
    public var compactHardwareStageWidth: CGFloat {
        soloHardwareChassisSize.width
    }

    public var defaultPlayerWindowSize: NSSize {
        switch self {
        case .liquidGlass, .ambientGlow:
            return NSSize(width: 1180, height: 740)
        case .hifiStudio:
            return NSSize(width: 840, height: 575)
        case .cassetteDeck:
            return NSSize(width: 920, height: 640)
        case .cdMuji, .cdDiscman, .cd100:
            return NSSize(width: 880, height: 630)
        case .gbcAtomicPurple, .gbPocketGreen, .gbDMG01, .ipodClassic, .ipodNano, .ipodShuffle:
            return NSSize(width: 840, height: 640)
        case .winampClassic:
            return NSSize(width: 720, height: 560)
        }
    }

    public var minPlayerWindowSize: NSSize {
        switch self {
        case .liquidGlass, .ambientGlow:
            return NSSize(width: 940, height: 600)
        case .hifiStudio:
            return NSSize(width: 640, height: 500)
        case .cassetteDeck:
            return NSSize(width: 520, height: 580)
        case .cdMuji, .cdDiscman, .cd100:
            return NSSize(width: 470, height: 540)
        case .gbcAtomicPurple, .gbPocketGreen, .gbDMG01, .ipodClassic, .ipodNano:
            return NSSize(width: 400, height: 540)
        case .ipodShuffle:
            return NSSize(width: 312, height: 300)
        case .winampClassic:
            return NSSize(width: 412, height: 220)
        }
    }

    /// Supports backward-compatible restoration from v1/v2/v2.3 persisted raw strings,
    /// migrating legacy `"经典 CD 唱机"` cleanly using the persisted `cdPlayerStyle`.
    public static func fromPersisted(_ raw: String, legacyCDStyle: CDPlayerStyle? = nil) -> SkinKind {
        if let exact = SkinKind(rawValue: raw) { return exact }
        switch raw {
        case "液态琉璃", "液态琉璃 · 浅", "液态琉璃 · 深", "极简曜石": return .liquidGlass
        case "复古发烧功放", "HiFi 双 VU": return .hifiStudio
        case "Winamp 经典": return .winampClassic
        case "磁带随身听": return .cassetteDeck
        case "经典 CD 唱机":
            let resolvedStyle: CDPlayerStyle = legacyCDStyle
                ?? UserDefaults.standard.string(forKey: "com.tapeamp.cdPlayerStyle").flatMap(CDPlayerStyle.init(rawValue:))
                ?? .cd100
            switch resolvedStyle {
            case .muji: return .cdMuji
            case .discman: return .cdDiscman
            case .cd100: return .cd100
            }
        default: return .liquidGlass
        }
    }
}

/// 2 Pixel-Locked Anodized Aluminum Finishes for iPod Classic (Day Silver / Night Obsidian).
public enum IPodClassicFinish: String, CaseIterable, Identifiable, Codable, Sendable {
    case silverDay = "阳极银日间"
    case obsidianNight = "曜石黑夜间"

    public var id: String { rawValue }

    public var isDay: Bool {
        self == .silverDay
    }

    public var badgeLabel: String {
        switch self {
        case .silverDay: return "阳极银"
        case .obsidianNight: return "曜石黑"
        }
    }

    public var modelCode: String {
        switch self {
        case .silverDay: return "CLASSIC SILVER"
        case .obsidianNight: return "CLASSIC OBSIDIAN"
        }
    }

    public var plateAssetName: String {
        switch self {
        case .silverDay: return "skin_ipod_classic_silver_shell"
        case .obsidianNight: return "skin_ipod_classic_black_shell"
        }
    }
}

/// 3 Classic Industrial-Design CD Player Models (each powered by its own orthographic studio PNG plate).
public enum CDPlayerStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case muji = "MUJI 壁挂拉绳"
    case discman = "Discman 便携掀盖"
    case cd100 = "CD100 1982 台机"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .muji: return "☀ MUJI 拉绳"
        case .discman: return "☾ Discman 掀盖"
        case .cd100: return "☀ CD100 台机"
        }
    }

    public var plateAssetName: String {
        switch self {
        case .muji: return "skin_cd_muji_shell"
        case .discman: return "skin_cd_discman_shell"
        case .cd100: return "skin_cd_100_shell"
        }
    }

    public var isDarkDesk: Bool {
        self == .discman
    }
}

/// Clean macOS native appearance mode for the independent Library Manager Window (unaffected by player skins!).
public enum LibraryAppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Clean macOS native palette helper for Liquid Glass Light / Dark modes.
public enum LibraryPalette {
    public static func resolve(for colorScheme: ColorScheme) -> SkinPalette {
        SkinPalette.resolve(
            skin: .liquidGlass,
            colorScheme: colorScheme,
            ambientPrimary: colorScheme == .light ? Color(hex: "#e11d48") : Color(hex: "#f43f5e"),
            ambientAccent: colorScheme == .light ? Color(hex: "#0284c7") : Color(hex: "#38bdf8")
        )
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

/// 3 live sub-screen tabs controlled by the bottom 3 embossed hardware keys (`[队列] [歌词] [热评]`).
public enum HardwareSubTab: Int, CaseIterable, Identifiable, Codable, Sendable {
    case queue = 0
    case lyrics = 1
    case comments = 2

    public var id: Int { rawValue }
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

/// Selectable macOS Dock / App Icons (frameless Day/Night vintage cassette + original Tape Guy Easter egg).
public enum AppIconStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoCassette = "经典卡带"
    case cassetteDayWhite = "透明白磁带"
    case cassetteNightBlack = "磨砂黑磁带"
    case tapeGuyEasterEgg = "彩蛋小人"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .autoCassette: return "自动日/夜"
        case .cassetteDayWhite: return "固定日间"
        case .cassetteNightBlack: return "固定夜间"
        case .tapeGuyEasterEgg: return "初代橘帽"
        }
    }

    public var supportsHubAnimation: Bool {
        self != .tapeGuyEasterEgg
    }

    public func resourceBaseName(for osColorScheme: ColorScheme) -> String {
        switch self {
        case .autoCassette:
            return osColorScheme == .dark ? "Icon_CassetteNight" : "Icon_CassetteDay"
        case .cassetteDayWhite:
            return "Icon_CassetteDay"
        case .cassetteNightBlack:
            return "Icon_CassetteNight"
        case .tapeGuyEasterEgg:
            return "Icon_TapeGuyEasterEgg"
        }
    }

    public func loadNSImage(for osColorScheme: ColorScheme) -> NSImage? {
        let baseName = resourceBaseName(for: osColorScheme)
        if let url = Bundle.main.url(forResource: baseName, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }

    /// Migrates legacy industrial defaults cleanly to `.autoCassette` while preserving `.tapeGuyEasterEgg`.
    public static func fromPersisted(_ rawValue: String) -> AppIconStyle {
        if let exact = AppIconStyle(rawValue: rawValue) {
            return exact
        }
        switch rawValue {
        case "彩蛋小人": return .tapeGuyEasterEgg
        default: return .autoCassette
        }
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

    public init(name: String, baseSkin: SkinKind = .liquidGlass, backgroundHex: String = "#111318", surfaceHex: String = "#1C2029", accentHex: String = "#F59E0B", textHex: String = "#F8FAFC") {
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
    public let material: HardwareMaterialProfile
    public let isLCDMonochrome: Bool
    public let invertedHighlightBg: Color
    public let invertedHighlightText: Color

    public init(
        windowBackground: Color,
        sidebarBackground: Color,
        cardSurface: Color,
        dockBackground: Color,
        accent: Color,
        secondaryAccent: Color,
        primaryText: Color,
        secondaryText: Color,
        border: Color,
        useVibrancy: Bool,
        isLight: Bool,
        material: HardwareMaterialProfile = .modernNone,
        isLCDMonochrome: Bool = false,
        invertedHighlightBg: Color = Color(hex: "#0F380F"),
        invertedHighlightText: Color = Color(hex: "#9BBC0F")
    ) {
        self.windowBackground = windowBackground
        self.sidebarBackground = sidebarBackground
        self.cardSurface = cardSurface
        self.dockBackground = dockBackground
        self.accent = accent
        self.secondaryAccent = secondaryAccent
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.border = border
        self.useVibrancy = useVibrancy
        self.isLight = isLight
        self.material = material
        self.isLCDMonochrome = isLCDMonochrome
        self.invertedHighlightBg = invertedHighlightBg
        self.invertedHighlightText = invertedHighlightText
    }

    public static func resolve(
        skin: SkinKind,
        colorScheme: ColorScheme = .dark,
        walkmanColorway: WalkmanColorway = .dayBlueSilver,
        cdPlayerStyle: CDPlayerStyle = .cd100,
        ipodClassicFinish: IPodClassicFinish = .silverDay,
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
        case .liquidGlass:
            if colorScheme == .light {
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
            } else {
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
            }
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
        case .hifiStudio:
            let mat = HardwareMaterialProfile.resolve(skin: .hifiStudio)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color.white.opacity(0.065),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#38bdf8"),
                secondaryAccent: Color(hex: "#f59e0b"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color.white.opacity(0.12),
                useVibrancy: false,
                isLight: false,
                material: mat
            )
        case .winampClassic:
            return SkinPalette(
                windowBackground: Color(red: 0.085, green: 0.095, blue: 0.125),
                sidebarBackground: Color(red: 0.058, green: 0.066, blue: 0.090),
                cardSurface: Color(red: 0.135, green: 0.150, blue: 0.200),
                dockBackground: Color(red: 0.075, green: 0.084, blue: 0.110),
                accent: Color(hex: "#00ff66"),
                secondaryAccent: Color(hex: "#fbbf24"),
                primaryText: Color(hex: "#d8f8e1"),
                secondaryText: Color(hex: "#8ca89a"),
                border: Color(red: 0.36, green: 0.40, blue: 0.50),
                useVibrancy: false,
                isLight: false
            )
        case .cassetteDeck:
            let mat = HardwareMaterialProfile.resolve(skin: .cassetteDeck, walkmanColorway: walkmanColorway)
            if walkmanColorway.isDay {
                let dayAccent = walkmanColorway == .dayBlueSilver ? Color(hex: "#2563eb") : Color(hex: "#ea580c")
                return SkinPalette(
                    windowBackground: mat.screenBg,
                    sidebarBackground: mat.screenSidebarBg,
                    cardSurface: Color.black.opacity(0.05),
                    dockBackground: mat.shellSecondary,
                    accent: dayAccent,
                    secondaryAccent: Color(hex: "#f97316"),
                    primaryText: mat.screenPrimaryText,
                    secondaryText: mat.screenSecondaryText,
                    border: Color.black.opacity(0.09),
                    useVibrancy: false,
                    isLight: true,
                    material: mat
                )
            } else {
                let nightAccent = walkmanColorway == .nightBlackGold ? Color(hex: "#f59e0b") : Color(hex: "#38bdf8")
                return SkinPalette(
                    windowBackground: mat.screenBg,
                    sidebarBackground: mat.screenSidebarBg,
                    cardSurface: Color.white.opacity(0.065),
                    dockBackground: mat.shellSecondary,
                    accent: nightAccent,
                    secondaryAccent: Color(hex: "#f97316"),
                    primaryText: mat.screenPrimaryText,
                    secondaryText: mat.screenSecondaryText,
                    border: Color.white.opacity(0.11),
                    useVibrancy: false,
                    isLight: false,
                    material: mat
                )
            }
        case .gbcAtomicPurple:
            let mat = HardwareMaterialProfile.resolve(skin: .gbcAtomicPurple)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color.white.opacity(0.072),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#c4b5fd"),
                secondaryAccent: Color(hex: "#38bdf8"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color(hex: "#c4b5fd").opacity(0.18),
                useVibrancy: false,
                isLight: false,
                material: mat
            )
        case .gbPocketGreen:
            // High-Contrast 1996 Silver-Olive FSTN LCD inside Forest-Green Shell
            let mat = HardwareMaterialProfile.resolve(skin: .gbPocketGreen)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color(hex: "#162418").opacity(0.08),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#162418"),
                secondaryAccent: Color(hex: "#15803D"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color(hex: "#162418").opacity(0.20),
                useVibrancy: false,
                isLight: true,
                material: mat,
                isLCDMonochrome: true,
                invertedHighlightBg: mat.screenActiveBg,
                invertedHighlightText: mat.screenActiveText
            )
        case .gbDMG01:
            // Authentic 1989 Olive-Green Dot-Matrix LCD (#9BBC0F bg / #0F380F razor-sharp ink) inside Warm-Gray ABS
            let mat = HardwareMaterialProfile.resolve(skin: .gbDMG01)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color(hex: "#0F380F").opacity(0.09),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#0F380F"),
                secondaryAccent: Color(hex: "#C92263"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color(hex: "#0F380F").opacity(0.22),
                useVibrancy: false,
                isLight: true,
                material: mat,
                isLCDMonochrome: true,
                invertedHighlightBg: mat.screenActiveBg,
                invertedHighlightText: mat.screenActiveText
            )
        case .cdMuji:
            let mat = HardwareMaterialProfile.resolve(skin: .cdMuji)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color.black.opacity(0.045),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#d97706"),
                secondaryAccent: Color(hex: "#64748b"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color.black.opacity(0.085),
                useVibrancy: false,
                isLight: true,
                material: mat
            )
        case .cd100:
            let mat = HardwareMaterialProfile.resolve(skin: .cd100)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color(hex: "#4ADE80").opacity(0.08),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#4ADE80"),
                secondaryAccent: Color(hex: "#16A34A"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color(hex: "#4ADE80").opacity(0.18),
                useVibrancy: false,
                isLight: false,
                material: mat
            )
        case .ipodClassic:
            let mat = HardwareMaterialProfile.resolve(skin: .ipodClassic, ipodClassicFinish: ipodClassicFinish)
            if ipodClassicFinish.isDay {
                return SkinPalette(
                    windowBackground: mat.screenBg,
                    sidebarBackground: mat.screenSidebarBg,
                    cardSurface: Color.black.opacity(0.045),
                    dockBackground: mat.shellSecondary,
                    accent: Color(hex: "#1d72e8"),
                    secondaryAccent: Color(hex: "#0284c7"),
                    primaryText: mat.screenPrimaryText,
                    secondaryText: mat.screenSecondaryText,
                    border: Color.black.opacity(0.095),
                    useVibrancy: false,
                    isLight: true,
                    material: mat
                )
            } else {
                return SkinPalette(
                    windowBackground: mat.screenBg,
                    sidebarBackground: mat.screenSidebarBg,
                    cardSurface: Color.white.opacity(0.065),
                    dockBackground: mat.shellSecondary,
                    accent: Color(hex: "#38bdf8"),
                    secondaryAccent: Color(hex: "#60a5fa"),
                    primaryText: mat.screenPrimaryText,
                    secondaryText: mat.screenSecondaryText,
                    border: Color.white.opacity(0.11),
                    useVibrancy: false,
                    isLight: false,
                    material: mat
                )
            }
        case .ipodNano:
            let mat = HardwareMaterialProfile.resolve(skin: .ipodNano)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color.white.opacity(0.07),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#38bdf8"),
                secondaryAccent: Color(hex: "#0ea5e9"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color(hex: "#38bdf8").opacity(0.18),
                useVibrancy: false,
                isLight: false,
                material: mat
            )
        case .ipodShuffle:
            let mat = HardwareMaterialProfile.resolve(skin: .ipodShuffle)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color.black.opacity(0.045),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#111827"),
                secondaryAccent: Color(hex: "#16a34a"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color.black.opacity(0.09),
                useVibrancy: false,
                isLight: true,
                material: mat
            )
        case .cdDiscman:
            let mat = HardwareMaterialProfile.resolve(skin: .cdDiscman)
            return SkinPalette(
                windowBackground: mat.screenBg,
                sidebarBackground: mat.screenSidebarBg,
                cardSurface: Color.black.opacity(0.045),
                dockBackground: mat.shellSecondary,
                accent: Color(hex: "#0284c7"),
                secondaryAccent: Color(hex: "#475569"),
                primaryText: mat.screenPrimaryText,
                secondaryText: mat.screenSecondaryText,
                border: Color.black.opacity(0.10),
                useVibrancy: false,
                isLight: true,
                material: mat
            )
        }
    }

    /// High-legibility palette for the independent resizable Hardware Library window (`⌘L`).
    /// Keeps monochrome chartreuse/FSTN LCD styling strictly on the handheld screen & compact queue,
    /// giving large-library management a restrained, fatigue-free shell-inspired surface.
    public static func libraryWindowPalette(
        skin: SkinKind,
        colorScheme: ColorScheme = .dark,
        walkmanColorway: WalkmanColorway = .dayBlueSilver,
        cdPlayerStyle: CDPlayerStyle = .cd100,
        ipodClassicFinish: IPodClassicFinish = .silverDay,
        ambientPrimary: Color,
        ambientAccent: Color,
        custom: CustomThemeSpec? = nil
    ) -> SkinPalette {
        if custom == nil {
            switch skin {
            case .gbDMG01:
                let mat = HardwareMaterialProfile.resolve(skin: .gbDMG01)
                return SkinPalette(
                    windowBackground: Color(hex: "#F1EFE7"),
                    sidebarBackground: Color(hex: "#E6E3D8"),
                    cardSurface: Color.black.opacity(0.055),
                    dockBackground: Color(hex: "#E2DFD3"),
                    accent: Color(hex: "#2C5E22"),
                    secondaryAccent: Color(hex: "#C92263"),
                    primaryText: Color(hex: "#142214"),
                    secondaryText: Color(hex: "#4F5D4F"),
                    border: Color.black.opacity(0.10),
                    useVibrancy: false,
                    isLight: true,
                    material: mat,
                    isLCDMonochrome: false
                )
            case .gbPocketGreen:
                let mat = HardwareMaterialProfile.resolve(skin: .gbPocketGreen)
                return SkinPalette(
                    windowBackground: Color(hex: "#EEF1ED"),
                    sidebarBackground: Color(hex: "#E2E7E0"),
                    cardSurface: Color.black.opacity(0.05),
                    dockBackground: Color(hex: "#DCE2DA"),
                    accent: Color(hex: "#1B5E32"),
                    secondaryAccent: Color(hex: "#162418"),
                    primaryText: Color(hex: "#142218"),
                    secondaryText: Color(hex: "#4C5D50"),
                    border: Color.black.opacity(0.10),
                    useVibrancy: false,
                    isLight: true,
                    material: mat,
                    isLCDMonochrome: false
                )
            default:
                break
            }
        }
        return resolve(
            skin: skin,
            colorScheme: colorScheme,
            walkmanColorway: walkmanColorway,
            cdPlayerStyle: cdPlayerStyle,
            ipodClassicFinish: ipodClassicFinish,
            ambientPrimary: ambientPrimary,
            ambientAccent: ambientAccent,
            custom: custom
        )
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
