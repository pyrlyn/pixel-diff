// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff.internal

import dev.pyrlyn.pixeldiff.NativeLibraryException
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.util.Locale

/**
 * Loads `libpixeldiff_jni` once per class loader.
 *
 * Order: the file named by the system property [LIBRARY_PATH_PROPERTY], if set; otherwise the
 * library for the running OS and architecture, extracted from the jar into a private temporary
 * directory. Every failure becomes a [NativeLibraryException] that names the platform, the
 * supported platforms and what was tried; it is thrown again on every later call.
 */
internal object NativeLoader {
    const val LIBRARY_PATH_PROPERTY: String = "pixeldiff.library.path"

    /** Platforms whose libraries are packed into the jar (see build.gradle.kts, jvmTriples). */
    val SUPPORTED: List<String> = listOf("macos-aarch64", "linux-x86_64", "linux-aarch64", "windows-x86_64")

    private val outcome: Result<Unit> by lazy { runCatching { load() } }

    fun ensureLoaded() {
        outcome.getOrThrow()
    }

    /** `os-arch` as used for resource directories, or `null` for an OS this library never ships. */
    fun platform(osName: String, osArch: String): String? {
        val os = osName.lowercase(Locale.ROOT)
        val name = when {
            os.startsWith("mac") || os.startsWith("darwin") -> "macos"
            os.startsWith("linux") -> "linux"
            os.startsWith("windows") -> "windows"
            else -> return null
        }
        val arch = when (osArch.lowercase(Locale.ROOT)) {
            "aarch64", "arm64" -> "aarch64"
            "x86_64", "amd64" -> "x86_64"
            else -> osArch.lowercase(Locale.ROOT)
        }
        return "$name-$arch"
    }

    private fun load() {
        val explicit = System.getProperty(LIBRARY_PATH_PROPERTY)
        if (!explicit.isNullOrBlank()) {
            loadFile(Path.of(explicit), "the file set by -D$LIBRARY_PATH_PROPERTY")
        } else {
            loadFromJar()
        }
        verifyAbi()
    }

    private fun loadFromJar() {
        val osName = System.getProperty("os.name").orEmpty()
        val osArch = System.getProperty("os.arch").orEmpty()
        val platform = platform(osName, osArch)
        val fileName = System.mapLibraryName("pixeldiff_jni")
        val resource = "/dev/pyrlyn/pixeldiff/native/$platform/$fileName"
        val stream = platform?.let { NativeLoader::class.java.getResourceAsStream(resource) }
            ?: throw NativeLibraryException(
                "pixel-diff has no native library for $osName/$osArch (platform ${platform ?: "unknown"}). " +
                    "Supported JVM platforms: ${SUPPORTED.joinToString()}. " +
                    "Build one with kotlin/native/build.zig and pass -D$LIBRARY_PATH_PROPERTY=<file>.",
            )
        val file = try {
            // A fresh directory per load: createTempDirectory makes it private to this user on
            // POSIX, so no other user can swap the library between write and load.
            val dir = Files.createTempDirectory("pixeldiff-")
            dir.resolve(fileName).also { target ->
                stream.use { Files.copy(it, target, StandardCopyOption.REPLACE_EXISTING) }
                target.toFile().deleteOnExit()
                dir.toFile().deleteOnExit()
            }
        } catch (e: IOException) {
            throw NativeLibraryException("pixel-diff could not extract $resource: ${e.message}", e)
        }
        loadFile(file, "$resource from the jar")
    }

    private fun loadFile(file: Path, what: String) {
        try {
            System.load(file.toAbsolutePath().toString())
        } catch (e: UnsatisfiedLinkError) {
            throw NativeLibraryException(
                "pixel-diff could not load $what ($file) on ${System.getProperty("os.name")}/${System.getProperty("os.arch")}: " +
                    "${e.message}. The Linux libraries need glibc 2.17 or newer (musl is not supported).",
                e,
            )
        } catch (e: SecurityException) {
            throw NativeLibraryException("pixel-diff may not load $what: ${e.message}", e)
        }
    }

    private fun verifyAbi() {
        val abi = try {
            Jni.abiVersion()
        } catch (e: UnsatisfiedLinkError) {
            throw NativeLibraryException("the loaded pixel-diff library is not a pixel-diff JNI library: ${e.message}", e)
        }
        if (abi != Jni.ABI_VERSION) {
            throw NativeLibraryException("the loaded pixel-diff JNI library has ABI $abi, this wrapper needs ${Jni.ABI_VERSION}")
        }
    }
}
