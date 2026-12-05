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

extension SnapshotVerifierTests {
    func testReadOnlyMissingIsBlockedEvenWithRecordingEnabled() throws {
        let image = try Canvas(width: 8, height: 8).image()
        var request = context
        request.updateBaselineCommand = "do-not-run"
        for env in [[:], ["CI": "true"], ["PIXELDIFF_RECORD": "1"], ["CI": "1", "PIXELDIFF_RECORD": "1"]] {
            let loc = location(in: try temporaryDirectory())
            let outcome = try SnapshotVerifier.verify(
                actual: image, location: loc, options: .init(), format: .both,
                context: request, baselinePolicy: .readOnly, environment: env
            )
            guard case let .blocked(message, paths) = outcome else { return XCTFail("Expected blocked") }
            XCTAssertTrue(message.contains("Blocked"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: loc.baseline.path))
            XCTAssertEqual(try PixelImage.load(contentsOf: paths.actual).rgba, image.rgba)
            let report = try JSONDecoder().decode(AgentReport.self, from: Data(contentsOf: paths.report))
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.report))
            XCTAssertEqual(try SchemaCheck(url: SchemaCheck.schemaURL()).validate(json), [])
            XCTAssertEqual(report.status, .blocked)
            XCTAssertEqual(report.reason, .missingBaseline)
            XCTAssertFalse(report.result.passed)
            XCTAssertNil(paths.diffPNG)
            XCTAssertFalse(report.markdown().contains("do-not-run"))
            let summary = try XCTUnwrap(AgentSummary.collect(root: loc.summaryRoot))
            XCTAssertEqual(summary.blocked, 1)
            XCTAssertEqual(summary.failed, 1)
        }
    }

    func testReadOnlyComparesExistingBaselineAndNeverReplacesIt() throws {
        var loc = location(in: try temporaryDirectory())
        let (expected, actual) = try Canvas.samplePair()
        let original = try expected.pngData()
        try FileManager.default.createDirectory(at: loc.baseline.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: loc.baseline)
        func check(_ image: PixelImage) throws -> SnapshotVerifier.Outcome {
            try SnapshotVerifier.verify(
                actual: image, location: loc, options: .init(), format: .png,
                context: context, baselinePolicy: .readOnly, environment: ["PIXELDIFF_RECORD": "1"]
            )
        }
        XCTAssertEqual(try check(expected), .matched(artifacts: nil))
        guard case let .failed(_, paths) = try check(actual) else { return XCTFail("Expected mismatch") }
        XCTAssertNotNil(paths.diffPNG)
        XCTAssertFalse(try String(contentsOf: paths.reportMarkdown, encoding: .utf8).contains("updateBaseline"))
        XCTAssertEqual(try Data(contentsOf: loc.baseline), original)
        loc.artifactDirectory = loc.baseline.deletingLastPathComponent()
        XCTAssertThrowsError(try check(actual))
        XCTAssertEqual(try Data(contentsOf: loc.baseline), original)
    }
}
