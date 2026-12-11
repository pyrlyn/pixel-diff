# T1. Done

Draft PR: https://github.com/pyrlyn/pixel-diff/pull/8 (not merged).

- Kotlin Multiplatform library in `kotlin/`: JVM (JNI shim) and Kotlin/Native (cinterop) for
  macosArm64, linuxArm64 and linuxX64 on the unchanged Zig core.
- Core audit: six defects fixed (size overflow and limits, quadratic merge, false shifts, invalid
  JSON for bad UTF-8, OOM reported as decode); core version 0.1.2.
- Swift audit: seven defects fixed (artifact clean deleting user files, `..` names, scale trap,
  summary exit code, Int32 rect clamping, negative rects, shell quoting) plus two doc errors.
- Docs: C ABI, Kotlin, platforms, troubleshooting; README, architecture, algorithm updated;
  checked C example in `examples/c`; shared fixtures in `fixtures/`.

Checked: core tests, fmt, release stamp and verify; Swift 53 tests; Kotlin JVM 26 and macosArm64
19 tests on macOS; `leaks` with 0 leaks; linuxArm64 and linuxX64 (Rosetta) Native 19 and JVM 26
tests each in Colima containers; C example against the golden diff; a consumer project against
the published layout. Gradle dependencies are verified by SHA-256.

Open: Linux x86_64 ran under Rosetta, not on x86_64 hardware; Kotlin, Linux and C checks are not
in CI; the 0.1.2 Swift release asset is not published.
