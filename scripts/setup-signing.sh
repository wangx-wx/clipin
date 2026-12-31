#!/usr/bin/env bash
# 一次性创建本机稳定自签名代码签名证书 "Clipin Dev" 并导入登录钥匙串。
# 之后 build.sh 用它签名，签名指纹不变，屏幕录制等 TCC 授权跨重编保留。
# 证书私钥只在本机钥匙串，不进仓库。正式发布时换 Apple 开发者证书。
set -euo pipefail

IDENTITY="${CLIPIN_SIGN_IDENTITY:-Clipin Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
    echo "Signing identity already exists: $IDENTITY"
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" -out "$TMP_DIR/cert.pem" \
    -days 3650 -subj "/CN=$IDENTITY" \
    -addext "extendedKeyUsage=codeSigning" \
    -addext "keyUsage=digitalSignature" 2>/dev/null

openssl pkcs12 -export -out "$TMP_DIR/clipin.p12" \
    -inkey "$TMP_DIR/key.pem" -in "$TMP_DIR/cert.pem" \
    -passout pass:clipin-dev 2>/dev/null

security import "$TMP_DIR/clipin.p12" \
    -k "$HOME/Library/Keychains/login.keychain-db" \
    -P clipin-dev -T /usr/bin/codesign

# 信任为代码签名根证书（可能弹一次系统密码确认）。
security add-trusted-cert -d -r trustRoot -p codeSign \
    -k "$HOME/Library/Keychains/login.keychain-db" "$TMP_DIR/cert.pem"

echo "Created signing identity: $IDENTITY"
echo "Next: bash scripts/run.sh, then grant Screen Recording once in System Settings."
