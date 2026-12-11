// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import dev.pyrlyn.pixeldiff.internal.Core
import dev.pyrlyn.pixeldiff.internal.NativeRef
import dev.pyrlyn.pixeldiff.internal.registerCleaner

/**
 * An RGBA8 image owned by the native core: straight (non-premultiplied) alpha, sRGB, row-major,
 * rows packed with no padding (`stride == width * 4`).
 *
 * Immutable and safe to share between threads. It holds native memory (`width * height * 4`
 * bytes): call [close] (or use `use { }`) when done; a cleaner frees it otherwise, but only when
 * the garbage collector gets to it. Every method throws [IllegalStateException] after [close].
 */
public class PixelImage private constructor(handle: Long) : AutoCloseable {
    private val ref = NativeRef(handle, Core::imageFree, "PixelImage")

    @Suppress("unused") // Keeps the cleaner registered for as long as the image is reachable.
    private val cleaner = registerCleaner(this, ref)

    /** Width in pixels. */
    public val width: Int = ref.borrow { checkedSize(Core.imageWidth(it), "width") }

    /** Height in pixels. */
    public val height: Int = ref.borrow { checkedSize(Core.imageHeight(it), "height") }

    internal fun <R> borrow(block: (Long) -> R): R = ref.borrow(block)

    /**
     * Whether [rect] is a positive rectangle completely inside this image.
     * The core does not clip; a negative or empty size is not inside.
     */
    public fun contains(rect: PixelRect): Boolean =
        ref.borrow { Core.imageRectFits(it, rect.x, rect.y, rect.width, rect.height) }

    /** A copy of the pixels: straight RGBA8, `width * height * 4` bytes, row-major. */
    public fun rgba(): ByteArray {
        val count = width.toLong() * height * BYTES_PER_PIXEL
        if (count > Int.MAX_VALUE) throw ImageConversionException("${width}x$height pixels do not fit in a ByteArray")
        return ref.borrow { Core.imagePixels(it, count.toInt()) }
    }

    /** Lossless PNG encoding by the core: RGBA8, no metadata, deterministic bytes. */
    public fun encodePng(compression: PngCompression = PngCompression.Standard): ByteArray =
        ref.borrow { Core.imageEncodePng(it, compression.raw) }

    /** Frees the native pixels. Idempotent; safe while other threads still use the image. */
    override fun close(): Unit = ref.close()

    override fun toString(): String = "PixelImage(${width}x$height${if (ref.isClosed) ", closed" else ""})"

    public companion object {
        /** Bytes per pixel. */
        public const val BYTES_PER_PIXEL: Int = 4

        /**
         * Copies straight RGBA8 bytes. [rgba] must hold exactly `width * height * 4` bytes, rows
         * packed without padding; repack strided buffers first.
         *
         * @throws ImageConversionException for negative sizes.
         * @throws CoreException [CoreStatus.InvalidArgument] for a zero size or a wrong length.
         */
        public fun fromRgba(rgba: ByteArray, width: Int, height: Int): PixelImage {
            if (width < 0 || height < 0) throw ImageConversionException("image size ${width}x$height is out of range")
            return PixelImage(Core.imageFromRgba(width, height, rgba))
        }

        /**
         * Decodes PNG bytes with the core decoder: every color type and bit depth, Adam7, tRNS.
         * Embedded color profiles and gamma are ignored (pixels are taken as sRGB), and 16-bit
         * channels are reduced to 8 bits.
         *
         * @throws CoreException [CoreStatus.Decode] for corrupt data, [CoreStatus.Unsupported]
         *   for PNG features the decoder rejects, [CoreStatus.InvalidArgument] for empty input.
         */
        public fun decodePng(png: ByteArray): PixelImage = PixelImage(Core.imageDecodePng(png))

        private fun checkedSize(value: Long, name: String): Int {
            // The core stores sizes as uint32; anything above Int.MAX_VALUE cannot be a Kotlin size.
            if (value !in 0..Int.MAX_VALUE) throw ImageConversionException("$name $value is out of range")
            return value.toInt()
        }
    }
}
