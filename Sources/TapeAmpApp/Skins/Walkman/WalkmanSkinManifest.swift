import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// Walkman HD Plate Skin Manifest & Pixel-Calibrated Normalized Layout
// - Day Plate  : "skin_walkman_day_shell"   (669 × 702, Brushed Silver + Cobalt Blue)
// - Night Plate: "skin_walkman_night_shell" (669 × 702, Matte Obsidian + Champagne Gold)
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
            soloChassisSize: CGSize(width: 492, height: 516),
            compactCompanionSize: CGSize(width: 316, height: 516),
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
/// `skin_walkman_day_shell.png` and `skin_walkman_night_shell.png` (`669 × 702`).
public struct WalkmanHDPlateLayout: Equatable, Codable, Sendable {
    public static let dayPlateAssetName: String = "skin_walkman_day_shell"
    public static let nightPlateAssetName: String = "skin_walkman_night_shell"

    public var plateAspectRatio: CGFloat = 669.0 / 702.0 // 0.9530

    // Recessed Cassette Cutout Window (exact alpha hole is 0.1271, 0.2137, 0.7220, 0.4330;
    // 0.002 bleed behind bevel prevents any sub-pixel light leak).
    public var cassetteWindowRect = CGRect(x: 0.125, y: 0.212, width: 0.726, height: 0.436)

    // Upper-Left Power / Operation LED
    public var ledPoint = CGPoint(x: 0.118, y: 0.120)

    // 5 Physical Metallic Transport Buttons
    public var previous = CGRect(x: 0.120, y: 0.746, width: 0.143, height: 0.056)
    public var playPause = CGRect(x: 0.265, y: 0.746, width: 0.147, height: 0.056)
    public var stop = CGRect(x: 0.414, y: 0.746, width: 0.148, height: 0.056)
    public var next = CGRect(x: 0.564, y: 0.746, width: 0.147, height: 0.056)
    public var eject = CGRect(x: 0.714, y: 0.746, width: 0.143, height: 0.056)

    // 2 Lower Circular Metallic Utility Buttons
    public var eqButton = CGRect(x: 0.104, y: 0.864, width: 0.062, height: 0.060)
    public var modeButton = CGRect(x: 0.812, y: 0.864, width: 0.062, height: 0.060)

    // Right-Side Metallic Volume Rocker (+ / -)
    public var volumeUp = CGRect(x: 0.955, y: 0.236, width: 0.045, height: 0.128)
    public var volumeDown = CGRect(x: 0.955, y: 0.370, width: 0.045, height: 0.128)

    // Lower Brushed-Metal Recessed Scrubber & Micro Readout Bay
    public var scrubberBayRect = CGRect(x: 0.196, y: 0.866, width: 0.588, height: 0.056)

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
            "// Calibrated WalkmanHDPlateLayout (skin_walkman_day_shell / skin_walkman_night_shell, 669×702)",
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
