---
title: Build and test
tags:
  - pixel-diff
  - guide
---

# Build and test

## Toolchain

| Tool | Version | Where it is pinned |
|------|---------|--------------------|
| Zig | 0.17.1 | [mise.toml](../mise.toml); `minimum_zig_version` in both `build.zig.zon` files |
| Moon | 2.6.1 | [mise.toml](../mise.toml) |
| CUE | 0.18.0 | [mise.toml](../mise.toml); `_cueVersion` in [ci/pipeline.cue](../ci/pipeline.cue) |
| Swift | tools version 6.0, macOS 14 deployment target | [Package.swift](../Package.swift) |
| Xcode | 27.1.0 in CI | [ci/pipeline.cue](../ci/pipeline.cue) |

`mise install` installs Zig, Moon and CUE for this repository only. Swift and `xcodebuild` come
from Xcode. The Kotlin build needs JDK 21 (installed globally, for example
`mise use -g java@temurin-21`) and uses the Gradle wrapper in `kotlin/`; the full list is in
[toolchain.md](../toolchain.md). The helper scripts in [scripts/](../scripts) need `python3` (standard library
only).

## Moon tasks

[.moon/workspace.yml](../.moon/workspace.yml) declares two projects, `core` and `swift`. `swift`
depends on `core`, and every `swift` task depends on `core:build`, so the XCFramework is rebuilt
from the checkout before Swift builds. The `swift` tasks set `PIXELDIFF_LOCAL_CORE=1`.

Run tasks through mise, for example `mise exec -- moon run :test`.

| Task | Command it runs | In `moon ci` |
|------|-----------------|:------------:|
| `core:build` | `scripts/build-xcframework.sh`: arm64 static library packaged as `core/zig-out/CPixelDiff.xcframework` | yes |
| `core:lib` | `zig build -Doptimize=fast`: native static library and header in `core/zig-out` | yes |
| `core:test` | `zig build test --summary all` | yes |
| `core:fmt` | `zig fmt --check src bench build.zig build.zig.zon ../build.zig ../build.zig.zon` | yes |
| `core:check-stamp` | `scripts/check-release-stamp.sh` | yes |
| `core:release-verify` | `scripts/package-release.py --verify --no-build` | yes |
| `core:bench` | `zig build bench -Doptimize=fast -- <expected.png> <actual.png>` | no |
| `core:release-zip` | `scripts/package-release.py` | no |
| `core:release-update` | `scripts/package-release.py --update-manifest` | no |
| `swift:build` | `swift build` | yes |
| `swift:test` | `swift test` | yes |
| `swift:cli` | `swift build -c release --product pixeldiff` | yes |
| `swift:xcodebuild-test` | `xcodebuild test -scheme PixelDiff-Package -destination platform=macOS -derivedDataPath build/DerivedData` | no |

The task definitions are in [core/moon.yml](../core/moon.yml) and
[swift/moon.yml](../swift/moon.yml). The release tasks are explained in [[releasing]].

## Without Moon

The Zig core builds on its own from `core/`:

```sh
zig build                 # static library + header in zig-out/
zig build test            # unit tests
zig build fmt-check       # verify formatting
```

The Swift package downloads the prebuilt core from the GitHub Release by default. To build
against the core in the checkout, build the XCFramework first and set `PIXELDIFF_LOCAL_CORE=1`:

```sh
mise exec -- moon run core:build
PIXELDIFF_LOCAL_CORE=1 swift test
PIXELDIFF_LOCAL_CORE=1 xcodebuild test -scheme PixelDiff-Package -destination platform=macOS
```

## Tests

- **Zig** (`core:test`): unit tests next to the code in `core/src/*.zig` (PNG round trips, interlaced
  and palette decoding, corrupt input, color math, report formatting, output format priority), the
  behavioural suite in [core/src/tests.zig](../core/src/tests.zig) (thresholds, ignore regions,
  clustering, every region kind, determinism, HTML and composite output) and the tests of the C
  ABI module.
- **Swift** (`swift:test`): [swift/Tests/PixelDiffTests](../swift/Tests/PixelDiffTests) covers the
  comparison wrapper, artifact writing, the agent report checked against
  [agent-report.schema.json](agent-report.schema.json), byte-exact golden files in `fixtures/`, the
  CLI parser and the CLI process (exit codes, format flag, summary), the baseline logic of
  `SnapshotVerifier` and the example snapshot tests with baselines in `__Snapshots__/`.
- **Kotlin** (not a Moon task): `cd kotlin && mise exec -- ./gradlew jvmTest macosArm64Test` on
  macOS, and `scripts/kotlin-linux-test.sh arm64|amd64` for Linux in Colima. The same common tests
  run on every target, including the golden fixtures; see [[kotlin#Building and publishing]] and
  [[platforms]].
- **C example**: `cd examples/c && mise exec -- zig build test`.

## Benchmarks

- `mise exec -- moon run core:bench -- expected.png actual.png` runs
  [core/bench/main.zig](../core/bench/main.zig) on a PNG pair.
- `scripts/bench.sh [runs]` generates a 2560x1600 sample pair with
  `scripts/make-sample-images.py`, builds the release CLI and prints the `--timing` output for
  the `png` and `html` formats (5 runs each by default).

## CI

CircleCI runs [.circleci/config.yml](../.circleci/config.yml), which is generated from
[ci/pipeline.cue](../ci/pipeline.cue). The workflow has two jobs:

| Job | Executor | What it runs |
|-----|----------|--------------|
| `moon` | macOS, Xcode 27.1.0, `m4pro.medium` | installs mise (pinned, SHA-256 verified), `mise install`, then `mise exec -- moon ci` |
| `generated` | Docker `cimg/base:stable` | installs CUE (pinned, SHA-256 verified), then `ci/check.sh` |

`moon ci` runs every CI-enabled task affected by the change. `ci/check.sh` fails when
`.circleci/config.yml` differs from what `ci/pipeline.cue` renders.

> [!warning] Do not edit `.circleci/config.yml` by hand
> Edit `ci/pipeline.cue` and run `mise exec -- ci/generate.sh`. `ci/check.sh` verifies the result
> without modifying the checkout.

There are no GitHub Actions workflows in this repository. The Kotlin build, the Linux container
tests and the C example are not part of CI yet; run them locally (see [[#Tests]]).
