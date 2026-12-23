import SwiftUI
import AppKit

// ============================================================================
// Modular Skin Manifest: Liquid Glass (`液态琉璃`)
// Native titled macOS single window with Day/Night vibrancy & 64px QQ dock.
// ============================================================================

public enum LiquidGlassSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .liquidGlass

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .liquidGlass,
            title: kind.rawValue,
            subtitle: kind.subtitle,
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .modernSingleWindow,
            supportsAppearanceMode: true,
            usesLiveMeters: false,
            usesAlbumRack: false,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: kind.soloHardwareChassisSize,
            compactCompanionSize: kind.compactPeripheralSize,
            miniWindowSize: CGSize(width: 468, height: 82),
            defaultWindowSize: CGSize(width: 1180, height: 740),
            minWindowSize: CGSize(width: 940, height: 600),
            sidebarTitle: "TapeAmp",
            expandedCompanionSize: { Self.kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { Self.kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "TAPEAMP · LIQUID GLASS" },
            materialProfile: { _ in .modernNone },
            preferredColorScheme: { store in
                store.customTheme != nil ? .dark : store.libraryAppearance.colorScheme
            },
            makeDeckView: { store in AnyView(LibraryWindowView(store: store, presentation: .modernMainWindow)) },
            makeMiniView: { store in AnyView(ModernMiniCapsuleView(store: store)) }
        )
    }
}
