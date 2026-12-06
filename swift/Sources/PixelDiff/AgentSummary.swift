import Foundation

/// Run-level index of every agent report under an artifact root
/// (agent-summary.json and agent-summary.md).
public struct AgentSummary: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var total: Int
    /// All non-passing reports, including blocked checks.
    public var failed: Int
    public var blocked: Int { entries.filter { $0.status == .blocked }.count }
    public var entries: [Entry]

    public struct Entry: Codable, Equatable, Sendable {
        public var test: String
        public var status: AgentReport.Status
        public var reason: FailureReason
        /// Path of agent-report.json relative to the summary.
        public var report: String
        public var regionCount: Int
        public var kinds: [DiffKind]
    }

    public static let jsonFileName = "agent-summary.json"
    public static let markdownFileName = "agent-summary.md"

    /// Scans `root` for agent reports and (re)writes both summary files. Returns nil when no
    /// report exists (stale summaries are removed).
    @discardableResult
    public static func write(root: URL) throws -> AgentSummary? {
        let fm = FileManager.default
        let jsonURL = root.appendingPathComponent(jsonFileName)
        let markdownURL = root.appendingPathComponent(markdownFileName)
        guard let summary = try collect(root: root) else {
            try? fm.removeItem(at: jsonURL)
            try? fm.removeItem(at: markdownURL)
            return nil
        }
        var data = try AgentReport.encoder().encode(summary)
        data.append(0x0A)
        try data.write(to: jsonURL, options: .atomic)
        try Data(summary.markdown().utf8).write(to: markdownURL, options: .atomic)
        return summary
    }

    public static func collect(root: URL) throws -> AgentSummary? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        let rootPath = root.standardizedFileURL.path
        var entries: [Entry] = []
        let decoder = JSONDecoder()
        for case let url as URL in enumerator where url.lastPathComponent == ArtifactWriter.FileName.report {
            guard let data = try? Data(contentsOf: url), let report = try? decoder.decode(AgentReport.self, from: data) else { continue }
            var relative = url.standardizedFileURL.path
            if relative.hasPrefix(rootPath + "/") { relative.removeFirst(rootPath.count + 1) }
            let kinds = Set(report.regions.map(\.kind)).sorted { $0.rawValue < $1.rawValue }
            let name = [report.test.className, report.test.name].compactMap { $0 }.joined(separator: "/")
            entries.append(Entry(test: name, status: report.status, reason: report.reason, report: relative, regionCount: report.regions.count, kinds: kinds))
        }
        guard !entries.isEmpty else { return nil }
        entries.sort { ($0.test, $0.report) < ($1.test, $1.report) }
        return AgentSummary(
            schemaVersion: AgentReport.currentSchemaVersion,
            total: entries.count,
            failed: entries.filter { $0.status != .pass }.count,
            entries: entries
        )
    }

    public func markdown() -> String {
        var lines = ["# pixel-diff summary: \(failed) of \(total) comparison(s) failed", ""]
        if blocked > 0 { lines.append("Includes \(blocked) blocked comparison(s).\n") }
        lines.append("| test | status | reason | regions | kinds | report |")
        lines.append("|------|--------|--------|---------|-------|--------|")
        for e in entries {
            let kinds = e.kinds.map(\.rawValue).joined(separator: ", ")
            lines.append("| \(Self.cell(e.test)) | \(e.status.rawValue) | \(e.reason.rawValue) | \(e.regionCount) | \(kinds) | `\(Self.cell(e.report))` |")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Escapes '|' so a test name or path cannot split a table cell.
    static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
    }
}
