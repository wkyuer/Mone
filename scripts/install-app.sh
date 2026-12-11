#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="/Applications/Mone.app"

bash "$ROOT/scripts/build-app.sh"

pkill -x Mone 2>/dev/null || true
rm -rf "$APP"
ditto "$ROOT/dist/Mone.app" "$APP"

# 注册并启用 Finder 右键扩展
pluginkit -a "$APP/Contents/PlugIns/MoneFinder.appex" 2>/dev/null || true
pluginkit -e use -i com.local.mone.finder 2>/dev/null || true
killall Finder 2>/dev/null || true

open "$APP"
echo "Installed $APP"
