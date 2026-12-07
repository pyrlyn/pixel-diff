// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Comparison results; mirrors swift/Tests/PixelDiffTests/CompareTests.swift. */
class CompareTest {
    @Test
    fun identicalImagesPass() {
        Canvas(16, 16).image().use { image ->
            PixelDiff.compare(image, image).use {
                assertTrue(it.result.passed)
                assertEquals(FailureReason.None, it.result.reason)
                assertEquals(0, it.result.diffPixels)
                assertTrue(it.result.regions.isEmpty())
            }
        }
    }

    @Test
    fun samplePairKinds() {
        val (e, a) = Canvas.samplePair()
        val result = PixelDiff.compare(e.image(), a.image()).use { it.result }
        assertFalse(result.passed)
        assertEquals(FailureReason.PixelsDiffer, result.reason)
        assertEquals(listOf(DiffKind.ColorChange, DiffKind.Shift), result.regions.map { it.kind })
        val color = result.regions[0]
        assertEquals(1, color.id)
        assertEquals(PixelRect(20, 20, 80, 30), color.bounds)
        assertEquals("#3366FF", color.colorExpected.hex)
        assertEquals("#FF2D55", color.colorActual.hex)
        assertTrue(color.deltaE > 50)
        assertEquals(2400, color.pixelCount)
        val shift = result.regions[1]
        assertEquals(4, shift.dx)
        assertEquals(2, shift.dy)
        assertTrue("moved by (4, 2)" in shift.description, shift.description)
        assertEquals(2736, result.diffPixels)
        assertEquals(PixelSize(200, 150), result.canvasSize)
    }

    /** The decoded PNG fixtures and the synthetic pair give byte-identical core output. */
    @Test
    fun goldenOutputsMatchSwiftAndCore() {
        val (e, a) = Canvas.samplePair()
        val expectedPng = readFixture("sample/expected.png")
        val actualPng = readFixture("sample/actual.png")
        PixelImage.decodePng(expectedPng).use { assertContentEquals(e.pixels, it.rgba()) }
        PixelImage.decodePng(actualPng).use { assertContentEquals(a.pixels, it.rgba()) }
        val goldenJson = readFixture("golden/sample-result.json")
        val goldenPng = readFixture("golden/sample-diff.png")
        for (comparison in listOf(PixelDiff.compare(e.image(), a.image()), PixelDiff.compare(expectedPng, actualPng))) {
            comparison.use {
                assertEquals(goldenJson.decodeToString(), it.coreJson(title = "sample").decodeToString())
                assertContentEquals(goldenPng, it.diffPng(title = "sample"))
            }
        }
        // The encoder is deterministic, so re-encoding the fixtures reproduces them byte for byte.
        e.image().use { assertContentEquals(expectedPng, it.encodePng()) }
    }

    @Test
    fun versionMatchesTheGoldenReport() {
        val json = readFixture("golden/sample-result.json").decodeToString()
        assertTrue("\"version\":\"${PixelDiff.version}\"" in json, "core ${PixelDiff.version} vs $json")
    }

    @Test
    fun sizeMismatch() {
        PixelDiff.compare(Canvas(10, 10).image(), Canvas(12, 10).image()).use {
            assertFalse(it.result.passed)
            assertEquals(FailureReason.SizeMismatch, it.result.reason)
            val region = it.result.regions.first()
            assertEquals(DiffKind.SizeMismatch, region.kind)
            assertEquals(PixelSize(10, 10), region.sizeExpected)
            assertEquals(PixelSize(12, 10), region.sizeActual)
            assertEquals(PixelSize(12, 10), it.result.canvasSize)
            assertEquals(PixelSize(10, 10), it.result.expectedSize)
            assertEquals(PixelSize(12, 10), it.result.actualSize)
        }
    }

    @Test
    fun ignoreRegionsAndLimits() {
        val e = Canvas(20, 20)
        val a = Canvas(20, 20).fill(2, 2, 3, 3, Canvas.RED)
        fun passed(options: CompareOptions) = PixelDiff.compare(e.image(), a.image(), options).use { it.result.passed }
        assertTrue(passed(CompareOptions(ignoreRegions = listOf(PixelRect(0, 0, 8, 8)))))
        assertTrue(passed(CompareOptions(maxDiffPixels = 9)))
        assertFalse(passed(CompareOptions(maxDiffPixels = 8)))
        assertTrue(passed(CompareOptions(maxDiffRatio = 9.0 / 400)))
        assertFalse(passed(CompareOptions(maxDiffRatio = 8.0 / 400)))
        PixelDiff.compare(e.image(), a.image(), CompareOptions(ignoreRegions = listOf(PixelRect(0, 0, 8, 8)))).use {
            assertEquals(64, it.result.ignoredPixels)
        }
        // Rectangles reaching past the canvas are clipped, not rejected; x + width saturates.
        assertTrue(passed(CompareOptions(ignoreRegions = listOf(PixelRect(-100, -100, Int.MAX_VALUE, Int.MAX_VALUE)))))
        // [MIN, MIN + MAX) = [-2^31, -1) lies entirely left of / above the canvas.
        assertFalse(passed(CompareOptions(ignoreRegions = listOf(PixelRect(Int.MIN_VALUE, Int.MIN_VALUE, Int.MAX_VALUE, Int.MAX_VALUE)))))
    }

    @Test
    fun maxRegionsCountsOmittedRegions() {
        val e = Canvas(64, 16)
        val a = Canvas(64, 16).fill(1, 1, 2, 2, Canvas.RED).fill(30, 1, 3, 3, Canvas.RED).fill(60, 1, 1, 1, Canvas.RED)
        PixelDiff.compare(e.image(), a.image(), CompareOptions(maxRegions = 1, mergeDistance = 0)).use {
            assertEquals(1, it.result.regions.size)
            assertEquals(2, it.result.omittedRegions)
            // Largest first: the 3x3 square.
            assertEquals(9, it.result.regions[0].pixelCount)
        }
    }

    @Test
    fun rendersEveryArtifact() {
        val (e, a) = Canvas.samplePair()
        PixelDiff.compare(e.image(), a.image()).use { c ->
            val png = c.diffPng("t")
            assertContentEquals(PNG_SIGNATURE, png.copyOf(PNG_SIGNATURE.size))
            assertTrue(c.diffHtml("t").decodeToString().startsWith("<!DOCTYPE html>"))
            for (source in CropSource.entries) {
                PixelImage.decodePng(c.cropPng(0, source)).use { crop ->
                    // 80x30 region plus an 8 px margin on each side.
                    assertEquals(PixelSize(96, 46), PixelSize(crop.width, crop.height))
                }
            }
        }
    }

    @Test
    fun titleIsCutAtNulAndKeepsUnicode() {
        val (e, a) = Canvas.samplePair()
        PixelDiff.compare(e.image(), a.image()).use { c ->
            assertEquals(c.coreJson("a").decodeToString(), c.coreJson("a\u0000b").decodeToString())
            val title = "Карточка 😀"
            assertTrue("\"title\":\"$title\"" in c.coreJson(title).decodeToString())
        }
    }

    @Test
    fun pngRoundTripIsLossless() {
        val canvas = Canvas(9, 7).fill(1, 1, 3, 3, RgbaColor(10, 20, 30, 128))
        canvas.image().use { image ->
            for (compression in PngCompression.entries) {
                PixelImage.decodePng(image.encodePng(compression)).use { decoded ->
                    assertContentEquals(canvas.pixels, decoded.rgba())
                    assertEquals(9, decoded.width)
                    assertEquals(7, decoded.height)
                }
            }
        }
    }

    @Test
    fun outputFormatParsingAndPriority() {
        assertEquals(DiffOutputFormat.Png, DiffOutputFormat.parse("PNG"))
        assertEquals(DiffOutputFormat.Both, DiffOutputFormat.parse(" both "))
        assertEquals(null, DiffOutputFormat.parse("svg"))
        assertEquals(null, DiffOutputFormat.parse("png\u0000x"))
        assertEquals(DiffOutputFormat.Png, DiffOutputFormat.resolve())
        assertEquals(DiffOutputFormat.Html, DiffOutputFormat.resolve(environment = mapOf("PIXELDIFF_FORMAT" to "html")))
        assertEquals(DiffOutputFormat.Both, DiffOutputFormat.resolve(cliValue = "both", environment = mapOf("PIXELDIFF_FORMAT" to "html")))
        assertEquals(DiffOutputFormat.Png, DiffOutputFormat.resolve(DiffOutputFormat.Png, "both", mapOf("PIXELDIFF_FORMAT" to "html")))
        assertEquals(DiffOutputFormat.Png, DiffOutputFormat.resolve(environment = mapOf("PIXELDIFF_FORMAT" to "  ")))
        assertTrue(DiffOutputFormat.Both.includesPng && DiffOutputFormat.Both.includesHtml)
        assertFalse(DiffOutputFormat.Html.includesPng)
    }

    @Test
    fun valueTypes() {
        assertEquals("#FF2D5580", RgbaColor(0xFF, 0x2D, 0x55, 0x80).hex)
        assertEquals(PixelRect(1, 2, 3, 4), PixelRect.parse(" 1, 2 ,3,4"))
        assertEquals(null, PixelRect.parse("1,2,-3,4"))
        assertEquals(null, PixelRect.parse("1,2,3"))
        assertEquals(DiffKind.Shift, DiffKind.fromWireName("shift"))
        assertEquals(CoreStatus.Decode, CoreStatus.of(2))
        assertEquals(CoreStatus.Unknown, CoreStatus.of(99))
    }

    companion object {
        val PNG_SIGNATURE = byteArrayOf(0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte(), 13, 10, 26, 10)
    }
}
