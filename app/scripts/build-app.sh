#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
swift build -c "$CONFIG" --product DynamicIsland
BIN_DIR=$(swift build -c "$CONFIG" --show-bin-path)
APP="build/DynamicIsland.app"

pkill -x DynamicIsland 2>/dev/null || true
sleep 0.3

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DynamicIsland" "$APP/Contents/MacOS/DynamicIsland"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -d Resources/CamShot.app ]; then
  ditto Resources/CamShot.app "$APP/Contents/Resources/CamShot.app"
fi

# 用固定的自签名身份（scripts/setup-signing.sh 创建）签名：cdhash 每次都会变，
# 但证书不变，TCC 记的 designated requirement 也就稳定，日历授权不用每次重给。
SIGN_KEYCHAIN="$HOME/Library/Keychains/island-signing-db"
SIGN_PASS="islandpass"
SIGN_ID="6CB623B8AFB3DC05E43AA3AE9BA47AEC7753CEA1"

signed=0
if [ -f "$SIGN_KEYCHAIN" ] && security unlock-keychain -p "$SIGN_PASS" "$SIGN_KEYCHAIN" 2>/dev/null; then
  if codesign --force --sign "$SIGN_ID" --keychain "$SIGN_KEYCHAIN" --timestamp=none "$APP" >/dev/null 2>&1; then
    signed=1
  fi
fi
if [ "$signed" -eq 0 ]; then
  codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "codesign skipped"
  echo "WARN 自签名身份不可用，退回 ad-hoc（日历授权每次重编译都会失效）"
fi

if codesign --verify --strict "$APP" >/dev/null 2>&1; then
  echo "signature: $(codesign -dv --verbose=2 "$APP" 2>&1 | awk -F= '/^Authority/{print $2}')"
else
  echo "WARN 签名校验失败"
fi

echo "OK $APP"
