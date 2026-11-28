#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP_ROOT="${TMPDIR:-/tmp}"
MOD_CACHE="$TMP_ROOT/lyricalwidget_test_swift_modcache"
CC_MOD_CACHE="$TMP_ROOT/lyricalwidget_test_clang_modcache"
TEST_BINARY="$(mktemp "$TMP_ROOT/lyricalwidget-verify.XXXXXX")"
trap 'rm -f "$TEST_BINARY"' EXIT

SOURCE_DIRS=(
    "$PROJECT_ROOT/App"
    "$PROJECT_ROOT/Audio"
    "$PROJECT_ROOT/Lyrics"
    "$PROJECT_ROOT/Media"
    "$PROJECT_ROOT/Rendering"
    "$PROJECT_ROOT/Services"
    "$PROJECT_ROOT/UI"
)
# VerifyMacPort.swift supplies the test executable's @main entry point.
SWIFT_FILES=()
while IFS= read -r source; do
    SWIFT_FILES+=("$source")
done < <(find "${SOURCE_DIRS[@]}" -type f -name '*.swift' ! -name main.swift | LC_ALL=C sort)

if [[ ${#SWIFT_FILES[@]} -eq 0 ]]; then
    echo "No Swift source files found in the project source folders." >&2
    exit 1
fi

mkdir -p "$MOD_CACHE" "$CC_MOD_CACHE"
echo "Compiling verification suite (${#SWIFT_FILES[@]} source files)..."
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
    "$PROJECT_ROOT/Tests/VerifyMacPort.swift" \
    -o "$TEST_BINARY"

"$TEST_BINARY"
