// SPDX-License-Identifier: Apache-2.0
import org.gradle.internal.os.OperatingSystem
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.plugin.mpp.KotlinNativeTarget
import org.jetbrains.kotlin.gradle.targets.native.tasks.KotlinNativeTest

plugins {
    alias(libs.plugins.kotlin.multiplatform)
    `maven-publish`
}

group = "dev.pyrlyn.pixeldiff"
version = providers.gradleProperty("pixeldiff.version").get()

val repoRoot: File = rootDir.parentFile
val zigProject: File = rootDir.resolve("native")
val zig: Provider<String> = providers.environmentVariable("ZIG").orElse("zig")

// Set when the Zig outputs already exist in build/zig (for example a Linux container that runs
// the JVM tests against libraries cross-compiled on the host, where Zig is not installed).
val skipZig: Provider<Boolean> = providers.gradleProperty("pixeldiff.skipZig").map(String::toBoolean).orElse(false)

// Only targets whose tests ran on that platform are listed; see docs/platforms.md.
// Kotlin/Native target name -> Zig target triple. macOS 11 is Kotlin/Native's own minimum; glibc
// 2.17 keeps the archive linkable with the Kotlin/Native Linux sysroot.
val nativeTriples = mapOf(
    "macosArm64" to "aarch64-macos.11.0",
    "linuxX64" to "x86_64-linux-gnu.2.17",
    "linuxArm64" to "aarch64-linux-gnu.2.17",
)

// JVM platform directory (os-arch, as NativeLoader.kt computes it) -> Zig target triple.
// Windows is LLP64, so its jni_md.h is the one in native/include/win32, not the host JDK's.
val jvmTriples = mapOf(
    "macos-aarch64" to "aarch64-macos.11.0",
    "linux-x86_64" to "x86_64-linux-gnu.2.17",
    "linux-aarch64" to "aarch64-linux-gnu.2.17",
    "windows-x86_64" to "x86_64-windows-gnu",
)

val zigSources = files(
    repoRoot.resolve("core/src"),
    repoRoot.resolve("core/include"),
    repoRoot.resolve("core/build.zig"),
    repoRoot.resolve("core/build.zig.zon"),
    zigProject.resolve("build.zig"),
    zigProject.resolve("build.zig.zon"),
    zigProject.resolve("pixeldiff_jni.c"),
    zigProject.resolve("include/win32/jni_md.h"),
)
val zigCache = layout.buildDirectory.dir("zig-cache")

// jni.h comes from the toolchain JDK; jni_md.h from its host-OS directory (see native/build.zig
// for why one host's headers serve every LP64 target).
val jdkInclude: Provider<File> = javaToolchains
    .launcherFor { languageVersion.set(JavaLanguageVersion.of(21)) }
    .map { it.metadata.installationPath.asFile.resolve("include") }
val jniMdDir = when {
    OperatingSystem.current().isMacOsX -> "darwin"
    OperatingSystem.current().isLinux -> "linux"
    else -> "win32"
}

fun registerZig(
    name: String,
    step: String,
    triple: String,
    prefix: Provider<Directory>,
    jni: Boolean,
    jniMd: Provider<File>? = null,
) =
    tasks.register<Exec>(name) {
        group = "zig"
        description = "zig build $step for $triple"
        inputs.files(zigSources).withPathSensitivity(PathSensitivity.RELATIVE)
        inputs.property("triple", triple)
        outputs.dir(prefix)
        // Locals only: the configuration cache cannot serialize references to the build script.
        val skip = skipZig
        val cache = zigCache
        val include = jdkInclude
        // A plain path: a Provider created in this script cannot be stored in the configuration cache.
        val mdPath = jniMd?.get()?.absolutePath
        val hostMd = jniMdDir
        onlyIf("pixeldiff.skipZig is not set") { !skip.get() }
        workingDir(zigProject)
        executable(zig.get())
        argumentProviders.add(
            CommandLineArgumentProvider {
                val args = mutableListOf(
                    "build", step, "-Dtarget=$triple", "-Doptimize=ReleaseFast",
                    "--prefix", prefix.get().asFile.path, "--cache-dir", cache.get().asFile.path,
                )
                if (jni) {
                    val dir = include.get()
                    val headers = mdPath ?: dir.resolve(hostMd).path
                    args += "-Djni-include=${dir.path}"
                    args += "-Djni-md-include=$headers"
                }
                args
            },
        )
    }

kotlin {
    explicitApi()
    jvmToolchain(21)

    jvm {
        compilerOptions {
            // The library itself runs on Java 17+; only the build uses JDK 21.
            jvmTarget.set(JvmTarget.JVM_17)
            freeCompilerArgs.add("-Xjdk-release=17")
        }
    }
    macosArm64()
    linuxX64()
    linuxArm64()

    targets.withType<KotlinNativeTarget>().configureEach {
        val triple = nativeTriples.getValue(name)
        val prefix = layout.buildDirectory.dir("zig/static/$name")
        val zigTask = registerZig("zigStatic${name.replaceFirstChar(Char::uppercase)}", "static", triple, prefix, jni = false)
        compilations.getByName("main").cinterops.create("pixeldiff") {
            definitionFile.set(project.file("src/nativeInterop/cinterop/pixeldiff.def"))
            includeDirs(repoRoot.resolve("core/include"))
            extraOpts("-libraryPath", prefix.get().asFile.resolve("lib").path)
            tasks.named(interopProcessingTaskName).configure { dependsOn(zigTask) }
        }
    }

    compilerOptions {
        allWarningsAsErrors.set(true)
        optIn.add("kotlin.concurrent.atomics.ExperimentalAtomicApi")
        freeCompilerArgs.add("-Xexpect-actual-classes")
    }

    sourceSets {
        commonTest.dependencies {
            implementation(kotlin("test"))
        }
    }
}

// JNI libraries for every JVM platform, packed into the jar under
// dev/pyrlyn/pixeldiff/native/<os>-<arch>/ where NativeLoader looks for them.
val windowsJniMd = providers.provider { zigProject.resolve("include/win32") }
val hostJniMd: Provider<File> = jdkInclude.map { it.resolve(jniMdDir) }
val zigJniTasks = jvmTriples.map { (platform, triple) ->
    val taskName = "zigJni" + platform.split('-').joinToString("") { it.replaceFirstChar(Char::uppercase) }
    val md = if (platform.startsWith("windows")) windowsJniMd else hostJniMd
    Triple(platform, layout.buildDirectory.dir("zig/jni/$platform"), registerZig(taskName, "jni", triple, layout.buildDirectory.dir("zig/jni/$platform"), jni = true, jniMd = md))
}
val jniResources = tasks.register<Sync>("jniResources") {
    into(layout.buildDirectory.dir("generated/jniResources"))
    zigJniTasks.forEach { (platform, prefix, zigTask) ->
        dependsOn(zigTask)
        // Unix shared libraries are installed under lib/; the Windows DLL is installed under bin/.
        from(prefix.map { it.dir("lib") }) {
            include("*.so", "*.dylib")
            into("dev/pyrlyn/pixeldiff/native/$platform")
        }
        from(prefix.map { it.dir("bin") }) {
            include("*.dll")
            into("dev/pyrlyn/pixeldiff/native/$platform")
        }
    }
}
kotlin.sourceSets.named("jvmMain") {
    resources.srcDir(jniResources)
}

// Every test target reads the same fixtures from the repository (fixtures/).
val fixtures = repoRoot.resolve("fixtures").path
tasks.withType<Test>().configureEach {
    environment("PIXELDIFF_FIXTURES", fixtures)
    useJUnitPlatform()
    testLogging {
        events("failed")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}
tasks.withType<KotlinNativeTest>().configureEach {
    environment("PIXELDIFF_FIXTURES", fixtures)
}

publishing {
    publications.withType<MavenPublication>().configureEach {
        pom {
            name.set("pixel-diff")
            description.set("Screenshot comparison for visual regression tests (Kotlin Multiplatform bindings of the pixel-diff Zig core)")
            url.set("https://github.com/pyrlyn/pixel-diff")
            licenses {
                license {
                    name.set("Apache-2.0")
                    url.set("https://www.apache.org/licenses/LICENSE-2.0")
                }
            }
            scm {
                url.set("https://github.com/pyrlyn/pixel-diff")
            }
        }
    }
    repositories {
        // Local repository for checking the published layout: ./gradlew publishAllPublicationsToBuildRepository
        maven {
            name = "build"
            url = uri(rootProject.layout.buildDirectory.dir("repo"))
        }
        maven {
            name = "githubPackages"
            url = uri("https://maven.pkg.github.com/pyrlyn/pixel-diff")
            credentials {
                username = providers.environmentVariable("GITHUB_ACTOR").orNull
                password = providers.environmentVariable("GITHUB_TOKEN").orNull
            }
        }
    }
}
