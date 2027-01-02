#!/bin/bash
# Run after ./build.sh. Uses its own settings and never touches the shortcut of the installed app.
set -euo pipefail
cd "$(dirname "$0")/.."

sources=()
for file in app/*.swift; do
    if [ "$file" != app/main.swift ]; then sources+=("$file"); fi
done

source tools/kazakh.sh
xcrun swiftc -swift-version 5 "${kazakh_flags[@]}" \
    "${sources[@]}" tests/ShortcutTests.swift build/libkaplya.a -o build/ShortcutTests
build/ShortcutTests
