import CoreGraphics
import XCTest
@testable import PixelDiff

final class CompareTests: XCTestCase {
    func testIdenticalImagesPass() throws {
        let image = try Canvas(width: 16, height: 16).image()
        let result = try PixelDiff.compare(expected: image, actual: image).result
        XCTAssertTrue(result.passed)
        XCTAssertEqual(result.reason, .none)
        XCTAssertEqual(result.diffPixels, 0)
        XCTAssertTrue(result.regions.isEmpty)
    }

    func testSamplePairKinds() throws {
        let (expected, actual) = try Canvas.samplePair()
        let result = try PixelDiff.compare(expected: expected, actual: actual).result
        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.reason, .pixelsDiffer)
        XCTAssertEqual(result.regions.map(\.kind), [.colorChange, .shift])
        let color = result.regions[0]
        XCTAssertEqual(color.id, 1)
        XCTAssertEqual(color.bounds, PixelRect(x: 20, y: 20, width: 80, height: 30))
        XCTAssertEqual(color.colorExpected.hex, "#3366FF")
        XCTAssertEqual(color.colorActual.hex, "#FF2D55")
        XCTAssertGreaterThan(color.deltaE, 50)
        let shift = result.regions[1]
        XCTAssertEqual(shift.dx, 4)
        XCTAssertEqual(shift.dy, 2)
        XCTAssertTrue(shift.description.contains("moved by (4, 2)"))
    }

    func testSizeMismatch() throws {
        let result = try PixelDiff.compare(expected: Canvas(width: 10, height: 10).image(), actual: Canvas(width: 12, height: 10).image()).result
        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.reason, .sizeMismatch)
        XCTAssertEqual(result.regions.first?.kind, .sizeMismatch)
        XCTAssertEqual(result.canvasSize, PixelSize(width: 12, height: 10))
    }

    func testIgnoreRegionsAndLimits() throws {
        let e = Canvas(width: 20, height: 20)
        var a = e
        a.fill(2, 2, 3, 3, Canvas.red)
        let ignored = CompareOptions(ignoreRegions: [PixelRect(x: 0, y: 0, width: 8, height: 8)])
        XCTAssertTrue(try PixelDiff.compare(expected: e.image(), actual: a.image(), options: ignored).result.passed)
        XCTAssertTrue(try PixelDiff.compare(expected: e.image(), actual: a.image(), options: CompareOptions(maxDiffPixels: 9)).result.passed)
        XCTAssertFalse(try PixelDiff.compare(expected: e.image(), actual: a.image(), options: CompareOptions(maxDiffPixels: 8)).result.passed)
    }

    func testInvalidOptionsThrow() throws {
        let image = try Canvas(width: 4, height: 4).image()
        XCTAssertThrowsError(try PixelDiff.compare(expected: image, actual: image, options: CompareOptions(threshold: 2)))
        XCTAssertThrowsError(try PixelDiff.compare(expected: image, actual: image, options: CompareOptions(maxDiffRatio: -0.5)))
    }

    func testOptionsBeyondTheCoreRangeThrow() throws {
        let image = try Canvas(width: 4, height: 4).image()
        let tooLarge = Int(UInt32.max) + 1
        XCTAssertThrowsError(try PixelDiff.compare(expected: image, actual: image, options: CompareOptions(mergeDistance: tooLarge)))
        XCTAssertThrowsError(try PixelDiff.compare(expected: image, actual: image, options: CompareOptions(maxRegions: tooLarge)))
    }

    func testImageSizeBeyondTheCoreRangeThrows() {
        XCTAssertThrowsError(try PixelImage(rgba: [], width: -1, height: 1))
        XCTAssertThrowsError(try PixelImage(rgba: [], width: 1, height: Int(UInt32.max) + 1))
    }

    func testPNGRoundTripIsLossless() throws {
        var canvas = Canvas(width: 9, height: 7)
        canvas.fill(1, 1, 3, 3, RGBAColor(red: 10, green: 20, blue: 30, alpha: 128))
        let image = try canvas.image()
        let decoded = try PixelImage(pngData: image.pngData())
        XCTAssertEqual(decoded.rgba, canvas.pixels)
        XCTAssertEqual(try image.pngData(), try decoded.pngData())
    }

    func testCorruptPNGIsAnError() {
        XCTAssertThrowsError(try PixelImage(pngData: Data("nope".utf8)))
    }

    func testDisplayP3InputIsConvertedToSRGB() throws {
        let size = 4
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // sRGB red, stored as Display P3 coordinates by the context.
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let image = try PixelImage(cgImage: XCTUnwrap(context.makeImage()))
        let px = image.rgba
        let tolerance: UInt8 = 2
        XCTAssertGreaterThanOrEqual(px[0], 255 - tolerance)
        XCTAssertLessThanOrEqual(px[1], tolerance)
        XCTAssertLessThanOrEqual(px[2], tolerance)
        XCTAssertEqual(px[3], 255)
    }

    func testCGImageRoundTrip() throws {
        let (expected, _) = try Canvas.samplePair()
        let cg = try XCTUnwrap(expected.makeCGImage())
        XCTAssertEqual(try PixelImage(cgImage: cg).rgba, expected.rgba)
    }
}
