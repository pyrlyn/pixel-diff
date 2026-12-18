# pixel-diff

GitHub: https://github.com/pyrlyn/pixel-diff

Screenshot comparison for visual regression tests: a Zig core with a C ABI, a Swift package and a
Kotlin Multiplatform library on top of the same core.

## Decisions

- The Kotlin library never reimplements comparison logic: Kotlin/Native binds the C ABI through
  cinterop, the JVM binds it through a thin JNI shim linked with the same core.
- Kotlin targets are claimed only when their tests ran on that platform (see
  `docs/platforms.md`). Intel macOS is not a Kotlin target.
