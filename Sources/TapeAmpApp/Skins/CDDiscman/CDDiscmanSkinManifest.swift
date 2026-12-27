import SwiftUI
import AppKit

// ============================================================================
// TapeAmp Skin Manifest: Portable Discman Clamshell CD (`.cdDiscman`)
// Standalone declarative manifest conforming to `TapeAmpSkinManifest`.
// ============================================================================

public enum CDDiscmanSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .cdDiscman

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .cdDiscman,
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
            sidebarTitle: "DISCMAN 唱片库",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "DISCMAN D-50 · CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .cdDiscman) },
            preferredColorScheme: { _ in .light },
            makeDeckView: { store in AnyView(CDDiscmanDeckView(store: store)) },
            makeMiniView: { store in AnyView(CDDiscmanMiniView(store: store)) }
        )
    }
}
