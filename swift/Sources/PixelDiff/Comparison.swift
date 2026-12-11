import CPixelDiff
import Foundation

/// Entry points of the library.
public enum PixelDiff {
    /// Version of the Zig core.
    public static var version: String { Core.version }

    /// Compares `actual` against `expected`.
    public static func compare(expected: PixelImage, actual: PixelImage, options: CompareOptions = CompareOptions()) throws -> Comparison {
        try validate(options)
        var raw = pd_options()
        pd_options_init(&raw)
        raw.threshold = options.threshold
        raw.ignore_antialiasing = options.ignoreAntialiasing
        raw.max_diff_pixels = options.maxDiffPixels.map(Int64.init) ?? unset
        raw.max_diff_ratio = options.maxDiffRatio ?? Double(unset)
        raw.merge_distance = UInt32(options.mergeDistance)
        raw.max_regions = UInt32(options.maxRegions)
        let rects = options.ignoreRegions.map(coreRect)
        var out: OpaquePointer?
        let status = rects.withUnsafeBufferPointer { buffer in
            raw.ignore_regions = buffer.baseAddress
            raw.ignore_region_count = buffer.count
            if let minimum = options.minimumSSIM {
                return pd_compare_with_ssim(expected.handle, actual.handle, &raw, minimum, &out)
            }
            return pd_compare(expected.handle, actual.handle, &raw, &out)
        }
        try Core.check(status)
        return Comparison(handle: out!, includeSimilarity: options.minimumSSIM != nil)
    }

    /// Loads two image files and compares them.
    public static func compare(expected: URL, actual: URL, options: CompareOptions = CompareOptions()) throws -> Comparison {
        try compare(expected: PixelImage.load(contentsOf: expected), actual: PixelImage.load(contentsOf: actual), options: options)
    }

    private static let unset: Int64 = -1

    /// The core takes Int32 rectangles and clips them to the canvas, whose coordinates are never
    /// negative. Clipping the edges to [0, Int32.max] first keeps the covered area of any Int
    /// rectangle; clamping x and width separately would move the right edge.
    static func coreRect(_ r: PixelRect) -> pd_rect {
        let limit = Int(Int32.max)
        let x0 = min(max(r.x, 0), limit)
        let y0 = min(max(r.y, 0), limit)
        let x1 = min(max(r.x.addingReportingOverflow(r.width).overflow ? Int.max : r.x + r.width, x0), limit)
        let y1 = min(max(r.y.addingReportingOverflow(r.height).overflow ? Int.max : r.y + r.height, y0), limit)
        return pd_rect(x: Int32(x0), y: Int32(y0), width: Int32(x1 - x0), height: Int32(y1 - y0))
    }

    static func validate(_ options: CompareOptions) throws {
        guard (0...1).contains(options.threshold) else { throw PixelDiffError.invalidOptions("threshold must be in [0, 1]") }
        if let minimum = options.minimumSSIM, !(0...1).contains(minimum) {
            throw PixelDiffError.invalidOptions("minimumSSIM must be in [0, 1]")
        }
        if let ratio = options.maxDiffRatio, !(0...1).contains(ratio) {
            throw PixelDiffError.invalidOptions("maxDiffRatio must be in [0, 1]")
        }
        if let pixels = options.maxDiffPixels, pixels < 0 { throw PixelDiffError.invalidOptions("maxDiffPixels must be >= 0") }
        if let rect = options.ignoreRegions.first(where: { $0.width < 0 || $0.height < 0 }) {
            throw PixelDiffError.invalidOptions("ignore region \(rect.x),\(rect.y),\(rect.width),\(rect.height) has a negative size")
        }
        // The core takes both as UInt32; anything outside that range would trap on conversion.
        guard UInt32(exactly: options.mergeDistance) != nil, UInt32(exactly: options.maxRegions) != nil else {
            throw PixelDiffError.invalidOptions("mergeDistance and maxRegions must be in [0, \(UInt32.max)]")
        }
    }
}

/// Source image of a region crop.
public enum CropSource: Sendable {
    case expected
    case actual
    case diff

    var raw: pd_crop_source {
        switch self {
        case .expected: PD_CROP_EXPECTED
        case .actual: PD_CROP_ACTUAL
        case .diff: PD_CROP_DIFF
        }
    }
}

/// A finished comparison: the result plus renderers for the diff artifacts.
public final class Comparison: @unchecked Sendable {
    // The core result is immutable after creation, so rendering from several threads is safe.
    private let handle: OpaquePointer
    public let result: CompareResult

    init(handle: OpaquePointer, includeSimilarity: Bool = false) {
        self.handle = handle
        var summary = Comparison.readResult(handle)
        if includeSimilarity { summary.structuralSimilarity = Comparison.readSimilarity(handle) }
        result = summary
    }

    deinit { pd_result_free(handle) }

    /// Structural similarity even when no gate was requested; nil if size differs or all pixels are masked.
    public func structuralSimilarity() -> StructuralSimilarity? {
        Self.readSimilarity(handle)
    }

    private static func readSimilarity(_ handle: OpaquePointer) -> StructuralSimilarity? {
        var value = pd_similarity()
        guard pd_result_ssim(handle, &value) == PD_OK, value.available else { return nil }
        return StructuralSimilarity(score: value.score, samples: value.samples)
    }

    /// Raw perceptual-delta heatmap, computed entirely in the Zig core.
    public func heatmapPNG() throws -> Data {
        var buffer = pd_buffer()
        try Core.check(pd_result_heatmap_png(handle, &buffer))
        return Core.take(&buffer)
    }

    /// Expected | Actual | Diff composite PNG with a metrics header.
    public func diffPNG(title: String = "") throws -> Data {
        var buffer = pd_buffer()
        try Core.check(title.withCString { pd_result_render_png(handle, $0, &buffer) })
        return Core.take(&buffer)
    }

    /// Self-contained HTML viewer (side by side, slider, onion skin, zoom, region list).
    public func diffHTML(title: String = "") throws -> Data {
        var buffer = pd_buffer()
        try Core.check(title.withCString { pd_result_render_html(handle, $0, &buffer) })
        return Core.take(&buffer)
    }

    /// The core's result JSON (sorted keys, deterministic).
    public func coreJSON(title: String = "") throws -> Data {
        var buffer = pd_buffer()
        try Core.check(title.withCString { pd_result_json(handle, $0, &buffer) })
        return Core.take(&buffer)
    }

    /// PNG crop of a region (with a small context margin).
    public func cropPNG(regionIndex: Int, source: CropSource) throws -> Data {
        var buffer = pd_buffer()
        try Core.check(pd_result_crop_png(handle, regionIndex, source.raw, &buffer))
        return Core.take(&buffer)
    }

    private static func readResult(_ handle: OpaquePointer) -> CompareResult {
        var summary = pd_summary()
        pd_result_summary(handle, &summary)
        var regions: [DiffRegion] = []
        for index in 0..<summary.region_count {
            var region = pd_region()
            guard pd_result_region(handle, index, &region) == PD_OK else { continue }
            var description = pd_buffer()
            let text = pd_result_region_description(handle, index, &description) == PD_OK
                ? String(decoding: Core.take(&description), as: UTF8.self) : ""
            regions.append(DiffRegion(
                id: Int(region.id),
                kind: DiffKind(rawValue: String(cString: pd_kind_name(region.kind))) ?? .shapeChange,
                bounds: PixelRect(x: Int(region.x), y: Int(region.y), width: Int(region.width), height: Int(region.height)),
                pixelCount: Int(region.pixel_count),
                areaRatio: region.area_ratio,
                confidence: region.confidence,
                colorExpected: color(region.color_expected),
                colorActual: color(region.color_actual),
                deltaE: region.delta_e,
                dx: Int(region.dx),
                dy: Int(region.dy),
                scaleX: region.scale_x,
                scaleY: region.scale_y,
                sizeExpected: PixelSize(width: Int(region.from_width), height: Int(region.from_height)),
                sizeActual: PixelSize(width: Int(region.to_width), height: Int(region.to_height)),
                countsAsFailure: region.counts_as_failure,
                description: text
            ))
        }
        let reason: FailureReason = switch summary.reason {
        case PD_REASON_SIZE_MISMATCH: .sizeMismatch
        case PD_REASON_PIXELS_DIFFER: .pixelsDiffer
        case PD_REASON_STRUCTURAL_SIMILARITY: .structuralSimilarity
        default: .none
        }
        return CompareResult(
            passed: summary.passed,
            reason: reason,
            canvasSize: PixelSize(width: Int(summary.width), height: Int(summary.height)),
            expectedSize: PixelSize(width: Int(summary.expected_width), height: Int(summary.expected_height)),
            actualSize: PixelSize(width: Int(summary.actual_width), height: Int(summary.actual_height)),
            diffPixels: Int(summary.diff_pixels),
            antialiasedPixels: Int(summary.antialiased_pixels),
            ignoredPixels: Int(summary.ignored_pixels),
            diffRatio: summary.diff_ratio,
            regions: regions,
            omittedRegions: Int(summary.omitted_regions)
        )
    }

    private static func color(_ c: pd_color) -> RGBAColor {
        RGBAColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}
