// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

/** Bytes of `fixtures/<path>` in the repository (the directory is passed as PIXELDIFF_FIXTURES). */
expect fun readFixture(path: String): ByteArray

/** Synthetic RGBA canvas; the same images as the Swift tests' `Canvas`. */
class Canvas(val width: Int, val height: Int, color: RgbaColor = WHITE) {
    val pixels = ByteArray(width * height * PixelImage.BYTES_PER_PIXEL)

    init {
        fill(0, 0, width, height, color)
    }

    fun fill(x: Int, y: Int, w: Int, h: Int, color: RgbaColor): Canvas {
        for (yy in y until y + h) {
            for (xx in x until x + w) {
                val i = (yy * width + xx) * PixelImage.BYTES_PER_PIXEL
                pixels[i] = color.red.toByte()
                pixels[i + 1] = color.green.toByte()
                pixels[i + 2] = color.blue.toByte()
                pixels[i + 3] = color.alpha.toByte()
            }
        }
        return this
    }

    fun image(): PixelImage = PixelImage.fromRgba(pixels, width, height)

    companion object {
        val WHITE = RgbaColor(255, 255, 255)
        val BLUE = RgbaColor(0x33, 0x66, 0xFF)
        val RED = RgbaColor(0xFF, 0x2D, 0x55)
        val GREEN = RgbaColor(0x30, 0xD1, 0x58)

        /** A recolored button and a badge moved by (4, 2): fixtures/sample/{expected,actual}.png. */
        fun samplePair(): Pair<Canvas, Canvas> {
            val e = Canvas(200, 150).fill(20, 20, 80, 30, BLUE).fill(120, 90, 40, 24, GREEN)
            val a = Canvas(200, 150).fill(20, 20, 80, 30, RED).fill(124, 92, 40, 24, GREEN)
            return e to a
        }
    }
}
