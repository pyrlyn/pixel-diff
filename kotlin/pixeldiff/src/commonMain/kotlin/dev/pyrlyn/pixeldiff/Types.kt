// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

/**
 * Kind of a difference region, as classified by the core.
 *
 * [wireName] is the stable camelCase name used in the core JSON, the agent report and the Swift
 * `DiffKind` raw values. See `docs/algorithm.md` for the classification rules.
 */
public enum class DiffKind(public val wireName: String) {
    /** The same shape, a different color. */
    ColorChange("colorChange"),

    /** Content that is background in the expected image. */
    ContentAdded("contentAdded"),

    /** Content that is background in the actual image. */
    ContentRemoved("contentRemoved"),

    /** Content moved by [DiffRegion.dx], [DiffRegion.dy]. */
    Shift("shift"),

    /** Content grew or shrank; see [DiffRegion.sizeExpected] and [DiffRegion.sizeActual]. */
    Resize("resize"),

    /** Anything that fits no other kind. */
    ShapeChange("shapeChange"),

    /** Every changed pixel is anti-aliasing. */
    AntialiasOnly("antialiasOnly"),

    /** The area outside the overlap when the image sizes differ. */
    SizeMismatch("sizeMismatch"),
    ;

    public companion object {
        /** The kind with this [wireName], or `null`. */
        public fun fromWireName(name: String): DiffKind? = entries.firstOrNull { it.wireName == name }
    }
}

/** Why a comparison failed. */
public enum class FailureReason(public val wireName: String) {
    /** The comparison passed. */
    None("none"),

    /** More pixels differ than the limits allow. */
    PixelsDiffer("pixelsDiffer"),

    /** The images have different sizes; this always fails. */
    SizeMismatch("sizeMismatch"),

    /** The optional structural-similarity gate failed, or no unmasked pixels could be scored. */
    StructuralSimilarity("structuralSimilarity"),
}

/** An RGBA8 color; every channel is in `0..255`. */
public data class RgbaColor(
    public val red: Int,
    public val green: Int,
    public val blue: Int,
    public val alpha: Int = MAX_CHANNEL,
) {
    init {
        require(red in 0..MAX_CHANNEL && green in 0..MAX_CHANNEL && blue in 0..MAX_CHANNEL && alpha in 0..MAX_CHANNEL) {
            "channels must be in 0..$MAX_CHANNEL"
        }
    }

    /** `#RRGGBB`, or `#RRGGBBAA` when not opaque; the same text as the core JSON. */
    public val hex: String
        get() {
            val rgb = "#" + hex2(red) + hex2(green) + hex2(blue)
            return if (alpha == MAX_CHANNEL) rgb else rgb + hex2(alpha)
        }

    private fun hex2(value: Int): String = value.toString(HEX_RADIX).uppercase().padStart(2, '0')

    public companion object {
        /** Largest channel value. */
        public const val MAX_CHANNEL: Int = 255
        private const val HEX_RADIX = 16
    }
}

/** Integer pixel rectangle. */
public data class PixelRect(
    public val x: Int,
    public val y: Int,
    public val width: Int,
    public val height: Int,
) {
    public companion object {
        private const val COMPONENTS = 4

        /** Parses `"x,y,w,h"` (spaces around numbers allowed); `null` when malformed or negative in size. */
        public fun parse(text: String): PixelRect? {
            val parts = text.split(',').map { it.trim().toIntOrNull() ?: return null }
            if (parts.size != COMPONENTS || parts[2] < 0 || parts[3] < 0) return null
            return PixelRect(parts[0], parts[1], parts[2], parts[3])
        }
    }
}

/** Pixel size. */
public data class PixelSize(public val width: Int, public val height: Int)

/** Source image of a region crop. */
public enum class CropSource(internal val raw: Int) {
    Expected(0),
    Actual(1),
    Diff(2),
}

/** PNG compression effort; both are lossless and deterministic. */
public enum class PngCompression(internal val raw: Int) {
    /** Smaller files; used for baselines. */
    Standard(0),

    /** Faster; used for diff artifacts. */
    Fast(1),
}

/** One cluster of differing pixels. */
public data class DiffRegion(
    /** 1-based id; matches the numbers drawn on the diff PNG and HTML. */
    public val id: Int,
    public val kind: DiffKind,
    public val bounds: PixelRect,
    public val pixelCount: Long,
    /** Share of the canvas covered by [pixelCount]. */
    public val areaRatio: Double,
    /** How sure the classifier is about [kind], in `0..1`. */
    public val confidence: Double,
    /** Dominant expected color of the changed pixels. */
    public val colorExpected: RgbaColor,
    /** Dominant actual color of the changed pixels. */
    public val colorActual: RgbaColor,
    /** CIE76 difference between the dominant colors. */
    public val deltaE: Double,
    /** Offset for [DiffKind.Shift], zero otherwise. */
    public val dx: Int,
    /** Offset for [DiffKind.Shift], zero otherwise. */
    public val dy: Int,
    /** Scale for [DiffKind.Resize], one otherwise. */
    public val scaleX: Double,
    /** Scale for [DiffKind.Resize], one otherwise. */
    public val scaleY: Double,
    /** Content size before, for [DiffKind.Resize] and [DiffKind.SizeMismatch]. */
    public val sizeExpected: PixelSize,
    /** Content size after, for [DiffKind.Resize] and [DiffKind.SizeMismatch]. */
    public val sizeActual: PixelSize,
    /** `false` for anti-aliasing-only regions while anti-aliasing is ignored. */
    public val countsAsFailure: Boolean,
    /** One-line English description, for example `Content moved by (4, 2) px ...`. */
    public val description: String,
)

/** Zig-computed structural similarity over unmasked pixels. */
public data class StructuralSimilarity(
    public val score: Double,
    public val samples: Long,
)

/** Outcome of a comparison. */
public data class CompareResult(
    public val passed: Boolean,
    public val reason: FailureReason,
    /** Comparison canvas: the maximum of both image sizes. */
    public val canvasSize: PixelSize,
    public val expectedSize: PixelSize,
    public val actualSize: PixelSize,
    /** Pixels that count towards failure, including the size-mismatch area. */
    public val diffPixels: Long,
    public val antialiasedPixels: Long,
    public val ignoredPixels: Long,
    /** Counted pixels divided by the canvas area. */
    public val diffRatio: Double,
    /** Largest first (pixel count, then top to bottom, left to right); ids follow this order. */
    public val regions: List<DiffRegion>,
    /** Regions dropped by [CompareOptions.maxRegions]. */
    public val omittedRegions: Int,
    /** Set only when [CompareOptions.minimumSSIM] was set; `null` when the core cannot score the pair. */
    public val structuralSimilarity: StructuralSimilarity? = null,
)
