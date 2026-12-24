import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// SkinEngine Core: SkinRegistry
// Central @MainActor registry holding all 14 independent top-level TapeAmp skins.
// Every skin is declared by a self-contained `TapeAmpSkinManifest` under
// `Sources/TapeAmpApp/Skins/<Skin>/` — zero central `switch activeSkin` glue!
// ============================================================================

@MainActor
public final class SkinRegistry {
    public static let shared = SkinRegistry()

    private var descriptors: [SkinKind: SkinDescriptor] = [:]

    private init() {
        registerBuiltInSkins()
    }

    /// All registered skins in canonical `SkinKind.allCases` order.
    public var allSkins: [SkinDescriptor] {
        SkinKind.allCases.compactMap { descriptors[$0] }
    }

    /// Returns the registered descriptor for `kind` (always non-nil for every `SkinKind` case).
    public func descriptor(for kind: SkinKind) -> SkinDescriptor {
        if let existing = descriptors[kind] {
            return existing
        }
        registerBuiltInSkins()
        return descriptors[kind]!
    }

    /// Registers or overrides a skin descriptor.
    public func register(_ descriptor: SkinDescriptor) {
        descriptors[descriptor.id] = descriptor
    }

    /// Registers a `TapeAmpSkinManifest` conforming skin type.
    public func register<M: TapeAmpSkinManifest>(_ manifest: M.Type) {
        register(manifest.makeDescriptor())
    }

    // MARK: - Built-In Manifest Registration (14 Independent Skins)

    private func registerBuiltInSkins() {
        // Modern Single-Window Skins (2)
        register(LiquidGlassSkinManifest.self)
        register(AmbientGlowSkinManifest.self)

        // Independent Borderless Hardware Skins with Option 2A Companion Console (11)
        register(HiFiStudioSkinManifest.self)
        register(WalkmanSkinManifest.self)
        register(IPodClassicSkinManifest.self)
        register(IPodNanoSkinManifest.self)
        register(IPodShuffleSkinManifest.self)
        register(CDMujiSkinManifest.self)
        register(CDDiscmanSkinManifest.self)
        register(CD100SkinManifest.self)
        register(GBDMG01SkinManifest.self)
        register(GBPocketSkinManifest.self)
        register(GBCAtomicPurpleSkinManifest.self)

        // Classic Multi-Window Magnetic Dock Skin (1)
        register(WinampSkinManifest.self)
    }
}
