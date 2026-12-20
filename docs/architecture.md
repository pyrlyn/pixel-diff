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
            +---------------+-----------------------------+----------------------------+
                            |                             |
     libpixeldiff.a (macOS 14 arm64)        kotlin/native/build.zig (one build per target)
                            |                     |                          |
          CPixelDiff.xcframework          libpixeldiff.a              libpixeldiff_jni.{dylib,so}
          (SwiftPM binaryTarget)          + cinterop (K/N klib)       = core + pixeldiff_jni.c
                            |                     |                          |
     +------ Swift package ------+   +--------- Kotlin Multiplatform (kotlin/) ---------+
     | PixelDiff, PixelDiffXCTest, |  | commonMain: PixelImage, PixelDiff, Comparison,   |
     | pixeldiff CLI               |  |   CompareOptions, errors, NativeRef lifetimes   |
     +-----------------------------+  | nativeMain: cinterop    jvmMain: JNI + loader    |
                                      +--------------------------------------------------+
```

## Zig core

Pure Zig, standard library only. `root.zig` is the module consumed by Zig code; `c_api.zig`
exports the C ABI declared in `core/include/pixeldiff.h`:

- opaque handles `pd_image` and `pd_result`, freed with `pd_image_free` / `pd_result_free`;
- every function returns `pd_status` (`pd_status_message` gives text);
- byte outputs (`pd_buffer`) are owned by the caller and freed with `pd_buffer_free`;
- `pd_options_init` fills defaults; negative `max_diff_pixels` / `max_diff_ratio` mean unset;
- images and the comparison canvas are limited to `16384 * 16384` pixels, which keeps every size
  computation in the renderers inside 32 bits;
- `pd_kind`, `pd_reason`, `pd_output_format`, `pd_crop_source` and `pd_png_compression` are
  stable integer enums;
- the C library uses the C allocator (it links libc); the Zig module takes an allocator.

The full contract (ownership, status codes, thread safety, stability): [c-abi.md](c-abi.md).

The core JSON (`pd_result_json`, `result.json`) has sorted keys, floats rounded to 6 decimals and
`schemaVersion` 1. The Swift agent report is built from the same data.

## Packaging for SwiftPM

`scripts/build-xcframework.sh` (`moon run core:build`) builds the static library for
`aarch64-macos.14.0` with `-Doptimize=fast` (Intel Macs are not supported), adds the header and a
`CPixelDiff` module map, and runs `xcodebuild -create-xcframework` into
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

## Kotlin Multiplatform

`kotlin/` is a Gradle build with one library module, `kotlin/pixeldiff`
([kotlin.md](kotlin.md)). All public types are in `commonMain`; the only platform code is
`internal expect object Core`, which mirrors the C ABI one function at a time:

- **Kotlin/Native** (`nativeMain`): cinterop on `pixeldiff.h`. `kotlin/native/build.zig` builds
  `libpixeldiff.a` from `core/src/c_api.zig` for each target with Zig's compiler-rt bundled
  (Kotlin/Native's linker does not provide it); the cinterop klib embeds the archive, so consumers
  need no extra files.
- **JVM** (`jvmMain`): `kotlin/native/pixeldiff_jni.c` is a JNI shim that only converts arrays and
  handles; it is linked with the core into `libpixeldiff_jni` per platform and packed into the jar
  under `dev/pyrlyn/pixeldiff/native/<os>-<arch>/`. `NativeLoader` extracts and loads it once and
  checks its ABI version. Summaries and regions cross JNI as `long[]` / `double[]` with a layout
  shared by `pixeldiff_jni.c` and `Jni.kt`.
- Native handles travel as `Long`. `NativeRef` counts active calls and frees a handle exactly once,
  after the last call returns, whether `close()` or a cleaner gets there first.

Gradle runs every Zig build from the host (cross-compiling Linux from macOS), so one machine
produces all artifacts. Supported and tested targets: [platforms.md](platforms.md).

## Shared fixtures

`fixtures/sample/{expected,actual}.png` and `fixtures/golden/sample-{diff.png,result.json}` are
read by the Swift tests, the Kotlin tests on every target and `examples/c`. All of them must
produce the golden files byte for byte, which is how the bindings are checked against each other.
Re-record with `PIXELDIFF_LOCAL_CORE=1 PIXELDIFF_RECORD=1 swift test --filter ArtifactWriterTests` after an intended
change in the core output.
