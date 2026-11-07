import XCTest
@testable import ProgrammingPlugin

final class JWTCodecTests: XCTestCase {
    func testSigningMatchesIndependentHMACVectorsAndPreservesClaims() throws {
        let payload = #"{"sub":"测试","number":922337203685477580812345678912345678912}"#
        let key = String(repeating: "k", count: 64)
        let vectors = [
            ("HS256", "oSTgQxiOeRZoha9gZIQM-RJmME42wKORc26VyV_HwGY"),
            ("HS384", "CW_eEd0hSXjFb3f71_HdsmBFB-m1LlRXeq_A67d03kAlPJxVyCLx7LrmvzooYLT6"),
            ("HS512", "fFTIjAvSFB3ISD-PrDm1SpaIwQmj2QnCdMw5A9h07x99GXaU-4bQ8mDIKI07thXQg50Y_d7MFmN9DzFlhepejw")
        ]
        for (algorithm, signature) in vectors {
            let header = #"{"alg":"\#(algorithm)"}"#
            let token = try JWTCodec.sign(header: header, payload: payload, secret: key)
            XCTAssertEqual(token.split(separator: ".").last.map(String.init), signature)
            let decoded = try JWTCodec.decode(" \n\(token)\n")
            XCTAssertEqual(decoded.header, header)
            XCTAssertEqual(decoded.payload, payload)
        }
    }

    func testDecodeDistinguishesUnsecuredAndMalformedTokens() throws {
        let unsecured = "eyJhbGciOiJub25lIn0.e30."
        XCTAssertEqual(try JWTCodec.decode(unsecured).payload, "{}")
        XCTAssertThrowsError(try JWTCodec.decode(unsecured + "AA")) {
            XCTAssertEqual($0 as? JWTCodec.Failure, .invalidToken)
        }
        XCTAssertThrowsError(try JWTCodec.decode("eyJhbGciOiJub25lIn0.e30=.")) {
            XCTAssertEqual($0 as? JWTCodec.Failure, .invalidPayload)
        }
        XCTAssertThrowsError(try JWTCodec.decode("one.two.three.four.five")) {
            XCTAssertEqual($0 as? JWTCodec.Failure, .encryptedToken)
        }
    }

    func testSigningRejectsShortKeysAndInvalidJSON() throws {
        let header = #"{"alg":"HS256"}"#
        let shortKey = String(repeating: "k", count: 31)
        XCTAssertThrowsError(try JWTCodec.sign(header: header, payload: "{}", secret: shortKey)) {
            XCTAssertEqual($0 as? JWTCodec.Failure, .shortSecret(32))
        }

        let key = shortKey + "k"
        for payload in ["[]", #"{"items":[1, ]}"#] {
            XCTAssertThrowsError(try JWTCodec.sign(header: header, payload: payload, secret: key)) {
                XCTAssertEqual($0 as? JWTCodec.Failure, .invalidPayload)
            }
        }
        XCTAssertThrowsError(try JWTCodec.sign(header: #"{"alg":"none"}"#, payload: "{}", secret: key)) {
            XCTAssertEqual($0 as? JWTCodec.Failure, .unsupportedHeader)
        }
        let payload = #"{"example":",]"}"#
        let token = try JWTCodec.sign(header: header, payload: payload, secret: key)
        XCTAssertEqual(try JWTCodec.decode(token).payload, payload)
    }
}
