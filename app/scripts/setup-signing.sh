#!/bin/bash
# 建一次固定的自签名代码签名身份（放独立钥匙串里，密码固定 islandpass）。
# 目的：ad-hoc 签名每次编译 cdhash 都变，macOS 会把日历授权判为"另一个 app"；
# 换成固定证书后 designated requirement 稳定，TCC 授权就能一直有效。
# 只需要跑一次，之后 ./scripts/build-app.sh 会自动用它签名。
set -euo pipefail

KEYCHAIN="$HOME/Library/Keychains/island-signing-db"
PASS="islandpass"
CN="DynamicIsland Dev"
TMP=$(mktemp -d)

if [ -f "$KEYCHAIN" ] && security find-certificate -c "$CN" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "签名身份已存在：$KEYCHAIN"
  security find-certificate -c "$CN" -Z "$KEYCHAIN" | awk '/SHA-1 hash:/{print "  SHA-1:", $3; exit}'
  exit 0
fi

openssl req -x509 -newkey rsa:2048 -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 -nodes \
  -subj "/CN=$CN/O=DynamicIsland/C=CN" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" >/dev/null 2>&1
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:island >/dev/null 2>&1

security create-keychain -p "$PASS" island-signing
security set-keychain-settings -lut 86400 island-signing
security unlock-keychain -p "$PASS" island-signing
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/island-signing-db" -P island -T /usr/bin/codesign -A >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$HOME/Library/Keychains/island-signing-db" >/dev/null 2>&1 || true
security list-keychains -d user -s $(security list-keychains -d user | tr -d '"' | tr '\n' ' ') "$HOME/Library/Keychains/island-signing-db"
rm -rf "$TMP"

echo "已创建签名身份 $CN：$KEYCHAIN"
security find-certificate -c "$CN" -Z "$KEYCHAIN" | awk '/SHA-1 hash:/{print "  SHA-1:", $3; exit}'
