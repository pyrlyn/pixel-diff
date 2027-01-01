# AGENTS.md

Before changes, read the current
[Pyrlyn organization policy](https://github.com/pyrlyn/.github/blob/main/docs/Home.md),
including the Markdown filename rule. Apply only
[engineering profiles](https://github.com/pyrlyn/.github/blob/main/docs/profiles/index.md)
relevant to this repository.

Follow more-specific project and nested agent instructions without silently waiving
mandatory organization safety or owner-approval rules. If applicable instructions conflict
or the canonical policy is unavailable for a policy-sensitive change, ask the maintainer.

If an AGENTS.md or CLAUDE.md exists higher in the tree, follow it too; on conflict, ask the creator.

## What this repo is

pixel-diff compares screenshots for visual regression tests. A Zig core (PNG codec, comparison,
region classification, diff rendering, reports) is exported as a Zig module and as a C ABI static
library. A Swift package for macOS 14+ wraps it and adds an XCTest `assertSnapshot` helper and the
`pixeldiff` CLI. Tools are pinned in `mise.toml` and tasks run through Moon
(`mise exec -- moon run :test`).

| Path | Role |
|------|------|
| `core/` | Zig core: `src/`, `include/pixeldiff.h`, `bench/` |
| `Package.swift`, `swift/` | Swift package: `PixelDiff`, `PixelDiffXCTest`, `PixelDiffCLI`, tests |
| `kotlin/` | Kotlin Multiplatform binding: cinterop on Kotlin/Native, JNI on the JVM |
| `fixtures/` | Fixtures shared by the Swift, Kotlin and C tests |
| `scripts/`, `release/` | XCFramework build, release packaging and the source stamp |
| `ci/cue/`, `.github/workflows/` | CI in CUE (`ci/cue`) and generated GitHub Actions workflows |
| `docs/` | Documentation vault |

## Documentation

The repository root is the Obsidian vault (`.obsidian/`); notes live in `docs/` and start
from `docs/Home.md`. This vault uses internal wiki-links and embeds; use
Markdown links for external URLs and source files.
Follow the [organization Markdown vault rules](https://github.com/pyrlyn/.github/blob/main/docs/markdown-vault.md).

## Rules

- Tasks live in `plan/` (one folder per task); approved work not yet planned in `roadmap.md`,
  unapproved ideas in `ideas.md`. Tools and packages are listed in `toolchain.md`.
- All comparison logic lives in the Zig core (`core/`). Bindings (Swift, Kotlin, C) only convert
  types; never reimplement core behavior in a binding.
- When `core/` changes: bump `coreVersion` in `Package.swift`, then `mise exec -- moon run
  core:release-update` (see `docs/releasing.md`). Keep `pixeldiff.version` in
  `kotlin/gradle.properties` equal to the core version.
- `fixtures/` is shared by the Swift, Kotlin and C tests; every binding must reproduce
  `fixtures/golden/` byte for byte.
- A platform is documented as supported only after its tests ran on it (`docs/platforms.md`).

## Checks

```sh
mise exec -- moon run :test                                   # core + Swift
(cd kotlin && mise exec -- ./gradlew jvmTest macosArm64Test)  # Kotlin
scripts/kotlin-linux-test.sh arm64                            # Kotlin on Linux (Colima)
(cd examples/c && mise exec -- zig build test)                # C example
mise exec -- moon run core:fmt core:check-stamp core:release-verify
bash ci/cue/gen.sh check                                      # generated GitHub Actions YAML
```
