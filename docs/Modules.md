---
title: Modules
tags:
  - pixel-diff
  - module
---

# Modules

A map of the code: what each part is for, where it starts and what it depends on. The big picture
is in [[architecture]].

```mermaid
flowchart TD
    core["Zig core (core/src)"] -->|"C ABI, libpixeldiff.a"| xc["CPixelDiff.xcframework"]
    xc --> lib["PixelDiff (Swift library)"]
    lib --> xctest["PixelDiffXCTest"]
    lib --> cli["pixeldiff CLI"]
    core -->|"Zig module pixeldiff"| zig["Zig consumers"]
```

## Zig core

Path: [core/](../core). Package name `pixeldiff`, built by [core/build.zig](../core/build.zig).
Depends only on the Zig standard library. It performs no I/O: callers pass bytes and pixels in
and get bytes back.

The build defines two artifacts from the same sources:

- the Zig module `pixeldiff` with root [core/src/root.zig](../core/src/root.zig), which takes an
  allocator and does not need libc;
- the static library `pixeldiff` with root [core/src/c_api.zig](../core/src/c_api.zig), which
  uses the C allocator, links libc and installs `pixeldiff.h`.

| File | Purpose | Main entry points |
|------|---------|-------------------|
| `root.zig` | Public Zig API: re-exports the modules and types below | `comparePng`, `renderDiffPng`, `OutputFormat` (`parse`, `resolve`), `version` |
| `c_api.zig` | C ABI exports declared in [core/include/pixeldiff.h](../core/include/pixeldiff.h) | `pd_compare`, `pd_image_*`, `pd_result_*`, `pd_buffer_free` |
| `image.zig` | RGBA8 image buffer shared by every part of the core | `Image`, `Rgba` |
| `png.zig` | PNG codec on `std.compress.flate`. Decodes every standard color type and bit depth, palettes, tRNS and Adam7; encodes non-interlaced RGBA8 with no ancillary chunks | `decode`, `encode`, `Level` |
| `color.zig` | YIQ pixel delta, luma, sRGB to Lab, CIE76 deltaE | `delta`, `maxDeltaFor`, `toLab`, `deltaE` |
| `compare.zig` | Per-pixel classes, anti-aliasing test, clustering, region classification | `compare`, `Options`, `Result`, `Region`, `Kind`, `Reason` |
| `render.zig` | The Expected, Actual and Diff composite, the overlay used by the HTML viewer, region crops | `composite`, `diffPanel`, `overlay`, `crop`, `Style` |
| `font.zig` | Built-in 5x7 bitmap font for labels on diff images | `glyph`, `textWidth` |
| `html.zig` | Self-contained HTML viewer with images embedded as data URIs | `renderHtml` |
| `report.zig` | Region descriptions and the deterministic result JSON; holds the version string | `describe`, `writeResult`, `resultJson`, `version`, `schema_version` |
| `tests.zig` | Behavioural tests of the comparison pipeline on synthetic images | run by `zig build test` |

[core/bench/main.zig](../core/bench/main.zig) is the `pixeldiff-bench` executable behind
`zig build bench`. The comparison rules are described in [[algorithm]].

## Root Zig package

Files: [build.zig](../build.zig), [build.zig.zon](../build.zig.zon). Package name `pixel_diff`.
It declares `core/` as a path dependency and re-exports the `pixeldiff` module and the static
library, so the repository root can be fetched with `zig fetch`. Its `paths` list contains only
the root build files, the core build files, `core/src`, `core/include` and `README.md`.

## CPixelDiff (binary target)

The core reaches Swift as `CPixelDiff.xcframework`: an arm64 static library (Apple silicon only)
with `pixeldiff.h` and a module map. [Package.swift](../Package.swift) takes it from the GitHub
Release of `coreVersion` (URL plus checksum) or, when `PIXELDIFF_LOCAL_CORE=1`, from
`core/zig-out/CPixelDiff.xcframework` built by
[scripts/build-xcframework.sh](../scripts/build-xcframework.sh). See
[[architecture#Packaging for SwiftPM]] and [[releasing]].

## PixelDiff (Swift library)

Path: [swift/Sources/PixelDiff](../swift/Sources/PixelDiff). Depends on `CPixelDiff` and
Foundation, CoreGraphics and ImageIO.

| File | Purpose |
|------|---------|
| `Comparison.swift` | `PixelDiff.compare(expected:actual:options:)` for `PixelImage` or file URLs, option validation, and `Comparison` with `diffPNG`, `diffHTML`, `coreJSON` and `cropPNG` |
| `PixelImage.swift` | `PixelImage`: an RGBA8 sRGB image owned by the core; built from RGBA bytes, PNG data, a `CGImage` or a file (`load(contentsOf:)`); `pngData`, `makeCGImage` |
| `Types.swift` | Value types: `CompareOptions`, `CompareResult`, `DiffRegion`, `DiffKind`, `FailureReason`, `PixelRect`, `PixelSize`, `RGBAColor` |
| `Errors.swift` | `PixelDiffError` |
| `OutputFormat.swift` | `DiffOutputFormat` (`png`, `html`, `both`) and `resolve(parameter:cliValue:environment:)` |
| `SnapshotEnvironment.swift` | Names and parsing of the `PIXELDIFF_*` and `CI` environment variables; default output directory `build/pixeldiff` |
| `SnapshotVerifier.swift` | Baseline logic without XCTest: `location`, `verify`, `BaselinePolicy` (`automatic`, `readOnly`), `Outcome` (`matched`, `recorded`, `blocked`, `failed`) |
| `ArtifactWriter.swift` | Writes the artifact folder (`write`, `writeMissingBaseline`), removes its own files (`clean`), `ComparisonContext`, `ArtifactPaths` |
| `AgentReport.swift` | The `agent-report.json` model and its Markdown rendering |
| `AgentSummary.swift` | `agent-summary.json` and `agent-summary.md`: an index of every report under an artifact root |
| `CommandLine.swift` | `CLIParser`, `CLICommand`, `CompareArguments`, `CLIExitCode`: argument parsing for the CLI, kept in the library so it is unit-tested |

## PixelDiffXCTest

File: [swift/Sources/PixelDiffXCTest/AssertSnapshot.swift](../swift/Sources/PixelDiffXCTest/AssertSnapshot.swift).
Depends on `PixelDiff`, AppKit, SwiftUI and XCTest.

- `SnapshotRenderer.image(of:appearance:scale:)` renders an `NSView` or a SwiftUI view offscreen.
- Four `XCTestCase.assertSnapshot(of:named:...)` overloads (for `NSView`, SwiftUI `View`,
  `NSImage`, `CGImage`) call `SnapshotVerifier.verify` and report a failed or blocked outcome
  with `XCTFail`.

Usage is described in [[snapshot-testing]].

## PixelDiffCLI

File: [swift/Sources/PixelDiffCLI/PixelDiffCommand.swift](../swift/Sources/PixelDiffCLI/PixelDiffCommand.swift).
The `pixeldiff` executable. It parses arguments with `CLIParser`, loads both images, compares
them, writes artifacts through `ArtifactWriter` and maps the outcome to an exit code. Commands
and flags are in [[Usage#Command-line tool]].

## PixelDiffTests

Path: [swift/Tests/PixelDiffTests](../swift/Tests/PixelDiffTests). Depends on `PixelDiff` and
`PixelDiffXCTest`. `__Snapshots__/` holds the baselines of `ExampleSnapshotTests` and is excluded
from the test target's sources. The byte-exact golden outputs live in the shared
[fixtures/](../fixtures) folder (see [[#Shared fixtures]]); `RegressionTests.swift` covers the
defects fixed in the audit.
`SchemaCheck.swift` is a small JSON Schema checker used to validate reports against
[agent-report.schema.json](agent-report.schema.json). See [[Build#Tests]].

## Kotlin library

Path: [kotlin/](../kotlin), a standalone Gradle build with one module, `pixeldiff`. Full guide:
[[kotlin]].

| Path | Contents |
|------|----------|
| `pixeldiff/src/commonMain` | The public API: `PixelImage`, `PixelDiff`, `Comparison`, `CompareOptions`, result and value types, `DiffOutputFormat`, the sealed `PixelDiffException`; `internal/Core.kt` (`expect object Core`, one function per C ABI call) and `internal/NativeRef.kt` (handle lifetime) |
| `pixeldiff/src/nativeMain` | `Core.native.kt`: the C ABI through cinterop (`src/nativeInterop/cinterop/pixeldiff.def`) |
| `pixeldiff/src/jvmMain` | `Jni.kt` (external functions), `NativeLoader.kt` (extracts and loads the JNI library, checks its ABI), `Core.jvm.kt` |
| `pixeldiff/src/*Test` | Common tests run on every target, JVM-only loader, concurrency and docs tests |
| `native/build.zig` | `zig build static` (archive for cinterop) and `zig build jni` (JNI library) per target |
| `native/pixeldiff_jni.c` | The JNI shim: converts arrays and handles, no logic of its own |
| `gradle/verification-metadata.xml` | SHA-256 of every Gradle download |

## C example

[examples/c/compare.c](../examples/c/compare.c) compares two PNG files through the C ABI, prints
the regions and writes the diff image; [examples/c/build.zig](../examples/c/build.zig) links it
with the core and `zig build test` checks it against the shared fixtures. See [[c-abi]].

## Shared fixtures

[fixtures/sample](../fixtures/sample) holds the sample pair and
[fixtures/golden](../fixtures/golden) the expected `sample-diff.png` and `sample-result.json`. The
Swift tests, the Kotlin tests on every target and the C example must reproduce them byte for byte.

## Scripts

| File | Purpose |
|------|---------|
| [scripts/build-xcframework.sh](../scripts/build-xcframework.sh) | Builds the core for `aarch64-macos.14.0` and creates the XCFramework |
| [scripts/kotlin-linux-test.sh](../scripts/kotlin-linux-test.sh) | Runs the Kotlin/Native and JVM tests in Linux containers (arm64, or amd64 through Rosetta); see [[platforms]] |
| [scripts/package-release.py](../scripts/package-release.py) | Zips the XCFramework reproducibly, prints the checksum; `--update-manifest` and `--verify` modes |
| [scripts/check-release-stamp.sh](../scripts/check-release-stamp.sh) | Compares a hash of the pinned Zig version and the core sources with [release/CPixelDiff.sources.sha256](../release/CPixelDiff.sources.sha256) |
| [scripts/make-sample-images.py](../scripts/make-sample-images.py) | Writes a sample `expected.png` and `actual.png` pair |
| [scripts/bench.sh](../scripts/bench.sh) | End-to-end CLI timings on a 2560x1600 sample pair |

## CI definition

[ci/pipeline.cue](../ci/pipeline.cue) is the source of the pipeline.
[ci/generate.sh](../ci/generate.sh) renders it to `.circleci/config.yml` and
[ci/check.sh](../ci/check.sh) verifies that the checked-in file is current. See [[Build#CI]].
