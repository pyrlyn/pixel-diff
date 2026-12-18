// SPDX-License-Identifier: Apache-2.0
/*
 * Compares two PNG files with the pixel-diff C ABI and writes the diff image.
 * Usage: compare expected.png actual.png diff.png
 * Exit codes match the Swift CLI: 0 pass, 1 images differ, 2 error.
 */
#include <stdio.h>
#include <stdlib.h>

#include "pixeldiff.h"

static uint8_t *read_file(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    uint8_t *data = NULL;
    long size = -1;
    if (fseek(f, 0, SEEK_END) == 0) size = ftell(f);
    if (size > 0) {
        int rewound = fseek(f, 0, SEEK_SET) == 0;
        if (rewound) data = malloc((size_t)size);
    }
    if (data) *len = fread(data, 1, (size_t)size, f);
    fclose(f);
    return data;
}

int main(int argc, char **argv) {
    if (argc != 4) {
        fprintf(stderr, "usage: %s expected.png actual.png diff.png\n", argv[0]);
        return 2;
    }
    size_t elen = 0, alen = 0;
    uint8_t *e = read_file(argv[1], &elen);
    uint8_t *a = read_file(argv[2], &alen);
    pd_image *expected = NULL, *actual = NULL;
    pd_result *result = NULL;
    pd_buffer png = {0};
    pd_summary summary = {0};
    pd_status s = (e && a) ? PD_OK : PD_ERROR_INVALID_ARGUMENT;
    if (s == PD_OK) s = pd_image_decode_png(e, elen, &expected);
    if (s == PD_OK) s = pd_image_decode_png(a, alen, &actual);
    // The images own copies of the pixels, so the file bytes can go right away.
    free(e);
    free(a);

    pd_options options;
    pd_options_init(&options);
    if (s == PD_OK) s = pd_compare(expected, actual, &options, &result);
    if (s == PD_OK) {
        pd_result_summary(result, &summary);
        printf("%s %s: %llu px, %zu region(s)\n", pd_version(), summary.passed ? "PASS" : "FAIL",
               (unsigned long long)summary.diff_pixels, summary.region_count);
        for (size_t i = 0; s == PD_OK && i < summary.region_count; i++) {
            pd_region region;
            pd_buffer text = {0};
            s = pd_result_region(result, i, &region);
            if (s == PD_OK) s = pd_result_region_description(result, i, &text);
            if (s == PD_OK) printf("  #%u %s %.*s\n", region.id, pd_kind_name(region.kind), (int)text.len, (const char *)text.data);
            pd_buffer_free(&text);
        }
    }
    if (s == PD_OK) s = pd_result_render_png(result, "sample", &png);
    if (s == PD_OK) {
        FILE *out = fopen(argv[3], "wb");
        size_t written = 0;
        if (out) {
            written = fwrite(png.data, 1, png.len, out);
            // fclose flushes the buffer, so a full disk can surface only here.
            if (fclose(out) != 0) written = 0;
        }
        if (written != png.len) s = PD_ERROR_INVALID_ARGUMENT;
    }
    if (s != PD_OK) fprintf(stderr, "pixel-diff: %s\n", pd_status_message(s));

    pd_buffer_free(&png);
    pd_result_free(result);
    pd_image_free(actual);
    pd_image_free(expected);
    if (s != PD_OK) return 2;
    return summary.passed ? 0 : 1;
}
