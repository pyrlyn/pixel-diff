import Foundation

/// Which diff artifacts are written. PNG is the default.
public enum DiffOutputFormat: String, Codable, Sendable, CaseIterable {
    /// Expected | Actual | Diff composite image (default).
    case png
    /// Self-contained interactive HTML viewer with zoom.
    case html
    /// Both files.
    case both

    public static let `default`: DiffOutputFormat = .png

    /// Environment variable that selects the format when no parameter or flag is given.
    public static let environmentKey = "PIXELDIFF_FORMAT"

    public var includesPNG: Bool { self != .html }
    public var includesHTML: Bool { self != .png }

    /// Case-insensitive parse of "png", "html" or "both".
    public init?(parsing text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let format = DiffOutputFormat(rawValue: value) else { return nil }
        self = format
    }

    /// Resolves the effective format with the priority parameter > CLI flag > environment > default.
    /// Unknown CLI or environment values throw instead of being ignored; an empty environment
    /// value counts as unset.
    public static func resolve(
        parameter: DiffOutputFormat? = nil,
        cliValue: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> DiffOutputFormat {
        if let parameter { return parameter }
        if let cliValue {
            guard let format = DiffOutputFormat(parsing: cliValue) else {
                throw PixelDiffError.unknownOutputFormat(cliValue, source: "--format")
            }
            return format
        }
        if let env = environment[environmentKey], !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let format = DiffOutputFormat(parsing: env) else {
                throw PixelDiffError.unknownOutputFormat(env, source: environmentKey)
            }
            return format
        }
        return .default
    }
}
