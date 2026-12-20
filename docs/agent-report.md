---
title: Agent report
tags:
  - pixel-diff
  - reference
---

# Agent report

Every failing comparison (and every comparison with `PIXELDIFF_ALWAYS=1` or `--always`) writes
`agent-report.json` and `agent-report.md` into its artifact folder. The report is meant for coding
agents: it says what changed, where, how, and which command to run next, so the agent can fix the
code or accept a new baseline without looking at images.

- JSON Schema: [agent-report.schema.json](agent-report.schema.json) (draft 2020-12).
- Deterministic: sorted keys, floats rounded to 6 decimals, no timestamps; the same inputs give a
  byte-identical report.
- `schemaVersion` is `1`; fields may be added in later versions, existing fields keep their meaning.

## Top level

| Field | Meaning |
|-------|---------|
| `schemaVersion` | Report format version (1) |
| `tool` | `{ "name": "pixel-diff", "version": "0.2.0" }` |
| `test` | `target`, `className`, `name`, `file`, `line` of the failing test (CLI: `name` only) |
| `status` | `pass`, `fail` or `blocked` |
| `reason` | `none`, `pixelsDiffer`, `sizeMismatch` or `missingBaseline` |
| `paths` | Artifact paths relative to the report folder; `baseline` is relative to the package root |
| `environment` | `os`, `architecture`, `ci`, and for rendered views `appearance` and `scale` |
| `options` | Effective comparison options and the resolved `format` |
| `result` | `passed`, `diffPixels`, `diffRatio`, `antialiasedPixels`, `ignoredPixels`, `regionCount`, `omittedRegions`, `expectedSize`, `actualSize` |
| `regions` | One entry per changed region (below) |
| `actions` | Commands: `rerun`, `updateBaseline`, `openDiff` |
| `hints` | Short English suggestions derived from the region kinds |

For CLI comparisons, the `rerun` action preserves the selected thresholds, optional SSIM gate,
ignore rectangles, region settings, and reporting flags. It pins the resolved artifact format
so a different `PIXELDIFF_FORMAT` environment cannot change the requested output.

Read-only verification reports a missing baseline as **blocked** with reason **missingBaseline**.
The result has passed=false, no expected size and zero measured differences because no comparison took place.
The summary counts blocked checks in failed so command-line gates stay non-green.

## Regions

| Field | Meaning |
|-------|---------|
| `id` | 1-based number; the same number is drawn on diff.png and diff.html |
| `kind` | `colorChange`, `contentAdded`, `contentRemoved`, `shift`, `resize`, `shapeChange`, `antialiasOnly`, `sizeMismatch` |
| `confidence` | 0..1, see [[algorithm#6. Region classification]] |
| `bbox` | Pixel rectangle `x`, `y`, `width`, `height` (origin top-left) |
| `bboxNormalized` | The same rectangle divided by the canvas size |
| `pixelCount`, `areaRatio` | Changed pixels in the region and their share of the canvas |
| `colorExpected`, `colorActual` | Dominant colors of the changed pixels, `#RRGGBB` or `#RRGGBBAA` |
| `deltaE` | CIE76 color difference between them |
| `dx`, `dy` | Offset for `shift` |
| `sizeExpected`, `sizeActual`, `scaleX`, `scaleY` | Content extent for `resize` |
| `countsAsFailure` | `false` for anti-aliasing that is ignored |
| `description` | One English sentence, e.g. `Content moved by (4, 2) px within a 64x42 px region at (240, 180).` |
| `crops` | `crops/region-N-{expected,actual,diff}.png` (first 16 regions) |

## Run summary

After every snapshot assertion, `build/pixeldiff/agent-summary.json` and `agent-summary.md` are refreshed; they list every
snapshot that has a report, with its status and path. `pixeldiff summary <dir>` rebuilds them from the reports on disk.

## Example (trimmed)

```json
{
  "reason": "pixelsDiffer",
  "regions": [
    {
      "bbox": { "height": 40, "width": 120, "x": 40, "y": 110 },
      "colorActual": "#FF2D55",
      "colorExpected": "#3366FF",
      "deltaE": 118.471165,
      "description": "Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 120x40 px region at (40, 110).",
      "id": 1,
      "kind": "colorChange"
    },
    {
      "bbox": { "height": 42, "width": 64, "x": 240, "y": 180 },
      "description": "Content moved by (4, 2) px within a 64x42 px region at (240, 180).",
      "dx": 4,
      "dy": 2,
      "id": 2,
      "kind": "shift"
    }
  ],
  "status": "fail"
}
```

### Optional structural similarity

When requested, `options.minimumSSIM` is the additional [0, 1] threshold.
`result.ssim` and `result.ssimSamples` report the Zig-computed score and sample count when equal-size
images have comparable pixels; otherwise they are absent. A pixel-pass comparison that fails this
additional gate has reason `structuralSimilarity`. `paths.heatmap` points at the raw delta heatmap.
The legacy report without an SSIM gate has no new fields. All tool-authored labels, descriptions,
and hints are in English; user-supplied test names are not translated.
