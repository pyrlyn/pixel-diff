import Foundation

/// Environment variables understood by pixel-diff.
public enum SnapshotEnvironment {
    /// "1" or "true": record (overwrite) baselines instead of comparing.
    public static let recordKey = "PIXELDIFF_RECORD"
    /// Diff output format: png (default), html or both.
    public static let formatKey = DiffOutputFormat.environmentKey
    /// Root directory for artifacts; default `build/pixeldiff` under the package root.
    public static let outputDirectoryKey = "PIXELDIFF_OUTPUT_DIR"
    /// "1" or "true": write artifacts for passing comparisons too.
    public static let alwaysKey = "PIXELDIFF_ALWAYS"
    /// Set by CI systems; a missing baseline fails instead of being recorded.
    public static let ciKey = "CI"

    public static let defaultOutputDirectory = "build/pixeldiff"

    static func flag(_ key: String, in environment: [String: String]) -> Bool {
        guard let value = environment[key]?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return ["1", "true", "yes"].contains(value)
    }

    public static func isRecording(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        flag(recordKey, in: environment)
    }

    public static func isCI(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        flag(ciKey, in: environment)
    }

    public static func writesAlways(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        flag(alwaysKey, in: environment)
    }
}
