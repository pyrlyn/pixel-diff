import Foundation
import PixelDiff

@main
struct PixelDiffCommand {
    static func main() {
        exit(run(Array(CommandLine.arguments.dropFirst())).rawValue)
    }

    static func run(_ arguments: [String]) -> CLIExitCode {
        let command: CLICommand
        do {
            command = try CLIParser.parse(arguments)
        } catch {
            printError("pixeldiff: \(error)\n\n\(CLIParser.usage)")
            return .inputError
        }
        switch command {
        case .help:
            print(CLIParser.usage)
            return .pass
        case .version:
            print("pixeldiff \(PixelDiff.version)")
            return .pass
        case let .summary(directory):
            do {
                let root = URL(fileURLWithPath: directory)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                    printError("pixeldiff: \(directory) is not a directory")
                    return .inputError
                }
                guard let summary = try AgentSummary.write(root: root) else {
                    print("No agent reports found in \(directory)")
                    return .pass
                }
                print("\(summary.failed) of \(summary.total) comparison(s) failed; wrote \(root.appendingPathComponent(AgentSummary.markdownFileName).path)")
                return summary.failed > 0 ? .fail : .pass
            } catch {
                printError("pixeldiff: \(error)")
                return .inputError
            }
        case let .compare(args):
            return compare(args)
        }
    }

    static func compare(_ args: CompareArguments) -> CLIExitCode {
        let environment = ProcessInfo.processInfo.environment
        let clock = ContinuousClock()
        let start = clock.now
        let format: DiffOutputFormat
        let expected: PixelImage
        let actual: PixelImage
        do {
            format = try DiffOutputFormat.resolve(parameter: nil, cliValue: args.format, environment: environment)
            expected = try PixelImage.load(contentsOf: URL(fileURLWithPath: args.expected))
            actual = try PixelImage.load(contentsOf: URL(fileURLWithPath: args.actual))
        } catch {
            printError("pixeldiff: \(error)")
            return .inputError
        }
        let loaded = clock.now
        do {
            let comparison = try PixelDiff.compare(expected: expected, actual: actual, options: args.options)
            let compared = clock.now
            let result = comparison.result
            let directory = URL(fileURLWithPath: args.outputDirectory)
            let name = args.name ?? URL(fileURLWithPath: args.actual).deletingPathExtension().lastPathComponent
            var context = ComparisonContext(name: name, baselinePath: args.expected)
            context.rerunCommand = rerunCommand(args, format: format)
            context.updateBaselineCommand = "cp \(ArtifactWriter.shellQuote(args.actual)) \(ArtifactWriter.shellQuote(args.expected))"
            var paths: ArtifactPaths?
            if !result.passed || args.always {
                paths = try ArtifactWriter.write(
                    comparison: comparison, expected: expected, actual: actual, options: args.options,
                    format: format, context: context, directory: directory, environment: environment
                )
            }
            let written = clock.now
            report(result: result, paths: paths)
            if args.timing {
                printError("timing: load \(ms(start, loaded)) ms, compare \(ms(loaded, compared)) ms, artifacts \(ms(compared, written)) ms, total \(ms(start, written)) ms")
            }
            return result.passed ? .pass : .fail
        } catch {
            printError("pixeldiff: \(error)")
            return .inputError
        }
    }

    static func report(result: CompareResult, paths: ArtifactPaths?) {
        let percent = String(format: "%.4f", result.diffRatio * percentScale)
        print("\(result.passed ? "PASS" : "FAIL") \(result.reason.rawValue): \(result.diffPixels) px (\(percent)%), \(result.regions.count) region(s)")
        for region in result.regions {
            print("  #\(region.id) \(region.kind.rawValue) \(region.description)")
        }
        guard let paths else { return }
        if let png = paths.diffPNG { print("diff.png:  \(png.path)") }
        if let html = paths.diffHTML { print("diff.html: \(html.path)") }
        print("report:    \(paths.report.path)")
    }

    static func rerunCommand(_ args: CompareArguments, format: DiffOutputFormat) -> String {
        // Pin the resolved format so a different environment cannot change the artifacts.
        var parts = ["pixeldiff", "compare", args.expected, args.actual, "--out", args.outputDirectory, "--format", format.rawValue]
        let defaults = CompareOptions()
        if args.options.threshold != defaults.threshold { parts += ["--threshold", String(args.options.threshold)] }
        if let pixels = args.options.maxDiffPixels { parts += ["--max-diff-pixels", String(pixels)] }
        if let ratio = args.options.maxDiffRatio { parts += ["--max-diff-ratio", String(ratio)] }
        if let minimum = args.options.minimumSSIM { parts += ["--min-ssim", String(minimum)] }
        if args.options.mergeDistance != defaults.mergeDistance { parts += ["--merge-distance", String(args.options.mergeDistance)] }
        if args.options.maxRegions != defaults.maxRegions { parts += ["--max-regions", String(args.options.maxRegions)] }
        for r in args.options.ignoreRegions { parts += ["--ignore", "\(r.x),\(r.y),\(r.width),\(r.height)"] }
        if !args.options.ignoreAntialiasing { parts.append("--include-aa") }
        if args.always { parts.append("--always") }
        if let name = args.name { parts += ["--name", name] }
        if args.timing { parts.append("--timing") }
        return parts.map(ArtifactWriter.shellQuote).joined(separator: " ")
    }

    static let percentScale = 100.0
    static let millisecondsPerSecond = 1000.0
    static let attosecondsPerMillisecond = 1e15

    static func ms(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> String {
        let d = from.duration(to: to)
        let value = Double(d.components.seconds) * millisecondsPerSecond + Double(d.components.attoseconds) / attosecondsPerMillisecond
        return String(format: "%.1f", value)
    }

    static func printError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
