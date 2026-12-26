import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// Walkman HD Plate Skin Manifest & Pixel-Calibrated Normalized Layout
// - Day Plate  : "skin_walkman_day_shell"   (720 × 876, 1979 TPS-L2 Cobalt Blue + Satin Silver)
// - Night Plate: "skin_walkman_night_shell" (720 × 876, Matte Obsidian + Satin Champagne Gold)
// - Both plates are 100% pixel-locked with identical cutout & hotspot geometry.
// ============================================================================

public enum WalkmanSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .cassetteDeck

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .cassetteDeck,
            title: kind.rawValue,
            subtitle: "高清拉丝金属磁带卡座 · 支持日/夜双配色",
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .hardwareCompanion,
            supportsAppearanceMode: true,
            usesLiveMeters: false,
            usesAlbumRack: true,
            supportsPhysicalMediaSwap: true,
            soloChassisSize: CGSize(width: 428, height: 521),
            compactCompanionSize: CGSize(width: 316, height: 521),
            miniWindowSize: CGSize(width: 344, height: 192),
            defaultWindowSize: CGSize(width: 920, height: 640),
            minWindowSize: CGSize(width: 520, height: 580),
            sidebarTitle: "WALKMAN 磁带库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { store in
                store.walkmanColorway.isDay ? "WALKMAN DAY · CONSOLE" : "WALKMAN NIGHT · CONSOLE"
            },
            materialProfile: { store in
                HardwareMaterialProfile.resolve(skin: .cassetteDeck, walkmanColorway: store.walkmanColorway)
            },
            preferredColorScheme: { store in
                store.customTheme != nil ? .dark : (store.walkmanColorway.isDay ? .light : .dark)
            },
            makeDeckView: { store in
                AnyView(WalkmanHDPlateDeckView(store: store))
            },
            makeMiniView: { store in
                AnyView(WalkmanHDMiniPlayerView(store: store))
            }
        )
    }
}

/// Exact pixel-calibrated normalized coordinates (`0.0 ... 1.0`) shared 1:1 by both
/// `skin_walkman_day_shell.png` and `skin_walkman_night_shell.png` (`720 × 876`, 1979 TPS-L2 homage).
public struct WalkmanHDPlateLayout: Equatable, Codable, Sendable {
    public static let dayPlateAssetName: String = "skin_walkman_day_shell"
    public static let nightPlateAssetName: String = "skin_walkman_night_shell"

    public var plateAspectRatio: CGFloat = 720.0 / 876.0 // 0.8219

    // Recessed Cassette Cutout Window inside the hinged blue/obsidian door
    // (exact alpha cutout + 0.002 bleed behind dark bezel prevents any sub-pixel light leak).
    public var cassetteWindowRect = CGRect(x: 0.1945, y: 0.3160, width: 0.5505, height: 0.2722)

    // Upper Operation LED Dot beside TAPEAMP silkscreen
    public var ledPoint = CGPoint(x: 0.316, y: 0.143)

    // 5 Asymmetric Mechanical Piano Keys (downward-extended grooved TPS-L2 Play/Pause key)
    public var previous = CGRect(x: 0.115, y: 0.742, width: 0.138, height: 0.106)
    public var playPause = CGRect(x: 0.257, y: 0.742, width: 0.138, height: 0.134)
    public var stop = CGRect(x: 0.399, y: 0.742, width: 0.139, height: 0.106)
    public var next = CGRect(x: 0.542, y: 0.742, width: 0.139, height: 0.106)
    public var eject = CGRect(x: 0.685, y: 0.742, width: 0.139, height: 0.106)

    // Top-Right Iconic Protruding Orange Hot-Key (EQ) + Bottom-Right Circular Mode Button
    public var eqButton = CGRect(x: 0.686, y: 0.003, width: 0.138, height: 0.037)
    public var modeButton = CGRect(x: 0.728, y: 0.913, width: 0.063, height: 0.053)

    // Right-Side Knurled Rotating Metallic Volume Thumbwheel (+ / -)
    public var volumeUp = CGRect(x: 0.931, y: 0.244, width: 0.069, height: 0.148)
    public var volumeDown = CGRect(x: 0.931, y: 0.399, width: 0.069, height: 0.148)
    /// Exact protruding cylindrical knurled drum for live 0-Hz rotational ridge feedback.
    public var volumeWheelRect = CGRect(x: 0.949, y: 0.336, width: 0.046, height: 0.130)

    // Slim Lower Recessed Linear Scrubber & Micro OLED Readout Slot
    public var scrubberBayRect = CGRect(x: 0.252, y: 0.916, width: 0.436, height: 0.046)

    public init() {}

    /// Full right-edge volume rocker union for scroll-wheel volume adjustment.
    public var volumeRockerFull: CGRect {
        volumeUp.union(volumeDown)
    }

    /// Visible inner cutout rect for top glass reflection & recessed shadow (zero bleed onto metal bezel).
    public var glassWindowRect: CGRect {
        cassetteWindowRect.insetBy(dx: 0.002, dy: 0.002)
    }

    public func exportSwiftCode() -> String {
        func fmtRect(_ name: String, _ r: CGRect) -> String {
            String(
                format: "    public var %-18@ = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)",
                (name as NSString),
                r.origin.x,
                r.origin.y,
                r.size.width,
                r.size.height
            )
        }
        return [
            "// Calibrated WalkmanHDPlateLayout (skin_walkman_day_shell / skin_walkman_night_shell, 720×876)",
            String(format: "    public var plateAspectRatio: CGFloat = %.4f", plateAspectRatio),
            fmtRect("cassetteWindowRect", cassetteWindowRect),
            String(format: "    public var ledPoint           = CGPoint(x: %.3f, y: %.3f)", ledPoint.x, ledPoint.y),
            fmtRect("previous", previous),
            fmtRect("playPause", playPause),
            fmtRect("stop", stop),
            fmtRect("next", next),
            fmtRect("eject", eject),
            fmtRect("eqButton", eqButton),
            fmtRect("modeButton", modeButton),
            fmtRect("volumeUp", volumeUp),
            fmtRect("volumeDown", volumeDown),
            fmtRect("volumeWheelRect", volumeWheelRect),
            fmtRect("scrubberBayRect", scrubberBayRect)
        ].joined(separator: "\n")
    }
}

/// Restrained monospaced MM:SS / H:MM:SS time formatter local to the Walkman skin module.
func walkmanFormatClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}
