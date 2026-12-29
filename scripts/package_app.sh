#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_BUNDLE="$DIST_DIR/TapeAmp.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"
RESOURCES_DIR="$CONTENTS/Resources"
APP_VERSION="${TAPEAMP_VERSION:-0.9.0}"
APP_VERSION="${APP_VERSION#v}"
APP_VERSION="${APP_VERSION#V}"
BUILD_NUMBER="${TAPEAMP_BUILD_NUMBER:-$(git -C "$PROJECT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)}"
GITHUB_REPO="${TAPEAMP_GITHUB_REPO:-furick/TapeAmp}"
CREATE_ARCHIVE="${TAPEAMP_CREATE_ARCHIVE:-1}"

for arg in "$@"; do
    case "$arg" in
        --no-archive) CREATE_ARCHIVE=0 ;;
        --archive) CREATE_ARCHIVE=1 ;;
    esac
done

TOTAL_STEPS=7
if [[ "$CREATE_ARCHIVE" != "1" ]]; then
    TOTAL_STEPS=6
fi

echo "==> [1/${TOTAL_STEPS}] Building TapeAmp (Release arm64)..."
swift build --disable-sandbox -c release --package-path "$PROJECT_DIR"

BIN_PATH="$PROJECT_DIR/.build/release/TapeAmp"
if [[ ! -f "$BIN_PATH" ]]; then
    BIN_PATH="$PROJECT_DIR/.build/arm64-apple-macosx/release/TapeAmp"
fi

echo "==> [2/${TOTAL_STEPS}] Assembling TapeAmp.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR/Plugins"
cp "$BIN_PATH" "$MACOS_DIR/TapeAmp"
chmod +x "$MACOS_DIR/TapeAmp"

echo "==> [3/${TOTAL_STEPS}] Generating Direction C TapeAmp.icns + 3 switchable Dock icons..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR" "$PROJECT_DIR/Assets/Icons"

echo "==> [4/${TOTAL_STEPS}] Copying official plugins, skin plates & Info.plist..."
cp -R "$PROJECT_DIR/Plugins/"* "$RESOURCES_DIR/Plugins/"
if [[ -d "$PROJECT_DIR/Assets/Skins" ]]; then
    mkdir -p "$RESOURCES_DIR/Skins"
    find "$PROJECT_DIR/Assets/Skins" -maxdepth 1 \( -name '*.png' -o -name '*.webp' -o -name '*.jpg' \) -exec cp {} "$RESOURCES_DIR/Skins/" \;
fi
if [[ -d "$PROJECT_DIR/Assets/EQ" ]]; then
    mkdir -p "$RESOURCES_DIR/EQ"
    cp -R "$PROJECT_DIR/Assets/EQ/"* "$RESOURCES_DIR/EQ/"
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>TapeAmp</string>
    <key>CFBundleExecutable</key>
    <string>TapeAmp</string>
    <key>CFBundleIconFile</key>
    <string>TapeAmp</string>
    <key>CFBundleIdentifier</key>
    <string>com.tapeamp.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>TapeAmp</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>TapeAmpGitHubRepo</key>
    <string>${GITHUB_REPO}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>TapeAmp 需要访问局域网以发现并直连您的 NAS（SMB / NFS / DLNA / WebDAV / Subsonic / SFTP）。</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Lossless &amp; Hi-Res Audio</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>flac</string>
                <string>wav</string>
                <string>ape</string>
                <string>m4a</string>
                <string>alac</string>
                <string>aiff</string>
                <string>aif</string>
                <string>wv</string>
                <string>mp3</string>
                <string>dsf</string>
                <string>dff</string>
                <string>cue</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> [5/${TOTAL_STEPS}] Bundling & relocating Homebrew audio dylibs (self-contained)..."
python3 - "$MACOS_DIR/TapeAmp" "$FRAMEWORKS_DIR" <<'PY'
import os, sys, shutil, subprocess, glob

main_bin = sys.argv[1]
fw_dir = sys.argv[2]
copied = {}
queue = [main_bin]

def get_deps(path):
    out = subprocess.check_output(["otool", "-L", path], text=True)
    deps = []
    for line in out.splitlines()[1:]:
        dep = line.strip().split(" ")[0]
        if dep.startswith("/opt/homebrew/") or dep.startswith("/usr/local/") or dep.startswith("@rpath/") or dep.startswith("@loader_path/"):
            deps.append(dep)
    return deps

def find_homebrew_lib(base):
    for root in ["/opt/homebrew/lib", "/opt/homebrew/opt/*/lib"]:
        matches = glob.glob(os.path.join(root, base))
        if matches:
            return os.path.realpath(matches[0])
    return None

while queue:
    target = queue.pop(0)
    for dep in get_deps(target):
        base = os.path.basename(dep)
        dest = os.path.join(fw_dir, base)
        if base not in copied:
            if dep.startswith("/") and os.path.exists(dep):
                real_src = os.path.realpath(dep)
            else:
                real_src = find_homebrew_lib(base)
            if not real_src or not os.path.exists(real_src):
                continue
            shutil.copy2(real_src, dest)
            os.chmod(dest, 0o755)
            subprocess.check_call(["install_name_tool", "-id", f"@executable_path/../Frameworks/{base}", dest])
            copied[base] = dest
            queue.append(dest)
        subprocess.check_call(["install_name_tool", "-change", dep, f"@executable_path/../Frameworks/{base}", target])

subprocess.call(["install_name_tool", "-add_rpath", "@executable_path/../Frameworks", main_bin])
print(f"Relocated {len(copied)} Homebrew dylibs into Frameworks/ (including transitive @rpath deps)")
PY

echo "==> [6/${TOTAL_STEPS}] Ad-hoc code signing & verifying TapeAmp.app..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

ARCHIVE_NAME="TapeAmp-${APP_VERSION}-arm64.zip"
ARCHIVE_PATH="$DIST_DIR/$ARCHIVE_NAME"
CHECKSUM_PATH="$DIST_DIR/SHA256SUMS.txt"

if [[ "$CREATE_ARCHIVE" == "1" ]]; then
    echo "==> [7/${TOTAL_STEPS}] Creating distributable archive & SHA256SUMS.txt..."
    rm -f "$ARCHIVE_PATH" "$CHECKSUM_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ARCHIVE_PATH"
    (cd "$DIST_DIR" && shasum -a 256 "$ARCHIVE_NAME" > SHA256SUMS.txt)
fi

echo ""
echo "✅ TapeAmp.app built successfully at:"
echo "   $APP_BUNDLE"
echo "   Version: $APP_VERSION ($BUILD_NUMBER)"
echo "   Size: $(du -sh "$APP_BUNDLE" | awk '{print $1}')"
if [[ "$CREATE_ARCHIVE" == "1" ]]; then
    echo "   Archive: $ARCHIVE_PATH ($(du -sh "$ARCHIVE_PATH" | awk '{print $1}'))"
    echo "   SHA256:  $(cat "$CHECKSUM_PATH")"
fi
