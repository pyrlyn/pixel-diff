import XCTest
@testable import PixelDiff

final class OutputFormatTests: XCTestCase {
    func testDefaultIsPNG() throws {
        XCTAssertEqual(try DiffOutputFormat.resolve(environment: [:]), .png)
        XCTAssertEqual(try DiffOutputFormat.resolve(environment: ["PIXELDIFF_FORMAT": "  "]), .png)
    }

    func testPriorityParameterThenCLIThenEnvironment() throws {
        let env = ["PIXELDIFF_FORMAT": "html"]
        XCTAssertEqual(try DiffOutputFormat.resolve(environment: env), .html)
        XCTAssertEqual(try DiffOutputFormat.resolve(cliValue: "both", environment: env), .both)
        XCTAssertEqual(try DiffOutputFormat.resolve(parameter: .png, cliValue: "both", environment: env), .png)
        XCTAssertEqual(try DiffOutputFormat.resolve(parameter: .html, environment: [:]), .html)
    }

    func testParsingIsCaseInsensitive() {
        XCTAssertEqual(DiffOutputFormat(parsing: "HTML"), .html)
        XCTAssertEqual(DiffOutputFormat(parsing: " Both\n"), .both)
        XCTAssertNil(DiffOutputFormat(parsing: "svg"))
    }

    func testUnknownValuesAreErrors() {
        XCTAssertThrowsError(try DiffOutputFormat.resolve(cliValue: "svg", environment: [:])) { error in
            XCTAssertEqual(error as? PixelDiffError, .unknownOutputFormat("svg", source: "--format"))
        }
        XCTAssertThrowsError(try DiffOutputFormat.resolve(environment: ["PIXELDIFF_FORMAT": "jpeg"])) { error in
            XCTAssertEqual(error as? PixelDiffError, .unknownOutputFormat("jpeg", source: "PIXELDIFF_FORMAT"))
        }
    }

    func testIncludes() {
        XCTAssertTrue(DiffOutputFormat.png.includesPNG)
        XCTAssertFalse(DiffOutputFormat.png.includesHTML)
        XCTAssertFalse(DiffOutputFormat.html.includesPNG)
        XCTAssertTrue(DiffOutputFormat.both.includesPNG && DiffOutputFormat.both.includesHTML)
    }
}
