import SwiftUI

// ============================================================================
// Modular Skin Manifest: Winamp 1998 Classic 6-Module Magnetic Dock
// Independent borderless cluster: MAIN / EQ / PL / ART / LRC / ML.
// ============================================================================

public enum WinampSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .winampClassic

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .winampClassic,
            title: kind.rawValue,
            subtitle: "经典六模块桌面磁吸 + 荧光绿媒体库",
            iconName: kind.iconName,
            swatchColor: kind.swatchColor,
            category: .multiWindowDock,
            supportsAppearanceMode: false,
            usesLiveMeters: true,
            usesAlbumRack: false,
            supportsPhysicalMediaSwap: false,
            soloChassisSize: kind.soloHardwareChassisSize,
            compactCompanionSize: kind.compactPeripheralSize,
            miniWindowSize: CGSize(width: Winamp2Theme.moduleWidth, height: Winamp2Theme.shadeHeight),
            defaultWindowSize: CGSize(width: 720, height: 560),
            minWindowSize: CGSize(width: Winamp2Theme.moduleWidth, height: 220),
            sidebarTitle: "WINAMP · ML",
            expandedCompanionSize: { kind.expandedLibraryPeripheralSize(forScreenWidth: $0) },
            subScreenColumnWidth: { kind.hardwareSubScreenColumnWidth(forScreenWidth: $0) },
            consoleLabel: { _ in "WINAMP · CLASSIC" },
            materialProfile: { _ in .modernNone },
            preferredColorScheme: { _ in .dark },
            makeDeckView: { AnyView(WinampDeckView(store: $0, shadeMode: false)) },
            makeMiniView: { AnyView(WinampDeckView(store: $0, shadeMode: true)) }
        )
    }
}
