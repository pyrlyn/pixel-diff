import Foundation

/// Who produced a comparison, used for the agent report and its commands.
public struct ComparisonContext: Sendable {
    public var target: String?
    public var className: String?
    public var name: String
    public var file: String?
    public var line: Int?
    /// Path of the baseline image as shown in reports.
    public var baselinePath: String
    public var rerunCommand: String?
    public var updateBaselineCommand: String?
    public var appearance: String?
    public var scale: Double?

    public init(
        target: String? = nil, className: String? = nil, name: String, file: String? = nil, line: Int? = nil,
        baselinePath: String, rerunCommand: String? = nil, updateBaselineCommand: String? = nil,
        appearance: String? = nil, scale: Double? = nil
    ) {
        self.target = target
        self.className = className
        self.name = name
        self.file = file
        self.line = line
        self.baselinePath = baselinePath
        self.rerunCommand = rerunCommand
        self.updateBaselineCommand = updateBaselineCommand
        self.appearance = appearance
        self.scale = scale
    }
}

/// Files written for one comparison.
public struct ArtifactPaths: Equatable, Sendable {
    public var directory: URL
    public var expected: URL?
    public var actual: URL
    public var diffPNG: URL?
    public var diffHTML: URL?
    public var report: URL
    public var reportMarkdown: URL
    public var coreResult: URL?
}

/// Writes diff artifacts and agent reports.
public enum ArtifactWriter {
    public enum FileName {
        public static let expected = "expected.png"
        public static let actual = "actual.png"
        public static let diffPNG = "diff.png"
        public static let diffHTML = "diff.html"
        public static let heatmap = "heatmap.png"
        public static let report = "agent-report.json"
        public static let reportMarkdown = "agent-report.md"
        public static let coreResult = "result.json"
        public static let crops = "crops"
    }

    /// Regions beyond this count get no crop images (they are still listed).
    public static let maxCroppedRegions = 16

    /// Writes artifacts for a finished comparison into `directory` (created if needed).
    /// Only files owned by pixel-diff are replaced; other files in the directory are kept.
    @discardableResult
    public static func write(
        comparison: Comparison,
        expected: PixelImage,
        actual: PixelImage,
        options: CompareOptions,
        format: DiffOutputFormat,
        context: ComparisonContext,
        directory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> ArtifactPaths {
        let fm = FileManager.default
        try prepare(directory)
        let title = [context.className, context.name].compactMap { $0 }.joined(separator: "/")
        var paths = ArtifactPaths(
            directory: directory,
            expected: directory.appendingPathComponent(FileName.expected),
            actual: directory.appendingPathComponent(FileName.actual),
            report: directory.appendingPathComponent(FileName.report),
            reportMarkdown: directory.appendingPathComponent(FileName.reportMarkdown),
            coreResult: directory.appendingPathComponent(FileName.coreResult)
        )
        try expected.pngData(compression: .fast).write(to: paths.expected!, options: .atomic)
        try actual.pngData(compression: .fast).write(to: paths.actual, options: .atomic)
        if format.includesPNG {
            let url = directory.appendingPathComponent(FileName.diffPNG)
            try comparison.diffPNG(title: title).write(to: url, options: .atomic)
            paths.diffPNG = url
        }
        if format.includesHTML {
            let url = directory.appendingPathComponent(FileName.diffHTML)
            try comparison.diffHTML(title: title).write(to: url, options: .atomic)
            paths.diffHTML = url
        }
        if options.minimumSSIM != nil {
            try comparison.heatmapPNG().write(to: directory.appendingPathComponent(FileName.heatmap), options: .atomic)
        }
        try comparison.coreJSON(title: title).write(to: paths.coreResult!, options: .atomic)

        let result = comparison.result
        var regions: [AgentReport.Region] = []
        let cropDirectory = directory.appendingPathComponent(FileName.crops)
        for (index, region) in result.regions.enumerated() {
            var crops: AgentReport.Crops?
            if index < maxCroppedRegions {
                try fm.createDirectory(at: cropDirectory, withIntermediateDirectories: true)
                func crop(_ source: CropSource, _ suffix: String) throws -> String {
                    let name = "\(FileName.crops)/region-\(region.id)-\(suffix).png"
                    try comparison.cropPNG(regionIndex: index, source: source)
                        .write(to: directory.appendingPathComponent(name), options: .atomic)
                    return name
                }
                crops = try AgentReport.Crops(expected: crop(.expected, "expected"), actual: crop(.actual, "actual"), diff: crop(.diff, "diff"))
            }
            regions.append(AgentReport.region(region, canvas: result.canvasSize, crops: crops))
        }

        let report = AgentReport(
            schemaVersion: AgentReport.currentSchemaVersion,
            tool: .init(name: toolName, version: PixelDiff.version),
            test: .init(target: context.target, className: context.className, name: context.name, file: context.file, line: context.line),
            status: result.passed ? .pass : .fail,
            reason: result.reason,
            paths: .init(
                baseline: context.baselinePath,
                expected: FileName.expected,
                actual: FileName.actual,
                diffPNG: paths.diffPNG == nil ? nil : FileName.diffPNG,
                diffHTML: paths.diffHTML == nil ? nil : FileName.diffHTML,
                report: FileName.report,
                reportMarkdown: FileName.reportMarkdown,
                coreResult: FileName.coreResult,
                heatmap: options.minimumSSIM == nil ? nil : FileName.heatmap
            ),
            environment: AgentReport.environment(appearance: context.appearance, scale: context.scale, processEnvironment: environment),
            options: optionsInfo(options, format: format),
            result: .init(
                passed: result.passed,
                diffPixels: result.diffPixels,
                diffRatio: AgentReport.round(result.diffRatio),
                antialiasedPixels: result.antialiasedPixels,
                ignoredPixels: result.ignoredPixels,
                regionCount: result.regions.count,
                omittedRegions: result.omittedRegions,
                expectedSize: result.expectedSize,
                actualSize: result.actualSize,
                ssim: result.structuralSimilarity?.score,
                ssimSamples: result.structuralSimilarity?.samples
            ),
            regions: regions,
            actions: actions(context: context, paths: paths, directory: directory),
            hints: AgentReport.hints(for: result, reason: result.reason, canRecord: context.updateBaselineCommand != nil)
        )
        try report.jsonData().write(to: paths.report, options: .atomic)
        try Data(report.markdown().utf8).write(to: paths.reportMarkdown, options: .atomic)
        return paths
    }

    /// Writes the report for a missing baseline (only actual.png exists).
    @discardableResult
    public static func writeMissingBaseline(
        actual: PixelImage,
        options: CompareOptions,
        format: DiffOutputFormat,
        context: ComparisonContext,
        directory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        blocked: Bool = false
    ) throws -> ArtifactPaths {
        var context = context
        if blocked { context.updateBaselineCommand = nil }
        try prepare(directory)
        let paths = ArtifactPaths(
            directory: directory,
            actual: directory.appendingPathComponent(FileName.actual),
            report: directory.appendingPathComponent(FileName.report),
            reportMarkdown: directory.appendingPathComponent(FileName.reportMarkdown)
        )
        try actual.pngData(compression: .fast).write(to: paths.actual, options: .atomic)
        let size = PixelSize(width: actual.width, height: actual.height)
        let report = AgentReport(
            schemaVersion: AgentReport.currentSchemaVersion,
            tool: .init(name: toolName, version: PixelDiff.version),
            test: .init(target: context.target, className: context.className, name: context.name, file: context.file, line: context.line),
            status: blocked ? .blocked : .fail,
            reason: .missingBaseline,
            paths: .init(
                baseline: context.baselinePath, expected: nil, actual: FileName.actual, diffPNG: nil, diffHTML: nil,
                report: FileName.report, reportMarkdown: FileName.reportMarkdown, coreResult: nil
            ),
            environment: AgentReport.environment(appearance: context.appearance, scale: context.scale, processEnvironment: environment),
            options: optionsInfo(options, format: format),
            result: .init(
                passed: false, diffPixels: blocked ? 0 : actual.width * actual.height, diffRatio: blocked ? 0 : 1, antialiasedPixels: 0, ignoredPixels: 0,
                regionCount: 0, omittedRegions: 0, expectedSize: nil, actualSize: size
            ),
            regions: [],
            actions: actions(context: context, paths: paths, directory: directory),
            hints: blocked ? ["Review actual.png separately. The baseline is read-only."] : AgentReport.hints(for: nil, reason: .missingBaseline)
        )
        try report.jsonData().write(to: paths.report, options: .atomic)
        try Data(report.markdown().utf8).write(to: paths.reportMarkdown, options: .atomic)
        return paths
    }

    /// Removes artifacts of an earlier run for the same comparison (only pixel-diff's own files).
    public static func clean(_ directory: URL) {
        let fm = FileManager.default
        let names = [FileName.expected, FileName.actual, FileName.diffPNG, FileName.diffHTML, FileName.report,
                     FileName.reportMarkdown, FileName.coreResult, FileName.crops, FileName.heatmap]
        for name in names { try? fm.removeItem(at: directory.appendingPathComponent(name)) }
        if let contents = try? fm.contentsOfDirectory(atPath: directory.path), contents.isEmpty {
            try? fm.removeItem(at: directory)
        }
    }

    static let toolName = "pixel-diff"

    private static func prepare(_ directory: URL) throws {
        clean(directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func optionsInfo(_ options: CompareOptions, format: DiffOutputFormat) -> AgentReport.OptionsInfo {
        .init(
            threshold: AgentReport.round(options.threshold),
            ignoreAntialiasing: options.ignoreAntialiasing,
            maxDiffPixels: options.maxDiffPixels,
            maxDiffRatio: options.maxDiffRatio.map(AgentReport.round),
            minimumSSIM: options.minimumSSIM,
            mergeDistance: options.mergeDistance,
            maxRegions: options.maxRegions,
            ignoreRegions: options.ignoreRegions,
            format: format
        )
    }

    private static func actions(context: ComparisonContext, paths: ArtifactPaths, directory: URL) -> [AgentReport.Action] {
        var actions: [AgentReport.Action] = []
        if let rerun = context.rerunCommand {
            actions.append(.init(kind: .rerun, command: rerun, description: "Rerun this comparison after fixing the code"))
        }
        if let update = context.updateBaselineCommand {
            actions.append(.init(kind: .updateBaseline, command: update, description: "Accept the actual image as the new baseline (only if the change is intended)"))
        }
        if let html = paths.diffHTML {
            actions.append(.init(kind: .openDiff, command: "open \(shellQuote(html.path))", description: "Inspect the interactive diff"))
        } else if let png = paths.diffPNG {
            actions.append(.init(kind: .openDiff, command: "open \(shellQuote(png.path))", description: "Inspect the diff image"))
        }
        return actions
    }

    /// Quotes a string for POSIX shells when needed.
    public static func shellQuote(_ text: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-=+:,@%^"))
        if !text.isEmpty, text.unicodeScalars.allSatisfy(safe.contains) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
