---
title: pixel-diff documentation
tags:
  - pixel-diff
  - moc
aliases:
  - Home
---

# pixel-diff documentation

Screenshot comparison for visual regression tests: a Zig core with a C ABI, a Swift package for
macOS (library, XCTest helper, `pixeldiff` CLI) and a Kotlin Multiplatform library (JVM and
Kotlin/Native). This note is the map of the vault.

## Start here

- [[Overview]]: what the project is, what it ships today, its limits.
- [[Usage]]: the Swift package, the `pixeldiff` CLI, the Zig module and the C API.
- [[kotlin|Kotlin Multiplatform]]: the Kotlin API, memory ownership, native loading, building and
  publishing.
- [[platforms|Platforms]]: what runs where and how each platform was tested.
- [[snapshot-testing|Snapshot testing]]: `assertSnapshot`, baselines, artifacts, environment
  variables, limitations.

## How it works

- [[architecture|Architecture]]: components, the C ABI, SwiftPM packaging, Moon projects.
- [[Modules]]: every Zig source file, Swift target, script and CI file, with entry points.
- [[algorithm|Comparison algorithm]]: per-pixel difference, anti-aliasing, clustering, region
  classification, rendering.

## Reference

- [[c-abi|C ABI]]: ownership, status codes, size limits, thread safety and stability of
  `pixeldiff.h`, with a checked example in [examples/c](../examples/c/compare.c).
- [[troubleshooting|Troubleshooting]]: error diagnostics and limitations of every layer.
- [[agent-report|Agent report]]: fields of `agent-report.json` and the run summary.
- [agent-report.schema.json](agent-report.schema.json): JSON Schema of the agent report.
- [core/include/pixeldiff.h](../core/include/pixeldiff.h): the C API contract.

## Working on the repository

- [[Build]]: pinned tools, Moon tasks, tests, formatting, CI.
- [[releasing|Releasing]]: the XCFramework release asset, checksum and tagging.

## Root files

- [README.md](../README.md): short introduction and quick start.
- [AGENTS.md](../AGENTS.md): rules for working in the repository.
- [LICENSE](../LICENSE): Apache License 2.0.
