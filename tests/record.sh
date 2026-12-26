#!/bin/bash
# Plays the main scenario in a normal window and saves frames of that window only.
# Usage: tests/record.sh [PICTURE.png]. The text in the clipboard is put back afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
picture="${1:?give a picture with some text}"
folder="$(mktemp -d)"
KAPLYA_OUT="$folder" KAPLYA_EXTRA_SOURCES=tests/Autoplay.swift KAPLYA_SWIFT_FLAGS="-D TEST_BUILD" ./build.sh
mkdir "$folder/frames"
clipboard="$(pbpaste; echo x)"
KAPLYA_FRAMES="$folder/frames" "$folder/Kaplya.app/Contents/MacOS/Kaplya" --demo "$picture"
printf %s "${clipboard%x}" | pbcopy
echo "Frames: $folder/frames"
