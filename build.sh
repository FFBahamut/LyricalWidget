#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BUNDLE="$PROJECT_ROOT/LyricalWidget.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
TMPDIR="/tmp"
export TMPDIR
MOD_CACHE="/tmp/lyricalwidget_swift_modcache"
CC_MOD_CACHE="/tmp/lyricalwidget_clang_modcache"

mkdir -p "$MACOS_DIR" "$RES_DIR" "$MOD_CACHE" "$CC_MOD_CACHE"

SOURCE_DIRS=(
    "$PROJECT_ROOT/App"
    "$PROJECT_ROOT/Audio"
    "$PROJECT_ROOT/Lyrics"
    "$PROJECT_ROOT/Media"
    "$PROJECT_ROOT/Rendering"
    "$PROJECT_ROOT/Services"
    "$PROJECT_ROOT/UI"
)
SWIFT_FILES=()
while IFS= read -r source; do
    SWIFT_FILES+=("$source")
done < <(find "${SOURCE_DIRS[@]}" -type f -name '*.swift' | LC_ALL=C sort)

if [[ ${#SWIFT_FILES[@]} -eq 0 ]]; then
    echo "No Swift source files found in the project source folders." >&2
    exit 1
fi

echo "Compiling LyricalWidget for macOS ($(uname -m)) from ${#SWIFT_FILES[@]} Swift files..."
CLANG_MODULE_CACHE_PATH="$CC_MOD_CACHE" swiftc \
    -O \
    -module-cache-path "$MOD_CACHE" \
    -Xcc "-fmodules-cache-path=$CC_MOD_CACHE" \
    -framework AppKit \
    -framework QuartzCore \
    -framework CoreGraphics \
    -framework CoreImage \
    -framework CoreText \
    -framework CoreAudio \
    -framework AudioToolbox \
    -framework Carbon \
    -framework CryptoKit \
    "${SWIFT_FILES[@]}" \
    -o "$MACOS_DIR/LyricalWidget"

cp "$PROJECT_ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
cp "$PROJECT_ROOT/Resources/app_icon.png" "$RES_DIR/app_icon.png"
cp "$PROJECT_ROOT/Resources/tray_icon.png" "$RES_DIR/tray_icon.png"

# Strip Finder info / resource forks / extended attributes cleanly before code signing
xattr -cr "$APP_BUNDLE"

# Ad-hoc code sign cleanly so macOS Gatekeeper / TCC Automation permissions attach properly to bundle ID
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"
