# T2 integration

One Zig core (version **0.2.0**) serves the C ABI, the Swift package and the Kotlin Multiplatform
library. Comparison, SSIM, ignore masks, the heatmap, geometry checks and the result JSON all run
in that core. Swift and Kotlin only move bytes and numbers across the boundary.

The branch is `t2-kmp-zig-core`, cut from `origin/main` (`dcb65af`, 0.1.1). It merges:

| PR | Branch | What it contributes |
|----|--------|---------------------|
| #8 | `t1-kotlin-multiplatform` | Kotlin/Native cinterop, JVM JNI, core audit fixes, shared sample fixtures |
| #9 | `pixel-visual-metrics` | Opt-in block SSIM, heatmap, strict rectangle check, report fields |
| #10 | `pixel-rerun-report` | CLI rerun text keeps the SSIM gate, `--always`, `--timing` and the resolved format |

Those branches were not rewritten. `pd_compare` and `pd_options` are unchanged. `minimumSSIM == null`
still calls `pd_compare`. The new entry points are `pd_compare_with_ssim`, `pd_result_ssim`,
`pd_image_rect_fits` and `pd_result_heatmap_png`.

## Version and artifacts

| Item | Value |
|------|--------|
| Zig / report / Kotlin / `Package.swift` | 0.2.0 |
| `coreChecksum` | `e7a3d4b5e95eaffa0449b00ea9e5d4fa92878cf679ff26cdbb356f952942d915` |
| XCFramework | universal, `x86_64` and `arm64`, built by `scripts/build-xcframework.sh` from this tree |
| JNI ABI | 2 (`PD_JNI_ABI`). A 0.1.x library is refused by `NativeLoader` |
| GitHub Release | not published. SwiftPM needs `PIXELDIFF_LOCAL_CORE=1` until a release exists |

The checksum is `swift package compute-checksum` of the zip built here. It is not the 0.1.1 asset,
the 0.1.2 checksum from #8, or the pre-merge 0.2.0 checksum from #9.

## Shared synthetic set

`fixtures/synthetic/` is the one image set for C (`examples/c/suite.c`), Swift
(`SyntheticSuiteTests`) and Kotlin (`SyntheticSuiteTest` on JVM and Native). Each success case
compares `core` JSON bytes with `fixtures/synthetic/report.txt`. The heatmap PNG is compared the
same way.

| Case | What it checks | Outcome from the core |
|------|----------------|------------------------|
| identical | same image, legacy `pd_compare` | pass, 0 px, score 1 when asked |
| shift | green block moved by (4, 2) | `pixelsDiffer`, one `shift` region, dx 4, dy 2, 64 px |
| size | 8×8 against 10×8 | `sizeMismatch`, 16 px, no SSIM |
| ssim-legacy | white against black, threshold 1, no gate | pass, JSON has no `minimumSSIM` |
| ssim-gate | same pair, threshold 1, minimum 0.99 | `structuralSimilarity`, score 0.0001, 64 samples |
| mask | red 2×3 ignored, minimum 1 | pass, score 1, 57 samples |
| mask-all | every pixel masked, minimum 0 | `structuralSimilarity`, score unavailable |
| alpha | one translucent red pixel, minimum 1 | `pixelsDiffer`, 1 px, score 0.110308 |
| bad-bytes / bad-empty | not a PNG, empty buffer | decode error / invalid argument |
| report | `pd_result_json` twice | byte-identical |
| geometry | 8×8 image | (1,1,2,2) fits, (7,0,2,1) does not |

## Tests run on this machine

Host: macOS arm64. Zig 0.17.1. Kotlin 2.5.0. JDK 21 for the build, JVM bytecode 17.

| Suite | Result |
|-------|--------|
| `zig build test` in `core/` | 88 passed |
| `zig build test` in `examples/c` | sample golden PNG matches; synthetic report and heatmap match |
| `PIXELDIFF_LOCAL_CORE=1 swift test` | 59 passed, 0 failures |
| `./gradlew jvmTest` | 29 passed, 0 failures |
| `./gradlew macosArm64Test` | 22 passed, 0 failures |
| `./gradlew linkDebugTestLinuxArm64 linkDebugTestLinuxX64` | both test binaries linked |
| `zig build static -Dtarget=x86_64-windows-gnu` | `pixeldiff.lib` produced |
| Windows JNI | `pixeldiff_jni.dll` is a PE32+ x86-64 DLL inside `pixeldiff-jvm-0.2.0.jar` |
| `scripts/package-release.py --verify --no-build` | checksum matches `Package.swift` |

JVM and Kotlin/Native both matched the C report, including the heatmap bytes. Swift matched the
same report.

## Not run

- Linux containers. Colima was stopped, so `scripts/kotlin-linux-test.sh` did not execute the
  binaries. The Linux JNI libraries and Kotlin/Native test binaries were only cross-compiled.
- Windows. The DLL and the static library were cross-compiled and not loaded on Windows.
- `leaks` on the macOS Kotlin test binary was not repeated.
- CircleCI was not started. No GitHub Release was published. No Vylnar baseline image was changed.
