import Foundation
import PixelDiff
import XCTest

/// The same PNGs and the same core JSON as `examples/c/suite.c` and the Kotlin synthetic suite.
final class SyntheticSuiteTests: XCTestCase {
    private struct Case {
        let name: String
        let expected: String
        let actual: String
        let options: CompareOptions
    }

    private let cases: [Case] = [
        Case(name: "identical", expected: "synthetic/identical.png", actual: "synthetic/identical.png", options: CompareOptions()),
        Case(name: "shift", expected: "synthetic/shift-expected.png", actual: "synthetic/shift-actual.png", options: CompareOptions()),
        Case(name: "size", expected: "synthetic/size-expected.png", actual: "synthetic/size-actual.png", options: CompareOptions()),
        Case(name: "ssim-legacy", expected: "synthetic/ssim-expected.png", actual: "synthetic/ssim-actual.png", options: CompareOptions(threshold: 1)),
        Case(name: "ssim-gate", expected: "synthetic/ssim-expected.png", actual: "synthetic/ssim-actual.png", options: CompareOptions(threshold: 1, minimumSSIM: 0.99)),
        Case(name: "mask", expected: "synthetic/mask-expected.png", actual: "synthetic/mask-actual.png", options: CompareOptions(ignoreRegions: [PixelRect(x: 0, y: 0, width: 2, height: 3)], minimumSSIM: 1)),
        Case(name: "mask-all", expected: "synthetic/mask-expected.png", actual: "synthetic/mask-actual.png", options: CompareOptions(ignoreRegions: [PixelRect(x: 0, y: 0, width: 9, height: 7)], minimumSSIM: 0)),
        Case(name: "alpha", expected: "synthetic/alpha-expected.png", actual: "synthetic/alpha-actual.png", options: CompareOptions(minimumSSIM: 1)),
    ]

    private func reportLine(_ name: String) throws -> String {
        let text = try String(contentsOf: fixturesDirectory.appendingPathComponent("synthetic/report.txt"), encoding: .utf8)
        return try XCTUnwrap(text.split(separator: "\n", omittingEmptySubsequences: false).first { $0.hasPrefix("\(name) ") })
            .dropFirst(name.count + 1)
            .description
    }

    private func load(_ path: String) throws -> PixelImage {
        try PixelImage(pngData: Data(contentsOf: fixturesDirectory.appendingPathComponent(path)))
    }

    private func compare(_ item: Case) throws -> Comparison {
        try PixelDiff.compare(expected: load(item.expected), actual: load(item.actual), options: item.options)
    }

    func testCoreJsonMatchesTheCReport() throws {
        for item in cases {
            let comparison = try compare(item)
            let json = String(decoding: try comparison.coreJSON(title: item.name), as: UTF8.self)
            XCTAssertEqual(json, try reportLine(item.name), item.name)
            XCTAssertEqual(json, String(decoding: try comparison.coreJSON(title: item.name), as: UTF8.self), item.name)
        }
        XCTAssertEqual(try reportLine("report"), "equal")
    }

    func testCasesHaveTheExpectedKindOfOutcome() throws {
        let identical = try compare(cases[0])
        XCTAssertTrue(identical.result.passed)
        XCTAssertEqual(identical.result.reason, .none)
        XCTAssertNil(identical.result.structuralSimilarity)
        XCTAssertEqual(try XCTUnwrap(identical.structuralSimilarity()).score, 1)

        let shift = try compare(cases[1])
        XCTAssertEqual(shift.result.regions.first?.kind, .shift)

        let size = try compare(cases[2])
        XCTAssertEqual(size.result.reason, .sizeMismatch)
        XCTAssertNil(size.structuralSimilarity())

        let legacy = try compare(cases[3])
        XCTAssertTrue(legacy.result.passed)
        XCTAssertNil(legacy.result.structuralSimilarity)
        XCTAssertFalse(String(decoding: try legacy.coreJSON(title: "ssim-legacy"), as: UTF8.self).contains("minimumSSIM"))

        let gate = try compare(cases[4])
        XCTAssertFalse(gate.result.passed)
        XCTAssertEqual(gate.result.reason, .structuralSimilarity)
        XCTAssertNotNil(gate.result.structuralSimilarity)
        let heatmap = try Data(contentsOf: fixturesDirectory.appendingPathComponent("synthetic/ssim-heatmap.png"))
        XCTAssertEqual(try gate.heatmapPNG(), heatmap)

        let mask = try compare(cases[5])
        XCTAssertTrue(mask.result.passed)
        XCTAssertEqual(try XCTUnwrap(mask.result.structuralSimilarity).score, 1)

        let masked = try compare(cases[6])
        XCTAssertEqual(masked.result.reason, .structuralSimilarity)
        XCTAssertNil(masked.result.structuralSimilarity)

        let alpha = try compare(cases[7])
        XCTAssertFalse(alpha.result.passed)
        XCTAssertLessThan(try XCTUnwrap(alpha.result.structuralSimilarity).score, 1)
    }

    func testGeometryAndBadInputMatchTheCore() throws {
        let image = try load("synthetic/identical.png")
        XCTAssertTrue(image.contains(PixelRect(x: 1, y: 1, width: 2, height: 2)))
        XCTAssertFalse(image.contains(PixelRect(x: 7, y: 0, width: 2, height: 1)))
        XCTAssertFalse(image.contains(PixelRect(x: 0, y: 0, width: 0, height: 1)))
        XCTAssertEqual(try reportLine("geometry"), "1 0")
        XCTAssertThrowsError(try PixelImage(pngData: Data(contentsOf: fixturesDirectory.appendingPathComponent("synthetic/bad.bin"))))
        XCTAssertThrowsError(try PixelImage(pngData: Data()))
        XCTAssertThrowsError(try PixelDiff.compare(expected: try load("synthetic/identical.png"), actual: try load("synthetic/identical.png"), options: CompareOptions(minimumSSIM: 1.1)))
        XCTAssertTrue(try reportLine("bad-bytes").hasPrefix("ERROR"))
        XCTAssertTrue(try reportLine("bad-empty").hasPrefix("ERROR"))
    }
}
