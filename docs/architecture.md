---
title: Architecture
tags:
  - pixel-diff
  - architecture
---

# Architecture

```
            +---------------------------- Zig core (core/) ----------------------------+
            | png.zig      PNG decode (all color types, bit depths, Adam7, tRNS) / encode |
            | color.zig    YIQ delta, luma, sRGB -> Lab, deltaE                           |
            | compare.zig  per-pixel classes, AA, clustering, region classification      |
            | render.zig   diff.png composite, overlay, crops, 5x7 bitmap font            |
            | html.zig     self-contained diff.html viewer                                |
            | report.zig   region descriptions, core JSON (result.json)                   |
            | root.zig     Zig API          c_api.zig  C ABI (include/pixeldiff.h)        |
            +----------------------------------------+------------------------------------+
                                                     | libpixeldiff.a (universal, macOS 14)
                                                     v
                              CPixelDiff.xcframework (SwiftPM binaryTarget: release zip, or local build)
                                                     |
            +---------------------------- Swift package -------------------------------+
            | PixelDiff        PixelImage (PNG/CGImage <-> core), PixelDiff.compare,      |
            |                  ArtifactWriter, AgentReport, SnapshotVerifier, CLI parser  |
            | PixelDiffXCTest  assertSnapshot(of: NSView / SwiftUI View / NSImage / CGImage)|
            | pixeldiff        CLI: compare, summary                                      |
            +---------------------------------------------------------------------------+
```

## Zig core

Pure Zig, standard library only. `root.zig` is the module consumed by Zig code; `c_api.zig`
exports the C ABI declared in `core/include/pixeldiff.h`:

- opaque handles `pd_image` and `pd_result`, freed with `pd_image_free` / `pd_result_free`;
- every function returns `pd_status` (`pd_status_message` gives text);
- byte outputs (`pd_buffer`) are owned by the caller and freed with `pd_buffer_free`;
- `pd_options_init` fills defaults; negative `max_diff_pixels` / `max_diff_ratio` mean unset;
- `pd_kind`, `pd_reason`, `pd_output_format`, `pd_crop_source` and `pd_png_compression` are
  stable integer enums;
- the C library uses the C allocator (it links libc); the Zig module takes an allocator.

The core JSON (`pd_result_json`, `result.json`) has sorted keys, floats rounded to 6 decimals and
`schemaVersion` 1. The Swift agent report is built from the same data.

## Packaging for SwiftPM

`scripts/build-xcframework.sh` (`moon run core:build`) builds the static library for
`aarch64-macos.14.0` and `x86_64-macos.14.0` with `-Doptimize=fast`, merges them with `lipo`, adds
the header and a `CPixelDiff` module map, and runs `xcodebuild -create-xcframework` into
`core/zig-out/CPixelDiff.xcframework` (gitignored). Debug info is stripped and only `pd_*` symbols
are exported. The build is reproducible.

`Package.swift` declares the `CPixelDiff` binary target in one of two ways:

- default (consumers): `.binaryTarget(url:checksum:)` pointing at `CPixelDiff.xcframework.zip` in
  the GitHub Release `coreVersion`;
- `PIXELDIFF_LOCAL_CORE=1` (development, CI): `.binaryTarget(path: "core/zig-out/CPixelDiff.xcframework")`.

`scripts/package-release.py` zips the XCFramework deterministically and prints the checksum.
`release/CPixelDiff.sources.sha256` stores a hash of the Zig version and every core source from
which `coreChecksum` was computed; `moon run core:check-stamp` fails when `core/` changed without a
refresh. See [[releasing]].

## Root Zig package

`build.zig` and `build.zig.zon` at the repository root forward to `core/` and re-export the
`pixeldiff` module and static library, so `zig fetch --save git+https://github.com/pyrlyn/pixel-diff`
works. The root manifest lists only the core files in `paths`.

## Moon

`.moon/workspace.yml` declares the projects `core` (Zig) and `swift`. `swift` depends on `core`,
and its tasks depend on `^:build`, so `moon run swift:test` first makes sure the XCFramework is
up to date. Zig and Moon versions are pinned in `mise.toml`.

## Swift package

- `PixelImage` decodes PNG through the core. Files with a non-sRGB ICC profile (for example
  Display P3) go through ImageIO and are converted to sRGB first; `CGImage` inputs are drawn into
  an sRGB bitmap and un-premultiplied.
- `PixelDiff.compare` validates options and returns a `Comparison` (result plus rendering).
- `ArtifactWriter` writes the artifact folder; `clean()` removes only files it owns.
- `SnapshotVerifier` holds the baseline logic (record, missing baseline, compare) without XCTest,
  so it is unit-tested directly.
- `DiffOutputFormat.resolve(parameter:cliValue:environment:)` implements the format priority.
