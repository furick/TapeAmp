import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Top-Level Skin Manifest: iPod Shuffle (4th Gen Silver)
// - Plate: "skin_ipod_shuffle_silver_shell" (580 × 553, Screenless Silver Square)
// ============================================================================

public enum IPodShuffleSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .ipodShuffle

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .ipodShuffle,
            title: kind.rawValue,
            subtitle: kind.subtitle,
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: false,
            usesAlbumRack: false,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: CGSize(width: 280, height: 267),
            compactCompanionSize: CGSize(width: 316, height: 446),
            miniWindowSize: CGSize(width: 196, height: 187),
            defaultWindowSize: CGSize(width: 840, height: 640),
            minWindowSize: CGSize(width: 312, height: 300),
            sidebarTitle: "SHUFFLE 曲库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "SHUFFLE SILVER · CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .ipodShuffle) },
            preferredColorScheme: { _ in .light },
            makeDeckView: { store in AnyView(IPodShuffleDeckView(store: store)) },
            makeMiniView: { store in AnyView(IPodShuffleMiniView(store: store)) }
        )
    }
}

/// Exact pixel-calibrated normalized coordinates (`0.0 ... 1.0`) for
/// `skin_ipod_shuffle_silver_shell.png` (`580 × 553`).
public struct IPodShufflePlateLayout: Equatable, Codable, Sendable {
    public static let plateAssetName = "skin_ipod_shuffle_silver_shell"

    public var plateAspectRatio: CGFloat = 580.0 / 553.0 // 1.0488

    // Centered concentric white ring + black center button (cx=0.499, cy=0.504, rx=0.398, ry=0.417)
    public var padRect = CGRect(x: 0.101, y: 0.087, width: 0.796, height: 0.834)

    // Black center button radius / white outer ring radius (0.248 / 0.398)
    public var padInnerRatio: CGFloat = 0.623

    // Top-left physical VoiceOver button nub (toggles companion console / library)
    public var voiceOverRect = CGRect(x: 0.175, y: 0.000, width: 0.125, height: 0.068)

    // Top-right 3-position sliding toggle switch nub (Shuffle / Order / Repeat One)
    public var modeSwitchRect = CGRect(x: 0.700, y: 0.000, width: 0.165, height: 0.068)

    // Microscopic top-right pinhole status LED (verified at x=0.915, y=0.015)
    public var ledPoint = CGPoint(x: 0.915, y: 0.015)

    public init() {}

    public func exportSwiftCode() -> String {
        [
            "// Calibrated IPodShufflePlateLayout (580×553)",
            String(format: "    public var plateAspectRatio: CGFloat = %.4f", plateAspectRatio),
            String(format: "    public var padRect        = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", padRect.origin.x, padRect.origin.y, padRect.size.width, padRect.size.height),
            String(format: "    public var padInnerRatio: CGFloat = %.3f", padInnerRatio),
            String(format: "    public var voiceOverRect  = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", voiceOverRect.origin.x, voiceOverRect.origin.y, voiceOverRect.size.width, voiceOverRect.size.height),
            String(format: "    public var modeSwitchRect = CGRect(x: %.3f, y: %.3f, width: %.3f, height: %.3f)", modeSwitchRect.origin.x, modeSwitchRect.origin.y, modeSwitchRect.size.width, modeSwitchRect.size.height),
            String(format: "    public var ledPoint       = CGPoint(x: %.3f, y: %.3f)", ledPoint.x, ledPoint.y)
        ].joined(separator: "\n")
    }
}
