# pixel-diff

GitHub: https://github.com/pyrlyn/pixel-diff

Screenshot comparison for visual regression tests: a Zig core with a C ABI, a Swift package and a
Kotlin Multiplatform library on top of the same core.

## Decisions

- The Kotlin library never reimplements comparison logic: Kotlin/Native binds the C ABI through
  cinterop, the JVM binds it through a thin JNI shim linked with the same core.
- Kotlin targets are claimed only when their tests ran on that platform (see
  `docs/platforms.md`). Intel macOS is not a Kotlin target.
- The Swift XCFramework stays the universal binary (arm64 and x86_64). SSIM, the heatmap and
  rectangle checks are additive C functions, so `pd_compare` and `pd_options` keep their previous
  layout. Library version 0.2.0 is built from this tree; checksums are not copied from 0.1.1 or 0.1.2.
