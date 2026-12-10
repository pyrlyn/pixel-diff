import Foundation

/// Machine-readable report written next to every failing comparison (agent-report.json).
///
/// It lists every differing region with coordinates, kind, colors and a one-line description,
/// plus ready-to-run commands, so a coding agent can fix the code or update the baseline without
/// looking at images. The JSON Schema is in docs/agent-report.schema.json. Output is
/// deterministic: keys are sorted, floats are rounded, and nothing depends on the clock.
public struct AgentReport: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var tool: Tool
    public var test: TestInfo
    public var status: Status
    public var reason: FailureReason
    public var paths: Paths
    public var environment: EnvironmentInfo
    public var options: OptionsInfo
    public var result: ResultInfo
    public var regions: [Region]
    public var actions: [Action]
    public var hints: [String]

    public enum Status: String, Codable, Sendable {
        case pass
        case fail
        case blocked
    }

    public struct Tool: Codable, Equatable, Sendable {
        public var name: String
        public var version: String
    }

    public struct TestInfo: Codable, Equatable, Sendable {
        /// SwiftPM test target (module), when known.
        public var target: String?
        public var className: String?
        public var name: String
        public var file: String?
        public var line: Int?
    }

    /// Artifact paths are relative to the report directory; `baseline` is relative to the
    /// package root when it lies inside it.
    public struct Paths: Codable, Equatable, Sendable {
        public var baseline: String
        public var expected: String?
        public var actual: String
        public var diffPNG: String?
        public var diffHTML: String?
        public var report: String
        public var reportMarkdown: String
        public var coreResult: String?
        public var heatmap: String? = nil
    }

    public struct EnvironmentInfo: Codable, Equatable, Sendable {
        public var os: String
        public var architecture: String
        public var ci: Bool
        public var appearance: String?
        public var scale: Double?
    }

    public struct OptionsInfo: Codable, Equatable, Sendable {
        public var threshold: Double
        public var ignoreAntialiasing: Bool
        public var maxDiffPixels: Int?
        public var maxDiffRatio: Double?
        public var minimumSSIM: Double? = nil
        public var mergeDistance: Int
        public var maxRegions: Int
        public var ignoreRegions: [PixelRect]
        public var format: DiffOutputFormat
    }

    public struct ResultInfo: Codable, Equatable, Sendable {
        public var passed: Bool
        public var diffPixels: Int
        public var diffRatio: Double
        public var antialiasedPixels: Int
        public var ignoredPixels: Int
        public var regionCount: Int
        public var omittedRegions: Int
        public var expectedSize: PixelSize?
        public var actualSize: PixelSize
        public var ssim: Double? = nil
        public var ssimSamples: UInt64? = nil
    }

    public struct NormalizedRect: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
    }

    public struct Crops: Codable, Equatable, Sendable {
        public var expected: String
        public var actual: String
        public var diff: String
    }

    public struct Region: Codable, Equatable, Sendable {
        /// Matches the numbers drawn on diff.png and diff.html.
        public var id: Int
        public var kind: DiffKind
        public var confidence: Double
        public var bbox: PixelRect
        public var bboxNormalized: NormalizedRect
        public var pixelCount: Int
        public var areaRatio: Double
        public var colorExpected: String
        public var colorActual: String
        public var deltaE: Double
        public var dx: Int?
        public var dy: Int?
        public var scaleX: Double?
        public var scaleY: Double?
        public var sizeExpected: PixelSize?
        public var sizeActual: PixelSize?
        public var countsAsFailure: Bool
        public var description: String
        public var crops: Crops?
    }

    public enum ActionKind: String, Codable, Sendable {
        case rerun
        case updateBaseline
        case openDiff
    }

    public struct Action: Codable, Equatable, Sendable {
        public var kind: ActionKind
        public var command: String
        public var description: String
    }
}

extension AgentReport {
    static let decimalPlaces = 6

    /// Rounds to `decimalPlaces` so the JSON stays short and stable.
    static func round(_ value: Double) -> Double {
        let scale = pow(10, Double(decimalPlaces))
        let rounded = (value * scale).rounded() / scale
        return rounded == 0 ? 0 : rounded
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Pretty, key-sorted JSON with a trailing newline.
    public func jsonData() throws -> Data {
        var data = try AgentReport.encoder().encode(self)
        data.append(0x0A)
        return data
    }

    static func environment(appearance: String?, scale: Double?, processEnvironment: [String: String]) -> EnvironmentInfo {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
            let architecture = "arm64"
        #elseif arch(x86_64)
            let architecture = "x86_64"
        #else
            let architecture = "unknown"
        #endif
        return EnvironmentInfo(
            os: "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            architecture: architecture,
            ci: SnapshotEnvironment.isCI(processEnvironment),
            appearance: appearance,
            scale: scale
        )
    }

    static func region(_ r: DiffRegion, canvas: PixelSize, crops: Crops?) -> Region {
        let width = Double(max(canvas.width, 1))
        let height = Double(max(canvas.height, 1))
        let isShift = r.kind == .shift
        let hasScale = r.kind == .resize || r.kind == .sizeMismatch
        return Region(
            id: r.id,
            kind: r.kind,
            confidence: round(r.confidence),
            bbox: r.bounds,
            bboxNormalized: NormalizedRect(
                x: round(Double(r.bounds.x) / width),
                y: round(Double(r.bounds.y) / height),
                width: round(Double(r.bounds.width) / width),
                height: round(Double(r.bounds.height) / height)
            ),
            pixelCount: r.pixelCount,
            areaRatio: round(r.areaRatio),
            colorExpected: r.colorExpected.hex,
            colorActual: r.colorActual.hex,
            deltaE: round(r.deltaE),
            dx: isShift ? r.dx : nil,
            dy: isShift ? r.dy : nil,
            scaleX: hasScale ? round(r.scaleX) : nil,
            scaleY: hasScale ? round(r.scaleY) : nil,
            sizeExpected: hasScale ? r.sizeExpected : nil,
            sizeActual: hasScale ? r.sizeActual : nil,
            countsAsFailure: r.countsAsFailure,
            description: r.description,
            crops: crops
        )
    }

    /// Fact-based hints derived only from the regions (no guessing about the code base).
    static func hints(for result: CompareResult?, reason: FailureReason, canRecord: Bool = true) -> [String] {
        var hints: [String] = []
        if reason == .missingBaseline {
            hints.append("No baseline exists. Review actual.png; if it is correct, run the updateBaseline action to record it.")
            return hints
        }
        guard let result else { return hints }
        if reason == .structuralSimilarity {
            hints.append("The structural similarity gate failed or no comparable unmasked pixels remain. Review the heatmap and the approved baseline.")
        }
        for r in result.regions {
            let b = r.bounds
            let at = "region \(r.id) at (\(b.x), \(b.y)) size \(b.width)x\(b.height)"
            switch r.kind {
            case .colorChange:
                hints.append("Only the color changed in \(at): \(r.colorExpected.hex) -> \(r.colorActual.hex). Look for a changed color, asset, tint or appearance (light/dark) value.")
            case .contentAdded:
                hints.append("New content (\(r.colorActual.hex)) appeared in \(at). Look for a view or element that is now visible or newly added.")
            case .contentRemoved:
                hints.append("Content (\(r.colorExpected.hex)) disappeared in \(at). Look for a view that is hidden, removed or clipped.")
            case .shift:
                hints.append("Content moved by (\(r.dx), \(r.dy)) px in \(at). Look for changed padding, spacing, alignment or frame origin.")
            case .resize:
                hints.append("Content changed size from \(r.sizeExpected.width)x\(r.sizeExpected.height) to \(r.sizeActual.width)x\(r.sizeActual.height) px near (\(b.x), \(b.y)). Look for changed frame, font size or intrinsic content size.")
            case .shapeChange:
                hints.append("The shape changed in \(at). Look for changed paths, corner radius, text or icons.")
            case .antialiasOnly:
                hints.append("Only antialiased edge pixels differ in \(at); this is usually rendering noise and does not fail with ignoreAntialiasing.")
            case .sizeMismatch:
                hints.append("The rendered image size changed from \(result.expectedSize.width)x\(result.expectedSize.height) to \(result.actualSize.width)x\(result.actualSize.height). Check the view size and backing scale factor.")
            }
        }
        if result.omittedRegions > 0 {
            hints.append("\(result.omittedRegions) smaller region(s) were omitted; raise maxRegions to list them.")
        }
        if !result.passed && canRecord {
            hints.append("If the change is intended, run the updateBaseline action; otherwise fix the code and run the rerun action.")
        }
        return hints
    }

    /// Short Markdown rendering (agent-report.md).
    public func markdown() -> String {
        var lines: [String] = []
        let title = [test.className, test.name].compactMap { $0 }.joined(separator: "/")
        lines.append("# pixel-diff: \(status.rawValue.uppercased()) \(title)")
        lines.append("")
        let percent = result.diffRatio * AgentReport.percent
        lines.append("- Reason: \(reason.rawValue); \(result.diffPixels) px differ (\(String(format: "%.4f", percent))%), threshold \(options.threshold)")
        if let minimum = options.minimumSSIM {
            let score = result.ssim.map { String(format: "%.6f", $0) } ?? "unavailable"
            lines.append("- Structural similarity (SSIM): \(score); required minimum \(minimum)")
        }
        let expected = result.expectedSize.map { "\($0.width)x\($0.height)" } ?? "missing"
        lines.append("- Expected \(expected), actual \(result.actualSize.width)x\(result.actualSize.height)")
        let diffs = [paths.diffPNG, paths.diffHTML, paths.heatmap].compactMap { $0 }
        if !diffs.isEmpty { lines.append("- Diff: " + diffs.map { "`\($0)`" }.joined(separator: ", ")) }
        lines.append("- Baseline: `\(paths.baseline)`")
        if !regions.isEmpty {
            lines.append("")
            lines.append("| # | kind | bbox x,y,w,h | pixels | expected -> actual | details |")
            lines.append("|---|------|--------------|--------|--------------------|---------|")
            for r in regions {
                var details = "deltaE \(String(format: "%.1f", r.deltaE))"
                if let dx = r.dx, let dy = r.dy { details = "dx \(dx), dy \(dy)" }
                if r.kind == .resize, let from = r.sizeExpected, let to = r.sizeActual {
                    details = "\(from.width)x\(from.height) -> \(to.width)x\(to.height)"
                }
                if !r.countsAsFailure { details += " (not counted)" }
                let b = r.bbox
                lines.append("| \(r.id) | \(r.kind.rawValue) | \(b.x),\(b.y),\(b.width),\(b.height) | \(r.pixelCount) | \(r.colorExpected) -> \(r.colorActual) | \(details) |")
            }
            lines.append("")
            for r in regions { lines.append("\(r.id). \(r.description)") }
        }
        if !actions.isEmpty {
            lines.append("")
            lines.append("## Actions")
            for a in actions { lines.append("- \(a.description): `\(a.command)`") }
        }
        if !hints.isEmpty {
            lines.append("")
            lines.append("## Hints")
            for h in hints { lines.append("- \(h)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static let percent = 100.0
}
