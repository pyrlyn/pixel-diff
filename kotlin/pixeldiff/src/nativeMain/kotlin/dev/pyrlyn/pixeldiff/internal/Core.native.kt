// SPDX-License-Identifier: Apache-2.0
@file:OptIn(kotlinx.cinterop.ExperimentalForeignApi::class, kotlin.experimental.ExperimentalNativeApi::class)

package dev.pyrlyn.pixeldiff.internal

import cnames.structs.pd_image
import cnames.structs.pd_result
import dev.pyrlyn.pixeldiff.CompareOptions
import dev.pyrlyn.pixeldiff.cinterop.pd_buffer
import dev.pyrlyn.pixeldiff.cinterop.pd_buffer_free
import dev.pyrlyn.pixeldiff.cinterop.pd_color
import dev.pyrlyn.pixeldiff.cinterop.pd_compare
import dev.pyrlyn.pixeldiff.cinterop.pd_compare_with_ssim
import dev.pyrlyn.pixeldiff.cinterop.pd_image_decode_png
import dev.pyrlyn.pixeldiff.cinterop.pd_image_encode_png
import dev.pyrlyn.pixeldiff.cinterop.pd_image_free
import dev.pyrlyn.pixeldiff.cinterop.pd_image_from_rgba
import dev.pyrlyn.pixeldiff.cinterop.pd_image_height
import dev.pyrlyn.pixeldiff.cinterop.pd_image_rect_fits
import dev.pyrlyn.pixeldiff.cinterop.pd_image_pixels
import dev.pyrlyn.pixeldiff.cinterop.pd_image_width
import dev.pyrlyn.pixeldiff.cinterop.pd_kind_name
import dev.pyrlyn.pixeldiff.cinterop.pd_options
import dev.pyrlyn.pixeldiff.cinterop.pd_options_init
import dev.pyrlyn.pixeldiff.cinterop.pd_output_formatVar
import dev.pyrlyn.pixeldiff.cinterop.pd_output_format_parse
import dev.pyrlyn.pixeldiff.cinterop.pd_rect
import dev.pyrlyn.pixeldiff.cinterop.pd_region
import dev.pyrlyn.pixeldiff.cinterop.pd_result_crop_png
import dev.pyrlyn.pixeldiff.cinterop.pd_result_heatmap_png
import dev.pyrlyn.pixeldiff.cinterop.pd_result_ssim
import dev.pyrlyn.pixeldiff.cinterop.pd_similarity
import dev.pyrlyn.pixeldiff.cinterop.pd_result_free
import dev.pyrlyn.pixeldiff.cinterop.pd_result_json
import dev.pyrlyn.pixeldiff.cinterop.pd_result_region
import dev.pyrlyn.pixeldiff.cinterop.pd_result_region_description
import dev.pyrlyn.pixeldiff.cinterop.pd_result_render_html
import dev.pyrlyn.pixeldiff.cinterop.pd_result_render_png
import dev.pyrlyn.pixeldiff.cinterop.pd_result_summary
import dev.pyrlyn.pixeldiff.cinterop.pd_status_message
import dev.pyrlyn.pixeldiff.cinterop.pd_summary
import dev.pyrlyn.pixeldiff.cinterop.pd_version
import kotlinx.cinterop.CPointer
import kotlinx.cinterop.CPointerVar
import kotlinx.cinterop.MemScope
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.alloc
import kotlinx.cinterop.allocArray
import kotlinx.cinterop.cstr
import kotlinx.cinterop.get
import kotlinx.cinterop.memScoped
import kotlinx.cinterop.ptr
import kotlinx.cinterop.readValue
import kotlinx.cinterop.readBytes
import kotlinx.cinterop.toCPointer
import kotlinx.cinterop.toKString
import kotlinx.cinterop.toLong
import kotlinx.cinterop.usePinned
import kotlinx.cinterop.value
import kotlin.native.ref.createCleaner

private const val UNSET = -1L

private fun image(handle: Long): CPointer<pd_image>? = handle.toCPointer()

private fun result(handle: Long): CPointer<pd_result>? = handle.toCPointer()

/** Copies a core-owned buffer into a ByteArray and frees it, also when the copy fails. */
private fun take(buffer: pd_buffer): ByteArray {
    try {
        val data = buffer.data ?: return ByteArray(0)
        val len = buffer.len
        check(len <= Int.MAX_VALUE.toULong()) { "core buffer of $len bytes does not fit in a ByteArray" }
        return data.readBytes(len.toInt())
    } finally {
        pd_buffer_free(buffer.ptr)
    }
}

/** Runs [call] with a zeroed pd_buffer and returns its bytes. */
private inline fun bytesOut(call: MemScope.(pd_buffer) -> UInt): ByteArray = memScoped {
    val buffer = alloc<pd_buffer>()
    checkStatus(call(buffer).toInt())
    take(buffer)
}

/**
 * Passes [bytes] to [block] as a pinned pointer. An empty array becomes NULL, as an empty Swift
 * Data and the JNI shim do, so the core answers PD_ERROR_INVALID_ARGUMENT the same everywhere.
 */
private inline fun <R> withBytes(bytes: ByteArray, block: (CPointer<kotlinx.cinterop.UByteVar>?) -> R): R =
    if (bytes.isEmpty()) {
        block(null)
    } else {
        bytes.usePinned { pinned ->
            @Suppress("UNCHECKED_CAST")
            block(pinned.addressOf(0) as CPointer<kotlinx.cinterop.UByteVar>)
        }
    }

private fun colorBytes(c: pd_color): IntArray = intArrayOf(c.r.toInt(), c.g.toInt(), c.b.toInt(), c.a.toInt())

@Suppress("TooManyFunctions")
internal actual object Core {
    actual fun version(): String = pd_version()?.toKString().orEmpty()

    actual fun statusMessage(status: Int): String = pd_status_message(status.toUInt())?.toKString().orEmpty()

    actual fun kindName(kind: Int): String = pd_kind_name(kind.toUInt())?.toKString().orEmpty()

    actual fun parseOutputFormat(text: String): Int? = memScoped {
        val out = alloc<pd_output_formatVar>()
        if (pd_output_format_parse(text.cstr.ptr, out.ptr).toInt() == STATUS_OK) out.value.toInt() else null
    }

    actual fun imageFromRgba(width: Int, height: Int, rgba: ByteArray): Long = memScoped {
        val out = alloc<CPointerVar<pd_image>>()
        val status = withBytes(rgba) { pd_image_from_rgba(width.toUInt(), height.toUInt(), it, rgba.size.toULong(), out.ptr) }
        checkStatus(status.toInt())
        out.value.toLong()
    }

    actual fun imageDecodePng(png: ByteArray): Long = memScoped {
        val out = alloc<CPointerVar<pd_image>>()
        val status = withBytes(png) { pd_image_decode_png(it, png.size.toULong(), out.ptr) }
        checkStatus(status.toInt())
        out.value.toLong()
    }

    actual fun imageWidth(image: Long): Long = pd_image_width(image(image)).toLong()

    actual fun imageHeight(image: Long): Long = pd_image_height(image(image)).toLong()

    actual fun imagePixels(image: Long, byteCount: Int): ByteArray {
        val pixels = pd_image_pixels(image(image)) ?: throw IllegalStateException("image has no pixels")
        return pixels.readBytes(byteCount)
    }

    actual fun imageEncodePng(image: Long, compression: Int): ByteArray =
        bytesOut { pd_image_encode_png(image(image), compression.toUInt(), it.ptr) }

    actual fun imageFree(image: Long) = pd_image_free(image(image))

    actual fun imageRectFits(image: Long, x: Int, y: Int, width: Int, height: Int): Boolean = memScoped {
        val rect = alloc<pd_rect>()
        rect.x = x
        rect.y = y
        rect.width = width
        rect.height = height
        pd_image_rect_fits(image(image), rect.readValue())
    }

    actual fun compare(expected: Long, actual: Long, options: CompareOptions): Long = memScoped {
        val raw = alloc<pd_options>()
        pd_options_init(raw.ptr)
        raw.threshold = options.threshold
        raw.ignore_antialiasing = options.ignoreAntialiasing
        raw.max_diff_pixels = options.maxDiffPixels ?: UNSET
        raw.max_diff_ratio = options.maxDiffRatio ?: UNSET.toDouble()
        raw.merge_distance = options.mergeDistance.toUInt()
        raw.max_regions = options.maxRegions.toUInt()
        val regions = options.ignoreRegions
        if (regions.isNotEmpty()) {
            val rects = allocArray<pd_rect>(regions.size)
            regions.forEachIndexed { i, r ->
                rects[i].x = r.x
                rects[i].y = r.y
                rects[i].width = r.width
                rects[i].height = r.height
            }
            raw.ignore_regions = rects
            raw.ignore_region_count = regions.size.toULong()
        }
        val out = alloc<CPointerVar<pd_result>>()
        val status = options.minimumSSIM?.let { minimum ->
            pd_compare_with_ssim(image(expected), image(actual), raw.ptr, minimum, out.ptr)
        } ?: pd_compare(image(expected), image(actual), raw.ptr, out.ptr)
        checkStatus(status.toInt())
        out.value.toLong()
    }

    actual fun resultSimilarity(result: Long): RawSimilarity? = memScoped {
        val value = alloc<pd_similarity>()
        checkStatus(pd_result_ssim(result(result), value.ptr).toInt())
        if (!value.available) null else RawSimilarity(value.score, value.samples.toLong())
    }

    actual fun resultHeatmapPng(result: Long): ByteArray =
        bytesOut { pd_result_heatmap_png(result(result), it.ptr) }

    actual fun resultSummary(result: Long): RawSummary = memScoped {
        val s = alloc<pd_summary>()
        pd_result_summary(result(result), s.ptr)
        RawSummary(
            passed = s.passed,
            reason = s.reason.toInt(),
            width = s.width.toLong(),
            height = s.height.toLong(),
            expectedWidth = s.expected_width.toLong(),
            expectedHeight = s.expected_height.toLong(),
            actualWidth = s.actual_width.toLong(),
            actualHeight = s.actual_height.toLong(),
            diffPixels = s.diff_pixels.toLong(),
            antialiasedPixels = s.antialiased_pixels.toLong(),
            ignoredPixels = s.ignored_pixels.toLong(),
            diffRatio = s.diff_ratio,
            regionCount = s.region_count.toLong(),
            omittedRegions = s.omitted_regions.toLong(),
        )
    }

    actual fun resultRegion(result: Long, index: Int): RawRegion = memScoped {
        // A negative index would wrap to a huge size_t, which the core reports as out of range too;
        // answering here keeps the meaning explicit.
        if (index < 0) checkStatus(STATUS_OUT_OF_RANGE)
        val r = alloc<pd_region>()
        checkStatus(pd_result_region(result(result), index.toULong(), r.ptr).toInt())
        RawRegion(
            id = r.id.toLong(),
            x = r.x.toLong(),
            y = r.y.toLong(),
            width = r.width.toLong(),
            height = r.height.toLong(),
            pixelCount = r.pixel_count.toLong(),
            areaRatio = r.area_ratio,
            kind = r.kind.toInt(),
            confidence = r.confidence,
            colorExpected = colorBytes(r.color_expected),
            colorActual = colorBytes(r.color_actual),
            deltaE = r.delta_e,
            dx = r.dx,
            dy = r.dy,
            scaleX = r.scale_x,
            scaleY = r.scale_y,
            fromWidth = r.from_width.toLong(),
            fromHeight = r.from_height.toLong(),
            toWidth = r.to_width.toLong(),
            toHeight = r.to_height.toLong(),
            countsAsFailure = r.counts_as_failure,
        )
    }

    actual fun resultRegionDescription(result: Long, index: Int): ByteArray {
        if (index < 0) checkStatus(STATUS_OUT_OF_RANGE)
        return bytesOut { pd_result_region_description(result(result), index.toULong(), it.ptr) }
    }

    actual fun resultRenderPng(result: Long, title: String): ByteArray =
        bytesOut { pd_result_render_png(result(result), title.cstr.ptr, it.ptr) }

    actual fun resultRenderHtml(result: Long, title: String): ByteArray =
        bytesOut { pd_result_render_html(result(result), title.cstr.ptr, it.ptr) }

    actual fun resultJson(result: Long, title: String): ByteArray =
        bytesOut { pd_result_json(result(result), title.cstr.ptr, it.ptr) }

    actual fun resultCropPng(result: Long, index: Int, source: Int): ByteArray {
        if (index < 0) checkStatus(STATUS_OUT_OF_RANGE)
        return bytesOut { pd_result_crop_png(result(result), index.toULong(), source.toUInt(), it.ptr) }
    }

    actual fun resultFree(result: Long) = pd_result_free(result(result))
}

internal actual fun registerCleaner(owner: Any, ref: NativeRef): Any = createCleaner(ref) { it.close() }
