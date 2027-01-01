# Supported platforms

A platform is listed as **tested** only when the test suite ran on it. **Built** means the
binaries are produced and shipped but no test has run on that platform yet.

| Component | Platform | Status | Evidence |
|-----------|----------|--------|----------|
| Zig core | macOS arm64 | tested | `moon run core:test` on GitHub Actions `macos-latest` |
| Zig core | Linux x86_64 | tested | `moon run core:lib core:test` on GitHub Actions `ubuntu-latest` |
| Swift package, XCTest helpers, CLI | macOS 14+ universal (arm64 + x86_64) | tested on arm64 | `moon run swift:test` |
| Kotlin/JVM (Java 17+) | macOS arm64 | tested | `./gradlew jvmTest` |
| Kotlin/JVM (Java 17+) | Linux arm64, glibc 2.17+ | linked, not re-executed | JNI library built; Colima was stopped, so `scripts/kotlin-linux-test.sh arm64` did not run |
| Kotlin/JVM (Java 17+) | Linux x86_64, glibc 2.17+ | tested | `./gradlew jvmTest` on GitHub Actions `ubuntu-latest` |
| Kotlin/Native `macosArm64` | macOS 11+ arm64 | tested | `./gradlew macosArm64Test` |
| Kotlin/Native `linuxArm64` | Linux arm64, glibc 2.17+ | linked, not re-executed | `./gradlew linkDebugTestLinuxArm64`; the binary was not run |
| Kotlin/Native `linuxX64` | Linux x86_64, glibc 2.17+ | linked, not re-executed | `./gradlew linkDebugTestLinuxX64`; the binary was not run |
| Kotlin/JVM | Windows x86_64 | built, not executed | `zig build jni -Dtarget=x86_64-windows-gnu`; the DLL is in the jar |

## Not supported

- **Intel macOS as a test host.** The Swift XCFramework is still the universal binary (arm64 and
  x86_64) from `main`. Tests run on Apple silicon. The Kotlin library does not ship an Intel macOS
  binary.
- **Windows Kotlin/Native, iOS, Android, musl Linux** (Alpine): no tested binaries. The Zig core
  cross-compiles for `x86_64-windows-gnu` (`pixeldiff.lib`). The JVM jar contains a Windows x86_64
  DLL that has not been loaded on Windows. Other unlisted platforms get a `NativeLibraryException`
  that names the platform; a library built by hand can be passed with
  `-Dpixeldiff.library.path=<file>` (see [kotlin.md](kotlin.md#native-library-loading-jvm)).
- **Kotlin/JS and Wasm**: no targets.

## Minimum versions

| What | Minimum | Why |
|------|---------|-----|
| Swift package | macOS 14 | The XCFramework is a universal binary built for `aarch64-macos.14.0` and `x86_64-macos.14.0` |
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
