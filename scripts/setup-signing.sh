#!/bin/bash
# 一次性：在登录钥匙串里创建自签名代码签名证书 "Crabs Local Signing"。
# build.sh 发现它就用它签名 → 签名身份固定，重新构建后"控制 iTerm2"等权限不会失效。
set -euo pipefail
NAME="Crabs Local Signing"
KC="$HOME/Library/Keychains/login.keychain-db"
if security find-certificate -c "$NAME" "$KC" >/dev/null 2>&1; then
  echo "证书已存在：$NAME"; exit 0
fi
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cat >"$D/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$D/cert.cnf" \
  -keyout "$D/key.pem" -out "$D/cert.pem" 2>/dev/null
PASS=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -inkey "$D/key.pem" -in "$D/cert.pem" -name "$NAME" \
  -out "$D/id.p12" -passout "pass:$PASS" 2>/dev/null
security import "$D/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "已创建证书：$NAME"
