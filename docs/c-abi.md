# C ABI

`core/include/pixeldiff.h` is the only interface between the Zig core and the wrappers (Swift,
Kotlin/Native through cinterop, the JVM through the JNI shim in `kotlin/native/`). Everything a
wrapper shows to its users is computed behind this header; wrappers only convert types.

Build the static library with `zig build` in `core/` (`zig-out/lib/libpixeldiff.a`), or for another
target with `zig build -Dtarget=aarch64-linux-gnu.2.17 -Doptimize=ReleaseFast`. The library links
libc and uses the C allocator.

## Conventions

| Rule | Detail |
|------|--------|
| Status codes | Every fallible function returns `pd_status`; `PD_OK` is `0`. `pd_status_message` gives a static English string. |
| Handles | `pd_image` and `pd_result` are opaque. Free them with `pd_image_free` / `pd_result_free`; both accept `NULL`. |
| Byte output | Encoded PNGs, HTML, JSON and descriptions come back in a `pd_buffer { data, len }` owned by the caller. Free it with `pd_buffer_free`, which resets it to `{NULL, 0}` and accepts an empty buffer. On error the buffer is not written, so start from `{0}`. |
| Strings in | `title` and `pd_output_format_parse` take NUL-terminated UTF-8. `NULL` title means empty. Invalid UTF-8 in a title is replaced with U+FFFD in JSON. |
| Strings out | `pd_version`, `pd_status_message`, `pd_kind_name` return static strings; do not free them. |
| Pixels | Straight (not premultiplied) RGBA8, row-major, sRGB, no row padding: stride is always `width * 4`. |
| Enums | `pd_status`, `pd_kind`, `pd_reason`, `pd_output_format`, `pd_png_compression`, `pd_crop_source` are stable integers. New values may be appended; bind them as non-strict enums and map unknown values to a fallback. |
| Threads | Functions are reentrant. Handles are immutable after creation, so one handle may be read from many threads at once; it must not be freed while any call on it is running. |

## Status codes

| Code | Name | Typical cause |
|-----:|------|---------------|
| 0 | `PD_OK` | |
| 1 | `PD_ERROR_INVALID_ARGUMENT` | `NULL` pointer, zero width or height, `len != width * height * 4`, image or canvas above the size limit, unknown `pd_png_compression` / `pd_crop_source` value, unknown output format text |
| 2 | `PD_ERROR_DECODE` | Not a PNG, truncated data, bad CRC, corrupt deflate stream |
| 3 | `PD_ERROR_OUT_OF_MEMORY` | An allocation failed (including inside the output writers) |
| 4 | `PD_ERROR_INVALID_OPTIONS` | `threshold` outside `[0, 1]` or NaN, `max_diff_ratio` above 1 or NaN (a negative ratio means unset) |
| 5 | `PD_ERROR_UNSUPPORTED` | PNG header the decoder does not accept: unknown color type, compression or filter method, or interlace method |
| 6 | `PD_ERROR_OUT_OF_RANGE` | Region index `>= region_count` |

## Size limits

An image, and the comparison canvas (the larger width times the larger height of both images),
may hold at most `16384 * 16384` pixels (1 GiB of RGBA). Larger inputs fail with
`PD_ERROR_INVALID_ARGUMENT` before anything is allocated, so the 32-bit sizes used by the
renderers cannot overflow.

## Functions

```c
const char *pd_version(void);                         /* "0.2.0" */
const char *pd_status_message(pd_status status);
const char *pd_kind_name(pd_kind kind);               /* "colorChange", ... (JSON names) */
void        pd_options_init(pd_options *options);     /* defaults, see below */
pd_status   pd_output_format_parse(const char *text, pd_output_format *out);

pd_status   pd_image_decode_png(const uint8_t *data, size_t len, pd_image **out);
pd_status   pd_image_from_rgba(uint32_t width, uint32_t height, const uint8_t *rgba, size_t len, pd_image **out);
uint32_t    pd_image_width(const pd_image *image);
uint32_t    pd_image_height(const pd_image *image);
const uint8_t *pd_image_pixels(const pd_image *image); /* borrowed; valid until pd_image_free */
pd_status   pd_image_encode_png(const pd_image *image, pd_png_compression compression, pd_buffer *out);
void        pd_image_free(pd_image *image);

pd_status   pd_compare(const pd_image *expected, const pd_image *actual, const pd_options *options, pd_result **out);
pd_status   pd_compare_with_ssim(const pd_image *expected, const pd_image *actual, const pd_options *options, double minimum_ssim, pd_result **out);
pd_status   pd_result_ssim(const pd_result *result, pd_similarity *out);
bool        pd_image_rect_fits(const pd_image *image, pd_rect rect);
pd_status   pd_result_heatmap_png(const pd_result *result, pd_buffer *out);
void        pd_result_summary(const pd_result *result, pd_summary *out);
pd_status   pd_result_region(const pd_result *result, size_t index, pd_region *out);
pd_status   pd_result_region_description(const pd_result *result, size_t index, pd_buffer *out);
pd_status   pd_result_render_png(const pd_result *result, const char *title, pd_buffer *out);
pd_status   pd_result_render_html(const pd_result *result, const char *title, pd_buffer *out);
pd_status   pd_result_json(const pd_result *result, const char *title, pd_buffer *out);
pd_status   pd_result_crop_png(const pd_result *result, size_t index, pd_crop_source source, pd_buffer *out);
void        pd_result_free(pd_result *result);
void        pd_buffer_free(pd_buffer *buffer);
```

`pd_image_from_rgba` and `pd_compare` copy their inputs: the caller may free the source buffer or
images right after the call. A `pd_result` keeps its own copies of both images for rendering.

### Options

| Field | Default | Meaning |
|-------|---------|---------|
| `threshold` | `0.1` | Per-pixel YIQ threshold in `[0, 1]` |
| `ignore_antialiasing` | `true` | Anti-aliased pixels are reported but do not fail |
| `max_diff_pixels` | `-1` (unset) | Fail above this many counted pixels |
| `max_diff_ratio` | `-1` (unset) | Fail above this share of the canvas, in `[0, 1]` |
| `merge_distance` | `8` | Merge clusters at most this many pixels apart |
| `max_regions` | `64` | Report at most this many regions; the rest is counted in `omitted_regions` |
| `ignore_regions`, `ignore_region_count` | `NULL`, `0` | Rectangles excluded from the comparison |

`pd_rect` uses `int32_t` x/y/width/height. Rectangles are clipped to the overlap of both images (the
area outside it is `missing` and always counts); `x + width` saturates at `INT32_MAX`, so a
rectangle never wraps around. A negative width or height is an empty rectangle. The wrappers reject negative sizes before calling the core.

## Example

[`examples/c/compare.c`](../examples/c/compare.c) is a complete program: it decodes two PNG files,
compares them with the default options, prints every region and writes the diff image, freeing
every handle and buffer on every path. It builds with Zig against the core in this checkout:

```sh
cd examples/c
zig build test     # runs it on fixtures/sample; the diff must equal fixtures/golden/sample-diff.png
zig build run -- expected.png actual.png diff.png
```

Expected output on the sample pair (exit code 1, images differ):

```
0.2.0 FAIL: 2736 px, 2 region(s)
  #1 colorChange Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 80x30 px region at (20, 20).
  #2 shift Content moved by (4, 2) px within a 44x26 px region at (120, 90).
```

## Stability

- Adding functions, appending enum values and appending fields at the **end** of `pd_summary` or
  `pd_region` is compatible for readers that only receive these structs. `pd_options` is filled
  by the caller, so a new field there needs `pd_options_init` and is a breaking change for
  callers that build the struct by hand.
- The JNI shim reports its own layout version (`PD_JNI_ABI` in `kotlin/native/pixeldiff_jni.c`);
  `NativeLoader` refuses a library whose version differs from the Kotlin code (`Jni.ABI_VERSION`).
- The Swift package pins the prebuilt core by `coreVersion` and checksum in `Package.swift`; see
  [releasing.md](releasing.md).
