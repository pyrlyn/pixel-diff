---
title: Comparison algorithm
tags:
  - pixel-diff
  - reference
---

# Comparison algorithm

All of this lives in the Zig core (`core/src/compare.zig`, `color.zig`) and is deterministic: the
same inputs and options always give byte-identical results, reports and images.

## 1. Per-pixel difference

Both images are RGBA8 in sRGB. Each pixel pair is compared with the perceptual YIQ metric used
by [pixelmatch](https://github.com/mapbox/pixelmatch):

- pixels with alpha below 255 are first blended over a deterministic light pattern, so a
  difference hidden by transparency still registers;
- the squared YIQ distance uses weights Y 0.5053, I 0.299, Q 0.1957;
- a pixel differs when the distance exceeds `35215 * threshold^2` (35215 is the largest possible
  distance). `threshold` defaults to `0.1`; `0` flags any change, `1` almost nothing.

## 2. Anti-aliasing

A differing pixel is classified as anti-aliased (pixelmatch's `antialiased` test) when it sits
on an edge in one image: it has at most two identical neighbours (`sibling_limit`) and its
darkest and brightest neighbours both have many identical siblings in both images. With
`ignoreAntialiasing` (default `true`) such pixels are reported separately (`antialiasedPixels`)
and do not count toward failure. `--include-aa` / `ignoreAntialiasing: false` counts them.

## 3. Ignore regions and size mismatch

Pixels inside `ignoreRegions` are never compared. When the sizes differ, the overlap is
compared normally and everything outside it is `missing`: it always fails the comparison and
becomes one `sizeMismatch` region.

Both images, and the canvas (the larger width by the larger height), are limited to
`16384 * 16384` pixels; larger inputs are rejected before any allocation.

## 4. Pass or fail

`counted = diff pixels + missing pixels (+ anti-aliased pixels when they are included)`.

- With neither `maxDiffPixels` nor `maxDiffRatio` set, any counted pixel fails.
- Otherwise the comparison fails when `counted > maxDiffPixels` or
  `counted / (width * height) > maxDiffRatio` (whichever limits are set).
- A size mismatch always fails.
- `minimumSSIM`, when set, is an extra gate. It does not replace the pixel or size checks. The
  score is block SSIM on equal-size images: white-composited sRGB luma, non-overlapping 8×8
  blocks (a partial block at the edge is included), population moments, weighted by the number
  of unmasked pixels. Ignore masks are excluded. The score is in [-1, 1]; a missing score
  (different sizes, or every pixel masked) fails the gate. The heatmap is a raw perceptual-delta
  image and never decides pass or fail.

`reason` is `none`, `pixelsDiffer`, `sizeMismatch` or `structuralSimilarity`.

## 5. Clustering

Differing (and, for classification, anti-aliased) pixels are grouped by 8-connected flood fill.
Bounding boxes at most `mergeDistance` (default 8 px) apart on both axes are merged with a
sort-and-sweep pass on x, repeated until stable, so one changed control gives one region even if it
is made of several blobs. A merge only marks the absorbed cluster dead and each pass compacts the
list once, so dense noise with thousands of clusters stays fast. With `ignoreAntialiasing`, a
cluster of only anti-aliased pixels is never merged with one that has real differences.

After classification, regions are sorted largest first (pixel count; ties top to bottom, then left
to right) and numbered from 1 in that order. At most `maxRegions` (default 64) are reported;
`omittedRegions` says how many were dropped. All regions are classified before the cut.

## 6. Region classification

For every region the core computes the dominant expected and actual colors of the changed pixels
(sampled, at most 65536 pixels), the CIE76 color difference `deltaE` (sRGB to Lab, D65), and the
background of each image: the most common color on a one-pixel ring around the region. It then
picks the first kind that fits:

| Order | Kind | Rule | Confidence |
|------:|------|------|-----------:|
| 1 | `antialiasOnly` | every changed pixel is anti-aliasing | 1.0 |
| 2 | `contentAdded` / `contentRemoved` | at least 95% of the changed pixels are background in expected (added) or in actual (removed), but not in the other image | background share |
| 2 | `resize` | as above, but the new content touches unchanged content of the same color (it grew or shrank); `sizeExpected`, `sizeActual`, `scaleX` and `scaleY` give the old and new extent of the content | 0.75 |
| 3 | `shift` | an offset within ±16 px makes actual match expected inside the region box, with at most 2% as many mismatching pixels as there are changed pixels (regions up to 256×256 px); the smallest mismatch wins; reports `dx`, `dy` | 1 − mismatches / changed pixels |
| 4 | `colorChange` | the changed pixels are foreground in both images with an IoU of at least 0.9 | IoU |
| 5 | `shapeChange` | anything else | 0.5 |
| - | `sizeMismatch` | the area outside the overlap when sizes differ | 1.0 |

Every region also
gets a one-line English `description`, for example
`Content moved by (4, 2) px within a 64x42 px region at (240, 180).`

## 7. Rendering

- `diff.png` (`render.composite`): a header with status and metrics, then Expected | Actual | Diff
  panels. The Diff panel is the actual image in dimmed grayscale with differing pixels in red
  (`#FF2D55`), anti-aliased in yellow (`#FFCC00`), ignored areas in blue (`#0A84FF`) and missing
  areas hatched. Every region gets a 2 px contour with a 1 px white outline and its number on all
  three panels.
- Crops (`render.crop`): expected, actual and diff crops of each region with an 8 px margin.
- `diff.html` (`html.zig`): see [[snapshot-testing#HTML viewer]].
- `heatmap.png` is the native-size raw delta: black is unchanged, yellow and red increase with
  delta, ignored pixels are transparent, missing pixels are magenta.
- PNG output is RGBA8 with no metadata (no timestamps, no gamma or color chunks), so encoding is
  reproducible. Large composites use the fast deflate level.
