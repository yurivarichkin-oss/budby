#!/bin/zsh
# Створює локальний сертифікат «Budby Local Signing» у Связці ключів (один раз).
# З ним підпис Budby однаковий між збираннями — macOS не перепитує дозволи після кожного оновлення.
# Сертифікат діє лише на цьому Mac; для роздачі іншим потрібен підпис Apple Developer.
set -e
NAME="Budby Local Signing"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "Сертифікат «$NAME» уже є."
  exit 0
fi
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS=$(openssl rand -hex 16)
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout "pass:$PASS" 2>/dev/null
# доступ до ключа — лише для codesign
security import "$TMP/id.p12" -k ~/Library/Keychains/login.keychain-db -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "Створено сертифікат «$NAME»."
