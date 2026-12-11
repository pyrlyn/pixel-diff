// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff.internal

/**
 * Native methods implemented in `kotlin/native/pixeldiff_jni.c`. Signatures, array layouts and
 * [ABI_VERSION] must change together with that file.
 */
@Suppress("LongParameterList", "TooManyFunctions")
internal object Jni {
    /** `PD_JNI_ABI` in pixeldiff_jni.c. */
    const val ABI_VERSION: Int = 2
    const val SUMMARY_LONGS: Int = 13
    const val SUMMARY_DOUBLES: Int = 1
    const val REGION_LONGS: Int = 22
    const val REGION_DOUBLES: Int = 5

    @JvmStatic external fun abiVersion(): Int

    @JvmStatic external fun version(): String

    @JvmStatic external fun statusMessage(status: Int): String

    @JvmStatic external fun kindName(kind: Int): String

    @JvmStatic external fun outputFormatParse(textZ: ByteArray): Int

    @JvmStatic external fun imageFromRgba(width: Int, height: Int, rgba: ByteArray, out: LongArray): Int

    @JvmStatic external fun imageDecodePng(data: ByteArray, out: LongArray): Int

    @JvmStatic external fun imageWidth(image: Long): Long

    @JvmStatic external fun imageHeight(image: Long): Long

    @JvmStatic external fun imagePixels(image: Long, dst: ByteArray): Int

    @JvmStatic external fun imageEncodePng(image: Long, compression: Int, out: Array<ByteArray?>): Int

    @JvmStatic external fun imageFree(image: Long)

    @JvmStatic external fun imageRectFits(image: Long, x: Int, y: Int, width: Int, height: Int): Boolean

    @JvmStatic external fun compare(
        expected: Long,
        actual: Long,
        threshold: Double,
        ignoreAntialiasing: Boolean,
        maxDiffPixels: Long,
        maxDiffRatio: Double,
        mergeDistance: Int,
        maxRegions: Int,
        rects: IntArray,
        out: LongArray,
    ): Int

    /** Same as [compare], then `pd_compare_with_ssim`. [minimumSsim] is in `0..1`. */
    @JvmStatic external fun compareWithSsim(
        expected: Long,
        actual: Long,
        threshold: Double,
        ignoreAntialiasing: Boolean,
        maxDiffPixels: Long,
        maxDiffRatio: Double,
        mergeDistance: Int,
        maxRegions: Int,
        rects: IntArray,
        minimumSsim: Double,
        out: LongArray,
    ): Int

    @JvmStatic external fun resultSummary(result: Long, longs: LongArray, doubles: DoubleArray): Int

    /**
     * `longs`: available (0 or 1), samples. `doubles`: score.
     * Available is 0 when the core cannot score the pair; the status is still `PD_OK`.
     */
    @JvmStatic external fun resultSsim(result: Long, longs: LongArray, doubles: DoubleArray): Int

    @JvmStatic external fun resultHeatmapPng(result: Long, out: Array<ByteArray?>): Int

    @JvmStatic external fun resultRegion(result: Long, index: Int, longs: LongArray, doubles: DoubleArray): Int

    @JvmStatic external fun resultRegionDescription(result: Long, index: Int, out: Array<ByteArray?>): Int

    @JvmStatic external fun resultRenderPng(result: Long, titleZ: ByteArray, out: Array<ByteArray?>): Int

    @JvmStatic external fun resultRenderHtml(result: Long, titleZ: ByteArray, out: Array<ByteArray?>): Int

    @JvmStatic external fun resultJson(result: Long, titleZ: ByteArray, out: Array<ByteArray?>): Int

    @JvmStatic external fun resultCropPng(result: Long, index: Int, source: Int, out: Array<ByteArray?>): Int

    @JvmStatic external fun resultFree(result: Long)
}
