#!/bin/sh
# Verifies that Artifacts/CPixelDiff.xcframework was built from the current core
# sources by comparing a SHA-256 stamp of core/ inputs and the pinned Zig version.
# With --write, refreshes the stamp instead (called by build-xcframework.sh).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
stamp="$root/Artifacts/CPixelDiff.sources.sha256"
cd "$root"
current=$(
    {
        grep -E '^zig *=' mise.toml
        find core/src core/include core/build.zig core/build.zig.zon -type f | LC_ALL=C sort | xargs shasum -a 256
    } | shasum -a 256 | cut -d' ' -f1
)
if [ "${1:-}" = "--write" ]; then
    echo "$current" > "$stamp"
    exit 0
fi
if [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$current" ]; then
    echo "Artifacts/CPixelDiff.xcframework is stale: run scripts/build-xcframework.sh (or: moon run core:build)" >&2
    exit 1
fi
echo "CPixelDiff.xcframework matches core sources"
