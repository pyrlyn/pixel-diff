---
title: Overview
tags:
  - pixel-diff
  - overview
---

# Overview

pixel-diff compares two screenshots and explains the difference. It is meant for visual
regression tests: a test renders a view, the image is compared with a baseline PNG stored in the
repository, and a mismatch produces a diff image and a structured report.

## What it consists of

- A **Zig core** in [core/](../core): PNG decoder and encoder, per-pixel comparison, clustering of
  changed pixels into regions, classification of each region, diff rendering (PNG and HTML) and a
  JSON result. It uses only the Zig standard library and is exported both as a Zig module and as
  a C ABI static library ([core/include/pixeldiff.h](../core/include/pixeldiff.h)).
- A **Swift package** for macOS 14 and later ([Package.swift](../Package.swift)) with three
  products: the `PixelDiff` library, the `PixelDiffXCTest` library (`assertSnapshot`) and the
  `pixeldiff` command-line tool. It uses only Apple frameworks and links the core as the
  prebuilt `CPixelDiff` XCFramework.
- A **Kotlin Multiplatform library** in [kotlin/](../kotlin) with one API for the JVM (through a
  thin JNI shim) and Kotlin/Native (through cinterop) on the same core: see [[kotlin]].

All three produce byte-identical results for the same input; the shared [fixtures/](../fixtures)
check that.

See [[architecture]] for how the parts fit together and [[Modules]] for a per-file map.

## What a failing comparison produces

| Output | Content |
|--------|---------|
| `diff.png` | Expected, Actual and Diff panels with a numbered contour around every changed region |
| `diff.html` | Optional self-contained viewer: side by side, slider, onion skin and diff modes |
| `crops/` | Close-ups of the first 16 regions |
| `result.json` | The raw result of the core |
| `agent-report.json`, `agent-report.md` | A deterministic report with coordinates, the kind of every change, colors and rerun and update-baseline commands |

Every region is classified as one of `colorChange`, `contentAdded`, `contentRemoved`, `shift`,
`resize`, `shapeChange`, `antialiasOnly` or `sizeMismatch`. The rules are in
[[algorithm#6. Region classification]]; the report format is in [[agent-report]].

## Who it is for

- Swift developers who test `NSView`, SwiftUI views, `NSImage` or `CGImage` output with XCTest:
  see [[snapshot-testing]].
- Scripts and CI jobs that compare two PNG files: see [[Usage#Command-line tool]].
- Kotlin and Java code on the JVM, macOS arm64 or Linux: see [[kotlin]].
- Zig and C code that needs the comparison core directly: see [[Usage#Zig module]],
  [[Usage#C API]] and [[c-abi]].
- Coding agents and other tools that act on a failed comparison without looking at images: see
  [[agent-report]].

## Current state

The version is 0.1.2 in the Zig manifests, the core (`pd_version`), `coreVersion` in
`Package.swift` and `pixeldiff.version` in `kotlin/gradle.properties`. Everything described in this
vault is implemented and covered by the Zig, Swift, Kotlin and C test suites (see [[Build#Tests]]
and [[platforms]]).

> [!note] Platform support
> The Swift package targets macOS 14+ on Apple silicon; Intel Macs are not supported. The Kotlin
> library ships for the JVM (macOS arm64, Linux arm64 and x86_64) and Kotlin/Native (`macosArm64`,
> `linuxArm64`, `linuxX64`); the table is in [[platforms]]. Other limits (8-bit sRGB only,
> OS-dependent rendering, heuristic classification) are listed in [[troubleshooting#Limitations]]
> and [[snapshot-testing#Limitations]].

The repository has no third-party runtime dependencies and does not depend on other pyrlyn
repositories.
