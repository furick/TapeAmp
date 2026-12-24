import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Top-Level Skin Manifest: iPod Classic
// - Day Plate  : "skin_ipod_classic_silver_shell" (584 × 974, Anodized Silver)
// - Night Plate: "skin_ipod_classic_black_shell"  (584 × 974, Obsidian Black)
// - Both plates are 100% pixel-locked with identical screen & Click Wheel rects.
// ============================================================================

public enum IPodClassicSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .ipodClassic

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .ipodClassic,
            title: kind.rawValue,
            subtitle: kind.subtitle,
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .hardwareCompanion,
            supportsAppearanceMode: true,
            usesLiveMeters: false,
            usesAlbumRack: true,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: CGSize(width: 316, height: 527),
            compactCompanionSize: CGSize(width: 316, height: 527),
            miniWindowSize: CGSize(width: 226, height: 377),
            defaultWindowSize: CGSize(width: 840, height: 640),
            minWindowSize: CGSize(width: 400, height: 540),
            sidebarTitle: "CLASSIC 曲库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { store in
                "\(store.ipodClassicFinish.modelCode) · CONSOLE"
            },
            materialProfile: { store in
                HardwareMaterialProfile.resolve(skin: .ipodClassic, ipodClassicFinish: store.ipodClassicFinish)
            },
            preferredColorScheme: { store in
                store.customTheme != nil ? .dark : (store.ipodClassicFinish.isDay ? .light : .dark)
            },
            makeDeckView: { store in AnyView(IPodClassicDeckView(store: store)) },
            makeMiniView: { store in AnyView(IPodClassicMiniView(store: store)) }
        )
    }
}

/// Exact pixel-calibrated normalized coordinates (`0.0 ... 1.0`) shared 1:1 by both
/// `skin_ipod_classic_silver_shell.png` and `skin_ipod_classic_black_shell.png` (`584 × 974`).
public struct IPodClassicPlateLayout: Equatable, Codable, Sendable {
    public static let silverPlateAssetName = "skin_ipod_classic_silver_shell"
    public static let blackPlateAssetName = "skin_ipod_classic_black_shell"

    public var plateAspectRatio: CGFloat = 584.0 / 974.0 // 0.5996

    // Active 4:3 inner LCD screen viewport (cleanly inside chamfered dark bezel)
    public var screenRect = CGRect(x: 0.098, y: 0.059, width: 0.804, height: 0.369)

    // Click Wheel outer circle bounding box (cx=0.499, cy=0.709, rx=0.307, ry=0.184)
    public var wheelRect = CGRect(x: 0.192, y: 0.525, width: 0.614, height: 0.368)

    // Center select button diameter / wheel outer diameter (0.113 / 0.307)
    public var wheelInnerRatio: CGFloat = 0.368

    public init() {}

    public func exportSwiftCode() -> String {
        [
            "// Calibrated IPodClassicPlateLayout (584×974)",
            String(format: "    public var plateAspectRatio: CGFloat = %.4f", plateAspectRatio),
            String(format: "    public var screenRect = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", screenRect.origin.x, screenRect.origin.y, screenRect.size.width, screenRect.size.height),
            String(format: "    public var wheelRect  = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", wheelRect.origin.x, wheelRect.origin.y, wheelRect.size.width, wheelRect.size.height),
            String(format: "    public var wheelInnerRatio: CGFloat = %.3f", wheelInnerRatio)
        ].joined(separator: "\n")
    }
}
