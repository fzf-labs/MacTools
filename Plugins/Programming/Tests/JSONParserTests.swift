import Combine
import XCTest
@testable import ProgrammingPlugin

final class JSONParserTests: XCTestCase {
    func testFormattingPreservesOrderRepeatedKeysNumberSpellingAndEscapes() throws {
        let source = #" { "z" : 123456789012345678901234567890 , "a" : [ true, null, "a\u00E9\/ b", -0.1E+25 ], "z" : {} } "#
        let document = try JSONParser.parse(source)
        let compact = try document.rendered(pretty: false)
        let pretty = try document.rendered(pretty: true)

        XCTAssertEqual(compact, #"{"z":123456789012345678901234567890,"a":[true,null,"a\u00E9\/ b",-0.1E+25],"z":{}}"#)
        XCTAssertTrue(pretty.contains("\n  \"a\": [\n    true,\n    null,"))
        XCTAssertEqual(try JSONParser.parse(pretty).rendered(pretty: false), compact)
        XCTAssertEqual(try JSONParser.parse("false").root.kind, .boolean)
    }

    func testSourcePositionFindsNodeAndItsUnambiguousPath() throws {
        let source = #"{"😀":[{"a.b":2}],"same":1,"s\u0061me":{"nested":3}}"#
        let document = try JSONParser.parse(source)
        let text = source as NSString
        let key = try XCTUnwrap(document.node(at: text.range(of: "a.b").location))
        XCTAssertEqual(text.substring(with: key.range), "2")
        XCTAssertEqual(try document.path(to: key), #"$["😀"][0]["a.b"]"#)
        let nested = try XCTUnwrap(document.node(at: text.range(of: "nested").location))
        XCTAssertNil(try document.path(to: nested))
    }

    func testReportsFirstSyntaxErrorAtSourceLocation() throws {
        let source = "{\r\n  \"😀\": [true, ]\r\n}"
        XCTAssertThrowsError(try JSONParser.parse(source)) { error in
            let problem = error as? JSONParseError
            XCTAssertEqual(problem?.reason, .trailingComma)
            XCTAssertEqual(problem?.line, 2)
            XCTAssertEqual(problem?.column, 13)
            XCTAssertEqual(problem?.markedRange(in: source as NSString), (source as NSString).range(of: ","))
        }
        for invalid in ["01", "1e+", "[1,]", #"{"a":1,}"#, #""\u01Q0""#, #""\x""#, "true false", "NaN"] {
            XCTAssertThrowsError(try JSONParser.parse(invalid), invalid)
        }
    }

    func testDistinguishesCommonErrorsAndMarksCompleteCharacters() throws {
        let inputs: [(String, JSONParseError.Reason)] = [
            (#"{name: 1}"#, .expectedKey),
            (#"{"name" 1}"#, .expectedColon),
            (#"{"name": 💡}"#, .expectedValue),
            ("[1 2]", .expectedSeparator),
            ("[1\n", .unclosedContainer),
            (#""\x""#, .invalidString),
            ("true false", .trailingContent)
        ]
        for (input, reason) in inputs {
            XCTAssertThrowsError(try JSONParser.parse(input)) { error in
                let diagnostic = error as? JSONParseError
                XCTAssertEqual(diagnostic?.reason, reason, input)
                if reason == .unclosedContainer {
                    XCTAssertNil(diagnostic?.markedRange(in: input as NSString))
                    XCTAssertEqual(diagnostic?.line, 2)
                }
                if reason == .expectedValue {
                    XCTAssertEqual(diagnostic?.markedRange(in: input as NSString),
                                   (input as NSString).range(of: "💡"))
                }
            }
        }
    }

    func testHonorsUTF8SizeAndNestingLimits() throws {
        let nested = String(repeating: "[", count: JSONParser.maximumDepth)
            + "null" + String(repeating: "]", count: JSONParser.maximumDepth)
        XCTAssertNoThrow(try JSONParser.parse(nested))
        XCTAssertThrowsError(try JSONParser.parse("[" + nested + "]")) { error in
            XCTAssertEqual((error as? JSONParseError)?.reason, .nestingTooDeep)
        }

        let oversized = "\"" + String(repeating: "😀", count: JSONParser.maximumBytes / 4) + "\""
        XCTAssertThrowsError(try JSONParser.parse(oversized)) { error in
            XCTAssertEqual((error as? JSONParseError)?.reason, .inputTooLarge)
        }
    }

    @MainActor
    func testLatestDraftWinsDuringRapidEdits() async {
        let session = JSONEditorSession()
        let validated = XCTestExpectation(description: "Latest draft parsed")
        let observation = session.$validation.sink { validation in
            if case let .valid(document) = validation {
                XCTAssertEqual(document.source, #"{"latest":true}"#)
                validated.fulfill()
            }
        }
        session.edit(#"{"old":false}"#)
        session.edit("{")
        session.edit(#"{"latest":true}"#)
        await fulfillment(of: [validated], timeout: 5)
        withExtendedLifetime(observation) {}
        session.edit("{")
        XCTAssertNil(session.document)
        session.reset()
        XCTAssertFalse(session.hasText)
    }
}
