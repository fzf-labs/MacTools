import XCTest
@testable import ProgrammingPlugin

final class JSONPathQueryTests: XCTestCase {
    private let source = #"{"data":{"items":[{"id":9007199254740993,"name":"你"},{"id":2,"name":"好"}]},"a.b":{"quote'key":true}}"#

    func testExtractsFieldsAndKeepsLargeNumberTokens() throws {
        let result = try JSONPathQuery.evaluate(source, path: "$.data.items[*].id")
        XCTAssertEqual(try JSONParser.parse(result).rendered(pretty: false), "[9007199254740993,2]")
        XCTAssertEqual(try JSONPathQuery.evaluate(source, path: "$..name", lines: true), "你\n好")
        XCTAssertEqual(try JSONPathQuery.evaluate(source, path: "$.data.items[-1].id", lines: true), "2")
        XCTAssertEqual(try JSONPathQuery.evaluate(source, path: "$.missing"), "[]")
    }

    func testQuotedKeysRootAndWildcard() throws {
        XCTAssertEqual(try JSONPathQuery.evaluate(source, path: #"$['a.b']["quote'key"]"#, lines: true), "true")
        XCTAssertEqual(try JSONPathQuery.evaluate(source, path: #"$['a.b']['quote\'key']"#, lines: true), "true")
        XCTAssertEqual(try JSONPathQuery.evaluate("[1,2]", path: "$.*", lines: true), "1\n2")
        XCTAssertEqual(try JSONPathQuery.evaluate("null", path: "$", lines: true), "null")
    }

    func testRejectsUnsupportedOrMalformedQueriesAndDuplicateKeys() {
        for path in ["data", "$.", "$[", "$[?(@.id)]", "$[0:2]", "$[0,1]", "$[-9223372036854775808]", "$..", "$[\"a\"", "$[+1]"] {
            XCTAssertThrowsError(try JSONPathQuery.evaluate(source, path: path), path)
        }
        XCTAssertThrowsError(try JSONPathQuery.evaluate(#"{"x":1,"x":2}"#, path: "$.x"))
    }
}
