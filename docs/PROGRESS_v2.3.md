# TapeAmp v2.3 Development Progress & Cross-Machine Handoff

- **Branch**: `feat/v2.3-dual-window-and-retro-plates`
- **Platform**: macOS 14.0+ (`arm64` Apple Silicon), SwiftPM + Homebrew (`ffmpeg`, `libsoxr`, `libssh`)
- **Latest Verification**: `swift build --disable-sandbox -c release` (0 errors) · `TapeAmpTestsRunner` **`33 passed, 0 failed`** (`46.1 MB` RSS) · `./dist/TapeAmp.app` (`87M`, 65 relocated dylibs, ad-hoc signed, `0.0%` idle CPU)

---

## 1. Completed Milestones on This Branch

### A. NAS / Remote Streaming Hardening (SMB / NFS / DLNA / Subsonic-Navidrome / SFTP)
- **SMB2/3 & NFS (`NetFSMountSource`, `SourceReachabilityMonitor`)**: System-managed NetFS mounting, multi-segment Chinese share subpath splitting, Darwin `getfsstat` mount reuse, protocol-accurate TCP reachability probing, and relaxed cold-mount timeout (`6.0s`).
- **DLNA / UPnP (`DLNABrowserSource`, `RemoteSourceModels`)**: Linear-time XML sanitizer repairing raw GBK bytes & illegal control characters inside UTF-8 SOAP payloads, strict non-audio filtering, mojibake repair, and strict separation between `coverURL` (`remoteDirectURL`) and stream URL (`remoteExtraId`).
- **Subsonic / Navidrome (`SubsonicAndJellyfinSource`, `RemoteStreamCache`)**: Explicit auth-failure detection, multi-page album fetching, and disk-only T-15s lookahead prefetch (`0 B` L1 RAM overhead).
- **SFTP (`SFTPBridge.c`, `SFTPSource`)**: Looping `sftp_read()` to prevent 32KB/64KB truncation, PAM `kbdint` fallback, pooled metadata session reuse, and 1.5s TCP fast-fail offline tripwire.
- **LAN Auto-Discovery (`LANProtocolDiscovery.swift`, `BatchTagAndSourceWizards.swift`)**: Parallel zero-config discovery via Bonjour (mDNS), SSDP, mounted volumes, and multi-protocol port fingerprinting + one-click fill in the Add Source wizard.

### B. Audio Engine, 64-bit DSP, EQ Studio & Hardware Volume Parity
- **64-bit DSP & AutoEQ (`EQPresetRepository`, `ParametricEQ`, `TapeAmpAudioEngine`)**: Dual-layer headphone + style 64-bit PEQ, 6,000+ offline AutoEQ headphone catalog, `libsoxr` quality tiers + TPDF dither, and HAL 24-bit packing (benchmarked in `docs/AUDIO_BENCHMARK.md`).
- **EQ QR Code Share & Import (`EQQRCodeCodec.swift`, `BatchTagAndSourceWizards.swift`)**: High-resolution shareable QR cards with right-click Copy/Export PNG, plus Vision/CoreImage import via file picker, clipboard image, or drag-and-drop.
- **Output Device Follow-System & Seamless Mid-Track Switch (`TapeAmpAudioEngine`, `TapeAmpStore`)**: Default "跟随系统" output device mode (`nil` persistence) and in-place CoreAudio device hot-switching without resetting playback to `00:00`.
- **1:1 System Volume Parity & Zero-Deadzone Sliders (`CoreAudioDeviceManager`, `TapeAmpAudioEngine`, `TapeAmpStore`, `SharedSkinControls`)**:
  - Writes `VirtualMainVolume` before `Mute` to eliminate unmute-from-0% race callbacks; real `AudioObjectRemovePropertyListenerBlock` teardown + `isMonitoredDevice(devID)` guards prevent stale cross-device callbacks; O(1) `deviceID(forUID:)` removes per-pixel drag overhead.
  - 220ms local-write echo suppression + 260ms final reconciliation + 220ms post-switch settle + foreground re-sync + native hardware mute (`toggleMute()` preserves `VirtualMainVolume` for F10 parity).
  - Full-travel knob geometry (`knobX = clamped * (w - knobD)`) and `NonWindowDraggableHorizontalSliderOverlay` (`mouseDownCanMoveWindow = false`) across HiFi Dual-VU, Walkman 3D, CD Player, and Modern skins.

### C. Unified 9-Skin Architecture, Option 2A Borderless Hardware & Winamp 6-Module Dock
1. **Skin Lineup & Explicit Day/Night Capability (`SkinSystem.swift`, `TapeAmpStore.swift`)**:
   - **2 Modern Single-Window Skins**: `液态琉璃` (`supportsAppearanceMode = true`) & `封面流光` — QQ-Music-style unified window with bottom dock, click-cover immersive player, and right slide-over Queue/Comments drawers.
   - **6 Borderless Floating Hardware Skins (Option 2A)**: `HiFi 双 VU 功放`, `Walkman 磁带机` (`日/夜`), `经典 CD 唱机` (`日/夜`), `GBC 浅紫彩透`, `GB Pocket 绿薄机`, `GB DMG-01 砖头灰`.
   - **1 Classic Multi-Window Skin**: `Winamp 复古` (6 independent borderless magnetically-docked modules).
2. **Option 2A Horizontal Full-Height Dual-Column Companion Console (`HardwareMaterialKit.swift`, `PlayerDeckRootView.swift`, `FloatingWindowsAndApp.swift`, `LibraryWindowView.swift`, `LibraryBrowserViews.swift`)**:
   - Eliminated the floating vertical hinge (`HardwareHingeConnector`), replacing it with a clean **`12pt` architectural air gap** and **`16pt` shadow margin**.
   - Compact companion console matches each chassis height 1:1 (`316 × chassis.height`), displaying 7–9 full queue/lyrics/comments rows.
   - Toggling `[曲库 ●]` expands **horizontally** into an equal-height dual-column workbench:
     - **Left column (`266–300pt × full height`)**: Persistent live sub-screen (`[队列] [歌词] [热评]`) with **0% height compression / zero density jump**.
     - **Right column (`580–650pt+ × full height`)**: Machined `2pt` vertical seam, integrated Search/Filter/Scrape/Add-Folder bar, **`168pt` zero-truncation sidebar** (single-line `N 音源就绪`), **`104pt` non-truncating spec column**, and AppKit `mouseDownCanMoveWindow = false` corner resize grip.
   - **Solo Bare Hardware Mode**: Collapse via top-bezel `sidebar.right` button; restore via hover-revealed edge pull-tab (invisible at rest, zero dead width), `⌘L`, context menu, or clicking any hardware library trigger (top cartridge / Walkman `⏏` / CD tray double-click).
3. **Per-Skin Craftsmanship & Dedicated Views**:
   - **Game Boy 3D Molded Cartridges (`GBDMG01CartridgeCard.swift`, `GBPocketCartridgeCard.swift`, `GBCAtomicCartridgeCard.swift`)**: Shared `GameBoyCartridgeShape` (14.5%×10.5% top-right power-lock notch), 3-column vertical collector proportion (`0.88`), 0 Hz static molding (4 grip grooves, recessed pill nameplate, side grip channels, sunken glossy `ArtworkCache` sticker + vintage catalog stamp, bottom `▼` arrow, `-3pt` hover lift, external 2-line caption).
     - `DMG-01` (`TAPE BOY` / `DMG-PCM`) & `GB Pocket` (`TAPE BOY POCKET` / `MGB-HIRES`): Both use authentic **warm-gray matte ABS** (`#E2DEC9 → #BCB7A8`).
     - `GBC Atomic Purple` (`TAPE BOY COLOR` / `CGB-FLAC`): **Translucent smoked purple PC** (`#58448C → #36275E`) with static interior PCB silhouette, silver CR2025 coin-cell battery, and 18 gold edge-connector pins.
   - **Classic CD Player (`CDPlayerSkinView.swift`)**: Rebuilt MUJI pull-cord with dedicated in-bounds layout slot (`zIndex(20)`) and AppKit `MUJIPullCordMouseCatcher` supporting both downward pull (≥14pt) and single-click tug; sub-pixel CoreGraphics calibration for Discman circular lid + non-wrapping LCD and CD100 metallic bevels.
   - **Walkman 3D (`Walkman3DCassetteView.swift`)**: Flush `492 × 516` chassis alignment across all 4 colorways, side volume rocker repositioned clear of Solo pull-tab, 30 Hz `CGImage`/`CATextLayer` churn eliminated, strict 0 Hz idle guard.
   - **HiFi Dual-VU (`HiFiStudioDeckView.swift`)**: `cornerRadius = 15` and dual-layer shadow parity with companion console, recessed `115×82` dual VU wells + `200×82` OLED, strict 0 Hz live/static VU view split.
   - **Winamp 2.9 Classic Media Library (`WinampClassicModularSkin.swift`, `WinampMediaLibraryView.swift`)**: Upgraded `ML` to Winamp's **6th borderless magnetically-docked module** (`WinampModuleKind.mediaLibrary`, default `920×580`, min `720×440`) with 0pt edge snapping beside `MAIN/EQ/PL`, WindowShade roll-up bar, `///` resize grip, 0px CRT genre strip, phosphor-green monospace track table (`#00EE3C`) with cobalt-blue (`#0000C6`) selection & zero-lag double-click, 0px Albums/Artists grids, remote directory browser, and steel bottom bar (`[PLAY] [ENQUEUE] [+ PLAYLIST] [SCRAPE TAGS]`).

---

## 2. Quick Verification Commands on Next Machine

```bash
git pull origin feat/v2.3-dual-window-and-retro-plates
swift build --disable-sandbox -c release
swift run --disable-sandbox -c release TapeAmpTestsRunner
bash scripts/package_app.sh
open ./dist/TapeAmp.app
```

---

## 3. Suggested Next Steps (Ready for Next Session)

1. **Interactive Visual Walkthrough on Secondary / External Displays**: Spot-check Option 2A expanded width scaling (`<= 1460pt`, `1512pt`, `>= 1640pt`), Winamp 6-module magnetic docking & WindowShade across displays, and all 3 Game Boy cartridge walls (`DMG-01`, `GB Pocket`, `GBC`) with real artwork libraries.
2. **Optional Additional Protocol Tests**: WebDAV, S3/OSS/R2, or Cloud Drive JS plugins (Aliyun / Quark / Baidu) when test endpoints are available.
3. **Swift 6 Cleanliness**: Clean up the pre-existing `EQPresetRepository.swift:471` `brandAliases` nonisolated actor warning before merging `feat/v2.3-dual-window-and-retro-plates` into `main`.
4. **Release Prep**: Final PR review and merge of `feat/v2.3-dual-window-and-retro-plates` -> `main`.
