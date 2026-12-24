import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// TapeAmp Independent Top-Level Skin Manifest: Game Boy Color (浅紫彩透)
// ============================================================================

public enum GBCAtomicPurpleSkinManifest: TapeAmpSkinManifest {
    public static let kind: SkinKind = .gbcAtomicPurple

    @MainActor
    public static func makeDescriptor() -> SkinDescriptor {
        SkinDescriptor(
            id: .gbcAtomicPurple,
            title: kind.rawValue,
            subtitle: "全彩 15-bit TFT · 浅紫彩透高清底图",
            iconName: "gamecontroller",
            swatchColor: Color(hex: "#c4b5fd"),
            category: .hardwareCompanion,
            supportsAppearanceMode: false,
            usesLiveMeters: true,
            usesAlbumRack: true,
            supportsPhysicalMediaSwap: true,
            soloChassisSize: CGSize(width: 312, height: 544),
            compactCompanionSize: CGSize(width: 316, height: 544),
            miniWindowSize: CGSize(width: 266, height: 446),
            defaultWindowSize: CGSize(width: 840, height: 650),
            minWindowSize: CGSize(width: 400, height: 560),
            sidebarTitle: "GBC 卡带库",
            expandedCompanionSize: { screenWidth in
                let isNarrow = screenWidth <= 1460
                let isWide = screenWidth >= 1640
                return CGSize(width: isNarrow ? 920 : (isWide ? 984 : 960), height: 544)
            },
            subScreenColumnWidth: { screenWidth in
                screenWidth <= 1460 ? 286 : 300
            },
            consoleLabel: { _ in "GAME BOY COLOR · LINK CONSOLE" },
            materialProfile: { _ in HardwareMaterialProfile.resolve(skin: .gbcAtomicPurple) },
            preferredColorScheme: { _ in .dark },
            makeDeckView: { store in AnyView(GBCAtomicPurpleView(store: store)) },
            makeMiniView: { store in AnyView(GBCMiniHandheldView(store: store)) },
            makeAlbumCardView: { album, isCurrent, palette, onPlay, onSelect, onScrape in
                AnyView(
                    GBCAtomicCartridgeCard(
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
