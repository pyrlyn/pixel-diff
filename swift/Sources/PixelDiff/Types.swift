import Foundation

/// Kind of a difference region, as classified by the core.
public enum DiffKind: String, Codable, Sendable, CaseIterable {
    case colorChange
    case contentAdded
    case contentRemoved
    case shift
    case resize
    case shapeChange
    case antialiasOnly
    case sizeMismatch
}

/// Why a comparison failed.
public enum FailureReason: String, Codable, Sendable {
    case none
    case pixelsDiffer
    case sizeMismatch
    case missingBaseline
    case structuralSimilarity
}

/// An RGBA8 color.
public struct RGBAColor: Equatable, Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = .max) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// "#RRGGBB", or "#RRGGBBAA" when not opaque.
    public var hex: String {
        let rgb = String(format: "#%02X%02X%02X", red, green, blue)
        return alpha == .max ? rgb : rgb + String(format: "%02X", alpha)
    }
}

/// Integer pixel rectangle.
public struct PixelRect: Codable, Equatable, Hashable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Parses "x,y,w,h".
    public init?(parsing text: String) {
        let parts = text.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == Self.componentCount, let x = parts[0], let y = parts[1], let w = parts[2], let h = parts[3],
              w >= 0, h >= 0 else { return nil }
        self.init(x: x, y: y, width: w, height: h)
    }

    private static let componentCount = 4
}

/// Pixel size.
public struct PixelSize: Codable, Equatable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Comparison options. Defaults match the core defaults.
public struct CompareOptions: Equatable, Sendable {
    public static let defaultThreshold = 0.1
    public static let defaultMergeDistance = 8
    public static let defaultMaxRegions = 64

    /// Per-pixel YIQ threshold in [0, 1]; smaller is stricter.
    public var threshold: Double
    /// Antialiased pixels are reported but do not fail the comparison.
    public var ignoreAntialiasing: Bool
    /// Fail when more pixels differ. When neither limit is set, any difference fails.
    public var maxDiffPixels: Int?
    /// Fail when the differing share of the image exceeds this ratio in [0, 1].
    public var maxDiffRatio: Double?
    /// Additional structural similarity gate, in [0, 1]; nil retains legacy behavior.
    public var minimumSSIM: Double?
    /// Clusters at most this many pixels apart are merged into one region.
    public var mergeDistance: Int
    /// Only the largest regions are reported.
    public var maxRegions: Int
    /// Rectangles that are never compared (clocks, cursors, ...).
    public var ignoreRegions: [PixelRect]

    public init(
        threshold: Double = CompareOptions.defaultThreshold,
        ignoreAntialiasing: Bool = true,
        maxDiffPixels: Int? = nil,
        maxDiffRatio: Double? = nil,
        mergeDistance: Int = CompareOptions.defaultMergeDistance,
        maxRegions: Int = CompareOptions.defaultMaxRegions,
        ignoreRegions: [PixelRect] = [],
        minimumSSIM: Double? = nil
    ) {
        self.threshold = threshold
        self.ignoreAntialiasing = ignoreAntialiasing
        self.maxDiffPixels = maxDiffPixels
        self.maxDiffRatio = maxDiffRatio
        self.mergeDistance = mergeDistance
        self.maxRegions = maxRegions
        self.ignoreRegions = ignoreRegions
        self.minimumSSIM = minimumSSIM
    }
}

/// One cluster of differing pixels.
public struct DiffRegion: Equatable, Sendable {
    /// 1-based id; matches the numbers drawn on diff.png and diff.html.
    public var id: Int
    public var kind: DiffKind
    public var bounds: PixelRect
    public var pixelCount: Int
    public var areaRatio: Double
    public var confidence: Double
    public var colorExpected: RGBAColor
    public var colorActual: RGBAColor
    /// CIE76 difference between the dominant colors.
    public var deltaE: Double
    /// Offset for `.shift`.
    public var dx: Int
    public var dy: Int
    /// Scale and sizes for `.resize` and `.sizeMismatch`.
    public var scaleX: Double
    public var scaleY: Double
    public var sizeExpected: PixelSize
    public var sizeActual: PixelSize
    public var countsAsFailure: Bool
    /// One-line English description.
    public var description: String
}

/// Zig-computed structural similarity over unmasked pixels.
public struct StructuralSimilarity: Equatable, Sendable {
    public let score: Double
    public let samples: UInt64
}

/// Outcome of a comparison.
public struct CompareResult: Equatable, Sendable {
    public var passed: Bool
    public var reason: FailureReason
    public var canvasSize: PixelSize
    public var expectedSize: PixelSize
    public var actualSize: PixelSize
    /// Pixels that count towards failure.
    public var diffPixels: Int
    public var antialiasedPixels: Int
    public var ignoredPixels: Int
    public var diffRatio: Double
    /// Sorted by pixel count, largest first.
    public var regions: [DiffRegion]
    public var omittedRegions: Int
    public var structuralSimilarity: StructuralSimilarity? = nil
}
