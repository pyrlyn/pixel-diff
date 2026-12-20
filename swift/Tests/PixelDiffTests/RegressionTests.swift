import AppKit
import XCTest
import CPixelDiff
@testable import PixelDiff
@testable import PixelDiffXCTest

/// Regressions for defects found in the 0.1.1 review (see plan/T1).
final class RegressionTests: XCTestCase {
    func testCleanKeepsFilesPixelDiffDidNotWrite() throws {
        let dir = try temporaryDirectory()
        let (expected, actual) = try Canvas.samplePair()
        let comparison = try PixelDiff.compare(expected: expected, actual: actual)
        try ArtifactWriter.write(
            comparison: comparison, expected: expected, actual: actual, options: CompareOptions(), format: .png,
            context: ComparisonContext(name: "x", baselinePath: "x.png"), directory: dir
        )
        let note = dir.appendingPathComponent("notes.txt")
        let cropNote = dir.appendingPathComponent("crops/keep.txt")
        try Data("n".utf8).write(to: note)
        try Data("k".utf8).write(to: cropNote)
        ArtifactWriter.clean(dir)
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: note.path))
        XCTAssertTrue(fm.fileExists(atPath: cropNote.path))
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("diff.png").path))
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("crops/region-1-diff.png").path))
    }

    func testCleanLeavesForeignDirectoriesAlone() throws {
        let dir = try temporaryDirectory()
        let user = dir.appendingPathComponent("result.json")
        try Data("mine".utf8).write(to: user)
        try Data("x".utf8).write(to: dir.appendingPathComponent("Package.swift"))
        XCTAssertFalse(ArtifactWriter.isArtifactDirectory(dir))
        ArtifactWriter.clean(dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: user.path))
        XCTAssertTrue(ArtifactWriter.isArtifactDirectory(dir.appendingPathComponent("missing")))
    }

    func testDotNamesStayInsideTheirFolder() {
        XCTAssertEqual(SnapshotVerifier.sanitize(".."), "--")
        XCTAssertEqual(SnapshotVerifier.sanitize("."), "-")
        XCTAssertEqual(SnapshotVerifier.sanitize("a..b"), "a..b")
        let location = SnapshotVerifier.location(testFile: "/p/Tests/T/FooTests.swift", className: "FooTests", name: "..", environment: [:])
        XCTAssertEqual(location.artifactDirectory.lastPathComponent, "--")
        XCTAssertEqual(location.baseline.lastPathComponent, "--.png")
    }

    func testShellQuoteQuotesZshExpansions() {
        XCTAssertEqual(ArtifactWriter.shellQuote("=ls"), "'=ls'")
        XCTAssertEqual(ArtifactWriter.shellQuote("a^b"), "'a^b'")
        XCTAssertEqual(ArtifactWriter.shellQuote("Target.Class/test"), "Target.Class/test")
    }

    func testIgnoreRectsKeepTheirAreaWhenNarrowedToInt32() throws {
        let e = Canvas(width: 8, height: 8)
        var a = e
        a.fill(0, 0, 8, 8, Canvas.red)
        let huge = PixelRect(x: -3_000_000_000, y: -3_000_000_000, width: 6_000_000_000, height: 6_000_000_000)
        let result = try PixelDiff.compare(expected: e.image(), actual: a.image(), options: CompareOptions(ignoreRegions: [huge])).result
        XCTAssertTrue(result.passed)
        XCTAssertEqual(result.ignoredPixels, 64)
        let rect = PixelDiff.coreRect(PixelRect(x: Int.max, y: -5, width: Int.max, height: 10))
        XCTAssertEqual([rect.x, rect.y, rect.width, rect.height], [Int32.max, 0, 0, 5])
    }

    func testNegativeIgnoreRectsAreRejected() throws {
        let image = try Canvas(width: 4, height: 4).image()
        let options = CompareOptions(ignoreRegions: [PixelRect(x: 2, y: 2, width: -5, height: -5)])
        XCTAssertThrowsError(try PixelDiff.compare(expected: image, actual: image, options: options))
    }

    @MainActor
    func testNonFiniteScaleThrowsInsteadOfTrapping() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        for scale in [CGFloat.nan, .infinity, 1e300, 0, -1] {
            XCTAssertThrowsError(try SnapshotRenderer.image(of: view, appearance: .light, scale: scale), "\(scale)")
        }
    }
}
