#!/bin/sh
# Fails when core/ changed after the release metadata in Package.swift was last refreshed.
# release/CPixelDiff.sources.sha256 holds a SHA-256 stamp of the pinned Zig version and every file
# the prebuilt core is built from. It is rewritten by `scripts/package-release.py --update-manifest`
# together with the checksum in Package.swift, so a core change cannot ship with a stale checksum.
# With --write, refreshes the stamp instead.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
stamp="$root/release/CPixelDiff.sources.sha256"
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
    echo "core/ changed since the release checksum in Package.swift was computed." >&2
    echo "Bump coreVersion in Package.swift if the version is already released, then run: moon run core:release-update" >&2
    exit 1
fi
echo "release stamp matches core sources"
