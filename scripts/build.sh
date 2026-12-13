#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

# SwiftPM's nested manifest sandbox is unavailable in some managed workspaces.
# This flag only affects SwiftPM's child process; host workspace restrictions remain in place.
swift build --disable-sandbox -c release
BIN_DIR="$(swift build --disable-sandbox -c release --show-bin-path)"
APP_DIR="$PROJECT_DIR/dist/Atelier.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/Atelier" "$APP_DIR/Contents/MacOS/Atelier"
cp "$PROJECT_DIR/scripts/Info.plist" "$APP_DIR/Contents/Info.plist"

swift "$PROJECT_DIR/scripts/make-icon.swift" "$PROJECT_DIR/dist"
cp "$PROJECT_DIR/dist/AppIcon.icns" "$APP_DIR/Contents/Resources/AtelierIcon.icns"
cp "$PROJECT_DIR/Resources/AtelierTitleIcon.png" "$APP_DIR/Contents/Resources/AtelierTitleIcon.png"
# Remove the obsolete generated resource so it cannot be selected by stale metadata.
rm -f "$APP_DIR/Contents/Resources/AppIcon.icns"
touch "$APP_DIR"
codesign --force --sign - "$APP_DIR"
echo "Built: $APP_DIR"
