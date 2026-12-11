import XCTest
@testable import PixelDiff

final class ArtifactWriterTests: XCTestCase {
    private func write(format: DiffOutputFormat, into directory: URL) throws -> ArtifactPaths {
        let (expected, actual) = try Canvas.samplePair()
        let comparison = try PixelDiff.compare(expected: expected, actual: actual)
        let context = ComparisonContext(
            target: "PixelDiffTests", className: "ArtifactWriterTests", name: "sample",
            baselinePath: "swift/Tests/PixelDiffTests/__Snapshots__/ArtifactWriterTests/sample.png",
            rerunCommand: "swift test --filter PixelDiffTests.ArtifactWriterTests",
            updateBaselineCommand: "PIXELDIFF_RECORD=1 swift test --filter PixelDiffTests.ArtifactWriterTests"
        )
        return try ArtifactWriter.write(
            comparison: comparison, expected: expected, actual: actual, options: CompareOptions(), format: format,
            context: context, directory: directory, environment: [:]
        )
    }

    private func exists(_ url: URL?) -> Bool {
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func testDefaultPNGWritesOnlyDiffPNG() throws {
        let dir = try temporaryDirectory()
        let paths = try write(format: .png, into: dir)
        XCTAssertTrue(exists(paths.diffPNG))
        XCTAssertFalse(exists(dir.appendingPathComponent("diff.html")))
        XCTAssertTrue(exists(paths.report))
        XCTAssertTrue(exists(paths.reportMarkdown))
    }

    func testHTMLWritesOnlyDiffHTML() throws {
        let dir = try temporaryDirectory()
        let paths = try write(format: .html, into: dir)
        XCTAssertTrue(exists(paths.diffHTML))
        XCTAssertFalse(exists(dir.appendingPathComponent("diff.png")))
        XCTAssertTrue(exists(paths.report))
    }

    func testBothWritesBothAndReplacesStaleFiles() throws {
        let dir = try temporaryDirectory()
        _ = try write(format: .both, into: dir)
        XCTAssertTrue(exists(dir.appendingPathComponent("diff.png")))
        XCTAssertTrue(exists(dir.appendingPathComponent("diff.html")))
        _ = try write(format: .png, into: dir)
        XCTAssertFalse(exists(dir.appendingPathComponent("diff.html")), "a later png-only run removes the stale html")
    }

    func testHTMLIsSelfContained() throws {
        let dir = try temporaryDirectory()
        let paths = try write(format: .html, into: dir)
        let html = try String(contentsOf: XCTUnwrap(paths.diffHTML), encoding: .utf8)
        for forbidden in ["http://", "https://", "//cdn"] { XCTAssertFalse(html.contains(forbidden), forbidden) }
        XCTAssertTrue(html.contains("data:image/png;base64,"))
        for mode in ["side", "slider", "onion", "diff"] { XCTAssertTrue(html.contains("data-mode=\"\(mode)\""), mode) }
        XCTAssertTrue(html.contains("id=\"regions\""))
        XCTAssertTrue(html.contains("\"kind\":\"shift\""))
    }

    func testAgentReportMatchesSchemaAndResult() throws {
        let dir = try temporaryDirectory()
        let paths = try write(format: .both, into: dir)
        let data = try Data(contentsOf: paths.report)
        let errors = try SchemaCheck(url: SchemaCheck.schemaURL()).validate(JSONSerialization.jsonObject(with: data))
        XCTAssertEqual(errors, [])

        let report = try JSONDecoder().decode(AgentReport.self, from: data)
        XCTAssertEqual(report.status, .fail)
        XCTAssertEqual(report.reason, .pixelsDiffer)
        XCTAssertEqual(report.regions.map(\.id), [1, 2])
        XCTAssertEqual(report.regions.map(\.kind), [.colorChange, .shift])
        XCTAssertEqual(report.regions[1].dx, 4)
        XCTAssertEqual(report.regions[1].dy, 2)
        XCTAssertNil(report.regions[0].dx)
        XCTAssertEqual(report.actions.map(\.kind), [.rerun, .updateBaseline, .openDiff])
        for region in report.regions {
            let crops = try XCTUnwrap(region.crops)
            for crop in [crops.expected, crops.actual, crops.diff] { XCTAssertTrue(exists(dir.appendingPathComponent(crop))) }
        }
        let markdown = try String(contentsOf: paths.reportMarkdown, encoding: .utf8)
        XCTAssertTrue(markdown.contains("| 1 | colorChange | 20,20,80,30 |"))
        XCTAssertTrue(markdown.contains("dx 4, dy 2"))
    }

    func testVisualMetricsArtifactAndEnglishReport() throws {
        let (expected, actual) = try Canvas.samplePair()
        let options = CompareOptions(threshold: 1, minimumSSIM: 1)
        let comparison = try PixelDiff.compare(expected: expected, actual: actual, options: options)
        XCTAssertFalse(comparison.result.passed)
        XCTAssertEqual(comparison.result.reason, .structuralSimilarity)
        XCTAssertNotNil(comparison.result.structuralSimilarity)
        XCTAssertTrue(expected.contains(PixelRect(x: 0, y: 0, width: expected.width, height: expected.height)))
        XCTAssertFalse(expected.contains(PixelRect(x: -1, y: 0, width: expected.width, height: expected.height)))
        let dir = try temporaryDirectory()
        let paths = try ArtifactWriter.write(comparison: comparison, expected: expected, actual: actual, options: options, format: .both,
            context: ComparisonContext(name: "sample", baselinePath: "approved.png"), directory: dir)
        let data = try Data(contentsOf: paths.report)
        XCTAssertEqual(try SchemaCheck(url: SchemaCheck.schemaURL()).validate(JSONSerialization.jsonObject(with: data)), [])
        let report = try JSONDecoder().decode(AgentReport.self, from: data)
        XCTAssertEqual(report.paths.heatmap, "heatmap.png")
        XCTAssertEqual(report.options.minimumSSIM, 1)
        XCTAssertNotNil(report.result.ssim)
        XCTAssertTrue(exists(dir.appendingPathComponent("heatmap.png")))
        let heatmap = try PixelImage(pngData: Data(contentsOf: dir.appendingPathComponent("heatmap.png")))
        XCTAssertEqual(heatmap.width, expected.width)
        XCTAssertEqual(heatmap.height, expected.height)
        let markdown = try String(contentsOf: paths.reportMarkdown, encoding: .utf8)
        XCTAssertTrue(markdown.contains("Structural similarity (SSIM):"))
        XCTAssertTrue(markdown.contains("required minimum"))
        XCTAssertTrue(markdown.contains("The structural similarity gate failed"))
        XCTAssertTrue(markdown.contains("heatmap.png"))
        let core = try JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(paths.coreResult))) as? [String: Any]
        XCTAssertNotNil(core?["ssim"])
        XCTAssertTrue(CLIParser.usage.contains("Additional structural similarity gate"))
        let html = try String(contentsOf: XCTUnwrap(paths.diffHTML), encoding: .utf8)
        XCTAssertTrue(html.contains("<html lang=\"en\">"))
        for label in ["Side by side", "Onion skin", "Zoom out", "Actual pixels"] { XCTAssertTrue(html.contains(label), label) }
        ArtifactWriter.clean(dir)
        XCTAssertFalse(exists(dir.appendingPathComponent("heatmap.png")))
    }

    func testOutputIsDeterministic() throws {
        let dir = try temporaryDirectory()
        let names = ["diff.png", "diff.html", "agent-report.json", "agent-report.md", "result.json"]
        _ = try write(format: .both, into: dir)
        let first = try names.map { try Data(contentsOf: dir.appendingPathComponent($0)) }
        _ = try write(format: .both, into: dir)
        let second = try names.map { try Data(contentsOf: dir.appendingPathComponent($0)) }
        XCTAssertEqual(first, second)
        let json = try String(contentsOf: dir.appendingPathComponent("agent-report.json"), encoding: .utf8)
        XCTAssertLessThan(try XCTUnwrap(json.range(of: "\"actions\"")).lowerBound, try XCTUnwrap(json.range(of: "\"environment\"")).lowerBound, "keys are sorted")
    }

    /// Byte-exact golden files for the sample pair: the core output must not drift silently.
    /// The Kotlin tests check the same files (fixtures/), so every binding is held to one output.
    /// Set PIXELDIFF_RECORD=1 to rewrite them after an intended change.
    func testGoldenCoreOutputs() throws {
        let (expected, actual) = try Canvas.samplePair()
        let comparison = try PixelDiff.compare(expected: expected, actual: actual)
        let outputs: [(String, Data)] = try [
            ("golden/sample-diff.png", comparison.diffPNG(title: "sample")),
            ("golden/sample-result.json", comparison.coreJSON(title: "sample")),
            ("sample/expected.png", expected.pngData()),
            ("sample/actual.png", actual.pngData()),
        ]
        for (name, data) in outputs {
            let url = fixturesDirectory.appendingPathComponent(name)
            if SnapshotEnvironment.isRecording() {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
                continue
            }
            XCTAssertEqual(try Data(contentsOf: url), data, "\(name) differs from the fixture")
        }
    }

    /// The PNG fixtures decode to exactly the synthetic sample pair.
    func testSampleFixturesDecodeToTheSamplePair() throws {
        let (expected, actual) = try Canvas.samplePair()
        let decodedExpected = try PixelImage(pngData: Data(contentsOf: fixturesDirectory.appendingPathComponent("sample/expected.png")))
        let decodedActual = try PixelImage(pngData: Data(contentsOf: fixturesDirectory.appendingPathComponent("sample/actual.png")))
        XCTAssertEqual(decodedExpected.rgba, expected.rgba)
        XCTAssertEqual(decodedActual.rgba, actual.rgba)
    }

    func testMissingBaselineReport() throws {
        let dir = try temporaryDirectory()
        let image = try Canvas(width: 8, height: 8).image()
        let paths = try ArtifactWriter.writeMissingBaseline(
            actual: image, options: CompareOptions(), format: .png,
            context: ComparisonContext(name: "missing", baselinePath: "x.png"), directory: dir, environment: ["CI": "true"]
        )
        let report = try JSONDecoder().decode(AgentReport.self, from: Data(contentsOf: paths.report))
        XCTAssertEqual(report.reason, .missingBaseline)
        XCTAssertTrue(report.environment.ci)
        XCTAssertEqual(try SchemaCheck(url: SchemaCheck.schemaURL()).validate(JSONSerialization.jsonObject(with: Data(contentsOf: paths.report))), [])
    }

    func testSummaryListsReports() throws {
        let root = try temporaryDirectory()
        _ = try write(format: .png, into: root.appendingPathComponent("A/one"))
        _ = try write(format: .png, into: root.appendingPathComponent("B/two"))
        let summary = try XCTUnwrap(AgentSummary.write(root: root))
        XCTAssertEqual(summary.total, 2)
        XCTAssertEqual(summary.failed, 2)
        XCTAssertEqual(summary.entries.map(\.report), ["A/one/agent-report.json", "B/two/agent-report.json"])
        XCTAssertEqual(summary.entries[0].kinds, [.colorChange, .shift])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("agent-summary.md").path))
    }

    func testSummaryTableEscapesPipesInTestNames() {
        let entry = AgentSummary.Entry(test: "Card|dark", status: .fail, reason: .pixelsDiffer, report: "a|b/agent-report.json", regionCount: 1, kinds: [.shift])
        let summary = AgentSummary(schemaVersion: AgentReport.currentSchemaVersion, total: 1, failed: 1, entries: [entry])
        let row = summary.markdown().split(separator: "\n").last.map(String.init)
        XCTAssertEqual(row, "| Card\\|dark | fail | pixelsDiffer | 1 | shift | `a\\|b/agent-report.json` |")
    }
}
