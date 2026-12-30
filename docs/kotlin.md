# Kotlin Multiplatform

`kotlin/` holds `dev.pyrlyn.pixeldiff:pixeldiff`, a Kotlin Multiplatform library with one public
API in `commonMain`. It does not reimplement anything: every comparison, PNG encode and decode,
render and report goes through the C ABI of the same Zig core the Swift package uses
([c-abi.md](c-abi.md)), so results are byte-identical across Swift, the JVM and Kotlin/Native.

| Target | Binding | Native code |
|--------|---------|-------------|
| `jvm` (Java 17+) | JNI: `kotlin/native/pixeldiff_jni.c`, a thin shim over `pd_*` | `libpixeldiff_jni.{dylib,so}` packed in the jar |
| `macosArm64`, `linuxArm64`, `linuxX64` | cinterop on `pixeldiff.h` | `libpixeldiff.a` embedded in the cinterop klib |

Which of these were tested where: [platforms.md](platforms.md).

## Dependency

The library is not on Maven Central. Builds of this repository publish it to GitHub Packages
(`https://maven.pkg.github.com/pyrlyn/pixel-diff`, which needs a GitHub token even to read) or to
a local directory; see [Building and publishing](#building-and-publishing).

```kotlin
// settings.gradle.kts
dependencyResolutionManagement {
    repositories {
        mavenCentral()
        maven("https://maven.pkg.github.com/pyrlyn/pixel-diff") {
            credentials {
                username = providers.environmentVariable("GITHUB_ACTOR").get()
                password = providers.environmentVariable("GITHUB_TOKEN").get()
            }
        }
    }
}

// build.gradle.kts
kotlin {
    sourceSets {
        commonMain.dependencies { implementation("dev.pyrlyn.pixeldiff:pixeldiff:0.2.0") }
    }
}
```

A JVM-only project can depend on `dev.pyrlyn.pixeldiff:pixeldiff-jvm:0.2.0`.

## Example

```kotlin
import dev.pyrlyn.pixeldiff.CompareOptions
import dev.pyrlyn.pixeldiff.PixelDiff

/** Returns the diff image when the screenshots differ, or null when they match. */
fun diffOrNull(expectedPng: ByteArray, actualPng: ByteArray): ByteArray? =
    PixelDiff.compare(expectedPng, actualPng, CompareOptions(maxDiffPixels = 10)).use { comparison ->
        val result = comparison.result
        for (region in result.regions) {
            println("#${region.id} ${region.kind.wireName} ${region.description}")
        }
        if (result.passed) null else comparison.diffPng(title = "card")
    }
```

This exact function runs on every target as `DocExampleTest`. On `fixtures/sample` it prints:

```
#1 colorChange Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 80x30 px region at (20, 20).
#2 shift Content moved by (4, 2) px within a 44x26 px region at (120, 90).
```

## API

All public types live in `dev.pyrlyn.pixeldiff`. Names follow the Swift package; differences are
listed [below](#differences-from-the-swift-package).

| Type | What it is |
|------|------------|
| `PixelImage` | A native RGBA8 image. `fromRgba(bytes, width, height)`, `decodePng(bytes)`, `width`, `height`, `rgba()` (a copy), `encodePng(PngCompression)`, `contains(rect)`, `close()`. `BYTES_PER_PIXEL = 4`. |
| `PixelDiff` | `compare(expected, actual, options)` for images or PNG bytes, `version` (core version). |
| `CompareOptions` | `threshold = 0.1`, `ignoreAntialiasing = true`, `maxDiffPixels: Long? = null`, `maxDiffRatio: Double? = null`, `mergeDistance = 8`, `maxRegions = 64`, `ignoreRegions: List<PixelRect>`, `minimumSSIM: Double? = null`. Validated before the core is called. `null` keeps the previous `pd_compare` behavior. |
| `Comparison` | `result: CompareResult` (read once), `structuralSimilarity()`, `heatmapPng()`, `diffPng(title)`, `diffHtml(title)`, `coreJson(title)`, `cropPng(regionIndex, CropSource)`, `close()`. |
| `CompareResult` | `passed`, `reason: FailureReason`, `canvasSize`, `expectedSize`, `actualSize`, `diffPixels`, `antialiasedPixels`, `ignoredPixels`, `diffRatio`, `regions`, `omittedRegions`, `structuralSimilarity` (set only when `minimumSSIM` is set). |
| `DiffRegion` | `id` (1-based, as drawn on `diff.png`), `kind: DiffKind`, `bounds: PixelRect`, `pixelCount`, `areaRatio`, `confidence`, `colorExpected` / `colorActual: RgbaColor`, `deltaE`, `dx`, `dy`, `scaleX`, `scaleY`, `sizeExpected`, `sizeActual`, `countsAsFailure`, `description`. |
| `DiffKind` | `ColorChange`, `ContentAdded`, `ContentRemoved`, `Shift`, `Resize`, `ShapeChange`, `AntialiasOnly`, `SizeMismatch`; `wireName` is the JSON name. |
| `DiffOutputFormat` | `Png`, `Html`, `Both`; `parse(text)`, `resolve(parameter, cliValue, environment)` with the same priority as Swift. |
| `PixelRect`, `PixelSize`, `RgbaColor` | Value types; `PixelRect.parse("x,y,w,h")`, `RgbaColor.hex`. |
| `CropSource`, `PngCompression` | `Expected` / `Actual` / `Diff`; `Standard` / `Fast`. |

Regions are ordered largest first (pixel count, then top to bottom, then left to right) and at most
`maxRegions` are returned; `omittedRegions` counts the rest. Region semantics, kinds and confidences
are described in [algorithm.md](algorithm.md).

### Pixels: size, stride and channels

`fromRgba` takes straight (not premultiplied) RGBA8 in sRGB, row-major, with no row padding: the
array must hold exactly `width * height * 4` bytes, stride is always `width * 4`. Width and height
must be positive and the image at most `16384 * 16384` pixels. `rgba()` returns the same layout.
There is no color management: convert other color spaces or premultiplied data before calling.

### Errors

Every failure is a subclass of the sealed `PixelDiffException`, except use after `close()`.

| Exception | When |
|-----------|------|
| `InvalidOptionsException(reason)` | `threshold`, `maxDiffRatio` or `minimumSSIM` outside `[0, 1]` or NaN, a negative `maxDiffPixels`, `mergeDistance` or `maxRegions`, an ignore rectangle with a negative size |
| `ImageConversionException(reason)` | Negative width or height, or a result too large for a `ByteArray` |
| `CoreException(code, statusMessage)` | The core returned a status; `status: CoreStatus` names it (`InvalidArgument`, `Decode`, `OutOfMemory`, `InvalidOptions`, `Unsupported`, `OutOfRange`) |
| `UnknownOutputFormatException(value, source)` | `DiffOutputFormat.resolve` got an unknown CLI or environment value |
| `NativeLibraryException` | JVM only: the JNI library is missing for this platform, cannot be loaded, or has a different ABI version |
| `IllegalStateException` | A method was called on a closed `PixelImage` or `Comparison` |

Status codes and their causes: [c-abi.md](c-abi.md#status-codes). Diagnosis of common failures:
[troubleshooting.md](troubleshooting.md).

### Titles

`diffPng`, `diffHtml` and `coreJson` take a title shown in the image header and the JSON. It is
passed as UTF-8 and cut at the first NUL character, because C strings end there; the JVM side sends
real UTF-8 bytes, not JNI's modified UTF-8, so emoji and other supplementary characters survive.

## Memory ownership

`PixelImage` and `Comparison` own native memory and implement `AutoCloseable`; use `use { }`.

- `close()` is idempotent and frees the native handle exactly once.
- A call that is running when another thread calls `close()` finishes first; the handle is freed
  when the last such call returns. Calls that start after `close()` throw `IllegalStateException`.
- An object that is never closed is freed by a cleaner (`java.lang.ref.Cleaner` on the JVM,
  `kotlin.native.ref.createCleaner` on Kotlin/Native) after it becomes unreachable. That is a
  safety net, not a schedule: native memory is invisible to the garbage collector, so close
  explicitly in loops.
- `PixelDiff.compare` copies both images into the result, so the images may be closed right after.
  `Comparison.result` is plain Kotlin data and stays readable after `close()`.
- Every `ByteArray` the library returns is a copy owned by the caller; the native buffer is freed
  before the call returns, also when it throws.
- Both classes may be used from several threads at once; the core never mutates a handle after
  creating it.

## Native library loading (JVM)

On first use the JVM side loads `libpixeldiff_jni` once per class loader:

1. If the system property `pixeldiff.library.path` is set, the file it names.
2. Otherwise `dev/pyrlyn/pixeldiff/native/<os>-<arch>/` from the jar, where `<os>-<arch>` is one of
   `macos-aarch64`, `linux-x86_64`, `linux-aarch64`, `windows-x86_64`. The file is copied into a new private
   temporary directory (deleted on exit) and loaded from there.

The library reports an ABI version, and a mismatch with the Kotlin classes is refused. Any failure
becomes a `NativeLibraryException` naming the platform, the supported platforms and the file that
was tried; it is thrown again on every later call instead of turning into a `NoClassDefFoundError`.
The Linux libraries need glibc 2.17 or newer; musl (Alpine) is not supported.

## Differences from the Swift package

| Swift | Kotlin | Why |
|-------|--------|-----|
| `PixelImage.load(contentsOf:)`, `PixelImage(cgImage:)`, `makeCGImage()`, ICC conversion through ImageIO | `decodePng(bytes)`, `fromRgba(...)` | No platform image API in common code; read files and convert color spaces in the app |
| `ArtifactWriter`, `AgentReport`, `SnapshotVerifier`, `assertSnapshot`, `pixeldiff` CLI | Not provided | They are Swift-side features on top of the core; the Kotlin library covers the core API (`Comparison` renders every artifact the writer needs) |
| `maxDiffPixels: Int?` | `Long?` | The core counts in 64 bits |
| Errors as `PixelDiffError` cases | Sealed `PixelDiffException` subclasses | Kotlin idiom; same categories |

## Building and publishing

Requirements: JDK 21 (the Gradle toolchain; the library targets Java 17), Zig 0.17.1 (`mise
install` at the repository root), and a macOS arm64 or Linux host for Kotlin/Native.

```sh
cd kotlin
mise exec -- ./gradlew jvmTest macosArm64Test      # build the core with Zig and run the tests
mise exec -- ./gradlew publishAllPublicationsToBuildRepository   # kotlin/build/repo
GITHUB_ACTOR=... GITHUB_TOKEN=... mise exec -- ./gradlew publishAllPublicationsToGithubPackagesRepository
```

Gradle calls `zig build` in `kotlin/native/` once per target: `zigStatic<Target>` for the
cinterop archive and `zigJni<Os><Arch>` for each JNI library, all cross-compiled from one host
with `-Doptimize=ReleaseFast`. The JNI headers come from the JDK 21 toolchain. Set `ZIG` to use a
specific Zig binary. `-Ppixeldiff.skipZig=true` reuses libraries already in
`kotlin/pixeldiff/build/zig/` (for example inside a Linux container without Zig).

Every dependency Gradle downloads, plugins and the Kotlin/Native compiler included, is checked
against the SHA-256 sums in `kotlin/gradle/verification-metadata.xml`. After changing a dependency,
or when building Kotlin/Native on a host whose compiler is not listed yet (it was generated on
macOS arm64), refresh it and review the diff:

```sh
mise exec -- ./gradlew --write-verification-metadata sha256 jvmTest macosArm64Test publishAllPublicationsToBuildRepository
```

The version comes from `pixeldiff.version` in `kotlin/gradle.properties`. Keep it equal to the core
version (`PixelDiff.version`, `coreVersion` in `Package.swift`) when you release.

`jvmTest` also runs in GitHub Actions on `ubuntu-latest` ([[CI]]). Linux hosts with more than
one GCC (Ubuntu 24.04: gcc-13 and gcc-14) need
`-Wno-gcc-install-dir-libstdcxx` on the JNI C flags, or Zig 0.17's Clang turns that host
diagnostic into a failed `-Werror` build.

Linux Kotlin/Native checks run in Docker on Colima (arm64 VM) with the libraries cross-compiled
on the host; [platforms.md](platforms.md) has the exact commands. Those container runs are not
in CI.
