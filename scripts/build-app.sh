#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="$ROOT/dist/Mone.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/PlugIns"

# Finder Sync 扩展：右键菜单入口
EXT="$APP/Contents/PlugIns/MoneFinder.appex"
mkdir -p "$EXT/Contents/MacOS"
cp "$BIN_DIR/MoneFinder" "$EXT/Contents/MacOS/MoneFinder"
cp "$ROOT/Resources/MoneFinder-Info.plist" "$EXT/Contents/Info.plist"
codesign --force --sign - --entitlements "$ROOT/Resources/MoneFinder.entitlements" "$EXT"

cp "$BIN_DIR/Mone" "$APP/Contents/MacOS/Mone"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"

echo "Built $APP"
