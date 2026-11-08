import XCTest
@testable import ProgrammingPlugin

final class JSONStructuralDiffTests: XCTestCase {
    func testIgnoresObjectOrderEscapingAndEquivalentNumbersWithoutRounding() throws {
        XCTAssertTrue(try JSONStructuralDiff.compare(
            #"{"a":1,"b":"你","c":-0,"n":1e999999999999999999999999}"#,
            #"{"n":10e999999999999999999999998,"c":0.0,"b":"\u4f60","a":1.00}"#
        ).isEmpty)
        let changes = try JSONStructuralDiff.compare("9007199254740992", "9007199254740993")
        XCTAssertEqual(changes, [.init(path: "$", before: "9007199254740992", after: "9007199254740993")])
    }

    func testReportsAddsRemovesTypesAndArrayChangesByPath() throws {
        let changes = try JSONStructuralDiff.compare(#"{"a":[1,2],"old":null,"type":true}"#, #"{"a":[1,3,4],"new":false,"type":"true"}"#)
        XCTAssertEqual(changes, [
            .init(path: #"$["a"][1]"#, before: "2", after: "3"),
            .init(path: #"$["a"][2]"#, before: nil, after: "4"),
            .init(path: #"$["old"]"#, before: "null", after: nil),
            .init(path: #"$["type"]"#, before: "true", after: #""true""#),
            .init(path: #"$["new"]"#, before: nil, after: "false"),
        ])
    }

    func testRejectsInvalidOrAmbiguousDocuments() {
        for source in [#"{"a":1,"\u0061":2}"#, #"{"a":}"#, #""\uD800""#] {
            XCTAssertThrowsError(try JSONStructuralDiff.compare(source, "{}"))
        }
    }
}
