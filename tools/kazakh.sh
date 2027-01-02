#!/bin/bash
# Sourced by build.sh and the Swift tests. Only the two data files are downloaded at runtime.
kazakh="$PWD/.toolchain/kazakh"
kazakh_flags=(
    -I build -I "$kazakh/include" -import-objc-header app/Kaplya.h
    -L "$kazakh/lib" -lllama -lggml -lggml-cpu -lggml-base -ltesseract -lleptonica
    -lc++ -lz -framework Accelerate
)

build_kazakh() (
    set -euo pipefail
    if [[ "$kazakh/ready" -nt tools/kazakh.sh ]]; then return; fi
    command -v cmake >/dev/null || { echo 'Для сборки нужен CMake: brew install cmake' >&2; exit 1; }
    mkdir -p "$kazakh/licenses"
    cd "$kazakh"

    build_library() {
        local repo="$1" version="$2" hash="$3" name="${1##*/}-$2"
        shift 3
        if [[ ! -f "$name.tar.gz" ]]; then
            curl -fsSL --retry 2 -o "$name.part" "https://codeload.github.com/$repo/tar.gz/refs/tags/$version"
            mv "$name.part" "$name.tar.gz"
        fi
        echo "$hash  $name.tar.gz" | shasum -a 256 -c -
        mkdir -p "$name"
        tar xzf "$name.tar.gz" -C "$name" --strip-components=1
        cmake -S "$name" -B "$name-build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
            -DCMAKE_INSTALL_PREFIX="$kazakh" -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 "$@"
        cmake --build "$name-build" --parallel "$(sysctl -n hw.ncpu)"
        cmake --install "$name-build"
    }

    # The reader passes raw grayscale pixels, not files. No third-party image codecs or network support.
    build_library DanBloomberg/leptonica 1.85.0 c01376bce0379d4ea4bc2ec5d5cbddaa49e2f06f88242619ab8c059e21adf233 \
        -DENABLE_{PNG,GIF,JPEG,TIFF,WEBP,OPENJPEG}=OFF
    build_library tesseract-ocr/tesseract 5.5.2 6235ea0dae45ea137f59c09320406f5888383741924d98855bd2ce0d16b54f21 \
        -DCMAKE_PREFIX_PATH="$kazakh" -DBUILD_TRAINING_TOOLS=OFF -DGRAPHICS_DISABLED=ON \
        -DDISABLED_LEGACY_ENGINE=OFF -DDISABLE_{TIFF,ARCHIVE,CURL}=ON
    build_library ggml-org/llama.cpp b13868 46ecd742811dcd96a8521e34dc624162bdc21b09fe5e0186be9096bdf64de52c \
        -DLLAMA_BUILD_{COMMON,TOOLS,TESTS,EXAMPLES,SERVER,APP}=OFF -DGGML_{METAL,BLAS,OPENMP,NATIVE}=OFF \
        -DGGML_CPU_ARM_ARCH=armv8.4-a+dotprod

    cp leptonica-1.85.0/leptonica-license.txt licenses/
    cp tesseract-5.5.2/LICENSE licenses/Tesseract-Apache-2.0.txt
    cp llama.cpp-b13868/LICENSE licenses/llama.cpp.txt
    touch ready
)
