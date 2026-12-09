#!/bin/bash
# Run ONCE (double-click). Creates a permanent self-signed code-signing certificate
# "NDI Capture Signing" in your login keychain. build.sh then signs every build with it,
# so macOS keeps the Screen Recording permission across updates.
cd "$(dirname "$0")"
NAME="NDI Capture Signing"
KC="$HOME/Library/Keychains/login.keychain-db"

echo "=== Постійний підпис для NDI Capture ==="
if security find-certificate -c "$NAME" "$KC" >/dev/null 2>&1; then
    echo "✅ Сертифікат «${NAME}» вже є. Нічого робити не треба."
    read -n 1 -s -r -p "Натисни будь-яку клавішу…"; exit 0
fi

TMP=$(mktemp -d)
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
O = Artem Z.
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" || { echo "❌ openssl"; exit 1; }
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/id.p12" -passout pass:ndicap || { echo "❌ pkcs12"; exit 1; }

echo "→ Імпорт у Keychain (login)…"
security import "$TMP/id.p12" -k "$KC" -P ndicap -T /usr/bin/codesign || { echo "❌ import"; exit 1; }

echo "→ Довіра для підпису коду (macOS попросить пароль від Мака)…"
security add-trusted-cert -r trustRoot -p codeSign -k "$KC" "$TMP/cert.pem" \
    || echo "⚠️  Довіру не додано — підпис усе одно спробуємо."

# test-sign a tiny copy of /usr/bin/true
cp /usr/bin/true "$TMP/t" && codesign --force --sign "$NAME" "$TMP/t" 2>"$TMP/err" \
    && echo "✅ Готово! Тепер кожна збірка підписується «${NAME}»." \
    || { echo "❌ Тестовий підпис не вдався:"; cat "$TMP/err"; }

rm -rf "$TMP"
echo ""
echo "Якщо з'явиться вікно «codesign хоче отримати доступ до ключа» — натисни «Завжди дозволяти»."
read -n 1 -s -r -p "Натисни будь-яку клавішу, щоб закрити…"
