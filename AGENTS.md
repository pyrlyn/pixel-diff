# pixel-diff: agent instructions

If an `AGENTS.md` or `CLAUDE.md` exists higher in the directory tree, follow it too; on conflict,
ask the creator.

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
```
