# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

- **Primary user**: The author, using TapeAmp daily on macOS as their main lossless music player.
- **Secondary users**: Open-source Mac Hi-Fi listeners and lossless music collectors ("digital hoarders" / 仓鼠症患者) who accumulate large local and NAS audio libraries and want both audiophile playback fidelity and effortless daily library management.

## Product Purpose

Deliver the best visual experience and everyday usability of any bit-perfect lossless audio player on macOS—combining audiophile-grade audio playback with complete lyrics, favorites/collections, and large-library organization in one native app. Success means the player serves reliably as a daily driver without forcing a trade-off between sound quality and listening comfort, while remaining clean and shareable as an open-source project.

## Positioning

Hi-Fi music collectors on macOS normally face a split market: players that prioritize bit-perfect audio quality lack usable lyrics, collections, and library management, while players with comfortable library workflows compromise on audio fidelity. TapeAmp refuses that trade-off—pairing true bit-perfect CoreAudio output, 64-bit DSP, and direct non-destructive local/NAS streaming with full lyrics, favorites/playlists, Chinese-library repair, and 14 switchable native skins (modern single-window, borderless floating hardware decks, and magnetic multi-window Winamp Classic).

## Operating Context

- **Target OS & runtime**: Native macOS 14.0+ desktop application on Apple Silicon (`arm64`), built with SwiftUI, AppKit (`NSWindow`/`NSPanel`), CoreAudio HAL, FFmpeg (`libavformat`/`libavcodec`), `libsoxr`, and `libssh`. (Recorded as `ios` under `## Platform` per schema enum; all surfaces are native macOS desktop windows, panels, popovers, and menu-bar/desktop overlays.)
- **Listening environment**: Long-running daily desktop playback (often backgrounded or alongside work) over DACs, headphones, wired EarPods, or system output devices, with local folders and LAN NAS/cloud libraries (SMB, NFS, DLNA, WebDAV, Subsonic/Navidrome, SFTP, S3/OSS/R2).
- **Language & distribution**: MIT-licensed free open-source app. Bilingual Chinese and English, with Simplified Chinese (`zh_CN`) as the primary UI language and deep support for Chinese music collections (GBK/GB18030 mojibake auto-repair, Traditional/Simplified conversion, bilingual LRC, CUE sheets).
- **Scope of future design work**: Focused strictly on the native macOS application UI (no companion web landing page or commercial storefront planned).

## Capabilities and Constraints

- **Audio fidelity & volume safety**:
  - Bit-perfect CoreAudio HAL output (Hog Mode / integer stream mode), automatic sample-rate switching, seamless mid-track "Follow System" device switching, DSD64/128 DoP framing, `libsoxr` VHQ/32-bit resampling, dual-layer 64-bit PEQ (22 presets + 6,000+ offline AutoEQ profiles + QR sharing), and iPod safe volume limit protection.
  - EQ toggles and Pure Direct switches must remain click-free and clip-free; app volume must stay synchronized 1:1 with the active CoreAudio output device hardware volume.
- **Non-destructive library & remote streaming**:
  - Watches local folders in place with zero copying or mutation; explicit tag write-back must go through `NativeTagReaderWriter.writeTagsSafely` with SHA-256 PCM audio-frame verification before atomic replace.
  - Bounded RAM/disk LRU `RemoteStreamCache` with T-15s prefetch and range-limited header reads (`<= 128 KB` head + optional `32 KB` tail); never eagerly load full artwork or full remote files.
  - SQLite + FTS5 search, CUE sheet parsing, play history, playlists, smart playlists, and sandboxed JavaScriptCore plugin host with per-plugin domain allowlists and zero-retention unloading.
- **Memory & idle energy guardrails**:
  - Background audio playback target: ~20 MB RSS; active UI target: ~100 MB (must stay under 150 MB).
  - Visual timers and meters (`shouldAnimateVisuals`) must drop to 0 Hz when paused, minimized, hidden, or occluded.
- **SwiftUI + AppKit windowing constraints**:
  - Keep UI views in SwiftUI; use AppKit `NSWindow`/`NSPanel` strictly as window containers.
  - Support 14 independent skins sharing a headless library/playback engine while preserving navigation state and playback continuity across skin switches.
- **Privacy & repo hygiene**:
  - Zero hardcoded personal paths, credentials, or user library folders in committed code or tests.

## Brand Commitments

- **Name**: TapeAmp
- **UI copy discipline**: Concise, functional labels only; never add promotional or redundant feature-callout copy inside settings or controls.
- **Existing assets**:
  - App & switchable Dock icons: `Assets/Icons/industrial_dark_raw.jpg`, `Assets/Icons/industrial_silver_raw.jpg`, generated via `scripts/generate_icon.swift` (Direction C industrial dark/silver + Tape Guy Easter Egg).
  - 12 bundled HD hardware skin plates in `Assets/Skins/` (`skin_walkman_*`, `skin_ipod_*`, `skin_cd_*`, `skin_gb_*`).
  - Offline AutoEQ catalog in `Assets/EQ/`.

## Evidence on Hand

- Production macOS codebase in `Sources/` (`CAudioBridge`, `TapeAmpAudio`, `TapeAmpSources`, `TapeAmpLibrary`, `TapeAmpPlugins`, `TapeAmpApp`) with self-contained verification suite (`Sources/TapeAmpTestsRunner/main.swift`, 42 checks using synthetic fixtures).
- Existing product overview and engineering invariants in `README.md` and `AGENTS.md`.
- Bundled hardware skin plates (`Assets/Skins/`), icon masters (`Assets/Icons/`), EQ presets (`Assets/EQ/`), and official plugins (`Plugins/`).
- No external user testimonials, press quotes, or public download metrics on hand—do not fabricate any.

## Product Principles

1. **Zero trade-off between Hi-Fi fidelity and library joy**: Bit-perfect audio engineering and effortless hoarding-grade library, favorites, and lyrics workflows are co-equal priorities.
2. **Non-destructive by default**: User audio files and NAS libraries are sacred; never copy, relocate, or silently mutate them.
3. **Featherweight in the background, tactile in the foreground**: Hold strict memory (~20 MB background / <150 MB active) and 0 Hz idle visual-timer discipline while delivering responsive, rich desktop skins when in focus.
4. **Continuity across every skin and device**: Switching skins or output devices must preserve listening state, library navigation, and glitch-free playback.
5. **Functional restraint in copy**: Let controls and playback speak for themselves—keep UI text terse, clear, and free of marketing fluff.
