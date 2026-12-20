import AppKit
import PixelDiff
import SwiftUI
import XCTest

/// Appearance used to render views for snapshots.
public enum SnapshotAppearance: String, Sendable {
    case light
    case dark

    var appearanceName: NSAppearance.Name {
        switch self {
        case .light: .aqua
        case .dark: .darkAqua
        }
    }
}

/// Offscreen rendering with a fixed scale and appearance, independent of the attached display.
public enum SnapshotRenderer {
    public static let defaultScale: CGFloat = 1
    static let bitsPerSample = 8
    static let samplesPerPixel = 4

    @MainActor
    public static func image(of view: NSView, appearance: SnapshotAppearance, scale: CGFloat = defaultScale) throws -> CGImage {
        guard let nsAppearance = NSAppearance(named: appearance.appearanceName) else {
            throw PixelDiffError.imageConversionFailed("appearance \(appearance.rawValue) unavailable")
        }
        try validate(scale)
        view.appearance = nsAppearance
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        // Int(exactly:) instead of Int(_:): a NaN or huge size would trap and kill the test run.
        guard let width = Int(exactly: (size.width * scale).rounded()),
              let height = Int(exactly: (size.height * scale).rounded()),
              width > 0, height > 0,
              let blank = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: bitsPerSample,
                  samplesPerPixel: samplesPerPixel, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                  bytesPerRow: 0, bitsPerPixel: 0
              ),
              let rep = blank.retagging(with: .sRGB)
        else { throw PixelDiffError.imageConversionFailed("could not create a bitmap of \(size) at scale \(scale) for the view") }
        rep.size = size
        nsAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        guard let image = rep.cgImage else { throw PixelDiffError.imageConversionFailed("could not read the view bitmap") }
        return image
    }

    @MainActor
    public static func image<Content: View>(of content: Content, appearance: SnapshotAppearance, scale: CGFloat = defaultScale) throws -> CGImage {
        try validate(scale)
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let renderer = ImageRenderer(content: content.environment(\.colorScheme, scheme))
        renderer.scale = scale
        guard let image = renderer.cgImage else { throw PixelDiffError.imageConversionFailed("ImageRenderer produced no image") }
        return image
    }

    static func validate(_ scale: CGFloat) throws {
        guard scale.isFinite, scale > 0 else { throw PixelDiffError.invalidOptions("scale must be finite and > 0, got \(scale)") }
    }
}

extension XCTestCase {
    /// Renders `view` offscreen and compares it with its baseline.
    @MainActor
    public func assertSnapshot(
        of view: NSView, named name: String, appearance: SnapshotAppearance = .light,
        scale: CGFloat = SnapshotRenderer.defaultScale, options: CompareOptions = CompareOptions(),
        format: DiffOutputFormat? = nil, baselinePolicy: SnapshotVerifier.BaselinePolicy = .automatic,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        takeRenderedSnapshot(name, appearance, scale, options, format, baselinePolicy, file, line) {
            try SnapshotRenderer.image(of: view, appearance: appearance, scale: scale) }
    }

    /// Renders a SwiftUI view with `ImageRenderer` and compares it with its baseline.
    @MainActor
    public func assertSnapshot<Content: View>(
        of view: Content, named name: String, appearance: SnapshotAppearance = .light,
        scale: CGFloat = SnapshotRenderer.defaultScale, options: CompareOptions = CompareOptions(),
        format: DiffOutputFormat? = nil, baselinePolicy: SnapshotVerifier.BaselinePolicy = .automatic,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        takeRenderedSnapshot(name, appearance, scale, options, format, baselinePolicy, file, line) {
            try SnapshotRenderer.image(of: view, appearance: appearance, scale: scale) }
    }

    @MainActor
    private func takeRenderedSnapshot(
        _ name: String,
        _ appearance: SnapshotAppearance,
        _ scale: CGFloat,
        _ options: CompareOptions,
        _ format: DiffOutputFormat?,
        _ baselinePolicy: SnapshotVerifier.BaselinePolicy,
        _ file: StaticString,
        _ line: UInt,
        render: () throws -> CGImage
    ) {
        do {
            let image = try render()
            try verify(
                PixelImage(cgImage: image), name: name, appearance: appearance.rawValue,
                scale: Double(scale), options: options, format: format,
                baselinePolicy: baselinePolicy, file: file, line: line
            )
        } catch {
            XCTFail("Snapshot '\(name)' could not be taken: \(error)", file: file, line: line)
        }
    }

    /// Compares an image with its baseline.
    public func assertSnapshot(
        of image: NSImage,
        named name: String,
        options: CompareOptions = CompareOptions(),
        format: DiffOutputFormat? = nil,
        baselinePolicy: SnapshotVerifier.BaselinePolicy = .automatic,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            XCTFail("Snapshot '\(name)': the NSImage has no bitmap representation", file: file, line: line)
            return
        }
        assertSnapshot(of: cgImage, named: name, options: options, format: format, baselinePolicy: baselinePolicy, file: file, line: line)
    }

    /// Compares an image with its baseline.
    public func assertSnapshot(
        of image: CGImage,
        named name: String,
        options: CompareOptions = CompareOptions(),
        format: DiffOutputFormat? = nil,
        baselinePolicy: SnapshotVerifier.BaselinePolicy = .automatic,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            try verify(PixelImage(cgImage: image), name: name, appearance: nil, scale: nil, options: options, format: format, baselinePolicy: baselinePolicy, file: file, line: line)
        } catch {
            XCTFail("Snapshot '\(name)' failed: \(error)", file: file, line: line)
        }
    }

    private func verify(
        _ actual: PixelImage, name: String, appearance: String?, scale: Double?, options: CompareOptions,
        format: DiffOutputFormat?, baselinePolicy: SnapshotVerifier.BaselinePolicy, file: StaticString, line: UInt
    ) throws {
        let environment = ProcessInfo.processInfo.environment
        let resolvedFormat = try DiffOutputFormat.resolve(parameter: format, cliValue: nil, environment: environment)
        let testFile = "\(file)"
        let className = String(describing: type(of: self))
        let location = SnapshotVerifier.location(testFile: testFile, className: className, name: name, environment: environment)
        let target = SnapshotVerifier.testTarget(of: testFile, packageRoot: location.packageRoot)
        let method = SnapshotVerifier.testMethod(fromXCTestName: self.name)
        let filter = [target, className].compactMap { $0 }.joined(separator: ".") + (method.map { "/\($0)" } ?? "")
        let rerun = "swift test --filter \(ArtifactWriter.shellQuote(filter))"
        let context = ComparisonContext(
            target: target,
            className: className,
            name: name,
            file: SnapshotVerifier.displayPath(URL(fileURLWithPath: testFile), packageRoot: location.packageRoot),
            line: Int(line),
            baselinePath: SnapshotVerifier.displayPath(location.baseline, packageRoot: location.packageRoot),
            rerunCommand: rerun,
            updateBaselineCommand: "\(SnapshotEnvironment.recordKey)=1 \(rerun)",
            appearance: appearance,
            scale: scale
        )
        let outcome = try SnapshotVerifier.verify(
            actual: actual, location: location, options: options, format: resolvedFormat, context: context,
            baselinePolicy: baselinePolicy, environment: environment
        )
        switch outcome {
        case .matched:
            break
        case let .recorded(baseline, wasMissing):
            let why = wasMissing ? "no baseline existed" : "\(SnapshotEnvironment.recordKey) is set"
            print("pixel-diff: recorded \(baseline.path) (\(why))")
        case let .failed(message, _), let .blocked(message, _):
            XCTFail(message, file: file, line: line)
        }
    }
}
