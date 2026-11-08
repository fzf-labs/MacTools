import XCTest
@testable import ProgrammingPlugin

final class RegexTesterTests: XCTestCase {
    func testReportsMatchesGroupsAndReplacement() {
        let outcome = RegexTester.evaluate(RegexRequest(
            pattern: #"(\w+)-(\d+)"#,
            subject: "id-7 and name-3",
            replacement: "$2:$1"
        ))
        guard case .value(let evaluation) = outcome else {
            return XCTFail("Expected matches")
        }
        XCTAssertEqual(evaluation.hits.map(\.text), ["id-7", "name-3"])
        XCTAssertEqual(evaluation.hits[0].captures.map(\.text), ["id", "7"])
        XCTAssertEqual(evaluation.replacement, "7:id and 3:name")
        XCTAssertFalse(evaluation.truncated)
    }

    func testOptionalGroupCanBeAbsent() {
        let outcome = RegexTester.evaluate(RegexRequest(
            pattern: #"a(b)?c"#,
            subject: "ac",
            replacement: nil
        ))
        guard case .value(let evaluation) = outcome else {
            return XCTFail("Expected a match")
        }
        XCTAssertEqual(evaluation.hits.count, 1)
        XCTAssertNil(evaluation.hits[0].captures[0].text)
        XCTAssertNil(evaluation.replacement)
    }

    func testOptionsEmptyInputAndInvalidPatterns() {
        XCTAssertEqual(RegexTester.evaluate(RegexRequest(pattern: "", subject: "a", replacement: nil)), .emptyPattern)
        XCTAssertEqual(RegexTester.evaluate(RegexRequest(pattern: "a", subject: "", replacement: nil)), .emptySubject)
        XCTAssertEqual(RegexTester.evaluate(RegexRequest(pattern: "[", subject: "a", replacement: nil)), .invalidPattern)
        XCTAssertEqual(
            RegexTester.evaluate(RegexRequest(
                pattern: String(repeating: "a", count: RegexTester.maximumPatternBytes + 1),
                subject: "a",
                replacement: nil
            )),
            .invalidPattern
        )
        XCTAssertEqual(
            RegexTester.evaluate(RegexRequest(
                pattern: "a",
                subject: String(repeating: "a", count: RegexTester.maximumSubjectBytes + 1),
                replacement: nil
            )),
            .tooLarge
        )

        let ignored = RegexTester.evaluate(RegexRequest(
            pattern: "cat",
            subject: "CAT",
            replacement: nil,
            caseInsensitive: true
        ))
        guard case .value(let match) = ignored else { return XCTFail("Expected a match") }
        XCTAssertEqual(match.hits.map(\.text), ["CAT"])

        let dotted = RegexTester.evaluate(RegexRequest(
            pattern: "a.c",
            subject: "a\nc",
            replacement: nil,
            dotMatchesLineSeparators: true
        ))
        guard case .value(let acrossLines) = dotted else { return XCTFail("Expected a match") }
        XCTAssertEqual(acrossLines.hits.map(\.text), ["a\nc"])
    }

    func testMatchCountIsCapped() {
        let outcome = RegexTester.evaluate(RegexRequest(
            pattern: "a",
            subject: String(repeating: "a", count: RegexTester.maximumMatches + 10),
            replacement: "-"
        ))
        guard case .value(let evaluation) = outcome else { return XCTFail("Expected matches") }
        XCTAssertEqual(evaluation.hits.count, RegexTester.maximumMatches)
        XCTAssertTrue(evaluation.truncated)
        XCTAssertNil(evaluation.replacement)
    }
}
