#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_BUNDLE="$PROJECT_ROOT/LyricalWidget.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
TMPDIR="/tmp"
export TMPDIR
MOD_CACHE="/tmp/lyricalwidget_swift_modcache"
CC_MOD_CACHE="/tmp/lyricalwidget_clang_modcache"

mkdir -p "$MACOS_DIR" "$RES_DIR" "$MOD_CACHE" "$CC_MOD_CACHE"

SWIFT_FILES=(
    "$SCRIPT_DIR/Sources/App/AppVersionInfo.swift"
    "$SCRIPT_DIR/Sources/App/AppPaths.swift"
    "$SCRIPT_DIR/Sources/App/WidgetPreset.swift"
    "$SCRIPT_DIR/Sources/App/AppSettings.swift"
    "$SCRIPT_DIR/Sources/Services/MetadataCleaner.swift"
    "$SCRIPT_DIR/Sources/Services/StartupService.swift"
    "$SCRIPT_DIR/Sources/Services/UpdateService.swift"
    "$SCRIPT_DIR/Sources/Services/ReleaseNotesService.swift"
    "$SCRIPT_DIR/Sources/Services/MonitorService.swift"
    "$SCRIPT_DIR/Sources/Services/HotkeyService.swift"
    "$SCRIPT_DIR/Sources/Services/StatusBarService.swift"
    "$SCRIPT_DIR/Sources/Lyrics/LyricModels.swift"
    "$SCRIPT_DIR/Sources/Lyrics/LrcParser.swift"
    "$SCRIPT_DIR/Sources/Lyrics/CodeLyricFormatter.swift"
    "$SCRIPT_DIR/Sources/Lyrics/LyricsWaterfallService.swift"
    "$SCRIPT_DIR/Sources/Media/ColorExtractor.swift"
    "$SCRIPT_DIR/Sources/Media/HighResArtworkService.swift"
    "$SCRIPT_DIR/Sources/Media/MacMediaService.swift"
    "$SCRIPT_DIR/Sources/Audio/SystemVolumeService.swift"
    "$SCRIPT_DIR/Sources/Audio/AudioBeatService.swift"
    "$SCRIPT_DIR/Sources/Rendering/SpringDamper.swift"
    "$SCRIPT_DIR/Sources/Rendering/FluidLyricEngine.swift"
    "$SCRIPT_DIR/Sources/Rendering/MoonlightTint.swift"
    "$SCRIPT_DIR/Sources/Rendering/MoonlightBloomRenderer.swift"
    "$SCRIPT_DIR/Sources/Rendering/FisheyeLens.swift"
    "$SCRIPT_DIR/Sources/Rendering/KineticLiveCodeRenderer.swift"
    "$SCRIPT_DIR/Sources/Rendering/KineticSpotlightFogRenderer.swift"
    "$SCRIPT_DIR/Sources/UI/KineticController.swift"
    "$SCRIPT_DIR/Sources/UI/WelcomeWindow.swift"
    "$SCRIPT_DIR/Sources/UI/OnboardingWindow.swift"
    "$SCRIPT_DIR/Sources/UI/WhatsNewWindow.swift"
    "$SCRIPT_DIR/Sources/UI/AppDialogWindow.swift"
    "$SCRIPT_DIR/Sources/UI/UpdatePromptWindow.swift"
    "$SCRIPT_DIR/Sources/UI/FullscreenVibeWindow.swift"
    "$SCRIPT_DIR/Sources/UI/MainOverlayWindow.swift"
    "$SCRIPT_DIR/Sources/main.swift"
)

echo "Compiling LyricalWidget for macOS ($(uname -m))..."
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

cp "$SCRIPT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
cp "$SCRIPT_DIR/Resources/app_icon.png" "$RES_DIR/app_icon.png"
cp "$SCRIPT_DIR/Resources/tray_icon.png" "$RES_DIR/tray_icon.png"

# Strip Finder info / resource forks / extended attributes cleanly before code signing
xattr -cr "$APP_BUNDLE"

# Ad-hoc code sign cleanly so macOS Gatekeeper / TCC Automation permissions attach properly to bundle ID
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"
