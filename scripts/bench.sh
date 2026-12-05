#!/bin/sh
# Benchmark: compares a 2560x1600 sample pair with the release CLI and prints timings.
# Usage: scripts/bench.sh [runs]
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
runs=${1:-5}
work="$root/build/bench"
mkdir -p "$work"
cd "$root"
python3 scripts/make-sample-images.py "$work" --size 2560x1600 >/dev/null
PIXELDIFF_LOCAL_CORE=1 swift build -c release --product pixeldiff >/dev/null
for format in png html; do
    i=0
    while [ "$i" -lt "$runs" ]; do
        .build/release/pixeldiff compare "$work/expected.png" "$work/actual.png" --out "$work/out-$format" --format "$format" --timing 2>&1 >/dev/null | sed "s/^/$format: /"
        i=$((i + 1))
    done
done
