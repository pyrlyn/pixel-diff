// SPDX-License-Identifier: Apache-2.0
/*
 * Runs the shared synthetic fixture set through the C ABI and prints one line per case.
 * Swift and Kotlin tests load the same PNGs and require the same core JSON.
 *
 * Usage: suite <heatmap.png> <identical> <shift-expected> <shift-actual>
 *              <size-expected> <size-actual> <ssim-expected> <ssim-actual>
 *              <mask-expected> <mask-actual> <alpha-expected> <alpha-actual> <bad.bin>
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "pixeldiff.h"

static uint8_t *read_file(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    uint8_t *data = NULL;
    long size = -1;
    if (fseek(f, 0, SEEK_END) == 0) size = ftell(f);
    if (size >= 0 && fseek(f, 0, SEEK_SET) == 0) data = malloc(size == 0 ? 1 : (size_t)size);
    if (data) *len = fread(data, 1, (size_t)size, f);
    fclose(f);
    return data;
}

static pd_image *decode(const char *path, pd_status *status) {
    size_t len = 0;
    uint8_t *bytes = read_file(path, &len);
    pd_image *image = NULL;
    *status = bytes ? pd_image_decode_png(bytes, len, &image) : PD_ERROR_INVALID_ARGUMENT;
    free(bytes);
    return image;
}

static void print_json(const char *name, pd_result *result) {
    pd_buffer json = {0};
    pd_status status = pd_result_json(result, name, &json);
    if (status != PD_OK) {
        printf("%s ERROR %s\n", name, pd_status_message(status));
    } else {
        printf("%s %.*s\n", name, (int)json.len, (const char *)json.data);
    }
    pd_buffer_free(&json);
}

/* minimum_ssim < 0 keeps the legacy pd_compare entry point. */
static pd_result *compare(pd_image *expected, pd_image *actual, double threshold, double minimum_ssim,
                          const pd_rect *ignore, size_t ignore_count, pd_status *status) {
    pd_options options;
    pd_options_init(&options);
    options.threshold = threshold;
    options.ignore_regions = ignore;
    options.ignore_region_count = ignore_count;
    pd_result *result = NULL;
    *status = minimum_ssim < 0 ? pd_compare(expected, actual, &options, &result)
                               : pd_compare_with_ssim(expected, actual, &options, minimum_ssim, &result);
    return result;
}

static void run_pair(const char *name, const char *expected_path, const char *actual_path, double threshold,
                     double minimum_ssim, const pd_rect *ignore, size_t ignore_count, pd_result **kept) {
    pd_status status = PD_OK;
    pd_image *expected = decode(expected_path, &status);
    pd_image *actual = NULL;
    pd_result *result = NULL;
    if (status == PD_OK) actual = decode(actual_path, &status);
    if (status == PD_OK) result = compare(expected, actual, threshold, minimum_ssim, ignore, ignore_count, &status);
    if (status != PD_OK) {
        printf("%s ERROR %s\n", name, pd_status_message(status));
    } else {
        print_json(name, result);
        if (kept) *kept = result;
    }
    if (!kept || *kept != result) pd_result_free(result);
    pd_image_free(actual);
    pd_image_free(expected);
}

static void bad_input(const char *name, const uint8_t *bytes, size_t len) {
    pd_image *image = NULL;
    pd_status status = pd_image_decode_png(bytes, len, &image);
    pd_image_free(image);
    printf("%s ERROR %s\n", name, pd_status_message(status));
}

int main(int argc, char **argv) {
    if (argc != 14) {
        fprintf(stderr, "usage: %s heatmap.png <12 fixture paths>\n", argv[0]);
        return 2;
    }
    const char *heatmap_path = argv[1];
    pd_rect mask = {0, 0, 2, 3};
    pd_rect all = {0, 0, 9, 7};
    pd_result *gated = NULL;

    run_pair("identical", argv[2], argv[2], 0.1, -1, NULL, 0, NULL);
    run_pair("shift", argv[3], argv[4], 0.1, -1, NULL, 0, NULL);
    run_pair("size", argv[5], argv[6], 0.1, -1, NULL, 0, NULL);
    run_pair("ssim-legacy", argv[7], argv[8], 1, -1, NULL, 0, NULL);
    run_pair("ssim-gate", argv[7], argv[8], 1, 0.99, NULL, 0, &gated);
    run_pair("mask", argv[9], argv[10], 0.1, 1, &mask, 1, NULL);
    run_pair("mask-all", argv[9], argv[10], 0.1, 0, &all, 1, NULL);
    run_pair("alpha", argv[11], argv[12], 0.1, 1, NULL, 0, NULL);

    size_t bad_len = 0;
    uint8_t *bad = read_file(argv[13], &bad_len);
    bad_input("bad-bytes", bad ? bad : (const uint8_t *)"", bad ? bad_len : 0);
    free(bad);
    bad_input("bad-empty", NULL, 0);

    if (gated) {
        pd_buffer first = {0};
        pd_buffer second = {0};
        pd_status a = pd_result_json(gated, "ssim-gate", &first);
        pd_status b = pd_result_json(gated, "ssim-gate", &second);
        int same = a == PD_OK && b == PD_OK && first.len == second.len &&
                   (first.len == 0 || memcmp(first.data, second.data, first.len) == 0);
        printf("report %s\n", same ? "equal" : "differ");
        pd_buffer_free(&first);
        pd_buffer_free(&second);

        pd_buffer heat = {0};
        pd_status heat_status = pd_result_heatmap_png(gated, &heat);
        FILE *out = heat_status == PD_OK ? fopen(heatmap_path, "wb") : NULL;
        size_t written = out ? fwrite(heat.data, 1, heat.len, out) : 0;
        if (out && fclose(out) != 0) written = 0;
        printf("heatmap %s\n", (heat_status == PD_OK && written == heat.len) ? "written" : "error");
        pd_buffer_free(&heat);

        pd_image *image = NULL;
        pd_status image_status = PD_OK;
        image = decode(argv[2], &image_status);
        pd_rect inside = {1, 1, 2, 2};
        pd_rect outside = {7, 0, 2, 1};
        int in_ok = image && pd_image_rect_fits(image, inside);
        int out_ok = image && pd_image_rect_fits(image, outside);
        printf("geometry %d %d\n", in_ok ? 1 : 0, out_ok ? 1 : 0);
        pd_image_free(image);
    } else {
        printf("report differ\nheatmap error\ngeometry 0 0\n");
    }
    pd_result_free(gated);
    return 0;
}
