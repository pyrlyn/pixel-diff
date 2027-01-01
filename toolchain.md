# Toolchain

## Programs

| Program | How to install | Why here | Source |
| --- | --- | --- | --- |
| Zig 0.17.1 | mise (`mise.toml`) | Builds and tests the core; cross-compiles the native libraries for Swift, Kotlin and the C example | https://github.com/ziglang/zig |
| Moon 2.6.10 | mise (`mise.toml`) | Task runner for the core and the Swift package | https://github.com/moonrepo/moon |
| CUE 0.18.1 | mise (`mise.toml`) | Generates GitHub Actions workflows from `ci/cue` | https://github.com/cue-lang/cue |
| mise | system (mise-action pins the binary in CI) | Installs the pinned tools | https://github.com/jdx/mise |
| Xcode (Swift, xcodebuild) | Mac App Store / Apple Developer; GitHub-hosted `macos-latest` in CI | Swift package, XCFramework | https://developer.apple.com/xcode/ |
| JDK 21 (Temurin) | mise, global (`mise use -g java@temurin-21`) | Gradle toolchain for the Kotlin build; the library targets Java 17 | https://github.com/adoptium/temurin-build |
| Gradle 9.9.3 | wrapper (`kotlin/gradlew`, checksum pinned) | Kotlin build | https://github.com/gradle/gradle |
| Kotlin/Native 2.5.0 | downloaded by the Kotlin Gradle plugin | Kotlin/Native compiler and cinterop | https://github.com/JetBrains/kotlin |
| Python 3 | system | Release packaging and sample image scripts | https://github.com/python/cpython |
| Colima + Docker CLI | mise, global | Linux test containers (`scripts/kotlin-linux-test.sh`) | https://github.com/abiosoft/colima |

## Gradle (`kotlin/gradle/libs.versions.toml`)

| Package | Where | Source | Why here |
| --- | --- | --- | --- |
| org.jetbrains.kotlin.multiplatform 2.5.0 | local | https://github.com/JetBrains/kotlin | Kotlin Multiplatform build (JVM, macosArm64, linuxX64, linuxArm64) |
| kotlin-test 2.5.0 | local (tests) | https://github.com/JetBrains/kotlin | Common tests on every target |

## Container images (Linux tests only)

| Image | Where | Source | Why here |
| --- | --- | --- | --- |
| debian:bookworm-slim | Docker Hub | https://hub.docker.com/_/debian | Runs the Kotlin/Native Linux test binary (glibc 2.36) |
| eclipse-temurin:21-jdk | Docker Hub | https://hub.docker.com/_/eclipse-temurin | Runs the JVM tests on Linux |

The Swift package and the Zig core have no third-party packages.
