import SwiftUI
import AppKit

// ============================================================================
// Modular Skin Manifest: Ambient Glow (`封面流光`)
// Native titled macOS single window with dynamic album-art ambient gradients.
// ============================================================================

public enum AmbientGlowSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .ambientGlow

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .ambientGlow,
            title: kind.rawValue,
            subtitle: kind.subtitle,
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .modernSingleWindow,
            supportsAppearanceMode: false,
            usesLiveMeters: false,
            usesAlbumRack: false,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: kind.soloHardwareChassisSize,
            compactCompanionSize: kind.compactPeripheralSize,
            miniWindowSize: CGSize(width: 468, height: 82),
            defaultWindowSize: CGSize(width: 1180, height: 740),
            minWindowSize: CGSize(width: 940, height: 600),
            sidebarTitle: "TapeAmp · 封面流光",
            expandedCompanionSize: { Self.kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { Self.kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "TAPEAMP · AMBIENT GLOW" },
            materialProfile: { _ in .modernNone },
            preferredColorScheme: { _ in .dark },
            makeDeckView: { store in AnyView(LibraryWindowView(store: store, presentation: .modernMainWindow)) },
            makeMiniView: { store in AnyView(ModernMiniCapsuleView(store: store)) }
        )
    }
}
