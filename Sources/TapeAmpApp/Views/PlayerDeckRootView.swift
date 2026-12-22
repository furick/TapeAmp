import SwiftUI
import AppKit
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1. Unified Main Window Root View (All 8 Non-Winamp Skins!)
//    - Modern 2 Skins (Liquid Glass / Ambient Glow): Native Titled QQ-Style Single Window
//    - 6 Hardware Skins (Option C: Borderless Transparent Bare Hardware + Dual-Bay Magnetic Peripheral!)
//      * Left: Pure Borderless Physical Machine (Zero Dark Box, Zero Floating Top Pill!)
//      * Center: Molded Mechanical Hinge Connector (click to fold into pure Solo Bare Hardware!)
//      * Right: Persistent Upper Sub-Screen (`[队列] [歌词] [热评]`) + Top `[曲库 ●]` Toggle & Micro Utility Icons
//               + Toggleable Lower Full Library Bay right beneath horizontal fold seam!
// ============================================================================

public struct PlayerDeckRootView: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.colorScheme) private var systemColorScheme

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var effectiveColorScheme: ColorScheme {
        store.resolvedColorScheme(systemScheme: systemColorScheme)
    }

    private var palette: SkinPalette {
        SkinPalette.resolve(
            skin: store.activeSkin,
            colorScheme: effectiveColorScheme,
            walkmanColorway: store.walkmanColorway,
            cdPlayerStyle: store.cdPlayerStyle,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    private var preferredWindowScheme: ColorScheme? {
        if store.customTheme != nil { return .dark }
        switch store.activeSkin {
        case .liquidGlass:
            return store.libraryAppearance.colorScheme
        case .cassetteDeck:
            return store.walkmanColorway.isDay ? .light : .dark
        case .cdPlayer:
            return store.cdPlayerStyle.isDarkDesk ? .dark : .light
        case .gbDMG01:
            return .light
        default:
            return .dark
        }
    }

    public var body: some View {
        ZStack {
            if store.isMiniPlayerVisible {
                MiniPlayerContentView(store: store)
            } else if store.activeSkin.isModernDeck {
                LibraryWindowView(store: store, presentation: .modernMainWindow)
            } else if store.showImmersiveView {
                ImmersiveNowPlayingView(store: store, palette: palette)
                    .transition(.opacity)
            } else if store.activeSkin.isSingleWindowHardware {
                let skin = store.activeSkin
                let chassis = skin.soloHardwareChassisSize
                HStack(alignment: .center, spacing: store.isHardwarePeripheralHidden ? 0 : skin.hardwareCompanionGap) {
                    // LEFT: Pure Borderless Physical Hardware Chassis (ZERO dark void, ZERO floating hinge!)
                    hardwareSkinRootView
                        .frame(width: chassis.width, height: chassis.height)
                        .overlay(alignment: .trailing) {
                            if store.isHardwarePeripheralHidden {
                                HardwareSideEdgePullTab(material: palette.material) {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        store.isHardwarePeripheralHidden = false
                                    }
                                }
                            }
                        }

                    // RIGHT: Option 2A Full-Height Companion Console / Horizontal Dual-Column Library Workbench
                    if !store.isHardwarePeripheralHidden {
                        HardwareDualBayPeripheralView(store: store, palette: palette)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(skin.hardwareShadowMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.clear)
            } else {
                WinampDeckView(store: store, shadeMode: false)
                    .padding(14)
                    .background(Color(red: 0.09, green: 0.10, blue: 0.14).ignoresSafeArea())
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(playerKeyboardShortcuts)
        .preferredColorScheme(preferredWindowScheme)
        .modifier(TapeAmpGlobalModalsModifier(store: store))
        .onAppear {
            store.syncSystemAppearanceIfNeeded(systemColorScheme)
        }
        .onChange(of: systemColorScheme) { _, newScheme in
            store.syncSystemAppearanceIfNeeded(newScheme)
        }
    }

    @ViewBuilder
    private var hardwareSkinRootView: some View {
        switch store.activeSkin {
        case .cassetteDeck:
            WalkmanFullWindowView(store: store)
        case .cdPlayer:
            CDPlayerSkinView(store: store)
        case .gbcAtomicPurple:
            GBCAtomicPurpleView(store: store)
        case .gbPocketGreen:
            GBPocketGreenView(store: store)
        case .gbDMG01:
            GBDMG01View(store: store)
        case .hifiStudio:
            HiFiStudioDeckView(store: store)
        default:
            EmptyView()
        }
    }

    private var playerKeyboardShortcuts: some View {
        // Global shortcuts (⌘L, ⌘⇧T, ⌘⇧M, ⌘1, ⌘,, ⌘F) are owned centrally by NSMenu to prevent double-firing.
        Button("") {
            if store.showSkinPopover {
                store.showSkinPopover = false
            } else if store.activeRightPanel != nil {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.closeRightPanel()
                }
            } else if store.showImmersiveView {
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.showImmersiveView = false
                }
            } else if store.activeSkin.isSingleWindowHardware && store.isHardwareLibraryExpanded {
                withAnimation(.easeInOut(duration: 0.22)) {
                    store.isHardwareLibraryExpanded = false
                }
            }
        }
        .keyboardShortcut(.escape, modifiers: [])
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }
}
