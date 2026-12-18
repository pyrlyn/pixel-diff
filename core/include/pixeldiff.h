/*
 * pixel-diff C API.
 *
 * Screenshot comparison core written in Zig and exported with a C ABI so it can
 * be bound from any language. Conventions:
 *   - Every fallible function returns a pd_status; PD_OK is zero.
 *   - pd_image and pd_result are opaque handles; free them with pd_image_free and
 *     pd_result_free.
 *   - Byte output is returned in a pd_buffer owned by the caller; free it with
 *     pd_buffer_free.
 *   - All pixels are straight (non-premultiplied) RGBA8, row-major, sRGB.
 *   - Functions are thread-safe as long as a handle is not freed while in use.
 */
#ifndef PIXELDIFF_H
#define PIXELDIFF_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum pd_status {
    PD_OK = 0,
    PD_ERROR_INVALID_ARGUMENT = 1,
    PD_ERROR_DECODE = 2,
    PD_ERROR_OUT_OF_MEMORY = 3,
    PD_ERROR_INVALID_OPTIONS = 4,
    PD_ERROR_UNSUPPORTED = 5,
    PD_ERROR_OUT_OF_RANGE = 6,
} pd_status;

/* Kind of a difference region. */
typedef enum pd_kind {
    PD_KIND_COLOR_CHANGE = 0,
    PD_KIND_CONTENT_ADDED = 1,
    PD_KIND_CONTENT_REMOVED = 2,
    PD_KIND_SHIFT = 3,
    PD_KIND_RESIZE = 4,
    PD_KIND_SHAPE_CHANGE = 5,
    PD_KIND_ANTIALIAS_ONLY = 6,
    PD_KIND_SIZE_MISMATCH = 7,
} pd_kind;

/* Why a comparison failed. */
typedef enum pd_reason {
    PD_REASON_NONE = 0,
    PD_REASON_PIXELS_DIFFER = 1,
    PD_REASON_SIZE_MISMATCH = 2,
    PD_REASON_STRUCTURAL_SIMILARITY = 3,
} pd_reason;

/* Which diff artifacts to produce. PNG is the default. */
typedef enum pd_output_format {
    PD_FORMAT_PNG = 0,
    PD_FORMAT_HTML = 1,
    PD_FORMAT_BOTH = 2,
} pd_output_format;

/* PNG compression effort. Both are lossless and deterministic. */
typedef enum pd_png_compression {
    PD_PNG_DEFAULT = 0,
    PD_PNG_FAST = 1,
} pd_png_compression;

typedef enum pd_crop_source {
    PD_CROP_EXPECTED = 0,
    PD_CROP_ACTUAL = 1,
    PD_CROP_DIFF = 2,
} pd_crop_source;

typedef struct pd_image pd_image;
typedef struct pd_result pd_result;

typedef struct pd_buffer {
    uint8_t *data;
    size_t len;
} pd_buffer;

typedef struct pd_rect {
    int32_t x;
    int32_t y;
    int32_t width;
    int32_t height;
} pd_rect;

typedef struct pd_color {
    uint8_t r;
    uint8_t g;
    uint8_t b;
    uint8_t a;
} pd_color;

typedef struct pd_options {
    /* Per-pixel YIQ threshold in [0, 1]. Default 0.1. */
    double threshold;
    /* Antialiased pixels are reported but do not fail the comparison. Default true. */
    bool ignore_antialiasing;
    /* Fail above this many differing pixels; negative means "not set". */
    int64_t max_diff_pixels;
    /* Fail above this share of differing pixels in [0, 1]; negative means "not set".
       When neither limit is set, any differing pixel fails. */
    double max_diff_ratio;
    /* Clusters at most this many pixels apart are merged. Default 8. */
    uint32_t merge_distance;
    /* Maximum number of reported regions. Default 64. */
    uint32_t max_regions;
    /* Rectangles excluded from the comparison (may be NULL when count is 0). */
    const pd_rect *ignore_regions;
    size_t ignore_region_count;
} pd_options;

typedef struct pd_summary {
    bool passed;
    pd_reason reason;
    /* Comparison canvas: the maximum of both image sizes. */
    uint32_t width;
    uint32_t height;
    uint32_t expected_width;
    uint32_t expected_height;
    uint32_t actual_width;
    uint32_t actual_height;
    /* Pixels counted towards failure (including size-mismatch area). */
    uint64_t diff_pixels;
    uint64_t antialiased_pixels;
    uint64_t ignored_pixels;
    double diff_ratio;
    size_t region_count;
    uint32_t omitted_regions;
} pd_summary;

typedef struct pd_region {
    /* 1-based id matching the numbers drawn on diff images. */
    uint32_t id;
    uint32_t x;
    uint32_t y;
    uint32_t width;
    uint32_t height;
    uint64_t pixel_count;
    double area_ratio;
    pd_kind kind;
    double confidence;
    pd_color color_expected;
    pd_color color_actual;
    /* CIE76 difference between the dominant colors. */
    double delta_e;
    /* Offset for PD_KIND_SHIFT. */
    int32_t dx;
    int32_t dy;
    /* Scale and sizes for PD_KIND_RESIZE and PD_KIND_SIZE_MISMATCH. */
    double scale_x;
    double scale_y;
    uint32_t from_width;
    uint32_t from_height;
    uint32_t to_width;
    uint32_t to_height;
    bool counts_as_failure;
} pd_region;

/* Library version, e.g. "0.1.1". */
const char *pd_version(void);
/* Static English message for a status code. */
const char *pd_status_message(pd_status status);
/* Stable camelCase name of a kind, e.g. "colorChange". */
const char *pd_kind_name(pd_kind kind);

/* Fills options with the defaults. */
void pd_options_init(pd_options *options);

/* Parses "png", "html" or "both" (case-insensitive). */
pd_status pd_output_format_parse(const char *text, pd_output_format *out);

pd_status pd_image_decode_png(const uint8_t *data, size_t len, pd_image **out);
/* Copies width * height * 4 bytes of straight RGBA8. */
pd_status pd_image_from_rgba(uint32_t width, uint32_t height, const uint8_t *rgba, size_t len, pd_image **out);
uint32_t pd_image_width(const pd_image *image);
uint32_t pd_image_height(const pd_image *image);
/* Borrowed pointer to width * height * 4 bytes; valid until pd_image_free. */
const uint8_t *pd_image_pixels(const pd_image *image);
pd_status pd_image_encode_png(const pd_image *image, pd_png_compression compression, pd_buffer *out);
void pd_image_free(pd_image *image);

/* Compares actual against expected. options may be NULL for defaults. */
pd_status pd_compare(const pd_image *expected, const pd_image *actual, const pd_options *options, pd_result **out);
/* Additive gate; legacy pd_options ABI is unchanged. */
pd_status pd_compare_with_ssim(const pd_image *expected, const pd_image *actual, const pd_options *options,
                               double minimum_ssim, pd_result **out);
typedef struct pd_similarity {
    double score; /* [-1, 1], meaningful only if available */
    uint64_t samples;
    bool available;
} pd_similarity;
/* Similarity is unavailable for size mismatch or a fully masked overlap. */
pd_status pd_result_ssim(const pd_result *result, pd_similarity *out);
/* Strict positive rectangle within image bounds; never clips. */
bool pd_image_rect_fits(const pd_image *image, pd_rect rect);
/* Native-size raw delta heatmap; transparent masked pixels, magenta missing pixels. */
pd_status pd_result_heatmap_png(const pd_result *result, pd_buffer *out);
void pd_result_summary(const pd_result *result, pd_summary *out);
pd_status pd_result_region(const pd_result *result, size_t index, pd_region *out);
/* One-line English description of a region (UTF-8, not NUL-terminated). */
pd_status pd_result_region_description(const pd_result *result, size_t index, pd_buffer *out);
/* Expected | Actual | Diff composite PNG. title may be NULL. */
pd_status pd_result_render_png(const pd_result *result, const char *title, pd_buffer *out);
/* Self-contained interactive HTML viewer. title may be NULL. */
pd_status pd_result_render_html(const pd_result *result, const char *title, pd_buffer *out);
/* Result as deterministic JSON (sorted keys). title may be NULL. */
pd_status pd_result_json(const pd_result *result, const char *title, pd_buffer *out);
/* PNG crop of one region with a small context margin. */
pd_status pd_result_crop_png(const pd_result *result, size_t index, pd_crop_source source, pd_buffer *out);
void pd_result_free(pd_result *result);

void pd_buffer_free(pd_buffer *buffer);

#ifdef __cplusplus
}
#endif

#endif /* PIXELDIFF_H */
