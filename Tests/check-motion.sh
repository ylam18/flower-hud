#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=$1
base=fcf9a0d86a86eb1430824f3816a2d8af8dd9f652
mkdir -p .build
scratch=$(mktemp -d .build/flower-motion.XXXXXX)
trap 'rm -rf "$scratch"' EXIT

rollback() {
    local installed=/Applications/Flower.app/Contents/MacOS/Flower
    local baseline="$scratch/baseline"
    mkdir "$baseline"
    shasum -a 256 "$installed" Flower.zip > "$scratch/before"
    cat "$scratch/before"
    git archive "$base" -- 'Sources/FlowerHUD/*.swift' | tar -xf - -C "$baseline"
    echo "Building tracked Swift baseline $base"
    xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx13.0 \
        $(find "$baseline/Sources" -name '*.swift') -o "$scratch/Flower"
    xcrun lipo -archs "$scratch/Flower"
    xcrun lipo "$scratch/Flower" -verify_arch arm64
    shasum -a 256 "$installed" Flower.zip > "$scratch/after"
    cat "$scratch/after"
    cmp "$scratch/before" "$scratch/after"
    echo 'PASS rollback, installed Flower and tracked ZIP unchanged'
}

case "$mode" in
    rollback) rollback; exit ;;
    selection|lifetime|discovery|previews|icons|bench|smoke|full) ;;
    *) echo "Unknown test mode $mode" >&2; exit 2 ;;
esac

# Reuse exactly matching optimized test binaries between targeted invocations.
sources=($(find Sources/FlowerHUD -name '*.swift' ! -name main.swift | LC_ALL=C sort) Tests/FlowerMotion.swift)
key=$( { xcrun swiftc -version 2>&1; xcrun --show-sdk-path; shasum -a 256 "$0" "${sources[@]}"; } | shasum -a 256 | cut -d' ' -f1)
bin=".build/flower-motion-$key"
if [[ ! -x "$bin" ]]; then
    xcrun swiftc -O -whole-module-optimization -num-threads 4 -swift-version 5 -target arm64-apple-macosx13.0 \
        "${sources[@]}" -o "$scratch/motion"
    mv "$scratch/motion" "$bin"
fi
echo "Optimized arm64 test executable, inputs $key"
output="${FLOWER_MOTION_OUTPUT:-.build/motion-renders}"
if [[ $mode == full ]]; then
    bash -n Tests/check-motion.sh
    git diff --check
    for group in selection lifetime discovery previews icons bench smoke; do
        "$bin" "$group" "$output"
    done
    rollback
    for arch in arm64 x86_64; do
        xcrun swiftc -O -swift-version 5 -target "$arch-apple-macosx13.0" \
            $(find Sources/FlowerHUD -name '*.swift') -o "$scratch/Flower-$arch"
        xcrun lipo -archs "$scratch/Flower-$arch"
        xcrun lipo "$scratch/Flower-$arch" -verify_arch "$arch"
    done
else
    "$bin" "$mode" "$output"
fi
