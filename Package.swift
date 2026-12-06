// swift-tools-version: 6.0
// SPDX-License-Identifier: Apache-2.0
//
// pixel-diff: screenshot comparison for macOS tests.
//
// The comparison core is written in Zig (core/) and reaches Swift as a prebuilt universal static
// library packaged as CPixelDiff.xcframework. Consumers download it from the GitHub Release of the
// version they depend on (immutable per tag, verified by `checksum`), so they do not need Zig.
//
// Local development and CI build the core from source instead: set PIXELDIFF_LOCAL_CORE=1 and the
// package uses core/zig-out/CPixelDiff.xcframework (made by `moon run core:build` or
// scripts/build-xcframework.sh). See docs/releasing.md.
import Foundation
import PackageDescription

/// Version of the release that carries the prebuilt core. Bump it whenever core/ changes.
let coreVersion = "0.1.1"
/// `swift package compute-checksum` of CPixelDiff.xcframework.zip; refreshed by
/// `moon run core:release-update` (scripts/package-release.py --update-manifest).
let coreChecksum = "220160a8752f2a53414ad274164ea1444f859d94620f845867f3751943d124db"

let useLocalCore = ProcessInfo.processInfo.environment["PIXELDIFF_LOCAL_CORE"] == "1"

let coreTarget: Target = useLocalCore
    ? .binaryTarget(name: "CPixelDiff", path: "core/zig-out/CPixelDiff.xcframework")
    : .binaryTarget(
        name: "CPixelDiff",
        url: "https://github.com/pyrlyn/pixel-diff/releases/download/\(coreVersion)/CPixelDiff.xcframework.zip",
        checksum: coreChecksum
    )

let package = Package(
    name: "PixelDiff",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PixelDiff", targets: ["PixelDiff"]),
        .library(name: "PixelDiffXCTest", targets: ["PixelDiffXCTest"]),
        .executable(name: "pixeldiff", targets: ["PixelDiffCLI"]),
    ],
    targets: [
        coreTarget,
        .target(
            name: "PixelDiff",
            dependencies: ["CPixelDiff"],
            path: "swift/Sources/PixelDiff"
        ),
        .target(
            name: "PixelDiffXCTest",
            dependencies: ["PixelDiff"],
            path: "swift/Sources/PixelDiffXCTest"
        ),
        .executableTarget(
            name: "PixelDiffCLI",
            dependencies: ["PixelDiff"],
            path: "swift/Sources/PixelDiffCLI"
        ),
        .testTarget(
            name: "PixelDiffTests",
            dependencies: ["PixelDiff", "PixelDiffXCTest"],
            path: "swift/Tests/PixelDiffTests",
            exclude: ["__Snapshots__", "Golden"]
        ),
    ]
)
