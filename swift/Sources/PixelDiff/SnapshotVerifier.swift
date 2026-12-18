import Foundation

/// Baseline handling shared by the XCTest helper and other test runners: record mode,
/// missing baselines, comparison, artifacts and the run summary. It never calls XCTest, so
/// the logic is testable on its own.
public enum SnapshotVerifier {
    public enum BaselinePolicy: Sendable {
        /// Honor local first-run recording, CI and PIXELDIFF_RECORD.
        case automatic
        /// Compare existing references only. A missing reference blocks verification.
        case readOnly
    }

    public enum Outcome: Equatable, Sendable {
        /// Actual matches the baseline.
        case matched(artifacts: ArtifactPaths?)
        /// The baseline was written (record mode, or a missing baseline outside CI).
        case recorded(baseline: URL, wasMissing: Bool)
        /// No reviewed reference exists in read-only mode. Treat this as a non-pass.
        case blocked(message: String, artifacts: ArtifactPaths)
        /// The comparison failed; `message` is ready for a test failure.
        case failed(message: String, artifacts: ArtifactPaths)
    }

    public struct Location: Sendable {
        public var baseline: URL
        public var artifactDirectory: URL
        public var summaryRoot: URL
        public var packageRoot: URL?

        public init(baseline: URL, artifactDirectory: URL, summaryRoot: URL, packageRoot: URL? = nil) {
            self.baseline = baseline
            self.artifactDirectory = artifactDirectory
            self.summaryRoot = summaryRoot
            self.packageRoot = packageRoot
        }
    }

    public static let snapshotsDirectoryName = "__Snapshots__"

    /// Standard locations for a test file: baselines in `<test dir>/__Snapshots__/<Class>/<name>.png`,
    /// artifacts in `<output root>/<Class>/<name>/` where the output root is `PIXELDIFF_OUTPUT_DIR`
    /// (absolute, or relative to the package root) or `build/pixeldiff` under the package root.
    public static func location(
        testFile: String, className: String, name: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Location {
        let file = URL(fileURLWithPath: testFile)
        let safeClass = sanitize(className)
        let safeName = sanitize(name)
        let baseline = file.deletingLastPathComponent()
            .appendingPathComponent(snapshotsDirectoryName)
            .appendingPathComponent(safeClass)
            .appendingPathComponent(safeName + ".png")
        let packageRoot = findPackageRoot(from: file)
        let base = packageRoot ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let root: URL
        if let custom = environment[SnapshotEnvironment.outputDirectoryKey], !custom.isEmpty {
            root = custom.hasPrefix("/") ? URL(fileURLWithPath: custom) : base.appendingPathComponent(custom)
        } else {
            root = base.appendingPathComponent(SnapshotEnvironment.defaultOutputDirectory)
        }
        return Location(
            baseline: baseline,
            artifactDirectory: root.appendingPathComponent(safeClass).appendingPathComponent(safeName),
            summaryRoot: root,
            packageRoot: packageRoot
        )
    }

    /// Keeps letters, digits, '.', '_' and '-'; everything else becomes '-'. A name made only of
    /// dots ('.', '..') becomes dashes, so it can never point at the directory or its parent.
    public static func sanitize(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let mapped = text.unicodeScalars.map { allowed.contains($0) && $0.isASCII ? Character($0) : "-" }
        let result = String(mapped)
        if result.isEmpty { return "snapshot" }
        return result.allSatisfy { $0 == "." } ? String(repeating: "-", count: result.count) : result
    }

    /// Walks up from `file` to the first directory containing Package.swift.
    /// Markers of a project root, checked from the test file upwards: a Swift package, an Xcode
    /// project or workspace (for app targets tested with xcodebuild), or a Git checkout.
    static let projectRootFiles = ["Package.swift", ".git"]
    static let projectRootExtensions = ["xcodeproj", "xcworkspace"]

    /// The nearest directory above `file` that looks like a project root. Xcode test runs start in
    /// an unrelated working directory, so artifacts must not be placed relative to it.
    public static func findPackageRoot(from file: URL) -> URL? {
        var dir = file.deletingLastPathComponent()
        let fm = FileManager.default
        while dir.path != "/" {
            if projectRootFiles.contains(where: { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }) { return dir }
            let entries = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            if entries.contains(where: { projectRootExtensions.contains(($0 as NSString).pathExtension) }) { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// Path shown in reports: relative to the package root when possible.
    public static func displayPath(_ url: URL, packageRoot: URL?) -> String {
        guard let root = packageRoot?.standardizedFileURL.path else { return url.path }
        let path = url.standardizedFileURL.path
        return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    public static func verify(
        actual: PixelImage,
        location: Location,
        options: CompareOptions,
        format: DiffOutputFormat,
        context: ComparisonContext,
        baselinePolicy: BaselinePolicy = .automatic,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> Outcome {
        let fm = FileManager.default
        var context = context
        let readOnly = baselinePolicy == .readOnly
        if readOnly {
            context.updateBaselineCommand = nil
            // Artifact cleanup must never own the reference, even via a directory symlink.
            let baseline = location.baseline.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            let artifacts = location.artifactDirectory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            let reserved = [AgentSummary.jsonFileName, AgentSummary.markdownFileName].map {
                location.summaryRoot.appendingPathComponent($0).resolvingSymlinksInPath().standardizedFileURL.pathComponents
            }
            guard !baseline.starts(with: artifacts), !reserved.contains(baseline) else {
                throw PixelDiffError.invalidOptions("Keep the read-only baseline outside the artifact directory")
            }
        }
        defer { _ = try? AgentSummary.write(root: location.summaryRoot) }
        let baselineExists = fm.fileExists(atPath: location.baseline.path)

        let record = SnapshotEnvironment.isRecording(environment) || (!baselineExists && !SnapshotEnvironment.isCI(environment))
        if !readOnly && record {
            try fm.createDirectory(at: location.baseline.deletingLastPathComponent(), withIntermediateDirectories: true)
            try actual.pngData().write(to: location.baseline, options: .atomic)
            ArtifactWriter.clean(location.artifactDirectory)
            return .recorded(baseline: location.baseline, wasMissing: !baselineExists)
        }
        if !baselineExists {
            let paths = try ArtifactWriter.writeMissingBaseline(
                actual: actual, options: options, format: format, context: context,
                directory: location.artifactDirectory, environment: environment, blocked: readOnly
            )
            if readOnly {
                return .blocked(
                    message: "Blocked: missing read-only baseline \(context.baselinePath). Review \(paths.actual.path)",
                    artifacts: paths
                )
            }
            let message = """
            Missing baseline \(context.baselinePath) (CI=true, so it is not recorded automatically).
            Record it locally with \(SnapshotEnvironment.recordKey)=1. Actual image: \(paths.actual.path)
            Agent report: \(paths.reportMarkdown.path)
            """
            return .failed(message: message, artifacts: paths)
        }

        let expected = try PixelImage.load(contentsOf: location.baseline)
        let comparison = try PixelDiff.compare(expected: expected, actual: actual, options: options)
        let result = comparison.result
        if result.passed, !SnapshotEnvironment.writesAlways(environment) {
            ArtifactWriter.clean(location.artifactDirectory)
            return .matched(artifacts: nil)
        }
        let paths = try ArtifactWriter.write(
            comparison: comparison, expected: expected, actual: actual, options: options, format: format,
            context: context, directory: location.artifactDirectory, environment: environment
        )
        if result.passed { return .matched(artifacts: paths) }
        return .failed(message: failureMessage(result: result, context: context, paths: paths), artifacts: paths)
    }

    static func failureMessage(result: CompareResult, context: ComparisonContext, paths: ArtifactPaths) -> String {
        let percent = String(format: "%.4f", result.diffRatio * AgentReport.percent)
        var lines = ["Snapshot '\(context.name)' does not match \(context.baselinePath): \(result.reason.rawValue), \(result.diffPixels) px (\(percent)%) in \(result.regions.count) region(s)."]
        for region in result.regions.prefix(maxRegionsInMessage) {
            lines.append("  #\(region.id) \(region.kind.rawValue): \(region.description)")
        }
        if let png = paths.diffPNG { lines.append("Diff image: \(png.path)") }
        if let html = paths.diffHTML { lines.append("Diff viewer: \(html.path)") }
        lines.append("Agent report: \(paths.reportMarkdown.path)")
        if let update = context.updateBaselineCommand { lines.append("If intended, update the baseline: \(update)") }
        return lines.joined(separator: "\n")
    }

    static let maxRegionsInMessage = 5

    /// SwiftPM test target of a test file: the directory right below the last `Tests` folder.
    public static func testTarget(of testFile: String, packageRoot: URL?) -> String? {
        let components = URL(fileURLWithPath: testFile).pathComponents
        guard let index = components.lastIndex(of: "Tests"), index + 1 < components.count - 1 else { return nil }
        return components[index + 1]
    }

    /// "-[Module.Class testMethod]" or "Class.testMethod" -> "testMethod".
    public static func testMethod(fromXCTestName name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: "-[]"))
        if let space = trimmed.lastIndex(of: " ") { return String(trimmed[trimmed.index(after: space)...]) }
        if let dot = trimmed.lastIndex(of: ".") { return String(trimmed[trimmed.index(after: dot)...]) }
        return trimmed.isEmpty ? nil : trimmed
    }
}
