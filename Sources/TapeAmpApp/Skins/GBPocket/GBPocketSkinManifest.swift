import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Top-Level Skin Manifest: 1996 Game Boy Pocket (草绿薄机)
// ============================================================================

public enum GBPocketSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .gbPocketGreen

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .gbPocketGreen,
            title: kind.rawValue,
            subtitle: "黑白 FSTN · 复古草绿薄机高清底图",
            iconName: "gamecontroller",
            swatchColor: Color(hex: "#2ec27e"),
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: true,
            usesAlbumRack: true,
            supportsPhysicalMediaSwap: true,
            soloChassisSize: CGSize(width: 312, height: 538),
            compactCompanionSize: CGSize(width: 316, height: 538),
            miniWindowSize: CGSize(width: 266, height: 446),
            defaultWindowSize: CGSize(width: 840, height: 650),
            minWindowSize: CGSize(width: 400, height: 560),
            sidebarTitle: "GB POCKET 曲库",
            expandedCompanionSize: { screenWidth in
                let isNarrow = screenWidth <= 1460
                let isWide = screenWidth >= 1640
                return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 538)
            },
            subScreenColumnWidth: { screenWidth in
                screenWidth <= 1460 ? 286 : 300
            },
            consoleLabel: { _ in "GAME BOY POCKET · LINK CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .gbPocketGreen) },
            preferredColorScheme: { _ in .dark },
            makeDeckView: { store in AnyView(GBPocketGreenView(store: store)) },
            makeMiniView: { store in AnyView(GBPocketMiniHandheldView(store: store)) },
            makeAlbumCardView: { album, isCurrent, palette, onPlay, onSelect, onScrape in
                AnyView(
                    GBPocketCartridgeCard(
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
