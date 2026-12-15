#!/bin/bash
# 构建可分发的 Mone.app，并打成可拖拽安装的 DMG / ZIP。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

bash "$ROOT/scripts/build-app.sh"

APP="$ROOT/dist/Mone.app"
PLIST="$APP/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST" 2>/dev/null || echo "1.0.0")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST" 2>/dev/null || echo "1")"
STAMP="$(date +%Y%m%d)"
BASE="Mone-${VERSION}-${BUILD}-${STAMP}"

DMG="$ROOT/dist/${BASE}.dmg"
ZIP="$ROOT/dist/${BASE}.zip"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mone-dmg.XXXXXX")"
cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Mone.app"
ln -s /Applications "$STAGE/Applications"

# 可选：放一份简短安装说明到卷内
cat > "$STAGE/安装说明.txt" <<EOF
Mone ${VERSION}

安装：
1. 将 Mone.app 拖到 Applications（应用程序）文件夹
2. 打开 Mone；首次自动粘贴时，到「系统设置 → 隐私与安全性 → 辅助功能」勾选 Mone
3. 如需 Finder 右键菜单，到「系统设置 → 隐私与安全性 → 扩展 → 已添加的扩展」启用 MoneFinder

本安装包使用 ad-hoc 签名。重新安装后可能需要再次授权辅助功能。
EOF

rm -f "$DMG" "$ZIP"
hdiutil create \
  -volname "Mone ${VERSION}" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG"

ditto -c -k --keepParent "$APP" "$ZIP"

# 校验签名与产物
codesign --verify --deep --strict "$APP"
hdiutil verify "$DMG" >/dev/null

echo "App: $APP"
echo "DMG: $DMG ($(du -h "$DMG" | awk '{print $1}'))"
echo "ZIP: $ZIP ($(du -h "$ZIP" | awk '{print $1}'))"
ls -lh "$APP" "$DMG" "$ZIP"
