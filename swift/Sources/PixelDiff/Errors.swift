import Foundation

public enum PixelDiffError: Error, Equatable, CustomStringConvertible {
    /// A core call failed; `message` is the core's status message.
    case core(status: Int32, message: String)
    case unknownOutputFormat(String, source: String)
    case imageConversionFailed(String)
    case fileNotFound(String)
    case invalidOptions(String)

    public var description: String {
        switch self {
        case let .core(status, message): "pixel-diff core error \(status): \(message)"
        case let .unknownOutputFormat(value, source):
            "Unknown diff output format '\(value)' from \(source); expected png, html or both"
        case let .imageConversionFailed(reason): "Image conversion failed: \(reason)"
        case let .fileNotFound(path): "File not found: \(path)"
        case let .invalidOptions(reason): "Invalid options: \(reason)"
        }
    }
}
