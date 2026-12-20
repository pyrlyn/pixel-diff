---
status: in progress
priority: P1
complexity: 5
readiness: 90%
agent: Claude Code / claude-opus-5-5
---

# T1. Kotlin Multiplatform wrapper, audit and documentation

Kotlin users cannot use pixel-diff today: only Swift and Zig/C consumers are served. Done means a
Kotlin Multiplatform library with one public API in `commonMain`, backed by the existing Zig core
(Kotlin/Native through cinterop, JVM through JNI), with the same capabilities as the Swift
wrapper's core layer; an audit of the core and the Swift package with confirmed defects fixed;
and project documentation that covers every layer. Delivered as a draft PR, not merged.

## Execution plan

1. Study the core (`core/src`, `core/include/pixeldiff.h`), the Swift package and the build.
2. `kotlin/`: a standalone Gradle build (wrapper, version catalog) with module `pixeldiff`:
   - `commonMain`: `PixelDiff`, `PixelImage`, `Comparison`, options, result types, errors,
     output format; validation shared by every target; handles with `close()` plus a cleaner.
   - `nativeMain`: cinterop over `pixeldiff.h`, static `libpixeldiff.a` built by Zig per target.
   - `jvmMain`: JNI bindings and a loader that extracts `libpixeldiff_jni` for the running
     OS/architecture from the jar and fails with a clear error when it is missing.
   - `kotlin/native/build.zig`: builds the static library per Kotlin/Native target and the JNI
     shared library (C shim `pixeldiff_jni.c` linked with the core) per JVM platform.
3. Shared fixtures (`fixtures/` at the repository root) used by the Swift, JVM and Native tests,
   with expected values cross-checked against the core JSON and the Swift wrapper.
4. Review the core and the Swift package; fix confirmed defects with regression tests; bump
   `coreVersion` and refresh the release metadata if `core/` changes.
5. Documentation: README, `docs/` (architecture, algorithm, C ABI, Swift, Kotlin, platforms,
   memory ownership, errors, building and publishing), KDoc.
6. Verify: `zig build test`, `swift test`, Gradle `jvmTest` and native tests on macOS arm64,
   Linux targets in Colima containers; record exact results in the PR.
