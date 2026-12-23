import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// SkinEngine Core: TapeAmpSkinManifest & SkinDescriptor
// Declarative skin manifest contract decoupling window geometry, material
// profiles, console labels, deck/mini/album-card builders, and capabilities
// from central switch-case monoliths.
// ============================================================================

public enum SkinWindowCategory: Sendable, Equatable {
    /// Titled native macOS single window (Liquid Glass, Ambient Glow).
    case modernSingleWindow
    /// Borderless transparent bare hardware chassis + foldable Option 2A companion console.
    case hardwareCompanion
    /// Independent multi-window magnetic cluster (Winamp 1998).
    case multiWindowDock
}

public typealias SkinAlbumCardBuilder = @MainActor (
    AlbumSummary,
    Bool,
    SkinPalette,
    @escaping () -> Void,
    @escaping () -> Void,
    @escaping () -> Void
) -> AnyView

public struct SkinDescriptor: Identifiable {
    public let id: SkinKind
    public let title: String
    public let subtitle: String
    public let iconName: String
    public let swatchColor: Color
    public let category: SkinWindowCategory
    public let supportsAppearanceMode: Bool
    public let usesLiveMeters: Bool
    public let usesAlbumRack: Bool
    public let supportsPhysicalMediaSwap: Bool
    public let soloChassisSize: CGSize
    public let compactCompanionSize: CGSize
    public let miniWindowSize: CGSize
    public let defaultWindowSize: CGSize
    public let minWindowSize: CGSize
    public let sidebarTitle: String

    private let expandedCompanionSizeBuilder: (CGFloat) -> CGSize
    private let subScreenColumnWidthBuilder: (CGFloat) -> CGFloat
    private let consoleLabelBuilder: @MainActor (TapeAmpStore) -> String
    private let materialProfileBuilder: @MainActor (TapeAmpStore) -> HardwareMaterialProfile
    private let preferredColorSchemeBuilder: @MainActor (TapeAmpStore) -> ColorScheme?

    public let makeDeckView: @MainActor (TapeAmpStore) -> AnyView
    public let makeMiniView: @MainActor (TapeAmpStore) -> AnyView
    public let makeAlbumCardView: SkinAlbumCardBuilder?

    public init(
        id: SkinKind,
        title: String,
        subtitle: String,
        iconName: String,
        swatchColor: Color,
        category: SkinWindowCategory,
        supportsAppearanceMode: Bool,
        usesLiveMeters: Bool,
        usesAlbumRack: Bool = false,
        supportsPhysicalMediaSwap: Bool = false,
        soloChassisSize: CGSize,
        compactCompanionSize: CGSize,
        miniWindowSize: CGSize = CGSize(width: 468, height: 82),
        defaultWindowSize: CGSize = CGSize(width: 880, height: 630),
        minWindowSize: CGSize = CGSize(width: 470, height: 540),
        sidebarTitle: String? = nil,
        expandedCompanionSize: @escaping (CGFloat) -> CGSize,
        subScreenColumnWidth: @escaping (CGFloat) -> CGFloat,
        consoleLabel: @escaping @MainActor (TapeAmpStore) -> String,
        materialProfile: @escaping @MainActor (TapeAmpStore) -> HardwareMaterialProfile,
        preferredColorScheme: @escaping @MainActor (TapeAmpStore) -> ColorScheme? = { _ in .dark },
        makeDeckView: @escaping @MainActor (TapeAmpStore) -> AnyView,
        makeMiniView: @escaping @MainActor (TapeAmpStore) -> AnyView,
        makeAlbumCardView: SkinAlbumCardBuilder? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconName = iconName
        self.swatchColor = swatchColor
        self.category = category
        self.supportsAppearanceMode = supportsAppearanceMode
        self.usesLiveMeters = usesLiveMeters
        self.usesAlbumRack = usesAlbumRack
        self.supportsPhysicalMediaSwap = supportsPhysicalMediaSwap
        self.soloChassisSize = soloChassisSize
        self.compactCompanionSize = compactCompanionSize
        self.miniWindowSize = miniWindowSize
        self.defaultWindowSize = defaultWindowSize
        self.minWindowSize = minWindowSize
        self.sidebarTitle = sidebarTitle ?? title
        self.expandedCompanionSizeBuilder = expandedCompanionSize
        self.subScreenColumnWidthBuilder = subScreenColumnWidth
        self.consoleLabelBuilder = consoleLabel
        self.materialProfileBuilder = materialProfile
        self.preferredColorSchemeBuilder = preferredColorScheme
        self.makeDeckView = makeDeckView
        self.makeMiniView = makeMiniView
        self.makeAlbumCardView = makeAlbumCardView
    }

    public func expandedCompanionSize(forScreenWidth screenWidth: CGFloat) -> CGSize {
        expandedCompanionSizeBuilder(screenWidth)
    }

    public func subScreenColumnWidth(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        subScreenColumnWidthBuilder(screenWidth)
    }

    @MainActor
    public func consoleLabel(store: TapeAmpStore) -> String {
        consoleLabelBuilder(store)
    }

    @MainActor
    public func materialProfile(store: TapeAmpStore) -> HardwareMaterialProfile {
        materialProfileBuilder(store)
    }

    @MainActor
    public func preferredColorScheme(store: TapeAmpStore) -> ColorScheme? {
        preferredColorSchemeBuilder(store)
    }
}

/// Protocol adopted by modular skins under `Sources/TapeAmpApp/Skins/<Skin>/`
/// so each skin registers its complete metadata and view factories cleanly into `SkinRegistry`.
public protocol TapeAmpSkinManifest {
    static var kind: SkinKind { get }
    @MainActor static func makeDescriptor() -> SkinDescriptor
}
