// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import dev.pyrlyn.pixeldiff.internal.NativeLoader
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** JVM-only behavior: threads, cleaners and the native library loader. */
class JvmTest {
    @Test
    fun concurrentRenderingAndCloseNeverTouchFreedMemory() {
        val (e, a) = Canvas.samplePair()
        val expectedJson = PixelDiff.compare(e.image(), a.image()).use { it.coreJson().decodeToString() }
        val pool = Executors.newFixedThreadPool(8)
        try {
            repeat(50) {
                val comparison = PixelDiff.compare(e.image(), a.image())
                val start = CountDownLatch(1)
                val outcomes = (0 until 8).map {
                    pool.submit<String> {
                        start.await()
                        try {
                            comparison.coreJson().decodeToString()
                        } catch (_: IllegalStateException) {
                            "closed"
                        }
                    }
                }
                start.countDown()
                comparison.close()
                // Every call either saw the open comparison and got the full output, or saw it closed.
                outcomes.forEach { assertTrue(it.get(10, TimeUnit.SECONDS).let { r -> r == expectedJson || r == "closed" }) }
            }
        } finally {
            pool.shutdownNow()
        }
    }

    @Test
    fun unclosedObjectsAreCleaned() {
        // Nothing to assert directly: this must neither crash nor double free when the cleaner runs.
        repeat(500) { Canvas(64, 64).image() }
        repeat(5) {
            System.gc()
            Thread.sleep(20)
        }
        Canvas(4, 4).image().use { assertEquals(4, it.width) }
    }

    @Test
    fun jniLibraryLoadsOnThisHost() {
        // Regression: Zig 0.17 compiling pixeldiff_jni.c with -Werror failed on Ubuntu hosts
        // that have both gcc-13 and gcc-14 (-Wgcc-install-dir-libstdcxx). Loading the library
        // is the proof the JNI shared object linked.
        assertTrue(PixelDiff.version.isNotEmpty())
    }

    @Test
    fun platformNames() {
        assertEquals("macos-aarch64", NativeLoader.platform("Mac OS X", "aarch64"))
        assertEquals("linux-x86_64", NativeLoader.platform("Linux", "amd64"))
        assertEquals("linux-aarch64", NativeLoader.platform("Linux", "arm64"))
        assertEquals("windows-x86_64", NativeLoader.platform("Windows 11", "amd64"))
        assertEquals(null, NativeLoader.platform("FreeBSD", "amd64"))
    }

    /** Loader failures run in a child JVM: a library loads only once per JVM. */
    private fun childJvm(vararg properties: String): Pair<Int, String> {
        val java = File(System.getProperty("java.home"), "bin/java").path
        val command = listOf(java, "-cp", System.getProperty("java.class.path")) + properties + LoaderProbe::class.java.name
        val process = ProcessBuilder(command).redirectErrorStream(true).start()
        val output = process.inputStream.bufferedReader().readText()
        check(process.waitFor(60, TimeUnit.SECONDS))
        return process.exitValue() to output
    }

    @Test
    fun missingLibraryIsAClearError() {
        val (code, output) = childJvm("-Dpixeldiff.library.path=/nonexistent/libpixeldiff_jni.so")
        assertEquals(3, code, output)
        assertTrue("NativeLibraryException" in output && "/nonexistent/libpixeldiff_jni.so" in output, output)
        // The same error again on the next call, not NoClassDefFoundError.
        assertTrue("second: NativeLibraryException" in output, output)
    }

    @Test
    fun foreignLibraryIsRejected() {
        val foreign = listOf("/usr/lib/libz.dylib", "/usr/lib/libz.1.dylib", "/lib/x86_64-linux-gnu/libz.so.1", "/lib/aarch64-linux-gnu/libz.so.1", "/usr/lib/libSystem.B.dylib")
            .firstOrNull { File(it).exists() } ?: return
        val (code, output) = childJvm("-Dpixeldiff.library.path=$foreign")
        assertEquals(3, code, output)
        assertTrue("not a pixel-diff JNI library" in output || "could not load" in output, output)
    }

    @Test
    fun jarLibraryLoads() {
        val (code, output) = childJvm()
        assertEquals(0, code, output)
        assertTrue("version ${PixelDiff.version}" in output, output)
    }
}

/** Entry point of the child JVM used by the loader tests. */
object LoaderProbe {
    @JvmStatic
    fun main(args: Array<String>) {
        try {
            println("version ${PixelDiff.version}")
        } catch (e: PixelDiffException) {
            println("first: ${e::class.simpleName}: ${e.message}")
            try {
                PixelImage.decodePng(ByteArray(1))
            } catch (again: Throwable) {
                println("second: ${again::class.simpleName}: ${again.message}")
            }
            kotlin.system.exitProcess(3)
        }
    }
}
