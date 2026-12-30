# AGENTS.md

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

Docs and specs are kept in Obsidian format. The repository root is the vault (`.obsidian/`);
notes live in `docs/` and start from `docs/Home.md`.

- Every note starts with YAML frontmatter: `title` and `tags` (the repository name plus the note
  type: `moc`, `overview`, `architecture`, `module`, `guide`, `reference`, `spec`, `research` or
  `adr`).
- Link notes with wiki-links (`[[Note]]`, `[[Note#Heading]]`, `[[Note|text]]`) and embed with
  `![[file]]`. Use Markdown links only for URLs and for source files and folders.
- Every new note is linked from `docs/Home.md` or from a note it links to. No orphan notes and no
  broken wiki-links.
- `README.md`, `AGENTS.md`, `CONTRIBUTING.md`, the changelog and the plan files stay plain GitHub
  Markdown.
- A change that alters behavior a note describes updates that note in the same pull request.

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
