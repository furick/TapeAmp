import SwiftUI
import AppKit

// ============================================================================
// TapeAmp Skin Manifest: MUJI CPD-4 Wall-Mounted Pull-Cord CD (`.cdMuji`)
// Standalone declarative manifest conforming to `TapeAmpSkinManifest`.
// ============================================================================

public enum CDMujiSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .cdMuji

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .cdMuji,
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
            sidebarTitle: "MUJI 唱片库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "MUJI CPD-4 · CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .cdMuji) },
            preferredColorScheme: { store in store.customTheme != nil ? .dark : .light },
            makeDeckView: { store in AnyView(CDMujiDeckView(store: store)) },
            makeMiniView: { store in AnyView(CDMujiMiniView(store: store)) }
        )
    }
}
