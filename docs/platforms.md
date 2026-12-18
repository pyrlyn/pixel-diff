---
title: Supported platforms
tags:
  - pixel-diff
  - reference
---

# Supported platforms

A platform is listed as **tested** only when the test suite ran on it. **Built** means the
binaries are produced and shipped but no test has run on that platform yet.

| Component | Platform | Status | Evidence |
|-----------|----------|--------|----------|
| Zig core | macOS arm64 | tested | `moon run core:test` |
| Swift package, XCTest helpers, CLI | macOS 14+ arm64 | tested | `moon run swift:test` |
| Kotlin/JVM (Java 17+) | macOS arm64 | tested | `./gradlew jvmTest` |
| Kotlin/JVM (Java 17+) | Linux arm64, glibc 2.17+ | tested | `scripts/kotlin-linux-test.sh arm64` (Temurin 21, Ubuntu glibc 2.43) |
| Kotlin/JVM (Java 17+) | Linux x86_64, glibc 2.17+ | tested | `scripts/kotlin-linux-test.sh amd64` (Temurin 21, Ubuntu glibc 2.43, Rosetta) |
| Kotlin/Native `macosArm64` | macOS 11+ arm64 | tested | `./gradlew macosArm64Test`, also under `leaks` |
| Kotlin/Native `linuxArm64` | Linux arm64, glibc 2.17+ | tested | `scripts/kotlin-linux-test.sh arm64` (Debian 12, glibc 2.36) |
| Kotlin/Native `linuxX64` | Linux x86_64, glibc 2.17+ | tested | `scripts/kotlin-linux-test.sh amd64` (Debian 12, glibc 2.36, Rosetta) |

## Not supported

- **Intel macOS** (`x86_64-apple-darwin`): neither the XCFramework nor the Kotlin library ships
  x86_64 macOS binaries.
- **Windows**, **iOS**, **Android**, **musl Linux** (Alpine): no binaries. The core is portable Zig
  and builds for these targets, but nothing packages or tests it. On the JVM, these platforms get
  a `NativeLibraryException` that names the platform; a library built by hand can be passed with
  `-Dpixeldiff.library.path=<file>` (see [[kotlin#Native library loading (JVM)]]).
- **Kotlin/JS and Wasm**: no targets.

## Minimum versions

| What | Minimum | Why |
|------|---------|-----|
| Swift package | macOS 14 | The XCFramework is built for `aarch64-macos.14.0` |
| Kotlin/Native on macOS | macOS 11 | Kotlin/Native's own minimum; the archive is built for `aarch64-macos.11.0` |
| Linux | glibc 2.17 | The archives and JNI libraries are built for `*-linux-gnu.2.17`, the baseline Kotlin/Native's sysroot uses |
| JVM | Java 17 | Bytecode target; the build itself uses JDK 21 |

## Checking Linux from macOS

```sh
scripts/kotlin-linux-test.sh arm64   # Kotlin/Native test binary in Debian, JVM tests in Temurin
DOCKER_HOST=unix://$HOME/.colima/amd64/docker.sock scripts/kotlin-linux-test.sh amd64
```

The script cross-compiles everything on the host with Zig and Kotlin/Native, then runs the test
binaries in containers; neither Zig nor Kotlin/Native runs inside the container. Docker runs on
Colima. The default Colima VM on Apple silicon is arm64 without x86_64 emulation; the amd64 run
uses a second profile whose containers run x86_64 binaries through Rosetta:

```sh
colima start --profile amd64 --vm-type vz --vz-rosetta --cpu 4 --memory 8
```

Rosetta translates the x86_64 code, so these runs check the x86_64 binaries and their glibc
linkage, not behavior on x86_64 hardware.
