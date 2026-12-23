import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Top-Level Skin Manifest: 1989 Game Boy DMG-01 (砖头灰)
// ============================================================================

public enum GBDMG01SkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .gbDMG01

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .gbDMG01,
            title: kind.rawValue,
            subtitle: "菠菜绿 4 阶点阵 · 1989 砖头灰高清底图",
            iconName: "gamecontroller",
            swatchColor: Color(hex: "#9bbc0f"),
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: true,
            usesAlbumRack: true,
            supportsPhysicalMediaSwap: true,
            soloChassisSize: CGSize(width: 318, height: 552),
            compactCompanionSize: CGSize(width: 316, height: 552),
            miniWindowSize: CGSize(width: 266, height: 446),
            defaultWindowSize: CGSize(width: 840, height: 650),
            minWindowSize: CGSize(width: 400, height: 560),
            sidebarTitle: "DMG-01 曲库",
            expandedCompanionSize: { screenWidth in
                let isNarrow = screenWidth <= 1460
                let isWide = screenWidth >= 1640
                return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 552)
            },
            subScreenColumnWidth: { screenWidth in
                screenWidth <= 1460 ? 286 : 300
            },
            consoleLabel: { _ in "DMG-01 · LINK CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .gbDMG01) },
            preferredColorScheme: { store in store.customTheme != nil ? .dark : .light },
            makeDeckView: { store in AnyView(GBDMG01View(store: store)) },
            makeMiniView: { store in AnyView(GBDMGMiniHandheldView(store: store)) },
            makeAlbumCardView: { album, isCurrent, palette, onPlay, onSelect, onScrape in
                AnyView(
                    GBDMG01CartridgeCard(
                        album: album,
                        isCurrent: isCurrent,
                        palette: palette,
                        onPlay: onPlay,
                        onSelect: onSelect,
                        onScrapeAlbum: onScrape
                    )
                )
            }
        )
    }
}
