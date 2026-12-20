---
title: Snapshot testing
tags:
  - pixel-diff
  - guide
---

# Snapshot testing

## How it works

`assertSnapshot(of:named:)` (module `PixelDiffXCTest`) renders the subject to an RGBA8 sRGB
image and compares it with a baseline PNG checked into the repository:

1. Rendering: an `NSView` is laid out, given the requested appearance (`.light` / `.dark`) and
   drawn offscreen with `cacheDisplay` at `scale` (default 1) into an sRGB bitmap. A SwiftUI view is
   rendered with `ImageRenderer` at the same scale. `NSImage` and `CGImage` are compared as given
   (converted to sRGB first).
2. Baseline lookup: `<directory of the test file>/__Snapshots__/<TestClass>/<name>.png`.
3. Record mode or a missing baseline: the image is written as the baseline and the test passes
   (with a note). In CI (`CI=true`) a missing baseline fails instead, so a forgotten baseline is
   never silently accepted.
4. Otherwise the Zig core compares the two images (see [[algorithm]]). On a match,
   old artifacts for that snapshot are removed. On a mismatch, artifacts are written to
   `<project root>/build/pixeldiff/<TestClass>/<name>/` and the test fails with a message like:

```
Snapshot 'card' does not match AppTests/__Snapshots__/CardTests/card.png: pixelsDiffer, 5344 px (4.4533%) in 2 region(s).
  #1 colorChange: Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 120x40 px region at (40, 110).
  #2 shift: Content moved by (4, 2) px within a 64x42 px region at (240, 180).
Diff image: /path/to/project/build/pixeldiff/CardTests/card/diff.png
Agent report: /path/to/project/build/pixeldiff/CardTests/card/agent-report.md
If intended, update the baseline: PIXELDIFF_RECORD=1 swift test --filter AppTests.CardTests/testCard
```

The agent report also carries the rerun command (`swift test --filter AppTests.CardTests/testCard`).
At most 5 regions are listed in the message; the report has all of them.

The project root is the nearest directory above the test file that has a `Package.swift`, an
`.xcodeproj` / `.xcworkspace` or a `.git` entry.

### Read-only baselines

Use this policy when a person must review a candidate image before it becomes a reference.

```swift
assertSnapshot(of: CardView(), named: "card", baselinePolicy: .readOnly)
```

All four XCTest overloads accept the parameter. The default `.automatic` keeps the existing
local and CI recording rules. With `.readOnly`, both automatic recording and explicit
`PIXELDIFF_RECORD=1` are disabled. Keep the reference outside the per-case artifact directory.

Custom runners can pass the same argument to `SnapshotVerifier.verify`. Handle the additional
`.blocked(message:artifacts:)` outcome as a non-pass. A missing reference produces an actual
PNG and reports with status `blocked` and reason `missingBaseline`. There is no comparison
or update action. XCTest uses `XCTFail` so the check cannot silently succeed. Review and
install the candidate separately. An existing reference still produces a match or a mismatch.
Clients with exhaustive switches over `Outcome` or `AgentReport.Status` must handle `.blocked`.

### Artifacts

| File | Content |
|------|---------|
| `expected.png`, `actual.png` | The two compared images (sRGB, RGBA8) |
| `diff.png` | Expected \| Actual \| Diff panels with numbered contours (format `png` or `both`) |
| `diff.html` | Interactive viewer (format `html` or `both`) |
| `crops/region-N-{expected,actual,diff}.png` | Close-ups of the first 16 regions |
| `result.json` | Raw core result |
| `agent-report.json`, `agent-report.md` | Report for agents, see [[agent-report]] |

`build/pixeldiff/agent-summary.{json,md}` lists all snapshots that currently have a report.

### HTML viewer

`diff.html` is one file with the images embedded as data URIs and no network access. Modes:
side by side, slider (drag the split), onion skin (opacity), and diff only. Zoom (wheel, pinch,
`+`/`-`, 0.1x to 32x) and pan (drag) are synced across panels; rendering is pixelated and a pixel
grid appears from 8x. The region list on the right zooms to a region on click; `n` / `p` step
through regions, `f` fits, `1` shows 1:1. The cursor position shows the RGBA value under it in both
images. Toggles: red overlay (off by default so expected colors are shown truthfully), region
contours, pixel grid.

### Output format

`png` (default), `html` or `both`. Priority: the `format:` argument of `assertSnapshot` >
`--format` (CLI) > `PIXELDIFF_FORMAT` > default. An unknown value is an error; an empty
`PIXELDIFF_FORMAT` counts as unset.

## Enable

1. Add the package (see the [README](../README.md#use-from-a-swift-package-or-xcode-project-macos-14))
   and link `PixelDiffXCTest` to the test target.
2. Write a test:

```swift
import PixelDiff
import PixelDiffXCTest
import SwiftUI
import XCTest

final class CardTests: XCTestCase {
    @MainActor
    func testCardDark() {
        assertSnapshot(of: CardView(), named: "card-dark", appearance: .dark)
    }

    @MainActor
    func testBadgeTolerant() {
        var options = CompareOptions()
        options.maxDiffRatio = 0.001                       // allow 0.1% of pixels to differ
        options.ignoreRegions = [PixelRect(x: 0, y: 0, width: 80, height: 20)] // e.g. a clock
        assertSnapshot(of: Badge(), named: "badge", options: options, format: .both)
    }
}
```

3. Run the tests once to record baselines (`swift test` or Xcode), review the PNGs in
   `__Snapshots__/`, and commit them.
4. Add `build/pixeldiff/` to `.gitignore`.

Environment variables:

| Variable | Effect |
|----------|--------|
| `PIXELDIFF_RECORD=1` | Overwrite baselines with the current rendering |
| `PIXELDIFF_FORMAT=png\|html\|both` | Diff output format |
| `PIXELDIFF_OUTPUT_DIR=<dir>` | Artifact root (absolute, or relative to the project root) |
| `PIXELDIFF_ALWAYS=1` | Write artifacts and reports for passing snapshots too |
| `CI=true` | Missing baselines fail instead of being recorded |

For Xcode test plans, set these in the scheme or test plan environment.

## Disable

- One test: remove the `assertSnapshot` call or skip the test (`throw XCTSkip(...)`).
- A whole suite: drop the `PixelDiffXCTest` dependency from the test target and delete the
  `__Snapshots__` folders.
- Temporarily accept everything: run once with `PIXELDIFF_RECORD=1` (this rewrites baselines; review
  the Git diff before committing).
- Nothing runs at import time; without `assertSnapshot` calls the package has no effect.

## Test

```sh
mise exec -- moon run :test                 # everything (Zig + Swift)
swift test                                   # Swift tests only
CI=true xcodebuild test -scheme PixelDiff-Package -destination platform=macOS
```

The package's own suite covers the comparison, classification of every region kind, output
format priority, the agent report (validated against the JSON Schema), byte-exact golden
artifacts, CLI exit codes and record/missing/compare cycles. `ExampleSnapshotTests` is a working
example with recorded baselines and a deliberate color-change failure.

## Limitations

- Color: images are compared as 8-bit sRGB. Display P3 or other profiles are converted to sRGB
  first; wide-gamut differences that collapse to the same sRGB value are not detected. HDR and
  16-bit precision are not supported (16-bit PNGs are reduced to 8 bits).
- Rendering depends on the OS: font rasterization, system colors and control styles change between
  macOS versions and between Apple silicon and Intel. Record and compare on the same macOS
  version (pin the CI image) or loosen `threshold` / `maxDiffRatio`.
- Translucent materials, vibrancy and blur are composited by the window server and are not
  captured by offscreen rendering; translucent colors can round differently between runs.
- Animations are not paused: render views in their final state.
- `ImageRenderer` does not render some AppKit-backed SwiftUI views (for example `NSViewRepresentable`
  content); snapshot those through their hosting `NSView`.
- Classification is heuristic: shifts are searched within ±16 px and for regions up to 256×256 px;
  larger moves are reported as `shapeChange` or added/removed pairs.
- The prebuilt XCFramework is macOS arm64 only; Intel Macs are not supported. The same core is
  packaged for the JVM and Kotlin/Native on macOS arm64 and Linux; see [platforms.md](platforms.md).
- Baseline names are sanitized to `[A-Za-z0-9._-]` (other characters become `-`), so two names
  that differ only in such characters, for example `card/dark` and `card:dark`, share one baseline
  file. Use names that stay distinct after sanitizing.
