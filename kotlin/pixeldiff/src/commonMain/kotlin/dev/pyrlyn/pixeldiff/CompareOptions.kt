// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

/**
 * Comparison options. Defaults match the core defaults (`pd_options_init`).
 *
 * Values are checked by [PixelDiff.compare] before the core is called; out-of-range values throw
 * [InvalidOptionsException] instead of being clamped.
 */
public data class CompareOptions(
    /** Per-pixel YIQ threshold in `0..1`; smaller is stricter. `0` flags any change. */
    public val threshold: Double = DEFAULT_THRESHOLD,
    /** Anti-aliased pixels are reported but do not fail the comparison. */
    public val ignoreAntialiasing: Boolean = true,
    /** Fail when more pixels differ. When neither limit is set, any difference fails. */
    public val maxDiffPixels: Long? = null,
    /** Fail when the differing share of the canvas exceeds this ratio in `0..1`. */
    public val maxDiffRatio: Double? = null,
    /** Clusters at most this many pixels apart are merged into one region; `>= 0`. */
    public val mergeDistance: Int = DEFAULT_MERGE_DISTANCE,
    /** Only this many regions are reported; the rest are counted in [CompareResult.omittedRegions]. */
    public val maxRegions: Int = DEFAULT_MAX_REGIONS,
    /** Rectangles that are never compared (clocks, cursors, ...). Width and height must be `>= 0`. */
    public val ignoreRegions: List<PixelRect> = emptyList(),
    /**
     * Additional structural-similarity gate in `0..1`. `null` keeps the previous comparison:
     * [PixelDiff.compare] calls `pd_compare` and does not apply this gate.
     */
    public val minimumSSIM: Double? = null,
) {
    public companion object {
        public const val DEFAULT_THRESHOLD: Double = 0.1
        public const val DEFAULT_MERGE_DISTANCE: Int = 8
        public const val DEFAULT_MAX_REGIONS: Int = 64
    }
}

/** Throws [InvalidOptionsException] when [options] are outside what the core accepts. */
internal fun validate(options: CompareOptions) {
    fun fail(reason: String): Nothing = throw InvalidOptionsException(reason)
    // `in 0.0..1.0` is false for NaN, so NaN is rejected too.
    if (options.threshold !in 0.0..1.0) fail("threshold must be in [0, 1]")
    options.minimumSSIM?.let { if (it !in 0.0..1.0) fail("minimumSSIM must be in [0, 1]") }
    options.maxDiffRatio?.let { if (it !in 0.0..1.0) fail("maxDiffRatio must be in [0, 1]") }
    options.maxDiffPixels?.let { if (it < 0) fail("maxDiffPixels must be >= 0") }
    // Kotlin Int is narrower than the core's uint32, so only the sign needs checking.
    if (options.mergeDistance < 0) fail("mergeDistance must be >= 0")
    if (options.maxRegions < 0) fail("maxRegions must be >= 0")
    options.ignoreRegions.forEach {
        if (it.width < 0 || it.height < 0) fail("ignore region $it has a negative size")
    }
}
