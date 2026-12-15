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
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 每次从 iconset 重新生成 icns，避免旧缓存/坏文件导致 Finder 显示通用图标。
if [[ -d "$ROOT/assets/Mone.iconset" ]]; then
  iconutil -c icns "$ROOT/assets/Mone.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
else
  cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
# 同步仓库内的 AppIcon.icns，方便直接分发 assets。
cp "$APP/Contents/Resources/AppIcon.icns" "$ROOT/assets/AppIcon.icns"

codesign --force --sign - "$APP"

# 刷新 Launch Services / Finder 图标绑定。
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -f "$APP" >/dev/null 2>&1 || true
fi
touch "$APP"

echo "Built $APP"
