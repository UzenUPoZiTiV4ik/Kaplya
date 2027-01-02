#!/bin/bash
# Run after ./build.sh, with the local Kazakh pack installed.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/kazakh.sh
sources=()
for file in app/*.swift; do
    if [ "$file" != app/main.swift ]; then sources+=("$file"); fi
done

xcrun swiftc -O -wmo -swift-version 5 "${kazakh_flags[@]}" \
    "${sources[@]}" tests/KazakhBench.swift build/libkaplya.a -o build/KazakhBench
build/KazakhBench "$@"
