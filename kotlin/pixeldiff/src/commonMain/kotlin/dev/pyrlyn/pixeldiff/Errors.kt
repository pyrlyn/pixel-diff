// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

/** Status codes of the C ABI (`pd_status` in `pixeldiff.h`). */
public enum class CoreStatus(public val code: Int) {
    InvalidArgument(1),
    Decode(2),
    OutOfMemory(3),
    InvalidOptions(4),
    Unsupported(5),
    OutOfRange(6),

    /** A code this version of the wrapper does not know; see [CoreException.code]. */
    Unknown(-1),
    ;

    public companion object {
        /** The status for a raw code; [Unknown] for codes this wrapper does not know. */
        public fun of(code: Int): CoreStatus = entries.firstOrNull { it.code == code && it != Unknown } ?: Unknown
    }
}

/** Every error thrown by this library. Mirrors the Swift `PixelDiffError` cases. */
public sealed class PixelDiffException(message: String, cause: Throwable? = null) : Exception(message, cause)

/**
 * A core call failed. [statusMessage] is the core's own English text (`pd_status_message`).
 *
 * Typical causes: [CoreStatus.Decode] for a corrupt PNG, [CoreStatus.Unsupported] for a PNG
 * feature the decoder rejects, [CoreStatus.InvalidArgument] for a pixel buffer whose length is
 * not `width * height * 4`, [CoreStatus.OutOfRange] for a region index past the end.
 */
public class CoreException(
    public val code: Int,
    public val statusMessage: String,
) : PixelDiffException("pixel-diff core error $code: $statusMessage") {
    /** Typed [code]. */
    public val status: CoreStatus get() = CoreStatus.of(code)
}

/** [CompareOptions] are outside the range the core accepts. Thrown before the core is called. */
public class InvalidOptionsException(public val reason: String) : PixelDiffException("Invalid options: $reason")

/** An image size or buffer cannot be represented (negative or too large dimensions). */
public class ImageConversionException(public val reason: String) : PixelDiffException("Image conversion failed: $reason")

/** An output format name is not `png`, `html` or `both`. [source] names where it came from. */
public class UnknownOutputFormatException(
    public val value: String,
    public val source: String,
) : PixelDiffException("Unknown diff output format '$value' from $source; expected png, html or both")

/**
 * The native library could not be loaded on this platform (JVM only): there is no library for
 * this OS and architecture in the jar, the file at `-Dpixeldiff.library.path` is missing, or the
 * library is incompatible (for example a musl-based Linux, or a library built for another
 * version of this wrapper). The message names the platform and what was tried.
 */
public class NativeLibraryException(message: String, cause: Throwable? = null) : PixelDiffException(message, cause)
