// SPDX-License-Identifier: Apache-2.0
@file:OptIn(kotlinx.cinterop.ExperimentalForeignApi::class)

package dev.pyrlyn.pixeldiff

import kotlinx.cinterop.addressOf
import kotlinx.cinterop.toKString
import kotlinx.cinterop.usePinned
import platform.posix.SEEK_END
import platform.posix.SEEK_SET
import platform.posix.fclose
import platform.posix.fopen
import platform.posix.fread
import platform.posix.fseek
import platform.posix.ftell
import platform.posix.getenv

actual fun readFixture(path: String): ByteArray {
    val root = checkNotNull(getenv("PIXELDIFF_FIXTURES")?.toKString()) { "PIXELDIFF_FIXTURES is not set (Gradle sets it)" }
    val file = checkNotNull(fopen("$root/$path", "rb")) { "cannot open $root/$path" }
    try {
        fseek(file, 0, SEEK_END)
        val size = ftell(file).toInt()
        fseek(file, 0, SEEK_SET)
        val bytes = ByteArray(size)
        if (size > 0) {
            val read = bytes.usePinned { fread(it.addressOf(0), 1u, size.toULong(), file) }
            check(read.toInt() == size) { "short read of $root/$path" }
        }
        return bytes
    } finally {
        fclose(file)
    }
}
