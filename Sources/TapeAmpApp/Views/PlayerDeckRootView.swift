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
            ipodClassicFinish: store.ipodClassicFinish,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        )
    }

    private var preferredWindowScheme: ColorScheme? {
        SkinRegistry.shared.descriptor(for: store.activeSkin).preferredColorScheme(store: store)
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
                let vAlign: VerticalAlignment = (skin == .ipodShuffle) ? .center : .top
                let peripheralSize: CGSize = {
                    if store.isHardwareLibraryExpanded {
                        let baseExpanded = skin.expandedLibraryPeripheralSize(forScreenWidth: store.activeHardwareScreenWidth)
                        return CGSize(
                            width: max(780, baseExpanded.width + store.hardwareLibraryExtraWidth),
                            height: max(468, baseExpanded.height + store.hardwareLibraryExtraHeight)
                        )
                    }
                    return skin.compactPeripheralSize
                }()
                HStack(alignment: vAlign, spacing: store.isHardwarePeripheralHidden ? 0 : skin.hardwareCompanionGap) {
                    // LEFT: Rock-solid fixed-origin bare hardware chassis isolated by O(1) LayoutIsolationBarrier
                    // so 30 Hz live meters/clocks NEVER propagate explicitAlignment/sizeThatFits into the companion console,
                    // AND `.fixedSize()` ensures companion expand/collapse never pushes the chassis left!
                    LayoutIsolationBarrier {
                        hardwareSkinRootView
                    }
                    .frame(width: chassis.width, height: chassis.height)
                    .fixedSize()
                    .overlay(alignment: .trailing) {
                        if store.isHardwarePeripheralHidden {
                            HardwareSideEdgePullTab(material: palette.material) {
                                store.isHardwarePeripheralHidden = false
                            }
                        }
                    }

                    // RIGHT: Option 2A Companion Console isolated by O(1) LayoutIsolationBarrier with flexible lower bound
                    // so transient window-resize frames never overflow the HStack or shift the left hardware chassis!
                    if !store.isHardwarePeripheralHidden {
                        LayoutIsolationBarrier {
                            HardwareDualBayPeripheralView(store: store, palette: palette)
                        }
                        .frame(
                            minWidth: 0,
                            idealWidth: peripheralSize.width,
                            maxWidth: peripheralSize.width,
                            minHeight: 0,
                            idealHeight: peripheralSize.height,
                            maxHeight: peripheralSize.height,
                            alignment: .topLeading
                        )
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
        SkinRegistry.shared.descriptor(for: store.activeSkin).makeDeckView(store)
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
                store.isHardwareLibraryExpanded = false
            }
        }
        .keyboardShortcut(.escape, modifiers: [])
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }
}
