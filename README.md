<h1><picture><source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg"><img src="assets/logo.svg" width="32" height="32" align="absmiddle" alt=""></picture> pixel-diff</h1>

[![CI](https://github.com/pyrlyn/pixel-diff/actions/workflows/ci.yml/badge.svg)](https://github.com/pyrlyn/pixel-diff/actions/workflows/ci.yml)

## Installation

The steps below are also in [docs/Status.md](docs/Status.md), which the project site uses.

### Swift package or Xcode project (macOS 14+)

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/pyrlyn/pixel-diff", from: "0.1.1"),
],
targets: [
    .testTarget(
        name: "AppTests",
        dependencies: [.product(name: "PixelDiffXCTest", package: "pixel-diff")]
    ),
]
```

In an Xcode project: File > Add Package Dependencies, enter the URL, add `PixelDiffXCTest` to the
test target. Consumers do not need Zig: the core ships as the prebuilt
`CPixelDiff.xcframework.zip` asset of the GitHub Release and is verified by the checksum in
`Package.swift`. See [snapshot testing](docs/snapshot-testing.md).

### Zig

```sh
zig fetch --save git+https://github.com/pyrlyn/pixel-diff#0.1.1
```

```zig
const pixeldiff = b.dependency("pixel_diff", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("pixeldiff", pixeldiff.module("pixeldiff"));
// or link the C ABI static library: exe.root_module.linkLibrary(pixeldiff.artifact("pixeldiff"));
```

The root `build.zig` forwards to `core/`, so the repository root is a valid Zig package.

### Kotlin

The Kotlin library is not part of the 0.1.1 release. It is on `main` only and is not published to
Maven Central; see [docs/kotlin.md](https://github.com/pyrlyn/pixel-diff/blob/main/docs/kotlin.md).

Screenshot comparison for visual regression tests. A portable **Zig core** (PNG codec, comparison,
region classification, diff rendering, reports) with a C ABI, a **Swift package** for macOS
(wrapper, XCTest `assertSnapshot`, `pixeldiff` CLI) and a **Kotlin Multiplatform library** (JVM and
Kotlin/Native) on the same core. When a snapshot fails you get:

- `diff.png`: Expected | Actual | Diff panels with numbered contours around every changed region;
- `diff.html` (optional): a self-contained viewer with side-by-side, slider, onion-skin and diff
  modes, synced zoom and pan, pixelated rendering and a clickable region list;
- `agent-report.json` / `.md`: a deterministic report for coding agents with coordinates, the
  kind of every change (color change, shift by dx/dy, added, removed, resize, ...), hex colors and
  ready-to-run rerun and update-baseline commands.

```
FAIL pixelsDiffer: 5344 px (4.4533%), 2 region(s)
  #1 colorChange Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 120x40 px region at (40, 110).
  #2 shift Content moved by (4, 2) px within a 64x42 px region at (240, 180).
```

No third-party runtime dependencies: the core uses only the Zig standard library (its own PNG
decoder and encoder on `std.compress.flate`), the Swift package only Apple frameworks, the Kotlin
library only the Kotlin standard library. Every binding returns byte-identical results for the same
input; the shared fixtures in `fixtures/` check that.

## Repository layout

| Path | What |
|------|------|
| `core/` | Zig package: `src/` (library + C ABI), `include/pixeldiff.h`, `bench/`, `build.zig(.zon)` |
| `Package.swift` | Swift package (at the root so it can be added by Git URL) |
| `swift/Sources/PixelDiff` | Swift wrapper: `PixelImage`, `PixelDiff.compare`, artifacts, agent report |
| `swift/Sources/PixelDiffXCTest` | `assertSnapshot` for `NSView`, SwiftUI views, `NSImage`, `CGImage` |
| `swift/Sources/PixelDiffCLI` | `pixeldiff` command-line tool |
| `swift/Tests/PixelDiffTests` | Swift tests and example snapshot tests |
| `kotlin/` | Kotlin Multiplatform library (`pixeldiff/`) and the native build for it (`native/`: Zig build, JNI shim) |
| `fixtures/` | Sample images and golden outputs shared by the Swift, Kotlin and C tests |
| `examples/c/` | A complete C program on the C ABI, built and checked with `zig build test` |
| `release/` | Source stamp that ties the release checksum in `Package.swift` to `core/` |
| `LICENSE` | Apache License 2.0 |
| `ci/cue/`, `.github/workflows/` | CI in CUE and generated GitHub Actions workflows (leave `website.yml` alone) |
| `build.zig`, `build.zig.zon` | Root Zig package that forwards to `core/` (for `zig fetch`) |
| `scripts/` | XCFramework build, release packaging and checks, sample images, benchmark |
| `docs/` | Architecture, C ABI, Kotlin, platforms, algorithm, snapshot testing, agent report, releasing, troubleshooting |
| `plan/` | Tasks |
| `.moon/`, `core/moon.yml`, `swift/moon.yml` | [Moon](https://moonrepo.dev) tasks |
| `mise.toml` | Pinned tools: Zig 0.17.1, Moon 2.6.1, CUE 0.18.0 |

## Use from a Swift package or Xcode project (macOS 14+)

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/pyrlyn/pixel-diff", from: "0.2.0"),
],
targets: [
    .testTarget(
        name: "AppTests",
        dependencies: [.product(name: "PixelDiffXCTest", package: "pixel-diff")]
    ),
]
```

In an Xcode project: File > Add Package Dependencies, enter the URL, add `PixelDiffXCTest` to the
test target. Consumers do not need Zig: the core ships as a prebuilt arm64 static library in
`CPixelDiff.xcframework.zip`, attached to the GitHub Release of each version and verified by the
checksum in `Package.swift`. Apple silicon only; Intel Macs are not supported.

```swift
import PixelDiffXCTest
import XCTest

final class CardTests: XCTestCase {
    @MainActor
    func testCard() {
        assertSnapshot(of: CardView(), named: "card", appearance: .dark)
    }
}
```

The first run records `__Snapshots__/CardTests/card.png` next to the test file (in CI a missing
baseline fails instead). Later runs compare against it. On failure the message points at
`build/pixeldiff/CardTests/card/diff.png` and `agent-report.json`. Re-record with
`PIXELDIFF_RECORD=1`. See [docs/snapshot-testing.md](docs/snapshot-testing.md).

For human-reviewed references, pass `baselinePolicy: .readOnly` to `assertSnapshot` or
`SnapshotVerifier.verify`. Missing baselines produce a **blocked** report and fail the XCTest
assertion. Recording is disabled even with `PIXELDIFF_RECORD=1`. See the
[read-only workflow](docs/snapshot-testing.md#read-only-baselines).

## Diff output format

`png` (default), `html` or `both`. Priority: the `format:` parameter of `assertSnapshot`, then the
CLI `--format`, then the `PIXELDIFF_FORMAT` environment variable, then the default (`png`).

## CLI

```sh
swift build -c release --product pixeldiff
.build/release/pixeldiff compare expected.png actual.png --out build/diff --format both --timing
.build/release/pixeldiff summary build/pixeldiff
```

Exit codes: `0` pass, `1` images differ, `2` invalid input (missing file, bad PNG, bad option).
`pixeldiff --help` lists all options (`--threshold`, `--max-diff-pixels`, `--max-diff-ratio`,
`--ignore x,y,w,h`, `--min-ssim`, `--merge-distance`, `--max-regions`, `--include-aa`, `--always`, `--name`).

## Visual similarity and geometry (opt-in)

The core also provides block SSIM (white-composited sRGB luma; non-overlapping 8×8 windows,
population moments, sample-weighted mean), and an independent minimum SSIM gate. Use
`--min-ssim 0.99` in the CLI or `CompareOptions(minimumSSIM: 0.99)` in Swift and
`CompareOptions(minimumSSIM = 0.99)` in Kotlin. Existing YIQ threshold, pixel count/ratio,
ignore masks and size failure rules still apply: SSIM never overrides a pixel or dimension
failure. Unequal dimensions or a fully masked comparison do not supply a score and cannot pass
this optional gate. The score is in [-1, 1]; the gate is in [0, 1].

The heatmap (`Comparison.heatmapPNG()` in Swift, `Comparison.heatmapPng()` in Kotlin;
`heatmap.png` when the gate is set) encodes raw perceptual delta at native canvas resolution:
black means no delta, yellow/red means increasing delta, transparent means masked, magenta means
missing. It is diagnostic, not a pass criterion. Use the existing repeatable rectangle masks for
explicitly reviewed dynamic areas, and `PixelImage.contains` (Swift and Kotlin)
(Kotlin) / `pd_image_rect_fits` for a strict positive rectangle inside the image. Existing
shift and resize regions help investigate layout; these image metrics do not discover semantic
UI element frames.

## Use from Kotlin (JVM, macOS arm64, Linux)

```kotlin
// build.gradle.kts (repository setup: docs/kotlin.md#dependency)
kotlin {
    sourceSets {
        commonMain.dependencies { implementation("dev.pyrlyn.pixeldiff:pixeldiff:0.2.0") }
    }
}
```

```kotlin
import dev.pyrlyn.pixeldiff.CompareOptions
import dev.pyrlyn.pixeldiff.PixelDiff

/** Returns the diff image when the screenshots differ, or null when they match. */
fun diffOrNull(expectedPng: ByteArray, actualPng: ByteArray): ByteArray? =
    PixelDiff.compare(expectedPng, actualPng, CompareOptions(maxDiffPixels = 10)).use { comparison ->
        val result = comparison.result
        for (region in result.regions) {
            println("#${region.id} ${region.kind.wireName} ${region.description}")
        }
        if (result.passed) null else comparison.diffPng(title = "card")
    }
```

`PixelImage` and `Comparison` hold native memory: close them (`use { }`). The JVM jar carries the
native libraries for macOS arm64, Linux arm64, Linux x86_64 and Windows x86_64. See [docs/kotlin.md](docs/kotlin.md)
for the API, memory rules and errors, and [docs/platforms.md](docs/platforms.md) for what is tested
where.

## Use from Zig

```sh
zig fetch --save git+https://github.com/pyrlyn/pixel-diff#<commit-or-tag>
```

```zig
const pixeldiff = b.dependency("pixel_diff", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("pixeldiff", pixeldiff.module("pixeldiff"));
// or link the C ABI static library: exe.root_module.linkLibrary(pixeldiff.artifact("pixeldiff"));
```

The root `build.zig` forwards to `core/`, so the repository root is a valid Zig package. C and
other languages can use `core/include/pixeldiff.h` with `libpixeldiff.a` (`zig build` in `core/`);
see [docs/c-abi.md](docs/c-abi.md) and [examples/c](examples/c/compare.c).

## Development

Tools are pinned in `mise.toml` (repository-local; nothing global is changed):

```sh
mise install                       # zig 0.17.1 + moon 2.6.1 + cue 0.18.0 (Kotlin also needs JDK 21, see toolchain.md)
mise exec -- moon run :test        # Zig tests, then the core build, then Swift tests
mise exec -- moon ci               # every CI-enabled task affected by the current changes
mise exec -- moon run core:test    # Zig unit tests only
mise exec -- moon run core:build   # build core/zig-out/CPixelDiff.xcframework from source
mise exec -- moon run core:fmt     # zig fmt --check
mise exec -- moon run core:check-stamp     # fail if core/ changed without refreshing the release checksum
mise exec -- moon run core:release-verify  # rebuild the release zip, compare with Package.swift
mise exec -- moon run swift:test   # swift test
mise exec -- moon run swift:xcodebuild-test  # the same tests through xcodebuild
mise exec -- moon run swift:cli    # release build of .build/release/pixeldiff
mise exec -- moon run core:bench -- expected.png actual.png  # stage timings
(cd kotlin && mise exec -- ./gradlew jvmTest macosArm64Test)   # Kotlin tests (needs JDK 21)
scripts/kotlin-linux-test.sh arm64  # Kotlin/Native and JVM tests in Linux containers (Colima)
(cd examples/c && mise exec -- zig build test)               # C example on the shared fixtures
scripts/bench.sh                   # 2560x1600 end-to-end CLI timings
bash ci/cue/gen.sh && bash ci/cue/gen.sh check  # regenerate / verify GitHub Actions YAML from ci/cue
```

Package.swift normally downloads the prebuilt core from the GitHub Release. To build against the
core in your checkout, build it and set `PIXELDIFF_LOCAL_CORE=1` (the Moon `swift:*` tasks do this):

```sh
mise exec -- moon run core:build
PIXELDIFF_LOCAL_CORE=1 swift test
PIXELDIFF_LOCAL_CORE=1 xcodebuild test -scheme PixelDiff-Package -destination platform=macOS
```

When `core/` changes, bump `coreVersion` in `Package.swift` and run `moon run core:release-update`;
see [docs/releasing.md](docs/releasing.md).

## CI

GitHub Actions checks the generated workflows, the Zig format and the release stamp on Linux, then
runs the Zig tests and Kotlin JVM tests on Linux in parallel with the CI-enabled Moon tasks on
`macos-latest` (Swift tests, XCFramework, release zip verify, CLI). A pull request starts CI when it
is opened, reopened or marked ready for review; later pushes do not. Comment `/ci` on the pull
request to run it again. Edit `ci/cue/*.cue` and run `bash ci/cue/gen.sh`. The C example and
Kotlin/Native Linux tests are not in CI yet; run them locally as above. See [docs/CI.md](docs/CI.md).

## Status

Version 0.2.0. The 0.2.0 GitHub Release asset is not published; SwiftPM consumers of this branch
need `PIXELDIFF_LOCAL_CORE=1` until it is.

## Documentation

- [docs/Home.md](docs/Home.md): index of all notes (the repository is an Obsidian vault)
- [docs/CI.md](docs/CI.md): GitHub Actions, how to enable and disable it, how to test, limitations
- [docs/snapshot-testing.md](docs/snapshot-testing.md): how it works, enable, disable, test, limitations
- [docs/kotlin.md](docs/kotlin.md): Kotlin API, memory ownership, native loading, building and publishing
- [docs/platforms.md](docs/platforms.md): supported and tested platforms
- [docs/architecture.md](docs/architecture.md): components, packaging, bindings
- [docs/c-abi.md](docs/c-abi.md): C ABI contract, ownership, status codes
- [docs/troubleshooting.md](docs/troubleshooting.md): error diagnostics and limitations
- [docs/releasing.md](docs/releasing.md): release asset, checksum, tagging
- [docs/algorithm.md](docs/algorithm.md): pixel comparison, clustering and classification
- [docs/integration.md](docs/integration.md): how #8, #9 and #10 were combined, and the test results
- [docs/agent-report.md](docs/agent-report.md): agent report fields
  ([JSON Schema](docs/agent-report.schema.json))

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
