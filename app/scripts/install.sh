#!/bin/bash
# 构建并安装灵动岛到 /Applications，然后启动它。
#   ./scripts/install.sh           仅安装并启动
#   ./scripts/install.sh --login   顺便设置开机自启（LaunchAgent）
set -euo pipefail

APP_NAME="DynamicIsland"
DEST="/Applications/$APP_NAME.app"
cd "$(dirname "$0")/.."

./scripts/build-app.sh

echo "==> 安装到 $DEST"
pkill -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true
sleep 0.6
rm -rf "$DEST"
cp -R "build/$APP_NAME.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

# 注意：一定要用 open 启动。直接跑 Contents/MacOS 里的二进制时，
# 系统不会把窗口/权限弹窗归属到这个 app，日历授权会永远停在"未询问"。
echo "==> 启动"
open -n "$DEST"

if [ "${1:-}" = "--login" ]; then
  PLIST="$HOME/Library/LaunchAgents/local.dsh.dynamicisland.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.dsh.dynamicisland</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>$DEST</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
</dict>
</plist>
EOF
  launchctl unload "$PLIST" 2>/dev/null || true
  launchctl load "$PLIST"
  echo "==> 已设置开机自启：$PLIST"
fi

echo "完成。首次运行请在系统弹窗里允许访问日历。"
