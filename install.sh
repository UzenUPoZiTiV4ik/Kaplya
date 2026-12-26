#!/bin/bash
# Builds Kaplya and puts it into /Applications. Run it again to update: the screen permission stays.
set -euo pipefail
cd "$(dirname "$0")"

# A certificate of our own, made once. It lives in its own keychain, not in the login one, is
# trusted by nobody else and only tells macOS that all builds are the same app.
signing="$HOME/Library/Application Support/Kaplya Signing"
if [ ! -f "$signing/fingerprint" ]; then
    rm -rf "$signing"
    mkdir -p "$signing"
    chmod 700 "$signing"
    umask 077
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    openssl rand -hex 24 > "$signing/password"
    password="$(cat "$signing/password")"
    cat > "$work/certificate.cnf" <<'EOF'
[req]
distinguished_name = name
x509_extensions = usage
prompt = no
[name]
CN = Kaplya Local Signing
[usage]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/certificate.cnf" \
        -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/certificate.pem" -out "$work/identity.p12" -passout "pass:$password"
    keychain="$signing/signing.keychain-db"
    security create-keychain -p "$password" "$keychain"
    security set-keychain-settings "$keychain"
    security unlock-keychain -p "$password" "$keychain"
    security import "$work/identity.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign > /dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
    /usr/bin/openssl x509 -in "$work/certificate.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$signing/fingerprint"
fi

./build.sh

target="/Applications/Kaplya.app"
if [ -e "$target" ] && [ "$(defaults read "$target/Contents/Info" CFBundleIdentifier)" != "local.kaplya.screenshot" ]; then
    echo "$target belongs to another app, not touching it" >&2
    exit 1
fi
pkill -x Kaplya || true
sleep 1
rm -rf "$target"
ditto build/Kaplya.app "$target"
rm -rf build/Kaplya.app # one copy is enough, two confuse macOS
open "$target"
echo "Installed: $target"
