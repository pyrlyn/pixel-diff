---
title: Usage
tags:
  - pixel-diff
  - guide
---

# Usage

pixel-diff can be used in four ways: as an XCTest helper, as a Swift library, as a command-line
tool, and from Zig or C. Snapshot tests have their own note: [[snapshot-testing]].

## Swift package

Requires macOS 14 or later. Add the package and pick the products you need:

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/pyrlyn/pixel-diff", from: "0.1.2"),
],
targets: [
    .testTarget(
        name: "AppTests",
        dependencies: [.product(name: "PixelDiffXCTest", package: "pixel-diff")]
    ),
]
```

| Product | Use it for |
|---------|-----------|
| `PixelDiffXCTest` | `assertSnapshot` in XCTest targets |
| `PixelDiff` | Comparing images from your own code or test runner |
| `pixeldiff` | The command-line tool |

Consumers do not need Zig: SwiftPM downloads the prebuilt core from the GitHub Release and
checks its checksum (see [[releasing]]).

### Snapshot assertion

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

Baselines, record mode, read-only baselines, artifacts and environment variables are covered in
[[snapshot-testing]].

### Library API

`PixelDiff.compare` takes two `PixelImage` values or two file URLs and returns a `Comparison`:
the `result` plus renderers for the diff artifacts.

```swift
import PixelDiff

let options = CompareOptions(maxDiffPixels: 8)
let comparison = try PixelDiff.compare(expected: expectedURL, actual: actualURL, options: options)
let result = comparison.result
if !result.passed {
    for region in result.regions {
        print(region.id, region.kind.rawValue, region.description)
    }
    try comparison.diffPNG().write(to: diffURL)
}
```

`CompareOptions` fields and defaults:

| Field | Default | Meaning |
|-------|---------|---------|
| `threshold` | `0.1` | Per-pixel YIQ threshold in 0...1; smaller is stricter |
| `ignoreAntialiasing` | `true` | Anti-aliased pixels are reported but do not fail the comparison |
| `maxDiffPixels` | unset | Fail when more pixels differ |
| `maxDiffRatio` | unset | Fail when the differing share of the image exceeds this ratio in 0...1 |
| `mergeDistance` | `8` | Clusters at most this many pixels apart become one region |
| `maxRegions` | `64` | Only the largest regions are reported |
| `ignoreRegions` | empty | Rectangles that are never compared |

When neither limit is set, any counted difference fails. Options outside their range throw
`PixelDiffError.invalidOptions`. The meaning of each option is defined in [[algorithm]].

Test runners that do not use XCTest can call `SnapshotVerifier.verify` directly; it implements
the baseline rules and returns `matched`, `recorded`, `blocked` or `failed`. An example is
`testChangedColorIsReported` in
[ExampleSnapshotTests.swift](../swift/Tests/PixelDiffTests/ExampleSnapshotTests.swift).

## Command-line tool

Build it from a checkout:

```sh
swift build -c release --product pixeldiff
```

```
Usage:
  pixeldiff compare <expected.png> <actual.png> --out <dir> [options]
  pixeldiff summary <dir>
  pixeldiff --version | --help
```

### compare

Compares two image files. `--out` (or `-o`) is required. Artifacts are written to that directory
when the images differ, or always with `--always`.

| Option | Meaning |
|--------|---------|
| `--format png\|html\|both` | Diff output (default `png`; environment variable `PIXELDIFF_FORMAT`) |
| `--threshold <0..1>` | Per-pixel YIQ threshold (default 0.1) |
| `--max-diff-pixels <n>` | Allowed differing pixels |
| `--max-diff-ratio <0..1>` | Allowed differing share of the image |
| `--ignore x,y,w,h` | Ignore a rectangle (repeatable) |
| `--merge-distance <n>` | Merge clusters closer than n px (default 8) |
| `--max-regions <n>` | Report at most n regions (default 64) |
| `--include-aa` | Count anti-aliased pixels as differences |
| `--always` | Write artifacts even when the images match |
| `--name <name>` | Name used in reports (default: the actual file name without extension) |
| `--timing` | Print load, compare and artifact timings to stderr |

To try it, generate a sample pair with the script in the repository:

```sh
python3 scripts/make-sample-images.py build/sample
.build/release/pixeldiff compare build/sample/expected.png build/sample/actual.png \
  --out build/diff --format both --timing
```

The output is one status line, one line per region and the paths of the written files. The
status and region lines have this shape:

```
FAIL pixelsDiffer: 5344 px (4.4533%), 2 region(s)
  #1 colorChange Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 120x40 px region at (40, 110).
  #2 shift Content moved by (4, 2) px within a 64x42 px region at (240, 180).
```

### summary

`pixeldiff summary <dir>` collects every agent report under `<dir>` and rewrites
`agent-summary.json` and `agent-summary.md` there. See [[agent-report#Run summary]].

### Exit codes

| Code | `compare` | `summary` |
|-----:|-----------|-----------|
| 0 | The images match | No report failed, or no reports were found |
| 1 | The images differ | At least one report failed or is blocked |
| 2 | Invalid input: missing file, bad PNG, bad option | The directory could not be processed |

## Output format

`png` (default), `html` or `both`. The value is resolved in this order: the `format:` argument of
`assertSnapshot`, then `--format`, then `PIXELDIFF_FORMAT`, then the default. An unknown value is
an error; an empty `PIXELDIFF_FORMAT` counts as unset.

## Zig module

```sh
zig fetch --save git+https://github.com/pyrlyn/pixel-diff#<commit-or-tag>
```

```zig
const pixeldiff = b.dependency("pixel_diff", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("pixeldiff", pixeldiff.module("pixeldiff"));
// or link the C ABI static library: exe.root_module.linkLibrary(pixeldiff.artifact("pixeldiff"));
```

The module takes an allocator and does no I/O. The shortest path is `comparePng`, which decodes
two PNG byte slices and compares them:

```zig
const pixeldiff = @import("pixeldiff");

var result = try pixeldiff.comparePng(gpa, expected_png, actual_png, .{});
defer result.deinit();
if (!result.passed) {
    const diff_png = try pixeldiff.renderDiffPng(gpa, result, "card");
    defer gpa.free(diff_png);
}
```

The individual stages are available as `pixeldiff.png`, `pixeldiff.compare`, `pixeldiff.render`,
`pixeldiff.html` and `pixeldiff.report`; see [[Modules#Zig core]].

## C API

Build the static library and header with `zig build` in `core/` (output in `core/zig-out`) and
include [pixeldiff.h](../core/include/pixeldiff.h). The conventions:

- every fallible function returns a `pd_status`; `PD_OK` is zero and `pd_status_message` gives
  the text;
- `pd_image` and `pd_result` are opaque handles freed with `pd_image_free` and `pd_result_free`;
- byte output comes back in a `pd_buffer` that the caller frees with `pd_buffer_free`;
- pixels are straight (non-premultiplied) RGBA8, row-major, sRGB.

A typical sequence is `pd_image_decode_png` (or `pd_image_from_rgba`) for both images,
`pd_options_init`, `pd_compare`, then `pd_result_summary` and `pd_result_region` to read the
result and `pd_result_render_png`, `pd_result_render_html`, `pd_result_json` or
`pd_result_crop_png` to produce artifacts. The full contract (ownership, status codes, size
limits, thread safety) is in [[c-abi]], and [examples/c/compare.c](../examples/c/compare.c) is a
complete program checked by `zig build test`.

## Kotlin

The Kotlin Multiplatform library exposes the same core to the JVM and Kotlin/Native; usage, memory
rules and errors are in [[kotlin]].
