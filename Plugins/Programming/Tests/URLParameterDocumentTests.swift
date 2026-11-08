import XCTest
@testable import ProgrammingPlugin

final class URLParameterDocumentTests: XCTestCase {
    func testRoundTripKeepsRepeatedEmptyAndFlagParametersAndFragment() throws {
        let source = "https://example.com/a%2Fb?x=1&x=2&empty=&flag&&=value#part%20one"
        var document = try URLParameterDocument.parse(source, form: false)
        XCTAssertEqual(document.parameters.map(\.name), ["x", "x", "empty", "flag", "", ""])
        XCTAssertEqual(try document.rendered(form: false), source)
        document.parameters[1].value = "你好 +&="
        document.parameters.remove(at: 3)
        let edited = try URLParameterDocument.parse(document.rendered(form: false), form: false)
        XCTAssertEqual(edited.parameters[1].value, "你好 +&=")
        XCTAssertEqual(edited.prefix, "https://example.com/a%2Fb")
        XCTAssertEqual(edited.fragment, "#part%20one")
    }

    func testPlusModesAndAddingToAnAddressWithoutQuery() throws {
        XCTAssertEqual(try URLParameterDocument.parse("q=a+b", form: true).parameters[0].value, "a b")
        XCTAssertEqual(try URLParameterDocument.parse("?q=a+b", form: false).parameters[0].value, "a+b")
        var document = try URLParameterDocument.parse("https://example.com/path#frag", form: true)
        document.parameters.append(.init(name: "q", value: "a b+", hasEquals: false))
        XCTAssertEqual(try document.rendered(form: true), "https://example.com/path?q=a+b%2B#frag")
        for source in ["", "?", "https://example.com/?", "?flag&flag=&"] {
            XCTAssertEqual(try URLParameterDocument.parse(source, form: false).rendered(form: false), source)
        }
    }

    func testRejectsMalformedEncodingInsteadOfLosingParameters() {
        for input in ["x=%", "x=%FF", "https://?a=1", "x=1\ny=2"] {
            XCTAssertThrowsError(try URLParameterDocument.parse(input, form: true), input)
        }
    }

    @MainActor
    func testParameterDraftSurvivesCodecChangesAndClearsOnClose() throws {
        let draft = URLCodecDraft()
        draft.input = "?q=old"
        draft.parameters.document = try .parse(draft.input, form: true)
        draft.parameters.parsedInput = draft.input
        draft.parameters.document.parameters[0].value = "edited"
        draft.chooseMode(.uri)
        draft.direction = .decode
        XCTAssertEqual(try draft.parameters.document.rendered(form: true), "?q=edited")
        draft.discard()
        XCTAssertTrue(draft.parameters.document.parameters.isEmpty)
        XCTAssertNil(draft.parameters.parsedInput)
        XCTAssertNil(draft.parameters.failure)
    }

}
