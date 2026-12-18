// SPDX-License-Identifier: Apache-2.0
// Kotlin Multiplatform wrapper for the pixel-diff Zig core. Standalone build: run Gradle from
// kotlin/ (./gradlew). The Zig sources it compiles live in ../core and ./native.
pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        mavenCentral()
    }
}

rootProject.name = "pixel-diff-kotlin"

include(":pixeldiff")
