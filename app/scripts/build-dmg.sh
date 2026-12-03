#!/bin/bash
# 把已构建、已签名的 DynamicIsland.app 打成可分发的 DMG。
# 先运行 ./build-app.sh release，再运行本脚本。
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/DynamicIsland.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
OUT="build/DynamicIsland-${VERSION}.dmg"
STAGE="build/dmg"

[ -d "$APP" ] || { echo "missing $APP; run ./build-app.sh release first" >&2; exit 1; }
codesign --verify --strict --deep "$APP"

rm -rf "$STAGE" "$OUT"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/DynamicIsland.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create \
  -volname "Dynamic Island" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$OUT" >/dev/null

hdiutil verify "$OUT" >/dev/null
echo "OK $OUT"
shasum -a 256 "$OUT"
