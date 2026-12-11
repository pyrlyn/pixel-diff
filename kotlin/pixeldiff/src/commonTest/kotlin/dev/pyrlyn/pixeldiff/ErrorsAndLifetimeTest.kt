// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

/** Negative scenarios and handle ownership; identical on the JVM and every native target. */
class ErrorsAndLifetimeTest {
    private fun assertCore(status: CoreStatus, block: () -> Unit) {
        val e = assertFailsWith<CoreException> { block() }
        assertEquals(status, e.status, e.message)
        assertTrue(e.statusMessage.isNotEmpty())
    }

    @Test
    fun invalidOptionsAreRejectedBeforeTheCore() {
        Canvas(4, 4).image().use { image ->
            val bad = listOf(
                CompareOptions(threshold = 2.0),
                CompareOptions(threshold = -0.1),
                CompareOptions(threshold = Double.NaN),
                CompareOptions(maxDiffRatio = -0.5),
                CompareOptions(maxDiffRatio = Double.POSITIVE_INFINITY),
                CompareOptions(maxDiffRatio = Double.NaN),
                CompareOptions(maxDiffPixels = -1),
                CompareOptions(mergeDistance = -1),
                CompareOptions(maxRegions = -1),
                CompareOptions(ignoreRegions = listOf(PixelRect(0, 0, -1, 4))),
            )
            for (options in bad) {
                assertFailsWith<InvalidOptionsException>(options.toString()) { PixelDiff.compare(image, image, options) }
            }
            // Edges of the valid ranges are accepted.
            PixelDiff.compare(image, image, CompareOptions(threshold = 0.0, maxDiffRatio = 1.0, maxDiffPixels = 0, mergeDistance = Int.MAX_VALUE, maxRegions = 0)).close()
        }
    }

    @Test
    fun badPixelBuffers() {
        assertFailsWith<ImageConversionException> { PixelImage.fromRgba(ByteArray(0), -1, 1) }
        assertFailsWith<ImageConversionException> { PixelImage.fromRgba(ByteArray(0), 1, -1) }
        assertCore(CoreStatus.InvalidArgument) { PixelImage.fromRgba(ByteArray(0), 0, 0) }
        assertCore(CoreStatus.InvalidArgument) { PixelImage.fromRgba(ByteArray(0), 1, 1) }
        assertCore(CoreStatus.InvalidArgument) { PixelImage.fromRgba(ByteArray(15), 2, 2) }
        assertCore(CoreStatus.InvalidArgument) { PixelImage.fromRgba(ByteArray(17), 2, 2) }
        // A size whose byte count overflows is refused, not wrapped.
        assertCore(CoreStatus.InvalidArgument) { PixelImage.fromRgba(ByteArray(4), Int.MAX_VALUE, Int.MAX_VALUE) }
    }

    @Test
    fun badPngData() {
        assertCore(CoreStatus.InvalidArgument) { PixelImage.decodePng(ByteArray(0)) }
        assertCore(CoreStatus.Decode) { PixelImage.decodePng("nope".encodeToByteArray()) }
        val png = readFixture("sample/expected.png")
        for (length in listOf(8, 33, png.size / 2, png.size - 1)) {
            assertCore(CoreStatus.Decode) { PixelImage.decodePng(png.copyOf(length)) }
        }
        // A flipped bit in the IHDR CRC.
        val corrupt = png.copyOf().also { it[29] = (it[29].toInt() xor 1).toByte() }
        assertCore(CoreStatus.Decode) { PixelImage.decodePng(corrupt) }
        assertFailsWith<CoreException> { PixelDiff.compare("nope".encodeToByteArray(), png) }
    }

    @Test
    fun regionIndexOutOfRange() {
        val (e, a) = Canvas.samplePair()
        PixelDiff.compare(e.image(), a.image()).use { c ->
            for (index in listOf(-1, c.result.regions.size, Int.MAX_VALUE)) {
                assertCore(CoreStatus.OutOfRange) { c.cropPng(index, CropSource.Diff) }
            }
        }
    }

    @Test
    fun closedObjectsRefuseCallsAndCloseIsIdempotent() {
        val image = Canvas(4, 4).image()
        val comparison = PixelDiff.compare(image, image)
        image.close()
        image.close()
        assertFailsWith<IllegalStateException> { image.rgba() }
        assertFailsWith<IllegalStateException> { image.encodePng() }
        assertFailsWith<IllegalStateException> { PixelDiff.compare(image, image) }
        assertEquals(4, image.width)
        assertTrue("closed" in image.toString())
        // The comparison owns copies of both images.
        assertTrue(comparison.diffPng().isNotEmpty())
        comparison.close()
        comparison.close()
        assertTrue(comparison.result.passed)
        assertFailsWith<IllegalStateException> { comparison.diffPng() }
        assertFailsWith<IllegalStateException> { comparison.coreJson() }
    }

    @Test
    fun manyHandlesAreFreed() {
        // Exercises create/free paths; leaks show up under `leaks`/valgrind runs (docs/building.md).
        val (e, a) = Canvas.samplePair()
        repeat(200) {
            e.image().use { x ->
                a.image().use { y ->
                    PixelDiff.compare(x, y).use { c ->
                        c.diffPng()
                        c.coreJson()
                        c.cropPng(1, CropSource.Actual)
                    }
                }
            }
        }
    }
}
