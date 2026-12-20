// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** The Kotlin example in the docs must be the one DocExampleTest runs on every target. */
class DocsTest {
    private val repo = File(System.getenv("PIXELDIFF_FIXTURES")).parentFile

    private fun example(file: String): String {
        val text = File(repo, file).readText()
        val start = text.indexOf("/** Returns the diff image")
        assertTrue(start >= 0, "no diffOrNull example in $file")
        val end = text.indexOf("\n    }\n", start)
        return text.substring(start, end)
    }

    @Test
    fun docsShowTheTestedExample() {
        val tested = example("kotlin/pixeldiff/src/commonTest/kotlin/dev/pyrlyn/pixeldiff/DocExampleTest.kt")
        for (doc in listOf("README.md", "docs/kotlin.md")) {
            assertEquals(tested, example(doc), doc)
        }
    }
}
