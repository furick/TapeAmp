# TapeAmp Engineering Guide

This file documents repository conventions, build/test commands, and architectural invariants for contributors and coding agents.

> Personal notes, local music paths, and machine-specific overrides belong in `AGENTS.local.md` (gitignored).

## Build, Test & Packaging

TapeAmp is a native macOS 14+ (`arm64`) SwiftPM project linking Homebrew `ffmpeg`, `libsoxr`, and `libssh` (`/opt/homebrew`).

```bash
# Build release binary (pass --disable-sandbox when using Xcode Command Line Tools only)
swift build --disable-sandbox -c release

# Run self-contained verification suite (no external audio files required)
swift run --disable-sandbox -c release TapeAmpTestsRunner

# Optional real-library benchmark (never hardcode personal paths in code/tests)
TAPEAMP_TEST_MUSIC_DIR="/path/to/music" \
  swift run --disable-sandbox -c release TapeAmpTestsRunner

# Package self-contained TapeAmp.app bundle into ./dist/TapeAmp.app
bash scripts/package_app.sh
```

## Module Architecture

- `Sources/CAudioBridge`: C wrapper for FFmpeg AVIO/decode, `libsoxr` VHQ resampler, `libssh` SFTP, and lock-free SPSC ring buffer.
- `Sources/TapeAmpAudio`: CoreAudio HAL output, Bit-Perfect Hog/Integer mode, DSD DoP framing, 10-band double-precision PEQ (`ParametricEQ`), real-time audio meter, hardware volume sync, and media keys.
- `Sources/TapeAmpSources`: `AudioByteSource` implementations (Local, SMB, NFS, WebDAV, DLNA, Subsonic/Navidrome, SFTP, S3/OSS/R2) and bounded RAM/disk LRU `RemoteStreamCache` with T-15s prefetch.
- `Sources/TapeAmpLibrary`: SQLite + FTS5 `LibraryDatabase`, non-destructive `StreamingFolderScanner`, `NativeTagReaderWriter` (atomic write with SHA-256 PCM frame verification), `EncodingFixer` (GBK/GB18030 auto-repair + Trad/Simp conversion), `CueSheetParser`, `LyricsEngine`, `ArtworkCache`.
- `Sources/TapeAmpPlugins`: JavaScriptCore sandbox (`PluginHost`) with per-plugin domain allowlists and zero-retention unloading.
- `Sources/TapeAmpApp`: SwiftUI views (`Views/`), `TapeAmpStore`, AppKit window chrome (`FloatingWindowsAndApp.swift`), and skins (`Studio Modern`, `Walkman 3D`, `Winamp Classic` 5-module magnetic dock).
- `Sources/TapeAmpTestsRunner` & `Tests/`: Self-contained tests using synthetic WAV/PNG fixtures.

## Critical Invariants

1. **Zero Hardcoded Personal Paths or Secrets**: Never commit `/Users/...`, personal library folders, credentials, or work/company identifiers. Use temp directories + synthetic fixtures in tests, and env vars (`TAPEAMP_DEFAULT_MUSIC_DIR`, `TAPEAMP_TEST_MUSIC_DIR`) for optional local overrides.
2. **Non-Destructive Library**: Never copy, move, or mutate user audio files during scanning/playback. Explicit tag write-back must go through `NativeTagReaderWriter.writeTagsSafely`, which verifies audio-frame SHA-256 parity before atomic replace.
3. **Memory & Idle Energy Guardrails**:
   - Background audio playback target: ~20 MB RSS; active UI target: ~100 MB (stay under 150 MB).
   - Visual timers/meters (`shouldAnimateVisuals`) must drop to 0 Hz when paused, minimized, hidden, or occluded.
   - Never eagerly load full artwork or full remote files; use `ArtworkCache` downsampling and range-limited header reads (`<= 128 KB` head + optional `32 KB` tail).
4. **SwiftUI + AppKit Windowing Rules**:
   - Keep UI views in SwiftUI; use AppKit `NSWindow`/`NSPanel` only as window containers.
   - When embedding an `NSHostingController` with `sizingOptions = []` inside a borderless `NSWindow` (e.g., `WinampClassicModularSkin`), always set `hosting.view.frame` before assignment AND call `window.setFrame(frame, display: true)` **after** assigning `window.contentViewController` to avoid `0x0` window collapse.
   - Avoid stacking `.onTapGesture(count: 2)` and `.onTapGesture(count: 1)` on list rows (causes a 350 ms single-click lag); detect double-click via timestamp delta against `NSEvent.doubleClickInterval`.
   - Defer skin switches triggered from an `NSPopover` via `DispatchQueue.main.async` so the hosting window is not torn down synchronously during popover dismissal.
5. **Audio DSP & Volume Safety**:
   - Changing EQ or toggling Pure Direct must remain click-free and clip-free (true-bypass `.s16`/`.s24` when Pure Direct is on; double-precision headroom/limiting when EQ is active).
   - Keep app volume synchronized 1:1 with the active CoreAudio output device hardware volume.
6. **UI Copy Discipline**: Keep UI labels concise and functional; do not add promotional or redundant feature-callout copy inside settings or controls.
