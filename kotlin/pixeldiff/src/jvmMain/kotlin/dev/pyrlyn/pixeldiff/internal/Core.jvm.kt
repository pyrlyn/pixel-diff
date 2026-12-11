// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff.internal

import dev.pyrlyn.pixeldiff.CompareOptions
import java.lang.ref.Cleaner

private const val UNSET = -1L
private const val CHANNELS = 4

/** NUL-terminated UTF-8, the form the C ABI takes; [text] must already be NUL-free. */
private fun cString(text: String): ByteArray = text.encodeToByteArray() + 0

/** Runs [call] with a one-slot holder for a byte[] the native side fills on success. */
private inline fun bytesOut(call: (Array<ByteArray?>) -> Int): ByteArray {
    val out = arrayOfNulls<ByteArray>(1)
    checkStatus(call(out))
    return checkNotNull(out[0]) { "native call returned no bytes" }
}

private inline fun handleOut(call: (LongArray) -> Int): Long {
    val out = LongArray(1)
    checkStatus(call(out))
    return out[0]
}

@Suppress("TooManyFunctions")
internal actual object Core {
    // Calls that need no handle can be the first native call, so they load the library first.
    // (Loading in an init block would turn a load failure into ExceptionInInitializerError and
    // then NoClassDefFoundError, hiding the NativeLibraryException.) Calls that take a handle
    // run after one of these succeeded.
    private val jni: Jni
        get() {
            NativeLoader.ensureLoaded()
            return Jni
        }

    actual fun version(): String = jni.version()

    actual fun statusMessage(status: Int): String = jni.statusMessage(status)

    actual fun kindName(kind: Int): String = jni.kindName(kind)

    actual fun parseOutputFormat(text: String): Int? = jni.outputFormatParse(cString(text)).takeIf { it >= 0 }

    actual fun imageFromRgba(width: Int, height: Int, rgba: ByteArray): Long =
        handleOut { jni.imageFromRgba(width, height, rgba, it) }

    actual fun imageDecodePng(png: ByteArray): Long = handleOut { jni.imageDecodePng(png, it) }

    actual fun imageWidth(image: Long): Long = Jni.imageWidth(image)

    actual fun imageHeight(image: Long): Long = Jni.imageHeight(image)

    actual fun imagePixels(image: Long, byteCount: Int): ByteArray {
        val pixels = ByteArray(byteCount)
        checkStatus(Jni.imagePixels(image, pixels))
        return pixels
    }

    actual fun imageEncodePng(image: Long, compression: Int): ByteArray =
        bytesOut { Jni.imageEncodePng(image, compression, it) }

    actual fun imageFree(image: Long) = Jni.imageFree(image)

    actual fun imageRectFits(image: Long, x: Int, y: Int, width: Int, height: Int): Boolean {
        NativeLoader.ensureLoaded()
        return Jni.imageRectFits(image, x, y, width, height)
    }

    actual fun compare(expected: Long, actual: Long, options: CompareOptions): Long {
        val rects = IntArray(options.ignoreRegions.size * CHANNELS)
        options.ignoreRegions.forEachIndexed { i, r ->
            rects[i * CHANNELS] = r.x
            rects[i * CHANNELS + 1] = r.y
            rects[i * CHANNELS + 2] = r.width
            rects[i * CHANNELS + 3] = r.height
        }
        val minimum = options.minimumSSIM
        return handleOut {
            if (minimum == null) {
                Jni.compare(
                    expected, actual, options.threshold, options.ignoreAntialiasing,
                    options.maxDiffPixels ?: UNSET, options.maxDiffRatio ?: UNSET.toDouble(),
                    options.mergeDistance, options.maxRegions, rects, it,
                )
            } else {
                Jni.compareWithSsim(
                    expected, actual, options.threshold, options.ignoreAntialiasing,
                    options.maxDiffPixels ?: UNSET, options.maxDiffRatio ?: UNSET.toDouble(),
                    options.mergeDistance, options.maxRegions, rects, minimum, it,
                )
            }
        }
    }

    actual fun resultSimilarity(result: Long): RawSimilarity? {
        val longs = LongArray(2)
        val doubles = DoubleArray(1)
        checkStatus(Jni.resultSsim(result, longs, doubles))
        return if (longs[0] == 0L) null else RawSimilarity(doubles[0], longs[1])
    }

    actual fun resultHeatmapPng(result: Long): ByteArray = bytesOut { Jni.resultHeatmapPng(result, it) }

    actual fun resultSummary(result: Long): RawSummary {
        val l = LongArray(Jni.SUMMARY_LONGS)
        val d = DoubleArray(Jni.SUMMARY_DOUBLES)
        checkStatus(Jni.resultSummary(result, l, d))
        return RawSummary(
            passed = l[0] != 0L,
            reason = l[1].toInt(),
            width = l[2],
            height = l[3],
            expectedWidth = l[4],
            expectedHeight = l[5],
            actualWidth = l[6],
            actualHeight = l[7],
            diffPixels = l[8],
            antialiasedPixels = l[9],
            ignoredPixels = l[10],
            diffRatio = d[0],
            regionCount = l[11],
            omittedRegions = l[12],
        )
    }

    @Suppress("MagicNumber") // Indices of the layout documented in pixeldiff_jni.c.
    actual fun resultRegion(result: Long, index: Int): RawRegion {
        val l = LongArray(Jni.REGION_LONGS)
        val d = DoubleArray(Jni.REGION_DOUBLES)
        checkStatus(Jni.resultRegion(result, index, l, d))
        return RawRegion(
            id = l[0],
            x = l[1],
            y = l[2],
            width = l[3],
            height = l[4],
            pixelCount = l[5],
            kind = l[6].toInt(),
            colorExpected = IntArray(CHANNELS) { l[7 + it].toInt() },
            colorActual = IntArray(CHANNELS) { l[11 + it].toInt() },
            dx = l[15].toInt(),
            dy = l[16].toInt(),
            fromWidth = l[17],
            fromHeight = l[18],
            toWidth = l[19],
            toHeight = l[20],
            countsAsFailure = l[21] != 0L,
            areaRatio = d[0],
            confidence = d[1],
            deltaE = d[2],
            scaleX = d[3],
            scaleY = d[4],
        )
    }

    actual fun resultRegionDescription(result: Long, index: Int): ByteArray =
        bytesOut { Jni.resultRegionDescription(result, index, it) }

    actual fun resultRenderPng(result: Long, title: String): ByteArray =
        bytesOut { Jni.resultRenderPng(result, cString(title), it) }

    actual fun resultRenderHtml(result: Long, title: String): ByteArray =
        bytesOut { Jni.resultRenderHtml(result, cString(title), it) }

    actual fun resultJson(result: Long, title: String): ByteArray =
        bytesOut { Jni.resultJson(result, cString(title), it) }

    actual fun resultCropPng(result: Long, index: Int, source: Int): ByteArray =
        bytesOut { Jni.resultCropPng(result, index, source, it) }

    actual fun resultFree(result: Long) = Jni.resultFree(result)
}

private val cleaner: Cleaner by lazy { Cleaner.create() }

internal actual fun registerCleaner(owner: Any, ref: NativeRef): Any = cleaner.register(owner, ref::close)
