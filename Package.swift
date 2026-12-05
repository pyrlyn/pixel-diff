// swift-tools-version: 6.0
// pixel-diff: screenshot comparison for macOS tests.
//
// The comparison core is written in Zig (core/) and shipped here as a prebuilt
// static library inside Artifacts/CPixelDiff.xcframework, so consumers that add
// this package by Git URL do not need a Zig toolchain. Rebuild it with
// scripts/build-xcframework.sh (or `moon run core:build`).
import PackageDescription

let package = Package(
    name: "PixelDiff",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PixelDiff", targets: ["PixelDiff"]),
        .library(name: "PixelDiffXCTest", targets: ["PixelDiffXCTest"]),
        .executable(name: "pixeldiff", targets: ["PixelDiffCLI"]),
    ],
    targets: [
        .binaryTarget(name: "CPixelDiff", path: "Artifacts/CPixelDiff.xcframework"),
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
