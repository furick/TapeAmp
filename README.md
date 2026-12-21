# TapeAmp

> Native macOS bit-perfect lossless audio player with tactile cassette & classic Winamp skins.

TapeAmp is a native macOS lossless & Hi-Res audio player built with SwiftUI, AppKit, CoreAudio HAL, and FFmpeg (`libavformat`/`libavcodec`) + `libsoxr`.

## Highlights

- **Bit-Perfect CoreAudio Engine**: Hog Mode / integer stream mode, automatic sample-rate switching, DSD64/128 DoP framing, 10-band double-precision parametric EQ with 8 built-in presets, and `libsoxr` VHQ resampling.
- **Unified Non-Destructive Library**: Watches your original folders in-place (zero file copying) alongside NAS and cloud storage sources, backed by SQLite FTS5 search, CUE sheet parsing, play history, playlists, and smart playlists.
- **Direct NAS, Cloud & Object Storage Streaming**: Native range-streaming over SMB, NFS, DLNA, WebDAV, Subsonic/Navidrome, SFTP, S3/OSS/R2, plus JavaScriptCore plugins for Aliyun Drive, Quark, and Baidu Netdisk, with bounded RAM + disk LRU cache and T-15s lookahead prefetch.
- **Tagging & Lyrics**: Native multi-format tag reader/writer (FLAC, WAV, MP3, APE, M4A/ALAC) with SHA-256 audio-frame verification, MusicTag-style batch metadata & cover/lyrics scraping with configurable source priority (iTunes, LRCLIB, plus modular scraper plugins), automatic GBK/GB18030 mojibake repair, synchronized bilingual LRC, Traditional/Simplified Chinese conversion, and desktop/menu-bar lyrics.
- **Multiple Skins & Window Modes**:
  - **Studio Modern** (default library + immersive lyrics player + single-window mini mode)
  - **Retro Walkman 3D** (interactive cassette deck)
  - **Winamp Classic** (5 independent magnetically-docked desktop windows: Main Deck, 10-band EQ, searchable Playlist, Album Art, and Synced Lyrics)
- **Sandboxed Plugin System**: JavaScriptCore plugins with per-plugin domain allowlists and zero-retention unloading (includes modular metadata scrapers, optional NetEase Cloud Music comments, and cloud drive adapters).

## Requirements

- macOS 14.0+ (Apple Silicon / `arm64`)
- Xcode Command Line Tools (`swift` 5.10+)
- [Homebrew](https://brew.sh/) audio dependencies:

```bash
brew install ffmpeg libsoxr libssh
```

## Build, Test & Package

```bash
# Build release binary
swift build --disable-sandbox -c release

# Run self-contained verification suite (no external audio files required)
swift run --disable-sandbox -c release TapeAmpTestsRunner

# Optional: benchmark against your own local music folder
TAPEAMP_TEST_MUSIC_DIR="/path/to/your/music" \
  swift run --disable-sandbox -c release TapeAmpTestsRunner

# Package self-contained TapeAmp.app bundle into ./dist/TapeAmp.app
bash scripts/package_app.sh
```

> **Note:** On Apple Silicon macOS with Command Line Tools only (without full Xcode), `--disable-sandbox` is required by SwiftPM.

## Architecture

| Target | Responsibility |
| --- | --- |
| `CAudioBridge` | C wrapper around FFmpeg AVIO/decode, `libsoxr`, `libssh`, and lock-free SPSC ring buffer |
| `TapeAmpAudio` | CoreAudio HAL output, Bit-Perfect Hog/Integer mode, DoP, 10-band PEQ, audio metering, media keys |
| `TapeAmpSources` | Local, SMB, NFS, WebDAV, DLNA, Subsonic, SFTP, S3/OSS/R2 byte sources & bounded LRU stream cache |
| `TapeAmpLibrary` | SQLite + FTS5 database, streaming folder scanner, native tag R/W, GBK fixer, CUE/LRC parsers, artwork cache |
| `TapeAmpPlugins` | JavaScriptCore plugin host with manifest permissions and domain allowlist |
| `TapeAmpApp` | Native SwiftUI + AppKit UI, skins, mini mode, desktop lyrics, and tag/source management |
| `TapeAmpTestsRunner` | Self-contained verification suite (bit-exact PCM identity, ring buffer stress, S3 SigV4, tag write safety, EQ stability) |

## License

MIT
