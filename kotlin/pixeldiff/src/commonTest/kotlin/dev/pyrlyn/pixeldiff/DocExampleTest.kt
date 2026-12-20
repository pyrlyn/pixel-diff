// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

// Keep diffOrNull identical to the example in README.md and docs/kotlin.md, so the published
// example is compiled and run on every target.

/** Returns the diff image when the screenshots differ, or null when they match. */
fun diffOrNull(expectedPng: ByteArray, actualPng: ByteArray): ByteArray? =
    PixelDiff.compare(expectedPng, actualPng, CompareOptions(maxDiffPixels = 10)).use { comparison ->
        val result = comparison.result
        for (region in result.regions) {
            println("#${region.id} ${region.kind.wireName} ${region.description}")
        }
        if (result.passed) null else comparison.diffPng(title = "card")
    }

class DocExampleTest {
    @Test
    fun exampleFromTheDocs() {
        val expected = readFixture("sample/expected.png")
        val actual = readFixture("sample/actual.png")
        assertNull(diffOrNull(expected, expected))
        val diff = assertNotNull(diffOrNull(expected, actual))
        assertContentEquals(CompareTest.PNG_SIGNATURE, diff.copyOf(CompareTest.PNG_SIGNATURE.size))
        PixelImage.decodePng(diff).use { assertEquals(true, it.width > 3 * 200) }
    }
}
