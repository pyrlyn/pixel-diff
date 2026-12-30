---
title: Releasing
tags:
  - pixel-diff
  - guide
---

# Releasing

The Zig core reaches Swift consumers as `CPixelDiff.xcframework.zip`, a GitHub Release asset.
`Package.swift` pins its URL (by version) and checksum, so every tag is immutable and verified.

```
.binaryTarget(
    name: "CPixelDiff",
    url: "https://github.com/pyrlyn/pixel-diff/releases/download/<coreVersion>/CPixelDiff.xcframework.zip",
    checksum: "<coreChecksum>"
)
```

Development and CI never use the release asset: they set `PIXELDIFF_LOCAL_CORE=1`, which makes
`Package.swift` use `core/zig-out/CPixelDiff.xcframework` built from the checkout.

## Rules

- A release asset is immutable. If anything under `core/` (sources, header, build files) or the
  pinned Zig version changes, publish a new version: bump `coreVersion` in `Package.swift`.
- `core:check-stamp` (part of `moon ci`) fails when `core/` changed but the release checksum was not
  refreshed, and `core:release-verify` fails when the zip rebuilt from the checkout does not match
  `coreChecksum`.
- Changes that only touch `swift/`, docs or CI do not need a new core version.

## Build the asset

```sh
mise install
mise exec -- moon run core:release-zip      # build/release/CPixelDiff.xcframework.zip + checksum
```

The zip is deterministic: sorted entries, fixed timestamps and permissions, no compression.
The same sources and Zig version give the same bytes on any Mac. The printed checksum is
`swift package compute-checksum` (SHA-256 of the zip).

## Cut a release

1. On a branch, bump `coreVersion` if the core changed, then refresh the metadata:

   ```sh
   mise exec -- moon run core:release-update   # writes coreChecksum + release/CPixelDiff.sources.sha256
   mise exec -- moon ci
   ```

2. Open a PR, get CI green, squash-merge into `main`.
3. From the merged `main`, rebuild and verify that the asset matches `Package.swift`:

   ```sh
   git switch main && git pull --ff-only
   mise exec -- moon run core:release-verify
   ```

4. Tag and publish with the asset attached (the tag name equals `coreVersion`, without a `v`):

   ```sh
   git tag 0.2.0 && git push origin 0.2.0
   gh release create 0.2.0 build/release/CPixelDiff.xcframework.zip \
     --repo pyrlyn/pixel-diff --title 0.2.0 --notes "..."
   ```

   The asset must be attached before anyone resolves the tag: SwiftPM downloads it from the URL
   above and checks the checksum.
5. Verify end to end from outside the repository: a scratch package with
   `.package(url: "https://github.com/pyrlyn/pixel-diff", from: "0.2.0")` must resolve, build and
   run a `PixelDiffXCTest` snapshot test.

## Releasing from the Zig side

Zig consumers fetch the repository by Git URL (`zig fetch --save git+https://github.com/pyrlyn/pixel-diff#<tag>`)
and build the core from source, so they need nothing from the release asset.

## CI

GitHub Actions runs format, the release stamp, the generated-workflow check and the Zig tests
on Linux, in parallel with the CI-enabled Moon tasks (including `core:release-verify`) on
`macos-latest`. The pipeline is defined in [`ci/cue/`](../ci/cue/); see [[CI]]. Publishing the
GitHub Release asset is still a manual `gh release create` after the tag, not a workflow job.
