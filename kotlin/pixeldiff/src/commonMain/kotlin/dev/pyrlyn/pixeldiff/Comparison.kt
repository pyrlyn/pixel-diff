// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import dev.pyrlyn.pixeldiff.internal.Core
import dev.pyrlyn.pixeldiff.internal.NativeRef
import dev.pyrlyn.pixeldiff.internal.RawRegion
import dev.pyrlyn.pixeldiff.internal.cTitle
import dev.pyrlyn.pixeldiff.internal.registerCleaner

/**
 * A finished comparison: the [result] plus renderers for the diff artifacts.
 *
 * The native result keeps its own copies of both images, so the [PixelImage]s passed to
 * [PixelDiff.compare] may be closed right away. Immutable and safe to share between threads;
 * the renderers may run concurrently. Call [close] when done to free the native result (both
 * images plus a per-pixel class map); [result] stays readable after [close], the renderers throw
 * [IllegalStateException].
 */
public class Comparison internal constructor(handle: Long, includeSimilarity: Boolean = false) : AutoCloseable {
    private val ref = NativeRef(handle, Core::resultFree, "Comparison")

    @Suppress("unused") // Keeps the cleaner registered for as long as the comparison is reachable.
    private val cleaner = registerCleaner(this, ref)

    /** Metrics and regions, read once from the core. */
    public val result: CompareResult = ref.borrow { readResult(it, includeSimilarity) }

    /** Structural similarity even when no gate was requested; `null` when the core cannot score the pair. */
    public fun structuralSimilarity(): StructuralSimilarity? = ref.borrow { Core.resultSimilarity(it)?.toPublic() }

    /** Raw perceptual-delta heatmap PNG, computed entirely in the Zig core. */
    public fun heatmapPng(): ByteArray = ref.borrow { Core.resultHeatmapPng(it) }

    /** Expected | Actual | Diff composite PNG with a metrics header. [title] is cut at the first NUL. */
    public fun diffPng(title: String = ""): ByteArray = ref.borrow { Core.resultRenderPng(it, cTitle(title)) }

    /** Self-contained HTML viewer (side by side, slider, onion skin, zoom, region list). */
    public fun diffHtml(title: String = ""): ByteArray = ref.borrow { Core.resultRenderHtml(it, cTitle(title)) }

    /** The core's result JSON (`schemaVersion` 1, sorted keys, deterministic), UTF-8. */
    public fun coreJson(title: String = ""): ByteArray = ref.borrow { Core.resultJson(it, cTitle(title)) }

    /**
     * PNG crop of the region at [regionIndex] (0-based index into [CompareResult.regions], not the
     * region id) with an 8 px context margin.
     *
     * @throws CoreException [CoreStatus.OutOfRange] when [regionIndex] is negative or too large.
     */
    public fun cropPng(regionIndex: Int, source: CropSource): ByteArray =
        ref.borrow { Core.resultCropPng(it, regionIndex, source.raw) }

    /** Frees the native result. Idempotent; safe while other threads still render. */
    override fun close(): Unit = ref.close()

    override fun toString(): String = "Comparison(passed=${result.passed}, regions=${result.regions.size})"

    private companion object {
        fun readResult(handle: Long, includeSimilarity: Boolean): CompareResult {
            val s = Core.resultSummary(handle)
            // Same fallbacks as the Swift wrapper: a region the core cannot return is skipped and a
            // missing description becomes "", so one bad region never hides the others.
            val regions = (0 until s.regionCount.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()).mapNotNull { index ->
                val raw = try {
                    Core.resultRegion(handle, index)
                } catch (_: CoreException) {
                    return@mapNotNull null
                }
                val description = try {
                    Core.resultRegionDescription(handle, index).decodeToString()
                } catch (_: CoreException) {
                    ""
                }
                region(raw, description)
            }
            return CompareResult(
                passed = s.passed,
                reason = when (s.reason) {
                    REASON_PIXELS_DIFFER -> FailureReason.PixelsDiffer
                    REASON_SIZE_MISMATCH -> FailureReason.SizeMismatch
                    REASON_STRUCTURAL_SIMILARITY -> FailureReason.StructuralSimilarity
                    else -> FailureReason.None
                },
                canvasSize = size(s.width, s.height),
                expectedSize = size(s.expectedWidth, s.expectedHeight),
                actualSize = size(s.actualWidth, s.actualHeight),
                diffPixels = s.diffPixels,
                antialiasedPixels = s.antialiasedPixels,
                ignoredPixels = s.ignoredPixels,
                diffRatio = s.diffRatio,
                regions = regions,
                omittedRegions = s.omittedRegions.toInt(),
                structuralSimilarity = if (includeSimilarity) Core.resultSimilarity(handle)?.toPublic() else null,
            )
        }

        private fun dev.pyrlyn.pixeldiff.internal.RawSimilarity.toPublic() = StructuralSimilarity(score, samples)

        fun region(r: RawRegion, description: String): DiffRegion = DiffRegion(
            id = r.id.toInt(),
            // Unknown names only appear when the native library is newer than this wrapper; the
            // Swift wrapper falls back the same way.
            kind = DiffKind.fromWireName(Core.kindName(r.kind)) ?: DiffKind.ShapeChange,
            bounds = PixelRect(r.x.toInt(), r.y.toInt(), r.width.toInt(), r.height.toInt()),
            pixelCount = r.pixelCount,
            areaRatio = r.areaRatio,
            confidence = r.confidence,
            colorExpected = color(r.colorExpected),
            colorActual = color(r.colorActual),
            deltaE = r.deltaE,
            dx = r.dx,
            dy = r.dy,
            scaleX = r.scaleX,
            scaleY = r.scaleY,
            sizeExpected = size(r.fromWidth, r.fromHeight),
            sizeActual = size(r.toWidth, r.toHeight),
            countsAsFailure = r.countsAsFailure,
            description = description,
        )

        // Core sizes are uint32 of images that exist in memory, so they always fit in Int.
        fun size(width: Long, height: Long) = PixelSize(width.toInt(), height.toInt())

        fun color(c: IntArray) = RgbaColor(c[0], c[1], c[2], c[3])

        const val REASON_PIXELS_DIFFER = 1
        const val REASON_SIZE_MISMATCH = 2
        const val REASON_STRUCTURAL_SIMILARITY = 3
    }
}
