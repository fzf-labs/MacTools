import XCTest
@testable import ProgrammingPlugin

final class IdentifierCaseTests: XCTestCase {
    func testSplitsSeparatorsCamelCaseAndAcronyms() {
        let lines = "user_name\nURLCodec\nuserID\nhello world\nxml-http-request\n\n..."
        XCTAssertEqual(
            IdentifierCase.convert(lines, to: .camel),
            "userName\nurlCodec\nuserId\nhelloWorld\nxmlHttpRequest\n\n..."
        )
        XCTAssertEqual(
            IdentifierCase.convert(lines, to: .pascal),
            "UserName\nUrlCodec\nUserId\nHelloWorld\nXmlHttpRequest\n\n..."
        )
        XCTAssertEqual(
            IdentifierCase.convert(lines, to: .snake),
            "user_name\nurl_codec\nuser_id\nhello_world\nxml_http_request\n\n..."
        )
        XCTAssertEqual(
            IdentifierCase.convert(lines, to: .kebab),
            "user-name\nurl-codec\nuser-id\nhello-world\nxml-http-request\n\n..."
        )
        XCTAssertEqual(
            IdentifierCase.convert(lines, to: .constant),
            "USER_NAME\nURL_CODEC\nUSER_ID\nHELLO_WORLD\nXML_HTTP_REQUEST\n\n..."
        )
    }

    func testKeepsASingleAcronymTogetherUntilAWordFollows() {
        XCTAssertEqual(IdentifierCase.convertLine("XMLHttpRequest", to: .snake), "xml_http_request")
        XCTAssertEqual(IdentifierCase.convertLine("alreadyHTTP", to: .constant), "ALREADY_HTTP")
        XCTAssertEqual(IdentifierCase.convertLine("sha256", to: .camel), "sha256")
    }

    func testRejectsOversizedInput() {
        let oversized = String(repeating: "a", count: IdentifierCase.maximumBytes + 1)
        XCTAssertNil(IdentifierCase.convert(oversized, to: .camel))
    }
}
