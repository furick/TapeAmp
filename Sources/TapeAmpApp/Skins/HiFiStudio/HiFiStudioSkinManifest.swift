import SwiftUI
import AppKit

// ============================================================================
// Modular Skin Manifest: HiFi Studio Dual-VU Pre-Amp (`.hifiStudio`)
// Declarative geometry, material profile, console label, and deck/mini view
// factories conforming to `TapeAmpSkinManifest`.
// ============================================================================

public enum HiFiStudioSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .hifiStudio

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        let skin = kind
        return SkinDescriptor(
            id: .hifiStudio,
            title: skin.rawValue,
            subtitle: skin.subtitle,
            iconName: skin.iconName,
            swatchColor: skin.swatchColor,
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: true,
            usesAlbumRack: false,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: CGSize(width: 492, height: 472),
            compactCompanionSize: CGSize(width: 316, height: 472),
            miniWindowSize: CGSize(width: 468, height: 82),
            defaultWindowSize: CGSize(width: 840, height: 575),
            minWindowSize: CGSize(width: 640, height: 500),
            sidebarTitle: "HI-FI 曲库",
            expandedCompanionSize: { screenWidth in
                let isNarrow = screenWidth <= 1460
                let isWide = screenWidth >= 1640
                return CGSize(width: isNarrow ? 848 : (isWide ? 940 : 896), height: 516)
            },
            subScreenColumnWidth: { screenWidth in
                screenWidth <= 1460 ? 266 : 282
            },
            consoleLabel: { _ in "REFERENCE DUAL-VU · CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .hifiStudio) },
            preferredColorScheme: { _ in .dark },
            makeDeckView: { AnyView(HiFiStudioDeckView(store: $0)) },
            makeMiniView: { AnyView(HiFiMiniDeckView(store: $0)) }
        )
    }
}
