// SPDX-License-Identifier: Apache-2.0
//
// JNI shim between dev.pyrlyn.pixeldiff.internal.Jni (Kotlin/JVM) and the C ABI in pixeldiff.h.
//
// Deliberately thin: no logic beyond moving bytes and numbers across the boundary. Every function
// returns a pd_status (or a plain value) and the Kotlin side turns statuses into exceptions, so
// this file never throws Java exceptions itself. The only Java exceptions that can escape are the
// ones the JVM raises on its own (OutOfMemoryError from NewByteArray); every such path frees what
// it owns before returning.
//
// Handles are pd_image* / pd_result* stored in a jlong. Ownership stays with the Kotlin objects,
// which free them exactly once (see NativeRef.kt).
#include <jni.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>

#include "pixeldiff.h"

// Bumped whenever a native signature below changes; the Kotlin loader refuses a library built
// for another layout instead of failing later with UnsatisfiedLinkError or reading garbage.
#define PD_JNI_ABI 2

#define SUMMARY_LONGS 13
#define SUMMARY_DOUBLES 1
#define REGION_LONGS 22
#define REGION_DOUBLES 5

static pd_image *image_of(jlong handle) { return (pd_image *)(intptr_t)handle; }
static pd_result *result_of(jlong handle) { return (pd_result *)(intptr_t)handle; }

// Moves a core-owned buffer into out[0] as a new byte[] and frees the core copy in every case.
static jint take_buffer(JNIEnv *env, pd_buffer *buffer, jobjectArray out) {
    if (buffer->len > (size_t)INT32_MAX) {
        pd_buffer_free(buffer);
        return PD_ERROR_OUT_OF_MEMORY;
    }
    jbyteArray array = (*env)->NewByteArray(env, (jsize)buffer->len);
    if (array == NULL) {
        pd_buffer_free(buffer);
        return PD_ERROR_OUT_OF_MEMORY;
    }
    if (buffer->len > 0) {
        (*env)->SetByteArrayRegion(env, array, 0, (jsize)buffer->len, (const jbyte *)buffer->data);
    }
    pd_buffer_free(buffer);
    (*env)->SetObjectArrayElement(env, out, 0, array);
    (*env)->DeleteLocalRef(env, array);
    return PD_OK;
}

// Gives access to a Java byte[]: the JVM pins or copies the bytes, which must
// be released with release_bytes. A NULL or empty array yields NULL, like an empty Swift Data, so
// the core reports PD_ERROR_INVALID_ARGUMENT the same way on every platform.
static jbyte *borrow_bytes(JNIEnv *env, jbyteArray array, jsize *len) {
    *len = array == NULL ? 0 : (*env)->GetArrayLength(env, array);
    if (*len == 0) return NULL;
    return (*env)->GetByteArrayElements(env, array, NULL);
}

static void release_bytes(JNIEnv *env, jbyteArray array, jbyte *bytes) {
    if (bytes != NULL) (*env)->ReleaseByteArrayElements(env, array, bytes, JNI_ABORT);
}

// Title bytes arrive as NUL-terminated UTF-8 built in Kotlin, not as a jstring: GetStringUTFChars
// returns modified UTF-8, which would corrupt NUL and characters outside the BMP.
static jint with_title(JNIEnv *env, jbyteArray title, const char **out, jbyte **pinned) {
    *out = NULL;
    *pinned = NULL;
    if (title == NULL) return PD_OK;
    jsize len = (*env)->GetArrayLength(env, title);
    if (len == 0) return PD_OK;
    jbyte *bytes = (*env)->GetByteArrayElements(env, title, NULL);
    if (bytes == NULL) return PD_ERROR_OUT_OF_MEMORY;
    if (bytes[len - 1] != 0) {
        (*env)->ReleaseByteArrayElements(env, title, bytes, JNI_ABORT);
        return PD_ERROR_INVALID_ARGUMENT;
    }
    *out = (const char *)bytes;
    *pinned = bytes;
    return PD_OK;
}

static jint store_handle(JNIEnv *env, jlongArray out, void *handle) {
    jlong value = (jlong)(intptr_t)handle;
    (*env)->SetLongArrayRegion(env, out, 0, 1, &value);
    return PD_OK;
}

#define JNI_FN(name) JNIEXPORT JNICALL Java_dev_pyrlyn_pixeldiff_internal_Jni_##name

jint JNI_FN(abiVersion)(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    return PD_JNI_ABI;
}

jstring JNI_FN(version)(JNIEnv *env, jclass cls) {
    (void)cls;
    return (*env)->NewStringUTF(env, pd_version());
}

jstring JNI_FN(statusMessage)(JNIEnv *env, jclass cls, jint status) {
    (void)cls;
    return (*env)->NewStringUTF(env, pd_status_message((pd_status)status));
}

jstring JNI_FN(kindName)(JNIEnv *env, jclass cls, jint kind) {
    (void)cls;
    return (*env)->NewStringUTF(env, pd_kind_name((pd_kind)kind));
}

// Returns the pd_output_format value, or -1 when the text is not a known format.
jint JNI_FN(outputFormatParse)(JNIEnv *env, jclass cls, jbyteArray text) {
    (void)cls;
    const char *chars;
    jbyte *pinned;
    if (text == NULL || with_title(env, text, &chars, &pinned) != PD_OK || chars == NULL) return -1;
    pd_output_format format;
    pd_status status = pd_output_format_parse(chars, &format);
    release_bytes(env, text, pinned);
    return status == PD_OK ? (jint)format : -1;
}

jint JNI_FN(imageFromRgba)(JNIEnv *env, jclass cls, jint width, jint height, jbyteArray rgba, jlongArray out) {
    (void)cls;
    if (width < 0 || height < 0) return PD_ERROR_INVALID_ARGUMENT;
    jsize len;
    jbyte *bytes = borrow_bytes(env, rgba, &len);
    if (len > 0 && bytes == NULL) return PD_ERROR_OUT_OF_MEMORY;
    pd_image *image = NULL;
    pd_status status = pd_image_from_rgba((uint32_t)width, (uint32_t)height, (const uint8_t *)bytes, (size_t)len, &image);
    release_bytes(env, rgba, bytes);
    return status == PD_OK ? store_handle(env, out, image) : (jint)status;
}

jint JNI_FN(imageDecodePng)(JNIEnv *env, jclass cls, jbyteArray data, jlongArray out) {
    (void)cls;
    jsize len;
    jbyte *bytes = borrow_bytes(env, data, &len);
    if (len > 0 && bytes == NULL) return PD_ERROR_OUT_OF_MEMORY;
    pd_image *image = NULL;
    pd_status status = pd_image_decode_png((const uint8_t *)bytes, (size_t)len, &image);
    release_bytes(env, data, bytes);
    return status == PD_OK ? store_handle(env, out, image) : (jint)status;
}

jlong JNI_FN(imageWidth)(JNIEnv *env, jclass cls, jlong handle) {
    (void)env;
    (void)cls;
    return (jlong)pd_image_width(image_of(handle));
}

jlong JNI_FN(imageHeight)(JNIEnv *env, jclass cls, jlong handle) {
    (void)env;
    (void)cls;
    return (jlong)pd_image_height(image_of(handle));
}

// Copies the pixels into dst, which the caller sized as width * height * 4.
jint JNI_FN(imagePixels)(JNIEnv *env, jclass cls, jlong handle, jbyteArray dst) {
    (void)cls;
    const pd_image *image = image_of(handle);
    const uint8_t *pixels = pd_image_pixels(image);
    if (pixels == NULL || dst == NULL) return PD_ERROR_INVALID_ARGUMENT;
    uint64_t expected = (uint64_t)pd_image_width(image) * pd_image_height(image) * 4u;
    jsize len = (*env)->GetArrayLength(env, dst);
    if ((uint64_t)len != expected) return PD_ERROR_INVALID_ARGUMENT;
    (*env)->SetByteArrayRegion(env, dst, 0, len, (const jbyte *)pixels);
    return PD_OK;
}

jint JNI_FN(imageEncodePng)(JNIEnv *env, jclass cls, jlong handle, jint compression, jobjectArray out) {
    (void)cls;
    pd_buffer buffer = {0};
    pd_status status = pd_image_encode_png(image_of(handle), (pd_png_compression)compression, &buffer);
    return status == PD_OK ? take_buffer(env, &buffer, out) : (jint)status;
}

void JNI_FN(imageFree)(JNIEnv *env, jclass cls, jlong handle) {
    (void)env;
    (void)cls;
    pd_image_free(image_of(handle));
}

// rects holds x, y, width, height for each ignore region. use_ssim selects pd_compare_with_ssim;
// the legacy pd_compare entry point leaves the options struct unchanged.
static jint compare_call(JNIEnv *env, jlong expected, jlong actual, jdouble threshold,
                         jboolean ignoreAntialiasing, jlong maxDiffPixels, jdouble maxDiffRatio,
                         jint mergeDistance, jint maxRegions, jintArray rects, int use_ssim,
                         jdouble minimum_ssim, jlongArray out) {
    if (mergeDistance < 0 || maxRegions < 0) return PD_ERROR_INVALID_OPTIONS;
    pd_options options;
    pd_options_init(&options);
    options.threshold = threshold;
    options.ignore_antialiasing = ignoreAntialiasing == JNI_TRUE;
    options.max_diff_pixels = maxDiffPixels;
    options.max_diff_ratio = maxDiffRatio;
    options.merge_distance = (uint32_t)mergeDistance;
    options.max_regions = (uint32_t)maxRegions;

    jsize count = rects == NULL ? 0 : (*env)->GetArrayLength(env, rects);
    if (count % 4 != 0) return PD_ERROR_INVALID_ARGUMENT;
    jint *values = NULL;
    if (count > 0) {
        values = (*env)->GetIntArrayElements(env, rects, NULL);
        if (values == NULL) return PD_ERROR_OUT_OF_MEMORY;
        // jint and int32_t are the same 32-bit type, and pd_rect is four int32_t fields with no
        // padding, so the pinned array is a valid pd_rect array.
        options.ignore_regions = (const pd_rect *)values;
        options.ignore_region_count = (size_t)(count / 4);
    }
    pd_result *result = NULL;
    pd_status status = use_ssim
        ? pd_compare_with_ssim(image_of(expected), image_of(actual), &options, minimum_ssim, &result)
        : pd_compare(image_of(expected), image_of(actual), &options, &result);
    if (values != NULL) (*env)->ReleaseIntArrayElements(env, rects, values, JNI_ABORT);
    return status == PD_OK ? store_handle(env, out, result) : (jint)status;
}

jint JNI_FN(compare)(JNIEnv *env, jclass cls, jlong expected, jlong actual, jdouble threshold,
                     jboolean ignoreAntialiasing, jlong maxDiffPixels, jdouble maxDiffRatio,
                     jint mergeDistance, jint maxRegions, jintArray rects, jlongArray out) {
    (void)cls;
    return compare_call(env, expected, actual, threshold, ignoreAntialiasing, maxDiffPixels, maxDiffRatio,
                        mergeDistance, maxRegions, rects, 0, 0, out);
}

jint JNI_FN(compareWithSsim)(JNIEnv *env, jclass cls, jlong expected, jlong actual, jdouble threshold,
                             jboolean ignoreAntialiasing, jlong maxDiffPixels, jdouble maxDiffRatio,
                             jint mergeDistance, jint maxRegions, jintArray rects, jdouble minimumSsim,
                             jlongArray out) {
    (void)cls;
    return compare_call(env, expected, actual, threshold, ignoreAntialiasing, maxDiffPixels, maxDiffRatio,
                        mergeDistance, maxRegions, rects, 1, minimumSsim, out);
}

jboolean JNI_FN(imageRectFits)(JNIEnv *env, jclass cls, jlong image, jint x, jint y, jint width, jint height) {
    (void)env;
    (void)cls;
    pd_rect rect = {x, y, width, height};
    return pd_image_rect_fits(image_of(image), rect) ? JNI_TRUE : JNI_FALSE;
}

// longs: available, samples. doubles: score.
jint JNI_FN(resultSsim)(JNIEnv *env, jclass cls, jlong handle, jlongArray longs, jdoubleArray doubles) {
    (void)cls;
    if (longs == NULL || doubles == NULL || (*env)->GetArrayLength(env, longs) != 2 ||
        (*env)->GetArrayLength(env, doubles) != 1) {
        return PD_ERROR_INVALID_ARGUMENT;
    }
    pd_similarity value = {0};
    pd_status status = pd_result_ssim(result_of(handle), &value);
    if (status != PD_OK) return status;
    jlong l[2] = {value.available ? 1 : 0, (jlong)value.samples};
    jdouble d[1] = {value.score};
    (*env)->SetLongArrayRegion(env, longs, 0, 2, l);
    (*env)->SetDoubleArrayRegion(env, doubles, 0, 1, d);
    return PD_OK;
}

jint JNI_FN(resultHeatmapPng)(JNIEnv *env, jclass cls, jlong handle, jobjectArray out) {
    (void)cls;
    pd_buffer buffer = {0};
    pd_status status = pd_result_heatmap_png(result_of(handle), &buffer);
    return status == PD_OK ? take_buffer(env, &buffer, out) : (jint)status;
}

// Layout of longs: passed, reason, width, height, expected width, expected height, actual width,
// actual height, diff pixels, antialiased pixels, ignored pixels, region count, omitted regions.
// doubles: diff ratio. Kept in sync with Jni.kt.
jint JNI_FN(resultSummary)(JNIEnv *env, jclass cls, jlong handle, jlongArray longs, jdoubleArray doubles) {
    (void)cls;
    if ((*env)->GetArrayLength(env, longs) != SUMMARY_LONGS || (*env)->GetArrayLength(env, doubles) != SUMMARY_DOUBLES) {
        return PD_ERROR_INVALID_ARGUMENT;
    }
    pd_summary s;
    memset(&s, 0, sizeof s);
    pd_result_summary(result_of(handle), &s);
    jlong l[SUMMARY_LONGS] = {
        s.passed ? 1 : 0, (jlong)s.reason, s.width, s.height, s.expected_width, s.expected_height,
        s.actual_width, s.actual_height, (jlong)s.diff_pixels, (jlong)s.antialiased_pixels,
        (jlong)s.ignored_pixels, (jlong)s.region_count, s.omitted_regions,
    };
    jdouble d[SUMMARY_DOUBLES] = {s.diff_ratio};
    (*env)->SetLongArrayRegion(env, longs, 0, SUMMARY_LONGS, l);
    (*env)->SetDoubleArrayRegion(env, doubles, 0, SUMMARY_DOUBLES, d);
    return PD_OK;
}

// Layout of longs: id, x, y, width, height, pixel count, kind, expected r, g, b, a, actual r, g,
// b, a, dx, dy, from width, from height, to width, to height, counts as failure. doubles: area
// ratio, confidence, deltaE, scale x, scale y. Kept in sync with Jni.kt.
jint JNI_FN(resultRegion)(JNIEnv *env, jclass cls, jlong handle, jint index, jlongArray longs, jdoubleArray doubles) {
    (void)cls;
    if (index < 0) return PD_ERROR_OUT_OF_RANGE;
    if ((*env)->GetArrayLength(env, longs) != REGION_LONGS || (*env)->GetArrayLength(env, doubles) != REGION_DOUBLES) {
        return PD_ERROR_INVALID_ARGUMENT;
    }
    pd_region r;
    pd_status status = pd_result_region(result_of(handle), (size_t)index, &r);
    if (status != PD_OK) return status;
    jlong l[REGION_LONGS] = {
        r.id, r.x, r.y, r.width, r.height, (jlong)r.pixel_count, (jlong)r.kind,
        r.color_expected.r, r.color_expected.g, r.color_expected.b, r.color_expected.a,
        r.color_actual.r, r.color_actual.g, r.color_actual.b, r.color_actual.a,
        r.dx, r.dy, r.from_width, r.from_height, r.to_width, r.to_height, r.counts_as_failure ? 1 : 0,
    };
    jdouble d[REGION_DOUBLES] = {r.area_ratio, r.confidence, r.delta_e, r.scale_x, r.scale_y};
    (*env)->SetLongArrayRegion(env, longs, 0, REGION_LONGS, l);
    (*env)->SetDoubleArrayRegion(env, doubles, 0, REGION_DOUBLES, d);
    return PD_OK;
}

jint JNI_FN(resultRegionDescription)(JNIEnv *env, jclass cls, jlong handle, jint index, jobjectArray out) {
    (void)cls;
    if (index < 0) return PD_ERROR_OUT_OF_RANGE;
    pd_buffer buffer = {0};
    pd_status status = pd_result_region_description(result_of(handle), (size_t)index, &buffer);
    return status == PD_OK ? take_buffer(env, &buffer, out) : (jint)status;
}

typedef pd_status (*render_fn)(const pd_result *, const char *, pd_buffer *);

static jint render(JNIEnv *env, render_fn fn, jlong handle, jbyteArray title, jobjectArray out) {
    const char *chars;
    jbyte *pinned;
    jint title_status = with_title(env, title, &chars, &pinned);
    if (title_status != PD_OK) return title_status;
    pd_buffer buffer = {0};
    pd_status status = fn(result_of(handle), chars, &buffer);
    release_bytes(env, title, pinned);
    return status == PD_OK ? take_buffer(env, &buffer, out) : (jint)status;
}

jint JNI_FN(resultRenderPng)(JNIEnv *env, jclass cls, jlong handle, jbyteArray title, jobjectArray out) {
    (void)cls;
    return render(env, pd_result_render_png, handle, title, out);
}

jint JNI_FN(resultRenderHtml)(JNIEnv *env, jclass cls, jlong handle, jbyteArray title, jobjectArray out) {
    (void)cls;
    return render(env, pd_result_render_html, handle, title, out);
}

jint JNI_FN(resultJson)(JNIEnv *env, jclass cls, jlong handle, jbyteArray title, jobjectArray out) {
    (void)cls;
    return render(env, pd_result_json, handle, title, out);
}

jint JNI_FN(resultCropPng)(JNIEnv *env, jclass cls, jlong handle, jint index, jint source, jobjectArray out) {
    (void)cls;
    if (index < 0) return PD_ERROR_OUT_OF_RANGE;
    pd_buffer buffer = {0};
    pd_status status = pd_result_crop_png(result_of(handle), (size_t)index, (pd_crop_source)source, &buffer);
    return status == PD_OK ? take_buffer(env, &buffer, out) : (jint)status;
}

void JNI_FN(resultFree)(JNIEnv *env, jclass cls, jlong handle) {
    (void)env;
    (void)cls;
    pd_result_free(result_of(handle));
}
