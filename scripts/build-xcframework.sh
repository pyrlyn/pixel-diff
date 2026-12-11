#!/bin/sh
# Builds core/zig-out/CPixelDiff.xcframework (universal macOS static library + C header
# + module map) from the Zig core. It is gitignored: Package.swift uses it only when
# PIXELDIFF_LOCAL_CORE=1; consumers get the same bytes from the GitHub Release zip
# (scripts/package-release.py).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/core/zig-out/CPixelDiff.xcframework"
min_macos="14.0"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM

cd "$root/core"
for arch in aarch64 x86_64; do
    zig build -Doptimize=fast -Dtarget="$arch-macos.$min_macos" --prefix "$work/$arch"
done

mkdir -p "$work/universal/include"
lipo -create "$work/aarch64/lib/libpixeldiff.a" "$work/x86_64/lib/libpixeldiff.a" -output "$work/universal/libpixeldiff.a"
cp "$root/core/include/pixeldiff.h" "$work/universal/include/"
cat > "$work/universal/include/module.modulemap" <<'MAP'
module CPixelDiff {
    header "pixeldiff.h"
    export *
}
MAP

rm -rf "$out"
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework -library "$work/universal/libpixeldiff.a" -headers "$work/universal/include" -output "$out" >/dev/null
echo "Built $out"
