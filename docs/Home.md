---
title: pixel-diff documentation
tags:
  - pixel-diff
  - moc
aliases:
  - Home
---

# pixel-diff documentation

Screenshot comparison for visual regression tests: a Zig core with a C ABI and a Swift package
for macOS (library, XCTest helper, `pixeldiff` CLI). This note is the map of the vault.

## Start here

- [[Overview]]: what the project is, what it ships today, its limits.
- [[Usage]]: the Swift package, the `pixeldiff` CLI, the Zig module and the C API.
- [[snapshot-testing|Snapshot testing]]: `assertSnapshot`, baselines, artifacts, environment
  variables, limitations.

## How it works

- [[architecture|Architecture]]: components, the C ABI, SwiftPM packaging, Moon projects.
- [[Modules]]: every Zig source file, Swift target, script and CI file, with entry points.
- [[algorithm|Comparison algorithm]]: per-pixel difference, anti-aliasing, clustering, region
  classification, rendering.

## Reference

- [[agent-report|Agent report]]: fields of `agent-report.json` and the run summary.
- [agent-report.schema.json](agent-report.schema.json): JSON Schema of the agent report.
- [core/include/pixeldiff.h](../core/include/pixeldiff.h): the C API contract.

## Working on the repository

- [[Build]]: pinned tools, Moon tasks, tests, formatting.
- [[CI]]: GitHub Actions, how to enable and disable it, how to test the CUE, limitations.
- [[releasing|Releasing]]: the XCFramework release asset, checksum and tagging.

## Root files

- [README.md](../README.md): short introduction and quick start.
- [AGENTS.md](../AGENTS.md): rules for working in the repository.
- [LICENSE](../LICENSE): Apache License 2.0.
