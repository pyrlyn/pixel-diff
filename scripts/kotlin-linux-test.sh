#!/bin/sh
# Runs the Kotlin tests for Linux in Docker: the Kotlin/Native test binary in Debian and the JVM
# tests in Eclipse Temurin, against libraries cross-compiled on this host with Zig.
# Usage: scripts/kotlin-linux-test.sh [arm64|amd64]   (default: arm64)
# On macOS use Colima. amd64 needs x86_64 emulation, for example a Colima profile started with
# --vm-type vz --vz-rosetta (see docs/platforms.md); point DOCKER_HOST at it.
set -eu
arch=${1:-arm64}
case "$arch" in
    arm64) target=LinuxArm64 ;;
    amd64) target=LinuxX64 ;;
    *) echo "usage: $0 [arm64|amd64]" >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root/kotlin"
./gradlew -q "linkDebugTest$target" jniResources

# Docker on Colima only shares the home directory, so the sources go in through a volume.
volume="pixeldiff-linux-$arch"
docker volume create "$volume" >/dev/null
cd "$root"
COPYFILE_DISABLE=1 tar --no-xattrs -cf - core fixtures README.md docs kotlin/build.gradle.kts kotlin/settings.gradle.kts \
    kotlin/gradle.properties kotlin/gradle kotlin/gradlew kotlin/native kotlin/pixeldiff/src \
    kotlin/pixeldiff/build.gradle.kts kotlin/pixeldiff/build/zig/jni "kotlin/pixeldiff/build/bin/linux${target#Linux}/debugTest" 2>/dev/null |
    docker run --rm -i --platform "linux/$arch" -v "$volume:/src" debian:bookworm-slim \
        sh -c 'rm -rf /src/* && tar -xf - -C /src 2>/dev/null'

echo "== Kotlin/Native $target"
docker run --rm --platform "linux/$arch" -v "$volume:/src" -e PIXELDIFF_FIXTURES=/src/fixtures debian:bookworm-slim \
    sh -c 'ldd --version | head -1; uname -m; /src/kotlin/pixeldiff/build/bin/*/debugTest/test.kexe'

echo "== JVM linux-$arch"
docker run --rm --platform "linux/$arch" -v "$volume:/src" -v "pixeldiff-gradle-$arch:/gradle" -e GRADLE_USER_HOME=/gradle \
    -w /src/kotlin eclipse-temurin:21-jdk \
    sh -c 'ldd --version | head -1; java -version 2>&1 | head -1; ./gradlew --no-daemon -q -Ppixeldiff.skipZig=true -Dorg.gradle.configuration-cache=false :pixeldiff:jvmTest && grep -ho "<testsuite name=\"[^\"]*\" tests=\"[0-9]*\" skipped=\"[0-9]*\" failures=\"[0-9]*\" errors=\"[0-9]*\"" pixeldiff/build/test-results/jvmTest/*.xml'
