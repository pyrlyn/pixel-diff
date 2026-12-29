---
title: Status
release_status: stable
release_tag: 0.1.1
tags:
  - status
---

# Status

Latest stable release: [pixel-diff 0.1.1](https://github.com/pyrlyn/pixel-diff/releases/tag/0.1.1) (December 6, 2026).

## Installation

### Swift package or Xcode project (macOS 14+)

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/pyrlyn/pixel-diff", from: "0.1.1"),
],
targets: [
    .testTarget(
        name: "AppTests",
        dependencies: [.product(name: "PixelDiffXCTest", package: "pixel-diff")]
    ),
]
```

In an Xcode project: File > Add Package Dependencies, enter the URL, add `PixelDiffXCTest` to the
test target. Consumers do not need Zig: the core ships as the prebuilt
`CPixelDiff.xcframework.zip` asset of the GitHub Release and is verified by the checksum in
`Package.swift`. See [snapshot testing](snapshot-testing.md).

### Zig

```sh
zig fetch --save git+https://github.com/pyrlyn/pixel-diff#0.1.1
```

```zig
const pixeldiff = b.dependency("pixel_diff", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("pixeldiff", pixeldiff.module("pixeldiff"));
// or link the C ABI static library: exe.root_module.linkLibrary(pixeldiff.artifact("pixeldiff"));
```

The root `build.zig` forwards to `core/`, so the repository root is a valid Zig package.

### Kotlin

The Kotlin library is not part of the 0.1.1 release. It is on `main` only and is not published to
Maven Central; see [docs/kotlin.md](https://github.com/pyrlyn/pixel-diff/blob/main/docs/kotlin.md).
