import Foundation

/// Hand-written argument parsing for the `pixeldiff` CLI (no third-party dependency).
public enum CLICommand: Equatable, Sendable {
    case compare(CompareArguments)
    case summary(directory: String)
    case help
    case version
}

public struct CompareArguments: Equatable, Sendable {
    public var expected: String
    public var actual: String
    public var outputDirectory: String
    /// Raw `--format` value; resolved together with the environment.
    public var format: String?
    public var options: CompareOptions
    public var always: Bool
    public var name: String?
    public var timing: Bool
}

public enum CLIExitCode: Int32, Sendable {
    case pass = 0
    case fail = 1
    case inputError = 2
}

public struct CLIUsageError: Error, Equatable, CustomStringConvertible {
    public var description: String
}

public enum CLIParser {
    public static let usage = """
    Usage:
      pixeldiff compare <expected.png> <actual.png> --out <dir> [options]
      pixeldiff summary <dir>
      pixeldiff --version | --help

    Compare options:
      --format png|html|both   Diff output (default png; env PIXELDIFF_FORMAT)
      --threshold <0..1>       Per-pixel YIQ threshold (default 0.1)
      --max-diff-pixels <n>    Allowed differing pixels
      --max-diff-ratio <0..1>  Allowed differing share of the image
      --min-ssim <0..1>        Additional structural similarity gate
      --ignore x,y,w,h         Ignore a rectangle (repeatable)
      --merge-distance <n>     Merge clusters closer than n px (default 8)
      --max-regions <n>        Report at most n regions (default 64)
      --include-aa             Count antialiased pixels as differences
      --always                 Write artifacts even when the images match
      --name <name>            Name used in reports (default: actual file name)
      --timing                 Print timings to stderr

    Exit codes: 0 pass, 1 fail, 2 invalid input.
    """

    public static func parse(_ arguments: [String]) throws -> CLICommand {
        guard let first = arguments.first else { throw CLIUsageError(description: "missing command") }
        switch first {
        case "-h", "--help", "help": return .help
        case "--version", "version": return .version
        case "summary":
            guard arguments.count == 2 else { throw CLIUsageError(description: "summary expects exactly one directory") }
            return .summary(directory: arguments[1])
        case "compare": return try .compare(parseCompare(Array(arguments.dropFirst())))
        default: throw CLIUsageError(description: "unknown command '\(first)'")
        }
    }

    static func parseCompare(_ arguments: [String]) throws -> CompareArguments {
        var positional: [String] = []
        var out: String?
        var format: String?
        var options = CompareOptions()
        var always = false
        var name: String?
        var timing = false
        var index = 0
        func value(_ flag: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw CLIUsageError(description: "\(flag) needs a value") }
            return arguments[index]
        }
        func number<T: LosslessStringConvertible>(_ flag: String, as _: T.Type) throws -> T {
            let text = try value(flag)
            guard let parsed = T(text) else { throw CLIUsageError(description: "\(flag): '\(text)' is not a valid number") }
            return parsed
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--out", "-o": out = try value(argument)
            case "--format": format = try value(argument)
            case "--threshold": options.threshold = try number(argument, as: Double.self)
            case "--max-diff-pixels": options.maxDiffPixels = try number(argument, as: Int.self)
            case "--min-ssim": options.minimumSSIM = try number(argument, as: Double.self)
            case "--max-diff-ratio": options.maxDiffRatio = try number(argument, as: Double.self)
            case "--merge-distance": options.mergeDistance = try number(argument, as: Int.self)
            case "--max-regions": options.maxRegions = try number(argument, as: Int.self)
            case "--ignore":
                let text = try value(argument)
                guard let rect = PixelRect(parsing: text) else { throw CLIUsageError(description: "--ignore expects x,y,w,h, got '\(text)'") }
                options.ignoreRegions.append(rect)
            case "--include-aa": options.ignoreAntialiasing = false
            case "--always": always = true
            case "--name": name = try value(argument)
            case "--timing": timing = true
            default:
                if argument.hasPrefix("-"), argument.count > 1 { throw CLIUsageError(description: "unknown option '\(argument)'") }
                positional.append(argument)
            }
            index += 1
        }
        guard positional.count == expectedPositionals else {
            throw CLIUsageError(description: "compare expects <expected.png> <actual.png>, got \(positional.count) path(s)")
        }
        guard let out else { throw CLIUsageError(description: "compare needs --out <dir>") }
        if let format, DiffOutputFormat(parsing: format) == nil {
            throw CLIUsageError(description: "unknown --format '\(format)'; expected png, html or both")
        }
        do { try PixelDiff.validate(options) } catch { throw CLIUsageError(description: "\(error)") }
        return CompareArguments(
            expected: positional[0], actual: positional[1], outputDirectory: out, format: format,
            options: options, always: always, name: name, timing: timing
        )
    }

    private static let expectedPositionals = 2
}
