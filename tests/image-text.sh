#!/bin/bash
# Run after ./build.sh. Use the actual canvas but a private clipboard.
set -euo pipefail
cd "$(dirname "$0")/.."

sources=()
for file in app/*.swift; do
    if [ "$file" != app/main.swift ]; then sources+=("$file"); fi
done

source tools/kazakh.sh
xcrun swiftc -swift-version 5 "${kazakh_flags[@]}" \
    "${sources[@]}" tests/ImageTextTests.swift build/libkaplya.a -o build/ImageTextTests
build/ImageTextTests
