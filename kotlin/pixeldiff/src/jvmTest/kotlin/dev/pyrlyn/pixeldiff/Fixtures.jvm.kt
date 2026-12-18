// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import java.io.File

actual fun readFixture(path: String): ByteArray {
    val root = checkNotNull(System.getenv("PIXELDIFF_FIXTURES")) { "PIXELDIFF_FIXTURES is not set (Gradle sets it)" }
    return File(root, path).readBytes()
}
