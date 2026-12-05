#!/bin/sh
# Render into a temporary directory first; a failed CUE export must never truncate checked-in files.
# Usage: ci/generate.sh [--check]   (needs cue from mise.toml: `mise exec -- ci/generate.sh`)
set -eu
cd "$(dirname "$0")/.."
mode=${1:-write}
case "$mode" in write|--check) ;; *) echo "Usage: $0 [--check]" >&2; exit 2 ;; esac
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
cue export ./ci -e manifest --out text > "$tmp/manifest"
count=0
paths=
while read -r path expr || [ -n "${path:-}" ]; do
    [ -n "$path" ] && [ -n "$expr" ] || { echo "Invalid output manifest" >&2; exit 1; }
    case "$path" in .circleci/config.yml) ;; *) echo "Unexpected output: $path" >&2; exit 1 ;; esac
    [ ! -e "$tmp/$path" ] || { echo "Duplicate output: $path" >&2; exit 1; }
    mkdir -p "$tmp/$(dirname "$path")"
    {
        echo "# Generated from ci/pipeline.cue by ci/generate.sh. Do not edit."
        cue export ./ci -e "$expr" --out yaml
    } > "$tmp/$path"
    paths="$paths $path"
    count=$((count + 1))
done < "$tmp/manifest"
[ "$count" -eq 1 ] || { echo "Expected exactly one CI output" >&2; exit 1; }
for path in $paths; do
    if [ "$mode" = "--check" ]; then
        if ! cmp -s "$tmp/$path" "$path"; then
            echo "Generated configuration is stale: $path (run ci/generate.sh)" >&2
            exit 1
        fi
    else
        mkdir -p "$(dirname "$path")"
        cp "$tmp/$path" "$path"
    fi
done
