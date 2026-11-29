#!/bin/bash
set -euo pipefail

APP="LyricalWidget"
URL="https://github.com/FFBahamut/LyricalWidget/releases/latest/download/${APP}-mac.zip"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ "$(uname)" != "Darwin" ]; then
  echo "This installer is for macOS only." >&2
  exit 1
fi

echo "Downloading ${APP}..."
curl -fsSL "$URL" -o "$TMP/app.zip"

echo "Installing to /Applications..."
ditto -x -k "$TMP/app.zip" "$TMP"
rm -rf "/Applications/${APP}.app"
ditto "$TMP/${APP}.app" "/Applications/${APP}.app"

# Safety net in case a quarantine flag was added
xattr -dr com.apple.quarantine "/Applications/${APP}.app" 2>/dev/null || true

echo "Done. Opening ${APP}..."
open "/Applications/${APP}.app"
