#!/bin/bash
# Produce a standalone Apple Silicon release without using the local signing key.
set -euo pipefail
cd "$(dirname "$0")"

if ! python3 -c 'import dmgbuild' 2>/dev/null; then
    echo "Для сборки DMG установи dmgbuild: python3 -m pip install dmgbuild==1.6.5" >&2
    exit 1
fi

mkdir -p build
work="$(mktemp -d "$PWD/build/release.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/Kaplya.app"
unset KAPLYA_EXTRA_SOURCES KAPLYA_SWIFT_FLAGS
KAPLYA_ADHOC=1 KAPLYA_OUT="$work" BLOOD_NO_VERDICT_CACHE=1 ./build.sh

# Test the bridge and verify the actual linked app, not just the static library.
tests/image-text.sh
symbols="$(nm -gU "$app/Contents/MacOS/Kaplya")"
for function in text_words text_layout text_row text_hit text_selection join_lines translation_plan kk_hint kk_read kk_translate; do
    if ! grep -q " T _kaplya_${function}$" <<< "$symbols"; then
        echo "Missing Blood function in release: kaplya_$function" >&2
        exit 1
    fi
done

# The installed copy should also work for the other accounts on this Mac.
chmod -R u+rwX,go+rX,go-w "$app"
codesign --verify --strict --verbose "$app"

python3 -m dmgbuild -s tools/dmg/settings.py -D "app=$app" Kaplya "$work/Kaplya.dmg"
hdiutil verify "$work/Kaplya.dmg"
mv "$work/Kaplya.dmg" build/Kaplya.dmg
cd build
shasum -a 256 Kaplya.dmg > Kaplya.dmg.sha256
echo "Готово: build/Kaplya.dmg и build/Kaplya.dmg.sha256"
