import SwiftUI
import AppKit

// ============================================================================
// TapeAmp Skin Manifest: 1982 Philips CD100 Hi-Fi Console (`.cd100`)
// Standalone declarative manifest conforming to `TapeAmpSkinManifest`.
// ============================================================================

public enum CD100SkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .cd100

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .cd100,
            title: kind.rawValue,
            subtitle: kind.subtitle,
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: false,
            usesAlbumRack: true,
            supportsPhysicalMediaSwap: true,
            soloChassisSize: CGSize(width: 432, height: 468),
            compactCompanionSize: CGSize(width: 316, height: 468),
            miniWindowSize: CGSize(width: 468, height: 84),
            defaultWindowSize: CGSize(width: 880, height: 630),
            minWindowSize: CGSize(width: 470, height: 540),
            sidebarTitle: "CD100 唱片库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "CD100 · DECK CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .cd100) },
            preferredColorScheme: { store in store.customTheme != nil ? .dark : .light },
            makeDeckView: { store in AnyView(CD100DeckView(store: store)) },
            makeMiniView: { store in AnyView(CD100MiniView(store: store)) }
        )
    }
}
