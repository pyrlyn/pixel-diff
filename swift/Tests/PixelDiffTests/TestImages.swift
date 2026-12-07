import CoreGraphics
import Foundation
@testable import PixelDiff

/// Synthetic RGBA images for tests.
struct Canvas {
    static let white = RGBAColor(red: 255, green: 255, blue: 255)
    static let blue = RGBAColor(red: 0x33, green: 0x66, blue: 0xFF)
    static let red = RGBAColor(red: 0xFF, green: 0x2D, blue: 0x55)
    static let green = RGBAColor(red: 0x30, green: 0xD1, blue: 0x58)

    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, color: RGBAColor = Canvas.white) {
        self.width = width
        self.height = height
        pixels = []
        pixels.reserveCapacity(width * height * PixelImage.bytesPerPixel)
        for _ in 0..<(width * height) { pixels += [color.red, color.green, color.blue, color.alpha] }
    }

    mutating func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: RGBAColor) {
        for yy in y..<(y + h) {
            for xx in x..<(x + w) {
                let i = (yy * width + xx) * PixelImage.bytesPerPixel
                pixels[i] = color.red
                pixels[i + 1] = color.green
                pixels[i + 2] = color.blue
                pixels[i + 3] = color.alpha
            }
        }
    }

    func image() throws -> PixelImage {
        try PixelImage(rgba: pixels, width: width, height: height)
    }

    /// The sample pair used in docs: a recolored button and a badge moved by (4, 2).
    static func samplePair() throws -> (expected: PixelImage, actual: PixelImage) {
        var e = Canvas(width: 200, height: 150)
        var a = Canvas(width: 200, height: 150)
        e.fill(20, 20, 80, 30, blue)
        a.fill(20, 20, 80, 30, red)
        e.fill(120, 90, 40, 24, green)
        a.fill(124, 92, 40, 24, green)
        return try (e.image(), a.image())
    }
}

/// Repository-level fixtures shared with the Kotlin tests.
let fixturesDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // PixelDiffTests
    .deletingLastPathComponent() // Tests
    .deletingLastPathComponent() // swift
    .deletingLastPathComponent() // repository root
    .appendingPathComponent("fixtures")

func temporaryDirectory(_ name: String = #function) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("pixeldiff-tests")
        .appendingPathComponent(SnapshotVerifier.sanitize(name) + "-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
