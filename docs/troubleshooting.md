# Troubleshooting and limitations

## Error diagnostics

Every wrapper passes the core's `pd_status` through unchanged: Swift as `PixelDiffError.core`,
Kotlin as `CoreException.status`, C as the return value. The table maps what you see to the cause.

| Symptom | Cause | Fix |
|---------|-------|-----|
| `Decode` / status 2 on a PNG | Not a PNG, a truncated file, a CRC mismatch or a corrupt deflate stream | Check the file with another viewer; re-record the baseline |
| `Unsupported` / status 5 | A PNG header with an unknown color type, compression, filter or interlace method | Re-encode as a standard PNG |
| `InvalidArgument` / status 1 from `fromRgba` / `init(rgba:)` | The buffer is not exactly `width * height * 4` bytes, or a size is zero | Pass tightly packed RGBA8 with no row padding |
| `InvalidArgument` / status 1 on a large image or comparison | More than `16384 * 16384` pixels in an image or in the comparison canvas | Compare smaller crops |
| `InvalidOptions` | `threshold` or `maxDiffRatio` outside `[0, 1]` or NaN; in the wrappers also negative counts or rectangle sizes | Fix the option; the message names it |
| `OutOfRange` / status 6 | Region index `>= regions.size` in `cropPng` | Use indices from `result.regions` (0-based; `id` is 1-based) |
| `OutOfMemory` / status 3 | An allocation failed, usually for very large images | Compare smaller images or raise the memory limit |
| Kotlin `NativeLibraryException: ... has no native library for ...` | The JVM runs on a platform without a packaged library (see [platforms.md](platforms.md)) | Build `libpixeldiff_jni` with `kotlin/native/build.zig` and pass `-Dpixeldiff.library.path=<file>` |
| Kotlin `NativeLibraryException: ... could not load ...` | Usually glibc older than 2.17 or musl, or a `noexec` temporary directory | Use a glibc distribution; set `java.io.tmpdir` to an executable directory, or pass the library path |
| Kotlin `NativeLibraryException: ... has ABI n, this wrapper needs m` or `... is not a pixel-diff JNI library` | `-Dpixeldiff.library.path` points at a library from another build, or at an unrelated library | Use the library from the same build as the Kotlin classes |
| Kotlin `IllegalStateException: PixelImage is closed` | A call after `close()` (or after `use { }` returned) | Keep the object open while it is used |
| Swift test fails with "missing baseline" in CI | Baselines are recorded only outside CI | Record locally with `PIXELDIFF_RECORD=1` and commit the PNG |
| Swift `invalidOptions` from `ArtifactWriter` about a directory | The artifact directory holds files pixel-diff did not write | Pick an empty directory; pixel-diff never deletes files it does not own |
| Swift package fails to resolve the binary target | The release asset for `coreVersion` is not published yet, or the checksum changed | Build locally: `moon run core:build`, then `PIXELDIFF_LOCAL_CORE=1` (see [releasing.md](releasing.md)) |

To see what the core decided, write the JSON (`coreJson()` in Kotlin, `pd_result_json` in C,
`result.json` in the Swift artifact folder): it holds every option and region with its kind,
confidence and colors.

## Limitations

### Comparison

- Images are compared as 8-bit sRGB RGBA. 16-bit PNGs are reduced to 8 bits; HDR is not supported.
  The core ignores ICC profiles and gamma chunks: the Swift package converts tagged PNGs to sRGB
  through ImageIO before comparing, the Kotlin library and the C ABI do not.
- Images and the comparison canvas are limited to `16384 * 16384` pixels.
- Classification is heuristic ([algorithm.md](algorithm.md#6-region-classification)): shifts are
  found only within ±16 px and for regions up to 256×256 px; larger moves come out as
  `shapeChange` or as added and removed pairs.
- Every region is classified before `maxRegions` truncates the list, so a comparison with many
  thousands of small regions spends time on regions it does not report.
- The comparison is single-threaded. Run independent comparisons in parallel instead.

### Swift

- See [snapshot-testing.md](snapshot-testing.md#limitations) for rendering, appearance and naming
  limitations of `assertSnapshot`.

### Kotlin

- No file, platform image or color-space API: pass PNG bytes or RGBA buffers.
- No snapshot assertion, artifact writer, agent report or CLI (Swift-only features).
- Every native call copies its byte output into a new `ByteArray`.
- Not published to Maven Central.

### Platforms

See [platforms.md](platforms.md): Intel macOS, Windows, musl Linux, iOS, Android, JS and Wasm have
no binaries. Linux x86_64 is tested under Rosetta, not on x86_64 hardware.
