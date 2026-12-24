# TapeAmp v2.3 Development Progress & Cross-Machine Handoff

- **Branch**: `feat/v2.3-dual-window-and-retro-plates`
- **Platform**: macOS 14.0+ (`arm64` Apple Silicon), SwiftPM + Homebrew (`ffmpeg`, `libsoxr`, `libssh`)
- **Latest Verification**: `swift build --disable-sandbox -c release` (0 errors, 0 warnings in `TapeAmpApp` & `TapeAmpSources`) · `TapeAmpTestsRunner` **`34 passed, 0 failed`** (`56.5 MB` RSS, 3,933 real tracks) · `TapeAmpBenchmark` (0 regression) · `./dist/TapeAmp.app` (`93M`, 64 relocated dylibs, all 12 HD skin plates + 6,006 AutoEQ catalog bundled, ad-hoc signed, `codesign --verify --deep --strict` passed)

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

### C. Headless Skin Engine, 14 Independent Skins (incl. iPod Trio), Option 2A Borderless Hardware & Winamp 6-Module Dock
1. **3-Layer Headless Skin Engine (`Sources/TapeAmpApp/SkinEngine/`)**:
   - **Core (`SkinEngine/Core/`)**: `DeckCommandBus` (unified semantic playback/volume/library/EQ actions), `MediaSwapCoordinator` (unified `idle -> ejecting -> inserting -> seated` swap state machine + auto-fading volume OSD), `LibrarySessionController` (shared cached search/filter/drill-down/playlist controller powering BOTH `LibraryWindowView` and `WinampMediaLibraryView` with O(1) dirty sync), `TapeAmpSkinManifest` & `SkinRegistry` (central 14-skin manifest registry eliminating scattered `switch activeSkin` glue).
   - **Headless Primitives (`SkinEngine/Primitives/`)**: `ProgressControlSlot`, `VolumeControlSlot`, unified `.deckContextMenu(store:)` (zero in-skin family switchers), and `HardwarePlateCanvas` supporting both `.overlay` (iPod / GB / CD) and `.cutoutWindow` (Walkman transparent recessed cassette bay) modes plus a single shared `⌥⌘D` coordinate calibration inspector (`PlateCalibrationController` + `.plateCalibrationSupport(...)`).
2. **14 Independent Top-Level Skins (Zero In-Skin Family Switchers · `Sources/TapeAmpApp/Skins/<Skin>/`)**:
   - **2 Modern Single-Window Skins**: `液态琉璃` (`LiquidGlassSkinManifest`, `supportsAppearanceMode = true`) & `封面流光` (`AmbientGlowSkinManifest`).
   - **11 Borderless Floating Hardware Skins (Option 2A Companion Console)**: `HiFi 双 VU 功放` (`HiFiStudioSkinManifest` + `HiFiMiniDeckView`), `Walkman 磁带机` (`WalkmanSkinManifest` — pixel-locked Day Silver-Blue & Night Black-Gold HD alpha-cutout plates), **`iPod Classic`** (`IPodClassicSkinManifest` — pixel-locked Anodized Silver Day & Obsidian Black Night HD plates + polar Click Wheel + 2007 split OS & 3D Cover Flow), **`iPod Nano`** (`IPodNanoSkinManifest` — Electric Lake Blue slender HD plate + vertical synced lyrics/spectrum stage + polar Click Wheel), **`iPod Shuffle`** (`IPodShuffleSkinManifest` — screenless silver anodized square HD plate + 5-way metallic pad + top VoiceOver/3-position switch + pinhole LED), `MUJI 壁挂 CD` (`CDMujiSkinManifest`), `Discman 随身 CD` (`CDDiscmanSkinManifest`), `CD100 1982 台机` (`CD100SkinManifest`), `GB DMG-01 砖头灰` (`GBDMG01SkinManifest`), `GB Pocket 绿薄机` (`GBPocketSkinManifest`), `GBC 浅紫彩透` (`GBCAtomicPurpleSkinManifest`). Legacy persisted `"经典 CD 唱机"` in `UserDefaults` migrates automatically via `cdPlayerStyle`.
   - **1 Classic Multi-Window Skin**: `Winamp 复古` (`WinampSkinManifest` — 6 independent borderless magnetically-docked modules).
3. **Option 2A Horizontal Full-Height Dual-Column Companion Console (`HardwareMaterialKit.swift`, `PlayerDeckRootView.swift`, `FloatingWindowsAndApp.swift`, `LibraryWindowView.swift`, `LibraryBrowserViews.swift`)**:
   - Eliminated the floating vertical hinge (`HardwareHingeConnector`), replacing it with a clean **`12pt` architectural air gap** and **`16pt` shadow margin**.
   - Compact companion console matches each chassis height 1:1 (`316 × chassis.height`), displaying 7–9 full queue/lyrics/comments rows.
   - Toggling `[曲库 ●]` expands **horizontally** into an equal-height dual-column workbench:
     - **Left column (`266–300pt × full height`)**: Persistent live sub-screen (`[队列] [歌词] [热评]`) with **0% height compression / zero density jump**.
     - **Right column (`580–650pt+ × full height`)**: Machined `2pt` vertical seam, integrated Search/Filter/Scrape/Add-Folder bar, **`168pt` zero-truncation sidebar** (single-line `N 音源就绪`), **`104pt` non-truncating spec column**, and AppKit `mouseDownCanMoveWindow = false` corner resize grip.
   - **Solo Bare Hardware Mode**: Collapse via top-bezel `sidebar.right` button; restore via hover-revealed edge pull-tab (invisible at rest, zero dead width), `⌘L`, context menu, or clicking any hardware library trigger (top cartridge / Walkman `⏏` / CD tray double-click).
4. **Per-Skin Craftsmanship & Dedicated Modules**:
   - **Walkman HD Cutout Plate (`Skins/Walkman/WalkmanHDPlateView.swift`, `WalkmanCassetteBayView.swift`)**: Replaced legacy 2,149-line pure-code deck with two pixel-locked `669×702` HD alpha-cutout plates (`skin_walkman_day_shell.png` Silver-Blue Day `458 KB` & `skin_walkman_night_shell.png` Black-Gold Night `482 KB`), recessed mechanical chamber behind the transparent cutout window, rotating twin tape spools with real constant-area progress reel radius (strict 0 Hz idle guard), `MediaSwapCoordinator` cassette swap, diagonal glass reflection, invisible tactile hotspots, right-side volume rocker (+ scroll wheel), and matched `WalkmanHDMiniPlayerView`.
   - **iPod Trio (`Skins/IPodShared/`, `Skins/IPodClassic/`, `Skins/IPodNano/`, `Skins/IPodShuffle/`)**: 4 orthographic HD transparent PNG plates (`skin_ipod_classic_silver_shell.png` & pixel-locked `skin_ipod_classic_black_shell.png` `584×974`, `skin_ipod_nano_blue_shell.png` `364×922`, `skin_ipod_shuffle_silver_shell.png` `580×553`), whole-chassis hover scroll & trackpad interpreter (`IPodChassisScrollCatcher` + `IPodScrollDeltaInterpreter`: system-direction scroll up = CCW / scroll down = CW, supporting both 0.1-detent discrete mice and continuous trackpads without interfering with the right companion console), GPU-rotated tactile Click Wheel motion (`IPodWheelMotionController` + `IPodClickWheelMotionOverlay`: 24-tick optical encoder ring, directional comet arc, orbiting fingertip glow bead, detent bevel shimmer & Force Touch haptic ticks, 0 Hz unmounted at rest), true polar circular-drag `IPodClickWheelSurface` & 5-way `IPodShufflePadSurface`, authentic 2007 Classic split menu + 3D Cover Flow + blue-crystal scrub diamond, Nano portrait cover+lyrics & 0 Hz spectrum stage, Shuffle screenless aluminum square with top VoiceOver/3-position switch & pinhole LED, plus matched mini players for all 3 models.
   - **3 Independent CD Skins (`Skins/CDMuji/`, `Skins/CDDiscman/`, `Skins/CD100/`, `Skins/CDShared/`)**: Split legacy 3,322-line `CDPlayerSkinView.swift` into 3 standalone machines with zero family switchers — preserving MUJI pull-cord (`CDMujiPullCordMouseCatcher` drag ≥14pt + single-click tug), Discman 3D `-106°` frosted lid + blue laser optics + curved LCD, and CD100 3D smoked top lid + clickable 15-LED emerald track matrix.
   - **Game Boy 3D Molded Cartridges (`GBDMG01CartridgeCard.swift`, `GBPocketCartridgeCard.swift`, `GBCAtomicCartridgeCard.swift`, dispatched via `SkinRegistry.makeAlbumCardView`)**: Shared `GameBoyCartridgeShape`, 0 Hz static molding (warm-gray ABS for DMG-01/Pocket; translucent smoked-purple PC with PCB/CR2025/gold pins for GBC); all 3 handheld views stripped of duplicated menus/timers/calibration bars and family switchers.
   - **HiFi Dual-VU (`HiFiStudioDeckView.swift`, `Skins/HiFiStudio/`)**: `cornerRadius = 15`, recessed dual VU wells + OLED, strict 0 Hz live/static VU split, plus new matched `HiFiMiniDeckView`.
   - **Winamp 2.9 Classic 6-Module Dock (`WinampClassicModularSkin.swift`, `WinampMediaLibraryView.swift`, `Skins/Winamp/`)**: 6 borderless magnetically-docked modules (`MAIN/EQ/PL/ART/LRC/ML`, 0pt snapping, WindowShade roll-up, `///` resize grip), with `WinampMediaLibraryView` migrated onto shared `LibrarySessionController` (eliminating O(N) search re-computation on volume drags).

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
3. **Swift 6 Cleanliness**: ✅ Done — resolved `EQPresetRepository.swift` (`nonisolated brandAliases`) and `TapeAmpSources` `NSLock`-in-`async` Swift 6 warnings (`0` warnings in `TapeAmpApp` & `TapeAmpSources`).
4. **Headless Skin Engine & Walkman HD Cutout Plates**: ✅ Done — rebuilt skin layer onto 3-layer Headless Skin Engine (`SkinEngine/Core/`: `DeckCommandBus`, `MediaSwapCoordinator`, `LibrarySessionController`, `TapeAmpSkinManifest`, `SkinRegistry`; `SkinEngine/Primitives/`: `ProgressControlSlot`, `VolumeControlSlot`, `DeckContextMenuModifier`, `HardwarePlateCanvas` with `.overlay` & `.cutoutWindow` modes + shared `⌥⌘D` calibration); split legacy CD & GB family switchers into **11 independent top-level skins** (`Skins/<Skin>/`), migrated both `LibraryWindowView` & `WinampMediaLibraryView` onto `LibrarySessionController`, and replaced pure-code Walkman with pixel-locked Day Silver-Blue & Night Black-Gold HD alpha-cutout plates (`skin_walkman_day_shell.png` / `skin_walkman_night_shell.png`, `669×702`) + recessed rotating dual-spool cassette bay.
5. **Release Prep**: Visual walkthrough on Walkman HD Day/Night cutout & 11 independent skins, then final PR review and merge of `feat/v2.3-dual-window-and-retro-plates` -> `main`.

---

## 4. Frozen Backlog for Next Iteration (v2.4 — EQ UX Simplification & Multi-Dimensional Tuning)

> **Status**: Frozen as next-iteration backlog (2026-12-23). Do **not** alter current v2.3 EQ implementation before v2.3 stabilization/merge; carry these product & DSP directions into v2.4 design review.

### A. EQ Information Architecture & Beginner Simplification (Simple Pick vs. Pro Console)
- **3-Rail Visual Separation (QQ-Music-inspired low-density layout)**:
  - Keep a single minimal header (`总开关` + concise 1-line active summary such as `AirPods Pro 2 + 清澈人声` / `原声直通` + lightweight share/QR entry).
  - Split the EQ sheet into 3 distinct left-rail icon tabs with generous whitespace and live per-tab active indicator dots + 2-word status labels (eliminating stacking ambiguity):
    1. **`推荐音效` (Beginner Pick Mode — zero sliders/Hz)**: 2×4 or 2×5 visual mood/style tiles (`原味` / `均衡耐听` / `清澈人声` / `超重低音` / `温暖放松` / `自然声场` / `深夜小声` / `随曲风适配`) + 2-column "我的与社区音效" list with direct one-click `使用` and `+ 粘贴分享码 / 扫码`.
    2. **`设备适配` (Independent Hardware Baseline)**: Clean `[耳机]` / `[音箱]` top cards + automatic fuzzy match of currently connected macOS Bluetooth/USB headphone (one-click enable at comfortable ~80% default strength) + Chinese/English alias search (`森海/大法/水月雨/苹果`) + collapsed strength slider & per-device auto-switch toggle.
    3. **`专业调音` (Pro Console)**: Clean 10-band vertical sliders, optional expandable real-time dual response curve, **"按住对比原声" (Hold-to-Bypass A/B)** button, channel balance, DSP precision settings, and community feed management.
  - **Clear Stacking Rule**: `设备适配` acts as an independent hardware baseline that stacks cleanly with either `推荐音效` or `专业调音` (which cleanly alternate on the subjective layer; switching back from Pro never silently overwrites custom tuning).

### B. Multi-Dimensional Tuning & Perceptual Features (Orthogonal 4-Layer Pipeline)
- **Perceptual Semantic Sliders (HiBy MSEB-style)**: 5 plain-language sliders (`音色冷暖` / `低音弹性` / `人声远近` / `齿音柔化` / `空气感`) mapped to multi-band 64-bit PEQ filters as intuitive fine-tuning on top of style presets, exportable via `tapeamp-eq://` share code & QR card.
- **30-Second Blind A/B Taste Calibration (SoundID-style)**: 6-round blind A/B listening wizard using the currently playing track to synthesize a personalized taste curve automatically.
- **Orthogonal Spatial & Low-Volume Comfort Modules**:
  - **Natural Headphone Crossfeed (`bs2b`)**: Reduce in-head listening fatigue on long headphone sessions.
  - **Dynamic Equal-Loudness Compensation (`ISO 226` / "深夜小声听")**: Automatically boost sub-bass/air gently at low listening volumes (<~35%) and fade to 0 dB at normal volumes, paired with ReplayGain leveling.
  - **Optional Restrained Analog Warmth (`Tape Warmth`)**: Strictly opt-in subtle analog saturation, 100% bypassed in Pure Direct.
- **Optional Gentle Auto-Genre Adaptation & Content Binding**:
  - Default-off `随曲风温和适配` leveraging normalized Chinese library genres, constrained to moderate 40%–60% weighting + 300 ms smooth biquad coefficient interpolation + ReplayGain leveling to prevent clicks and loudness jumps.
  - Explicit priority order: `Album / Playlist custom binding (via library context menu) > Auto-Genre (when enabled & valid tag) > Global style`, stacked cleanly above active `deviceUID` hardware calibration.
