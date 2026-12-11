// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff.internal

import dev.pyrlyn.pixeldiff.CoreException

/** `PD_OK` from `pixeldiff.h`. */
internal const val STATUS_OK: Int = 0

/** `PD_ERROR_OUT_OF_RANGE` from `pixeldiff.h`. */
internal const val STATUS_OUT_OF_RANGE: Int = 6

/** Bytes per RGBA8 pixel. */
internal const val BYTES_PER_PIXEL: Int = 4

/** Throws [CoreException] for any status other than `PD_OK`. */
internal fun checkStatus(status: Int) {
    if (status != STATUS_OK) throw CoreException(status, Core.statusMessage(status))
}

/** `pd_summary`, field for field, widened to signed types. */
internal class RawSummary(
    val passed: Boolean,
    val reason: Int,
    val width: Long,
    val height: Long,
    val expectedWidth: Long,
    val expectedHeight: Long,
    val actualWidth: Long,
    val actualHeight: Long,
    val diffPixels: Long,
    val antialiasedPixels: Long,
    val ignoredPixels: Long,
    val diffRatio: Double,
    val regionCount: Long,
    val omittedRegions: Long,
)

/** `pd_similarity` when the core can score the pair. */
internal class RawSimilarity(
    val score: Double,
    val samples: Long,
)

/** `pd_region`, field for field, widened to signed types; colors packed as 0xRRGGBBAA. */
internal class RawRegion(
    val id: Long,
    val x: Long,
    val y: Long,
    val width: Long,
    val height: Long,
    val pixelCount: Long,
    val areaRatio: Double,
    val kind: Int,
    val confidence: Double,
    val colorExpected: IntArray,
    val colorActual: IntArray,
    val deltaE: Double,
    val dx: Int,
    val dy: Int,
    val scaleX: Double,
    val scaleY: Double,
    val fromWidth: Long,
    val fromHeight: Long,
    val toWidth: Long,
    val toHeight: Long,
    val countsAsFailure: Boolean,
)

/**
 * The C ABI, one function per `pd_*` call, with handles as `Long`.
 *
 * Kotlin/Native implements it with cinterop, the JVM with JNI (`kotlin/native/pixeldiff_jni.c`).
 * Fallible calls throw [CoreException] through [checkStatus]. Callers own the returned handles and
 * free them with [imageFree] / [resultFree] exactly once (see [NativeRef]).
 */
internal expect object Core {
    fun version(): String

    fun statusMessage(status: Int): String

    fun kindName(kind: Int): String

    /** The `pd_output_format` value, or `null` when the core does not know [text]. */
    fun parseOutputFormat(text: String): Int?

    fun imageFromRgba(width: Int, height: Int, rgba: ByteArray): Long

    fun imageDecodePng(png: ByteArray): Long

    fun imageWidth(image: Long): Long

    fun imageHeight(image: Long): Long

    /** A copy of the pixels; [byteCount] is `width * height * 4`, checked by the caller to fit. */
    fun imagePixels(image: Long, byteCount: Int): ByteArray

    fun imageEncodePng(image: Long, compression: Int): ByteArray

    fun imageFree(image: Long)

    /** Strict positive rectangle inside the image; never clips. */
    fun imageRectFits(image: Long, x: Int, y: Int, width: Int, height: Int): Boolean

    /** [options] were validated by the caller. `minimumSSIM == null` calls `pd_compare`. */
    fun compare(expected: Long, actual: Long, options: dev.pyrlyn.pixeldiff.CompareOptions): Long

    fun resultSummary(result: Long): RawSummary

    /** `null` when the images differ in size or every pixel is masked. */
    fun resultSimilarity(result: Long): RawSimilarity?

    fun resultHeatmapPng(result: Long): ByteArray

    /** Throws [CoreException] with `PD_ERROR_OUT_OF_RANGE` past the last region. */
    fun resultRegion(result: Long, index: Int): RawRegion

    /** UTF-8 bytes. */
    fun resultRegionDescription(result: Long, index: Int): ByteArray

    /** [title] is NUL-free; see [cTitle]. */
    fun resultRenderPng(result: Long, title: String): ByteArray

    fun resultRenderHtml(result: Long, title: String): ByteArray

    fun resultJson(result: Long, title: String): ByteArray

    fun resultCropPng(result: Long, index: Int, source: Int): ByteArray

    fun resultFree(result: Long)
}

/**
 * The part of [title] the core can see. The C ABI takes NUL-terminated strings, so a title is cut
 * at its first NUL on every platform, exactly as Swift's `withCString` does.
 */
internal fun cTitle(title: String): String = title.substringBefore('\u0000')
