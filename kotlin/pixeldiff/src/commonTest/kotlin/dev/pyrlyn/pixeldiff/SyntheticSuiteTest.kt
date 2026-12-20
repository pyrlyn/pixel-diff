// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The same PNGs and the same core JSON as `examples/c/suite.c` and the Swift synthetic suite.
 * Options here are the ones that program passes to `pd_compare` / `pd_compare_with_ssim`.
 */
class SyntheticSuiteTest {
    private data class Case(val name: String, val expected: String, val actual: String, val options: CompareOptions)

    private val cases = listOf(
        Case("identical", "synthetic/identical.png", "synthetic/identical.png", CompareOptions()),
        Case("shift", "synthetic/shift-expected.png", "synthetic/shift-actual.png", CompareOptions()),
        Case("size", "synthetic/size-expected.png", "synthetic/size-actual.png", CompareOptions()),
        Case("ssim-legacy", "synthetic/ssim-expected.png", "synthetic/ssim-actual.png", CompareOptions(threshold = 1.0)),
        Case(
            "ssim-gate",
            "synthetic/ssim-expected.png",
            "synthetic/ssim-actual.png",
            CompareOptions(threshold = 1.0, minimumSSIM = 0.99),
        ),
        Case(
            "mask",
            "synthetic/mask-expected.png",
            "synthetic/mask-actual.png",
            CompareOptions(minimumSSIM = 1.0, ignoreRegions = listOf(PixelRect(0, 0, 2, 3))),
        ),
        Case(
            "mask-all",
            "synthetic/mask-expected.png",
            "synthetic/mask-actual.png",
            CompareOptions(minimumSSIM = 0.0, ignoreRegions = listOf(PixelRect(0, 0, 9, 7))),
        ),
        Case(
            "alpha",
            "synthetic/alpha-expected.png",
            "synthetic/alpha-actual.png",
            CompareOptions(minimumSSIM = 1.0),
        ),
    )

    private fun reportLine(name: String): String {
        val line = readFixture("synthetic/report.txt").decodeToString().lineSequence()
            .first { it.startsWith("$name ") }
        return line.removePrefix("$name ")
    }

    private fun compare(case: Case): Comparison =
        PixelDiff.compare(readFixture(case.expected), readFixture(case.actual), case.options)

    @Test
    fun coreJsonMatchesTheCReport() {
        for (case in cases) {
            compare(case).use { comparison ->
                val json = comparison.coreJson(title = case.name).decodeToString()
                assertEquals(reportLine(case.name), json, case.name)
                assertEquals(json, comparison.coreJson(title = case.name).decodeToString(), case.name)
            }
        }
        assertEquals("equal", reportLine("report"))
    }

    @Test
    fun casesHaveTheExpectedKindOfOutcome() {
        compare(cases.first { it.name == "identical" }).use {
            assertTrue(it.result.passed)
            assertEquals(FailureReason.None, it.result.reason)
            assertNull(it.result.structuralSimilarity)
            val scored = assertNotNull(it.structuralSimilarity())
            assertEquals(1.0, scored.score)
        }
        compare(cases.first { it.name == "shift" }).use {
            assertEquals(DiffKind.Shift, it.result.regions.first().kind)
        }
        compare(cases.first { it.name == "size" }).use {
            assertEquals(FailureReason.SizeMismatch, it.result.reason)
            assertNull(it.structuralSimilarity())
        }
        compare(cases.first { it.name == "ssim-legacy" }).use {
            assertTrue(it.result.passed)
            assertNull(it.result.structuralSimilarity)
            assertFalse("minimumSSIM" in it.coreJson(title = "ssim-legacy").decodeToString())
        }
        compare(cases.first { it.name == "ssim-gate" }).use {
            assertFalse(it.result.passed)
            assertEquals(FailureReason.StructuralSimilarity, it.result.reason)
            assertNotNull(it.result.structuralSimilarity)
            assertContentEquals(readFixture("synthetic/ssim-heatmap.png"), it.heatmapPng())
        }
        compare(cases.first { it.name == "mask" }).use {
            assertTrue(it.result.passed)
            assertEquals(1.0, assertNotNull(it.result.structuralSimilarity).score)
        }
        compare(cases.first { it.name == "mask-all" }).use {
            assertEquals(FailureReason.StructuralSimilarity, it.result.reason)
            assertNull(it.result.structuralSimilarity)
        }
        compare(cases.first { it.name == "alpha" }).use {
            assertFalse(it.result.passed)
            assertTrue(assertNotNull(it.result.structuralSimilarity).score < 1.0)
        }
    }

    @Test
    fun geometryAndBadInputMatchTheCore() {
        PixelImage.decodePng(readFixture("synthetic/identical.png")).use { image ->
            assertTrue(image.contains(PixelRect(1, 1, 2, 2)))
            assertFalse(image.contains(PixelRect(7, 0, 2, 1)))
            assertFalse(image.contains(PixelRect(0, 0, 0, 1)))
            assertEquals("1 0", reportLine("geometry"))
        }
        assertFailsWith<CoreException> { PixelImage.decodePng(readFixture("synthetic/bad.bin")) }
        assertFailsWith<CoreException> { PixelImage.decodePng(ByteArray(0)) }
        assertFailsWith<InvalidOptionsException> {
            PixelDiff.compare(ByteArray(0), ByteArray(0), CompareOptions(minimumSSIM = 1.1))
        }
        assertTrue(reportLine("bad-bytes").startsWith("ERROR"))
        assertTrue(reportLine("bad-empty").startsWith("ERROR"))
    }
}
