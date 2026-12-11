// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import dev.pyrlyn.pixeldiff.internal.Core

/**
 * Entry points of the library.
 *
 * ```
 * // Returns the diff image when the screenshots differ, or null when they match.
 * fun diffOrNull(expectedPng: ByteArray, actualPng: ByteArray): ByteArray? =
 *     PixelDiff.compare(expectedPng, actualPng, CompareOptions(maxDiffPixels = 10)).use { comparison ->
 *         val result = comparison.result
 *         for (region in result.regions) {
 *             println("#${region.id} ${region.kind.wireName} ${region.description}")
 *         }
 *         if (result.passed) null else comparison.diffPng(title = "card")
 *     }
 * ```
 *
 * The same function runs as a test on every target (commonTest DocExampleTest.kt).
 */
public object PixelDiff {
    /** Version of the native core, for example `0.2.0`. */
    public val version: String get() = Core.version()

    /**
     * Compares [actual] against [expected].
     *
     * Images of different sizes are compared on their overlap; the rest always fails as one
     * [DiffKind.SizeMismatch] region. The images are copied, so they may be closed afterwards.
     *
     * @throws InvalidOptionsException when [options] are out of range.
     * @throws IllegalStateException when either image is closed.
     */
    public fun compare(expected: PixelImage, actual: PixelImage, options: CompareOptions = CompareOptions()): Comparison {
        validate(options)
        return expected.borrow { e ->
            actual.borrow { a -> Comparison(Core.compare(e, a, options), includeSimilarity = options.minimumSSIM != null) }
        }
    }

    /**
     * Decodes two PNGs with the core decoder and compares them.
     *
     * @throws CoreException when either PNG cannot be decoded.
     * @throws InvalidOptionsException when [options] are out of range.
     */
    public fun compare(expectedPng: ByteArray, actualPng: ByteArray, options: CompareOptions = CompareOptions()): Comparison {
        validate(options)
        return PixelImage.decodePng(expectedPng).use { e ->
            PixelImage.decodePng(actualPng).use { a -> compare(e, a, options) }
        }
    }
}
