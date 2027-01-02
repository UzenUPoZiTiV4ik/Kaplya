#!/bin/bash
# Builds build/Kaplya.app: Blood core first, then the Swift shell around it.
set -euo pipefail
cd "$(dirname "$0")"

BLOOD_VERSION="0.0.24"
BLOOD_SHA256="092cfc0b1a1b47b59e237d0ccf419a0c39ccc57e2f88b348fea947490574fac7"
BLOOD="$PWD/.toolchain/v$BLOOD_VERSION/blood"

if [ ! -x "$BLOOD" ]; then
    archive="$(mktemp -d)/blood.tar.gz"
    curl -fsSL -o "$archive" "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/blood-$BLOOD_VERSION-macos-arm64.tar.gz"
    echo "$BLOOD_SHA256  $archive" | shasum -a 256 -c -
    mkdir -p ".toolchain/v$BLOOD_VERSION"
    tar -xzf "$archive" -C ".toolchain/v$BLOOD_VERSION"
fi

mkdir -p build
(
    cd core
    "$BLOOD" test
    "$BLOOD" build kaplya --release --emit staticlib --emit-header ../build/kaplya_core.h -o ../build/libkaplya.a
)

source tools/kazakh.sh
build_kazakh

app="${KAPLYA_OUT:-build}/Kaplya.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [ ! -f build/AppIcon.icns ] || [ tools/icon.swift -nt build/AppIcon.icns ]; then
    xcrun --sdk macosx swiftc tools/icon.swift -o build/icon
    build/icon build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp app/Info.plist "$app/Contents/Info.plist"
notices="$app/Contents/Resources/Blood"
mkdir -p "$notices"
cp "$(dirname "$BLOOD")"/{LICENSE,THIRD-PARTY-NOTICES.md,UNICODE-LICENSE.txt} "$notices/"
cp -R "$kazakh/licenses/" "$app/Contents/Resources/Kazakh/"
xcrun --sdk macosx swiftc app/*.swift ${KAPLYA_EXTRA_SOURCES:-} build/libkaplya.a \
    -O -wmo -Xlinker -dead_strip -swift-version 5 -target arm64-apple-macos26.0 \
    "${kazakh_flags[@]}" \
    ${KAPLYA_SWIFT_FLAGS:-} \
    -o "$app/Contents/MacOS/Kaplya"
strip -x "$app/Contents/MacOS/Kaplya" 2>/dev/null

# With the certificate from install.sh every build counts as the same app, so macOS keeps the
# screen permission. Without it the signature is anonymous and changes with every build.
signing="$HOME/Library/Application Support/Kaplya Signing"
if [ "${KAPLYA_ADHOC:-0}" != 1 ] && [ -f "$signing/signing.keychain-db" ]; then
    security unlock-keychain -p "$(cat "$signing/password")" "$signing/signing.keychain-db"
    codesign --force --keychain "$signing/signing.keychain-db" --sign "$(cat "$signing/fingerprint")" "$app"
else
    codesign --force --sign - "$app"
fi
echo "Done: $app"
