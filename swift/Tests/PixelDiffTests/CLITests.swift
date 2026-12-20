import XCTest
@testable import PixelDiff

final class CLIParserTests: XCTestCase {
    func testParsesCompare() throws {
        let command = try CLIParser.parse([
            "compare", "e.png", "a.png", "--out", "dir", "--format", "both", "--threshold", "0.2",
            "--max-diff-pixels", "10", "--max-diff-ratio", "0.01", "--ignore", "1,2,3,4", "--ignore", "5,6,7,8",
            "--include-aa", "--always", "--name", "card",
        ])
        guard case let .compare(args) = command else { return XCTFail("expected compare") }
        XCTAssertEqual(args.expected, "e.png")
        XCTAssertEqual(args.actual, "a.png")
        XCTAssertEqual(args.outputDirectory, "dir")
        XCTAssertEqual(args.format, "both")
        XCTAssertEqual(args.options.threshold, 0.2)
        XCTAssertEqual(args.options.maxDiffPixels, 10)
        XCTAssertEqual(args.options.maxDiffRatio, 0.01)
        XCTAssertEqual(args.options.ignoreRegions, [PixelRect(x: 1, y: 2, width: 3, height: 4), PixelRect(x: 5, y: 6, width: 7, height: 8)])
        XCTAssertFalse(args.options.ignoreAntialiasing)
        XCTAssertTrue(args.always)
        XCTAssertEqual(args.name, "card")
    }

    func testRejectsBadInput() {
        let bad: [[String]] = [
            [],
            ["frobnicate"],
            ["compare", "e.png", "--out", "d"],
            ["compare", "e.png", "a.png"],
            ["compare", "e.png", "a.png", "--out", "d", "--format", "svg"],
            ["compare", "e.png", "a.png", "--out", "d", "--threshold", "abc"],
            ["compare", "e.png", "a.png", "--out", "d", "--threshold", "3"],
            ["compare", "e.png", "a.png", "--out", "d", "--ignore", "1,2"],
            ["compare", "e.png", "a.png", "--out", "d", "--bogus"],
            ["compare", "e.png", "a.png", "--out"],
            ["compare", "e.png", "a.png", "--out", "d", "--merge-distance", "4294967296"],
            ["compare", "e.png", "a.png", "--out", "d", "--max-regions", "4294967296"],
        ]
        for arguments in bad {
            XCTAssertThrowsError(try CLIParser.parse(arguments), "\(arguments)")
        }
    }

    func testHelpAndVersion() throws {
        XCTAssertEqual(try CLIParser.parse(["--help"]), .help)
        XCTAssertEqual(try CLIParser.parse(["--version"]), .version)
        XCTAssertEqual(try CLIParser.parse(["summary", "dir"]), .summary(directory: "dir"))
    }
}

/// Runs the built `pixeldiff` executable and checks exit codes and written files.
final class CLIProcessTests: XCTestCase {
    private func executable() throws -> URL {
        let products = Bundle(for: CLIProcessTests.self).bundleURL.deletingLastPathComponent()
        let url = products.appendingPathComponent("pixeldiff")
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw XCTSkip("pixeldiff executable not built next to the test bundle (\(url.path))")
        }
        return url
    }

    private func run(_ arguments: [String], environment: [String: String] = [:]) throws -> (code: Int32, output: String) {
        let process = Process()
        process.executableURL = try executable()
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: DiffOutputFormat.environmentKey)
        env.merge(environment) { $1 }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func samples() throws -> (dir: URL, expected: String, actual: String) {
        let dir = try temporaryDirectory()
        let (expected, actual) = try Canvas.samplePair()
        let e = dir.appendingPathComponent("expected.png")
        let a = dir.appendingPathComponent("actual.png")
        try expected.pngData().write(to: e)
        try actual.pngData().write(to: a)
        return (dir, e.path, a.path)
    }

    func testExitCodes() throws {
        let s = try samples()
        let out = s.dir.appendingPathComponent("out")
        let fail = try run(["compare", s.expected, s.actual, "--out", out.path])
        XCTAssertEqual(fail.code, CLIExitCode.fail.rawValue, fail.output)
        XCTAssertTrue(fail.output.contains("colorChange"))
        XCTAssertTrue(fail.output.contains("shift"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("diff.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("diff.html").path))

        let pass = try run(["compare", s.expected, s.expected, "--out", s.dir.appendingPathComponent("same").path])
        XCTAssertEqual(pass.code, CLIExitCode.pass.rawValue, pass.output)

        let missing = try run(["compare", s.expected, "/nonexistent.png", "--out", out.path])
        XCTAssertEqual(missing.code, CLIExitCode.inputError.rawValue)
        let usage = try run(["compare", s.expected])
        XCTAssertEqual(usage.code, CLIExitCode.inputError.rawValue)
        let corrupt = s.dir.appendingPathComponent("corrupt.png")
        try Data("not a png".utf8).write(to: corrupt)
        XCTAssertEqual(try run(["compare", corrupt.path, s.actual, "--out", out.path]).code, CLIExitCode.inputError.rawValue)
    }

    func testFormatFlagAndEnvironment() throws {
        let s = try samples()
        let html = s.dir.appendingPathComponent("html")
        _ = try run(["compare", s.expected, s.actual, "--out", html.path, "--format", "html"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: html.appendingPathComponent("diff.html").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: html.appendingPathComponent("diff.png").path))

        let both = s.dir.appendingPathComponent("both")
        _ = try run(["compare", s.expected, s.actual, "--out", both.path], environment: ["PIXELDIFF_FORMAT": "both"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: both.appendingPathComponent("diff.html").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: both.appendingPathComponent("diff.png").path))

        let flagWins = s.dir.appendingPathComponent("flag")
        _ = try run(["compare", s.expected, s.actual, "--out", flagWins.path, "--format", "png"], environment: ["PIXELDIFF_FORMAT": "html"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: flagWins.appendingPathComponent("diff.html").path))

        let badEnv = try run(["compare", s.expected, s.actual, "--out", flagWins.path], environment: ["PIXELDIFF_FORMAT": "gif"])
        XCTAssertEqual(badEnv.code, CLIExitCode.inputError.rawValue)
    }

    private func agentReport(at directory: URL) throws -> AgentReport {
        let data = try Data(contentsOf: directory.appendingPathComponent("agent-report.json"))
        return try JSONDecoder().decode(AgentReport.self, from: data)
    }

    func testRerunPreservesStructuralGateAndComparisonOptions() throws {
        let s = try samples()
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let out = s.dir.appendingPathComponent("report with spaces")
        let arguments = [
            "compare", s.expected, s.actual, "--out", out.path,
            "--threshold", "1", "--max-diff-pixels", "7", "--max-diff-ratio", "0.05",
            "--min-ssim", "1", "--merge-distance", "3", "--max-regions", "5",
            "--ignore", "1,2,3,4", "--ignore", "5,6,7,8", "--include-aa", "--always",
            "--name", "Card's preview", "--timing",
        ]
        let result = try run(arguments, environment: ["PIXELDIFF_FORMAT": "both"])
        XCTAssertEqual(result.code, CLIExitCode.fail.rawValue, result.output)
        let report = try agentReport(at: out)
        XCTAssertEqual(report.reason, .structuralSimilarity)
        XCTAssertEqual(report.options.minimumSSIM, 1)
        XCTAssertEqual(report.options.ignoreRegions, [
            PixelRect(x: 1, y: 2, width: 3, height: 4),
            PixelRect(x: 5, y: 6, width: 7, height: 8),
        ])
        XCTAssertEqual(report.result.expectedSize, PixelSize(width: 200, height: 150))
        XCTAssertEqual(report.result.actualSize, PixelSize(width: 200, height: 150))
        XCTAssertEqual(report.options.format, .both)
        let action = try XCTUnwrap(report.actions.first { $0.kind == .rerun })
        // Check the emitted text, never execute an action from a report.
        let expected = [
            "pixeldiff", "compare", s.expected, s.actual, "--out", out.path, "--format", "both",
            "--threshold", "1.0", "--max-diff-pixels", "7", "--max-diff-ratio", "0.05",
            "--min-ssim", "1.0", "--merge-distance", "3", "--max-regions", "5",
            "--ignore", "1,2,3,4", "--ignore", "5,6,7,8", "--include-aa", "--always",
            "--name", "Card's preview", "--timing",
        ].map(ArtifactWriter.shellQuote).joined(separator: " ")
        XCTAssertEqual(action.command, expected)
        XCTAssertEqual(action.description, "Rerun this comparison after fixing the code")
        let markdown = try String(contentsOf: out.appendingPathComponent("agent-report.md"), encoding: .utf8)
        XCTAssertTrue(markdown.contains(action.description))
        XCTAssertTrue(markdown.contains("--min-ssim 1.0"))
    }

    func testRerunDistinguishesDisabledAndZeroStructuralGate() throws {
        let s = try samples()
        defer { try? FileManager.default.removeItem(at: s.dir) }
        for (name, gate) in [("legacy", nil), ("zero", "0")] as [(String, String?)] {
            let out = s.dir.appendingPathComponent(name)
            var arguments = ["compare", s.expected, s.expected, "--out", out.path, "--always", "--format", "png"]
            if let gate { arguments += ["--min-ssim", gate] }
            let result = try run(arguments)
            XCTAssertEqual(result.code, CLIExitCode.pass.rawValue, result.output)
            let report = try agentReport(at: out)
            XCTAssertEqual(report.options.minimumSSIM, gate.flatMap(Double.init))
            let action = try XCTUnwrap(report.actions.first { $0.kind == .rerun })
            XCTAssertEqual(action.command.contains("--min-ssim 0.0"), gate != nil)
            XCTAssertEqual(action.command.contains("--min-ssim"), gate != nil)
            XCTAssertTrue(action.command.contains("--always"))
            XCTAssertTrue(action.command.contains("--format png"))
        }
    }

    func testSummaryCommand() throws {
        let s = try samples()
        let root = s.dir.appendingPathComponent("runs")
        _ = try run(["compare", s.expected, s.actual, "--out", root.appendingPathComponent("one").path])
        let summary = try run(["summary", root.path])
        XCTAssertEqual(summary.code, CLIExitCode.fail.rawValue, summary.output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("agent-summary.json").path))
    }

    func testSummaryOfAMissingDirectoryIsAnInputError() throws {
        let s = try samples()
        XCTAssertEqual(try run(["summary", "/nonexistent/pixeldiff-runs"]).code, CLIExitCode.inputError.rawValue)
        XCTAssertEqual(try run(["summary", s.expected]).code, CLIExitCode.inputError.rawValue)
    }

    /// `--out .` in a project must not replace a user's result.json or crops/.
    func testCompareRefusesADirectoryWithUserFiles() throws {
        let s = try samples()
        let project = s.dir.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("crops"), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: project.appendingPathComponent("result.json"))
        try Data("keep".utf8).write(to: project.appendingPathComponent("crops/keep.txt"))
        try Data("x".utf8).write(to: project.appendingPathComponent("Package.swift"))
        let refused = try run(["compare", s.expected, s.actual, "--out", project.path])
        XCTAssertEqual(refused.code, CLIExitCode.inputError.rawValue, refused.output)
        XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("result.json"), encoding: .utf8), "mine")
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.appendingPathComponent("crops/keep.txt").path))
    }
}
