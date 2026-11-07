import Combine
import XCTest
@testable import ProgrammingPlugin

final class JWTCodecSessionTests: XCTestCase {
    @MainActor
    func testTokenChangesAutomaticallyDecodeRecoverAndClear() async throws {
        let session = JWTCodecSession()
        let token = "eyJhbGciOiJub25lIn0.e30."
        let decoded = expectation(description: "Pasted token is decoded")
        let failed = expectation(description: "Invalid input replaces the previous result")
        let recovered = expectation(description: "Corrected input is decoded")
        var decodedCount = 0
        let subscription = session.$state.sink { state in
            switch state {
            case .decoded(let inspection):
                XCTAssertEqual(inspection.algorithm, "none")
                decodedCount += 1
                (decodedCount == 1 ? decoded : recovered).fulfill()
            case .failed(let failure):
                XCTAssertEqual(failure, .invalidToken)
                failed.fulfill()
            default:
                break
            }
        }
        defer { subscription.cancel() }

        session.token = token
        await fulfillment(of: [decoded], timeout: 5)
        session.token = "incomplete"
        guard case .decoding = session.state else { return XCTFail("Changed input must clear stale results.") }
        await fulfillment(of: [failed], timeout: 5)
        session.token = "discarded input"
        session.token = "Bearer \(token)"
        await fulfillment(of: [recovered], timeout: 5)
        session.token = "another pending input"
        session.reset()
        guard case .empty = session.state else { return XCTFail("Clearing input must clear the result.") }
    }

    func testJSONPresentationRetainsNumbersEscapesAndNestedValues() throws {
        let source = #"{"sub":"A\"B","number":922337203685477580812345678912345678912,"ratio":1.2300e+4,"roles":["reader",{"name":"admin"}],"empty":{}}"#
        let document = try JWTJSONDocument(validatedSource: source)
        XCTAssertEqual(document.field("sub")?.value, "A\"B")
        XCTAssertEqual(document.field("number")?.rawValue, "922337203685477580812345678912345678912")
        XCTAssertTrue(document.formatted.contains("1.2300e+4"))
        XCTAssertTrue(document.formatted.contains(#""sub": "A\"B""#))
        XCTAssertEqual(document.field("roles")?.formattedValue, "[\n  \"reader\",\n  {\n    \"name\": \"admin\"\n  }\n]")
        XCTAssertEqual(document.field("empty")?.formattedValue, "{}")
        XCTAssertEqual(document.fields.map(\.key), ["sub", "number", "ratio", "roles", "empty"])
    }

    func testClaimDatesRequireNumericValuesInTheDisplayableRange() throws {
        let document = try JWTJSONDocument(validatedSource: #"{"exp":1700000000.5,"iat":true,"nbf":"1700000000","huge":1e99}"#)
        XCTAssertEqual(document.field("exp")?.date, Date(timeIntervalSince1970: 1700000000.5))
        XCTAssertNil(document.field("iat")?.date)
        XCTAssertNil(document.field("nbf")?.date)
        XCTAssertNil(document.field("huge")?.date)
    }
}
