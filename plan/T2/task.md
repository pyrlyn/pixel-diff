---
status: in progress
priority: P0
complexity: 5
readiness: 90%
agent: Cursor / grok-4.7
---

# T2. Integrate Kotlin Multiplatform with the updated Zig core

One PixelDiff engine for Vylnar visual tests on macOS, Windows and Linux. Swift stays a thin
binding. Kotlin/Native uses cinterop and the JVM uses JNI. Every comparison runs in the Zig core.

Done means: SSIM, pixel thresholds, ignore masks, heatmaps, geometry checks and reports live in
the Zig core; the C ABI and previous options still work; Swift, Kotlin/JVM and Kotlin/Native
return the same metrics on one shared synthetic fixture set; versions, checksums and native
artifacts come from this core; a pull request documents the results. No release, no paid CI,
no CircleCI run, no Vylnar baseline edits, no merge before review.

## Execution plan

1. Branch `t2-kmp-zig-core` from `origin/main`. Merge #8 (`t1-kotlin-multiplatform`), then #9
   (`pixel-visual-metrics`), then #10 (`pixel-rerun-report`). Do not rewrite those branches.
2. Resolve overlaps in the core, C header, Swift wrapper and release metadata. Keep #8's audit
   fixes and #9/#10's SSIM, heatmap, geometry and rerun text. Keep the universal Swift
   XCFramework (arm64 and x86_64) from `main` and #9.
3. Set one library version, `0.2.0`, in the Zig package, the report, Swift and Kotlin. Rebuild
   the XCFramework and JNI libraries from this tree and refresh checksums. Do not reuse a zip
   or stamp built from 0.1.1 or 0.1.2.
4. Extend the Kotlin public API (`minimumSSIM`, structural similarity, heatmap, rectangle fit)
   by calling the additive C functions. Leave `pd_compare` and default options unchanged.
5. Add `fixtures/synthetic/` and assert the same metrics from C, Swift, Kotlin/JVM and
   Kotlin/Native: identical images, a shifted element, a size mismatch, SSIM thresholds, masks,
   transparency, bad input, the old API and a stable report.
6. Run the local core, Swift and Kotlin suites, plus the C example. Record versions, each suite
   and the remaining limits in `docs/integration.md` and the pull request.
