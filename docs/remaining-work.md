---
title: Remaining work
tags:
  - pixel-diff
  - overview
---

# Remaining work

State as of 2026-12-31. The Zig core, the C ABI, the Swift package and the `pixeldiff` CLI are
released as 0.1.1. `main` holds 0.2.0, which adds the Kotlin Multiplatform library, but 0.2.0 is
not released: `Package.swift` points at a release asset that does not exist yet. See [[Status]]
for what can be installed today.

Priorities: P1 blocks the next release or a green `main`, P2 is planned scope, P3 is polish.

## P1

- [ ] **Get CI on `main` green.** The CircleCI `lint` job fails on `main`. The move to GitHub
      Actions in [#26](https://github.com/pyrlyn/pixel-diff/pull/26) replaces it, and its checks pass. Done when the checks
      on `main` pass and the required checks name the new jobs.
- [ ] **Publish 0.2.0.** Follow [[releasing|Releasing]]: verify the asset, tag, attach the
      XCFramework and test it from a scratch package. Done when `from: "0.2.0"` resolves without
      `PIXELDIFF_LOCAL_CORE=1` and the README and [[Status]] name one version. Source:
      [README](../README.md), [[integration]].

## P2

- [ ] **Refuse invalid PNG files.** The decoder skips unknown critical chunks and does not check
      the order of `PLTE`, `tRNS` and `IDAT`. Done when such files give a decode error, with a test
      for each case. A change in `core/` changes the release asset, so decide before 0.2.0 is
      tagged. Source: [[2026-12-27-review-notes|review notes (Dec 27)]].
- [ ] **Run the platforms that are only built.** Kotlin/Native on Linux, Kotlin/JVM on Linux arm64
      and the Windows JVM library are linked or built, but their tests were not run on the current
      core. Done when each row of [[platforms]] has a test run or says why it has none.
- [ ] **Decide where the Kotlin library is published.** It is on `main` only. The publish tasks for
      GitHub Packages exist; Maven Central is an idea that is not approved. Done when
      [[kotlin]] names one place that users can install from. Source: [[kotlin]],
      [ideas.md](../ideas.md).

## P3

- [ ] **Bring the vault up to date.** Several notes are not linked from [[Home]] or lack
      frontmatter, [[Build]] lists older tool versions than [mise.toml](../mise.toml), and the plan
      cards [T1](../plan/T1/task.md) and [T2](../plan/T2/task.md) do not say that they are done.

## In progress

- [#26](https://github.com/pyrlyn/pixel-diff/pull/26): move CI from CircleCI to GitHub Actions. Ready for review.
- [#13](https://github.com/pyrlyn/pixel-diff/issues/13): dependency updates.
