import AppKit
import PixelDiff
import PixelDiffXCTest
import SwiftUI
import XCTest

/// A small card drawn with AppKit, used as a usage example and to exercise rendering.
final class ExampleCardView: NSView {
    static let size = NSSize(width: 160, height: 100)
    private static let cornerRadius: CGFloat = 12
    private static let inset: CGFloat = 8
    private static let barHeight: CGFloat = 10
    private static let dotSize: CGFloat = 24

    var accent: NSColor

    init(accent: NSColor = .systemBlue) {
        self.accent = accent
        super.init(frame: NSRect(origin: .zero, size: Self.size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: Self.inset, dy: Self.inset)
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: card, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
        accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: card.minX + Self.inset * 2, y: card.maxY - Self.inset * 2 - Self.dotSize, width: Self.dotSize, height: Self.dotSize)).fill()
        NSColor.labelColor.setFill()
        NSRect(x: card.minX + Self.inset * 2, y: card.minY + Self.inset * 2, width: card.width / 2, height: Self.barHeight).fill()
    }
}

/// Usage examples with baselines recorded in __Snapshots__/ExampleSnapshotTests/.
final class ExampleSnapshotTests: XCTestCase {
    private enum Badge {
        static let spacing: CGFloat = 8
        static let dot: CGFloat = 12
        static let barWidth: CGFloat = 60
        static let barHeight: CGFloat = 8
        static let padding: CGFloat = 10
        static let backgroundOpacity = 0.2
    }

    @MainActor
    func testCardLight() {
        assertSnapshot(of: ExampleCardView(), named: "card-light", appearance: .light)
    }

    @MainActor
    func testCardDark() {
        assertSnapshot(of: ExampleCardView(), named: "card-dark", appearance: .dark)
    }

    @MainActor
    func testSwiftUIBadge() {
        let badge = HStack(spacing: Badge.spacing) {
            Circle().fill(Color.green).frame(width: Badge.dot, height: Badge.dot)
            Rectangle().fill(Color.primary).frame(width: Badge.barWidth, height: Badge.barHeight)
        }
        .padding(Badge.padding)
        .background(Color.gray.opacity(Badge.backgroundOpacity))
        assertSnapshot(of: badge, named: "badge", appearance: .light)
    }

    /// A deliberate regression: the accent color changes, so the comparison fails and the
    /// failure points at diff.png and the agent report.
    @MainActor
    func testChangedColorIsReported() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pixeldiff-example-\(UUID().uuidString)")
        let location = SnapshotVerifier.Location(
            baseline: dir.appendingPathComponent("baseline.png"),
            artifactDirectory: dir.appendingPathComponent("artifacts"),
            summaryRoot: dir
        )
        let context = ComparisonContext(className: "ExampleSnapshotTests", name: "accent", baselinePath: location.baseline.path)
        let original = try PixelImage(cgImage: SnapshotRenderer.image(of: ExampleCardView(accent: .systemBlue), appearance: .light))
        let changed = try PixelImage(cgImage: SnapshotRenderer.image(of: ExampleCardView(accent: .systemRed), appearance: .light))
        _ = try SnapshotVerifier.verify(actual: original, location: location, options: CompareOptions(), format: .png, context: context, environment: [:])
        let outcome = try SnapshotVerifier.verify(actual: changed, location: location, options: CompareOptions(), format: .png, context: context, environment: ["CI": "true"])
        guard case let .failed(message, artifacts) = outcome else { return XCTFail("expected a failure, got \(outcome)") }
        XCTAssertTrue(message.contains("diff.png"))
        XCTAssertNotNil(artifacts.diffPNG)
        let report = try JSONDecoder().decode(AgentReport.self, from: Data(contentsOf: artifacts.report))
        XCTAssertEqual(report.regions.first?.kind, .colorChange)
    }
}
