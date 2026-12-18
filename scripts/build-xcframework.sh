#!/bin/sh
# Builds core/zig-out/CPixelDiff.xcframework (arm64 macOS static library + C header
# + module map) from the Zig core; Intel Macs are not supported. It is gitignored:
# Package.swift uses it only when PIXELDIFF_LOCAL_CORE=1; consumers get the same bytes
# from the GitHub Release zip (scripts/package-release.py).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/core/zig-out/CPixelDiff.xcframework"
min_macos="14.0"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM

cd "$root/core"
zig build -Doptimize=fast -Dtarget="aarch64-macos.$min_macos" --prefix "$work/aarch64"

mkdir -p "$work/aarch64/include"
cp "$root/core/include/pixeldiff.h" "$work/aarch64/include/"
cat > "$work/aarch64/include/module.modulemap" <<'MAP'
module CPixelDiff {
    header "pixeldiff.h"
    export *
}
MAP

rm -rf "$out"
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework -library "$work/aarch64/lib/libpixeldiff.a" -headers "$work/aarch64/include" -output "$out" >/dev/null
echo "Built $out"
