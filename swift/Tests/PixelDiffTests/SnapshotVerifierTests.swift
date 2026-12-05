import XCTest
@testable import PixelDiff

final class SnapshotVerifierTests: XCTestCase {
    private func location(in dir: URL) -> SnapshotVerifier.Location {
        SnapshotVerifier.Location(
            baseline: dir.appendingPathComponent("__Snapshots__/Case/name.png"),
            artifactDirectory: dir.appendingPathComponent("out/Case/name"),
            summaryRoot: dir.appendingPathComponent("out")
        )
    }

    private let context = ComparisonContext(className: "Case", name: "name", baselinePath: "__Snapshots__/Case/name.png")

    func testMissingBaselineIsRecordedLocally() throws {
        let dir = try temporaryDirectory()
        let image = try Canvas(width: 8, height: 8).image()
        let outcome = try SnapshotVerifier.verify(actual: image, location: location(in: dir), options: CompareOptions(), format: .png, context: context, environment: [:])
        XCTAssertEqual(outcome, .recorded(baseline: location(in: dir).baseline, wasMissing: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: location(in: dir).baseline.path))
    }

    func testMissingBaselineFailsInCI() throws {
        let dir = try temporaryDirectory()
        let image = try Canvas(width: 8, height: 8).image()
        let outcome = try SnapshotVerifier.verify(actual: image, location: location(in: dir), options: CompareOptions(), format: .png, context: context, environment: ["CI": "true"])
        guard case let .failed(message, artifacts) = outcome else { return XCTFail("expected failure, got \(outcome)") }
        XCTAssertTrue(message.contains("Missing baseline"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.report.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: location(in: dir).baseline.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("out/agent-summary.json").path))
    }

    func testMatchFailAndRecordCycle() throws {
        let dir = try temporaryDirectory()
        let loc = location(in: dir)
        let (expected, actual) = try Canvas.samplePair()
        _ = try SnapshotVerifier.verify(actual: expected, location: loc, options: CompareOptions(), format: .png, context: context, environment: [:])
        XCTAssertEqual(try SnapshotVerifier.verify(actual: expected, location: loc, options: CompareOptions(), format: .png, context: context, environment: ["CI": "1"]), .matched(artifacts: nil))

        let failed = try SnapshotVerifier.verify(actual: actual, location: loc, options: CompareOptions(), format: .html, context: context, environment: ["CI": "1"])
        guard case let .failed(message, artifacts) = failed else { return XCTFail("expected failure") }
        XCTAssertTrue(message.contains("colorChange"))
        XCTAssertNotNil(artifacts.diffHTML)
        XCTAssertNil(artifacts.diffPNG)

        let recorded = try SnapshotVerifier.verify(actual: actual, location: loc, options: CompareOptions(), format: .png, context: context, environment: ["PIXELDIFF_RECORD": "1"])
        XCTAssertEqual(recorded, .recorded(baseline: loc.baseline, wasMissing: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: loc.artifactDirectory.path), "stale artifacts are removed")
        XCTAssertEqual(try SnapshotVerifier.verify(actual: actual, location: loc, options: CompareOptions(), format: .png, context: context, environment: [:]), .matched(artifacts: nil))
    }

    func testLocationsAndNames() {
        let loc = SnapshotVerifier.location(
            testFile: "/repo/Tests/AppTests/CardTests.swift", className: "CardTests", name: "card dark", environment: ["PIXELDIFF_OUTPUT_DIR": "/tmp/pd-out"]
        )
        XCTAssertEqual(loc.baseline.path, "/repo/Tests/AppTests/__Snapshots__/CardTests/card-dark.png")
        XCTAssertEqual(loc.artifactDirectory.path, "/tmp/pd-out/CardTests/card-dark")
        XCTAssertEqual(SnapshotVerifier.testTarget(of: "/repo/Tests/AppTests/CardTests.swift", packageRoot: nil), "AppTests")
        XCTAssertEqual(SnapshotVerifier.testMethod(fromXCTestName: "-[AppTests.CardTests testCard]"), "testCard")
        XCTAssertEqual(SnapshotVerifier.sanitize("a/b c"), "a-b-c")
    }

    func testProjectRootIsFoundForPackagesAndXcodeProjects() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("pixeldiff-root-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let package = base.appendingPathComponent("pkg")
        let app = base.appendingPathComponent("app")
        try fm.createDirectory(at: package.appendingPathComponent("Tests/T"), withIntermediateDirectories: true)
        try fm.createDirectory(at: app.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        try fm.createDirectory(at: app.appendingPathComponent("AppTests"), withIntermediateDirectories: true)
        try Data().write(to: package.appendingPathComponent("Package.swift"))
        let packageTest = package.appendingPathComponent("Tests/T/ATests.swift")
        let appTest = app.appendingPathComponent("AppTests/BTests.swift")
        XCTAssertEqual(SnapshotVerifier.findPackageRoot(from: packageTest)?.standardizedFileURL, package.standardizedFileURL)
        XCTAssertEqual(SnapshotVerifier.findPackageRoot(from: appTest)?.standardizedFileURL, app.standardizedFileURL)
        let loc = SnapshotVerifier.location(testFile: appTest.path, className: "BTests", name: "b", environment: [:])
        XCTAssertEqual(loc.artifactDirectory.standardizedFileURL, app.appendingPathComponent("build/pixeldiff/BTests/b").standardizedFileURL)
    }
}
