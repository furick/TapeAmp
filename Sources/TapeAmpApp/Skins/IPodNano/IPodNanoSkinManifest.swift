import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Top-Level Skin Manifest: iPod Nano (4/5 Gen Lake Blue)
// - Plate: "skin_ipod_nano_blue_shell" (364 × 922, Electric Lake Blue Aluminum)
// ============================================================================

public enum IPodNanoSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .ipodNano

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .ipodNano,
            title: kind.rawValue,
            subtitle: kind.subtitle,
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: true,
            usesAlbumRack: false,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: CGSize(width: 214, height: 542),
            compactCompanionSize: CGSize(width: 316, height: 542),
            miniWindowSize: CGSize(width: 178, height: 451),
            defaultWindowSize: CGSize(width: 840, height: 640),
            minWindowSize: CGSize(width: 400, height: 540),
            sidebarTitle: "NANO 曲库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "NANO LAKE BLUE · CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .ipodNano) },
            preferredColorScheme: { _ in .dark },
            makeDeckView: { store in AnyView(IPodNanoDeckView(store: store)) },
            makeMiniView: { store in AnyView(IPodNanoMiniView(store: store)) }
        )
    }
}

/// Exact pixel-calibrated normalized coordinates (`0.0 ... 1.0`) for
/// `skin_ipod_nano_blue_shell.png` (`364 × 922`).
public struct IPodNanoPlateLayout: Equatable, Codable, Sendable {
    public static let plateAssetName = "skin_ipod_nano_blue_shell"

    public var plateAspectRatio: CGFloat = 364.0 / 922.0 // 0.3948

    // Active tall portrait LCD screen inside dark glass border
    public var screenRect = CGRect(x: 0.121, y: 0.051, width: 0.758, height: 0.462)

    // Compact Click Wheel outer circle (cx=0.497, cy=0.757, rx=0.361, ry=0.143)
    public var wheelRect = CGRect(x: 0.136, y: 0.614, width: 0.722, height: 0.286)

    // Center blue select button diameter / wheel outer diameter (0.168 / 0.361)
    public var wheelInnerRatio: CGFloat = 0.465

    public init() {}

    public func exportSwiftCode() -> String {
        [
            "// Calibrated IPodNanoPlateLayout (364×922)",
            String(format: "    public var plateAspectRatio: CGFloat = %.4f", plateAspectRatio),
            String(format: "    public var screenRect = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", screenRect.origin.x, screenRect.origin.y, screenRect.size.width, screenRect.size.height),
            String(format: "    public var wheelRect  = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", wheelRect.origin.x, wheelRect.origin.y, wheelRect.size.width, wheelRect.size.height),
            String(format: "    public var wheelInnerRatio: CGFloat = %.3f", wheelInnerRatio)
        ].joined(separator: "\n")
    }
}
