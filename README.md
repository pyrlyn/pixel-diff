# pixel-diff

Screenshot comparison for visual regression tests. A portable **Zig core** (PNG codec, comparison,
region classification, diff rendering, reports) with a C ABI, and a **Swift package** for macOS
(wrapper, XCTest `assertSnapshot`, `pixeldiff` CLI). When a snapshot fails you get:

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

No third-party dependencies: the core uses only the Zig standard library (its own PNG decoder and
encoder on `std.compress.flate`), the Swift package only Apple frameworks.

## Repository layout

| Path | What |
|------|------|
| `core/` | Zig package: `src/` (library + C ABI), `include/pixeldiff.h`, `bench/`, `build.zig(.zon)` |
| `Package.swift` | Swift package (at the root so it can be added by Git URL) |
| `swift/Sources/PixelDiff` | Swift wrapper: `PixelImage`, `PixelDiff.compare`, artifacts, agent report |
| `swift/Sources/PixelDiffXCTest` | `assertSnapshot` for `NSView`, SwiftUI views, `NSImage`, `CGImage` |
| `swift/Sources/PixelDiffCLI` | `pixeldiff` command-line tool |
| `swift/Tests/PixelDiffTests` | Swift tests, example snapshot tests and golden files |
| `release/` | Source stamp that ties the release checksum in `Package.swift` to `core/` |
| `LICENSE` | Apache License 2.0 |
| `ci/`, `.circleci/` | CI pipeline (CUE source, generator, drift check, generated CircleCI config) |
| `build.zig`, `build.zig.zon` | Root Zig package that forwards to `core/` (for `zig fetch`) |
| `scripts/` | XCFramework build, release packaging and checks, sample images, benchmark |
| `docs/` | Architecture, algorithm, snapshot testing, agent report, releasing |
| `.moon/`, `core/moon.yml`, `swift/moon.yml` | [Moon](https://moonrepo.dev) tasks |
| `mise.toml` | Pinned tools: Zig 0.17.1, Moon 2.6.1, CUE 0.18.0 |

## Use from a Swift package or Xcode project (macOS 14+)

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
test target. Consumers do not need Zig: the core ships as a prebuilt universal static library
(arm64 + x86_64) in `CPixelDiff.xcframework.zip`, attached to the GitHub Release of each version
and verified by the checksum in `Package.swift`.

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
`--ignore x,y,w,h`, `--merge-distance`, `--max-regions`, `--include-aa`, `--always`, `--name`).

## Visual similarity and geometry (opt-in)

The core also provides block SSIM (white-composited sRGB luma; non-overlapping 8×8 windows,
population moments, sample-weighted mean), and an independent minimum SSIM gate. Use
`--min-ssim 0.99` in the CLI or `CompareOptions(minimumSSIM: 0.99)` in Swift. Existing YIQ threshold,
pixel count/ratio, clipping masks and size failure rules still apply: SSIM never overrides a
pixel or dimension failure. Unequal dimensions or a fully masked comparison do not supply a
score and cannot pass this optional gate. The score is in [-1, 1]; the gate is in [0, 1].

The heatmap (`Comparison.heatmapPNG()`; `heatmap.png` with the opt-in gate) encodes raw perceptual
delta at native canvas resolution: black = no delta, yellow/red = increasing delta,
transparent = masked, magenta = missing. It is diagnostic, not a pass criterion.
Use the existing repeatable rectangle masks for explicitly reviewed dynamic areas, and
`PixelImage.contains(_:)` (or `pd_image_rect_fits`/Zig `rectFits`) for strict positive, in-bounds pixel
rectangles. Existing shift/resize regions help investigate layout, but these image metrics
cannot discover semantic UI element frames; measure element geometry in the consumer's test.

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
other languages can use `core/include/pixeldiff.h` with `libpixeldiff.a` (`zig build` in `core/`).

## Development

Tools are pinned in `mise.toml` (repository-local; nothing global is changed):

```sh
mise install                       # zig 0.17.1 + moon 2.6.1 + cue 0.18.0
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
scripts/bench.sh                   # 2560x1600 end-to-end CLI timings
ci/generate.sh && ci/check.sh      # regenerate / verify .circleci/config.yml from ci/pipeline.cue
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

CircleCI runs `moon ci` on a macOS executor (Xcode 27.1.0, `m4pro.medium`) plus a drift check of the
generated config. The pipeline is defined in `ci/pipeline.cue`; edit it and run `ci/generate.sh`.

## Status

Version 0.1.1.

## Documentation

- [docs/Home.md](docs/Home.md): index of all notes (the repository is an Obsidian vault)
- [docs/snapshot-testing.md](docs/snapshot-testing.md): how it works, enable, disable, test, limitations
- [docs/architecture.md](docs/architecture.md): components, C ABI, packaging
- [docs/releasing.md](docs/releasing.md): release asset, checksum, tagging
- [docs/algorithm.md](docs/algorithm.md): pixel comparison, clustering and classification
- [docs/agent-report.md](docs/agent-report.md): agent report fields
  ([JSON Schema](docs/agent-report.schema.json))

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
