import XCTest
@testable import ProgrammingPlugin

final class ProgrammingLauncherMatchTests: XCTestCase {
    func testRecognizesLauncherPayloadsAndRejectsSearchText() throws {
        let token = try JWTCodec.sign(
            header: #"{"alg":"HS256"}"#, payload: #"{"sub":"a"}"#, secret: String(repeating: "k", count: 32)
        )
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: token), "jwt")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "Bearer \(token)"), "jwt")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "a.b.c.d.e"), "jwt")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "https://example.com/path?q=1"), "url")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "a=1&b=2"), "url")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "0 9 * * 1-5"), "cron")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "1700000000"), "time")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "1700000000000"), "time")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: #"{"a":1}"#), "json")
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: "[1, 2]"), "json")
        let encoded = Data("hello world".utf8).base64EncodedString()
        XCTAssertEqual(ProgrammingLauncherMatch.toolID(for: encoded), "base64")

        XCTAssertNil(ProgrammingLauncherMatch.toolID(for: "json"))
        XCTAssertNil(ProgrammingLauncherMatch.toolID(for: "jwt"))
        XCTAssertNil(ProgrammingLauncherMatch.toolID(for: "12345"))
        XCTAssertNil(ProgrammingLauncherMatch.toolID(for: "what?"))
        XCTAssertNil(ProgrammingLauncherMatch.toolID(for: "Please open the json editor now"))
    }

    @MainActor
    func testSeedWritesTheClaimedDraft() {
        let session = JSONEditorSession()
        let jwt = JWTCodecDraft()
        let url = URLCodecDraft()
        let time = TimeConverterDraft()
        let cron = CronExpressionDraft()
        let base64 = Base64CodecDraft()
        var replaced: String?
        session.replaceEditorText = { replaced = $0 }

        ProgrammingLauncherSeed.apply(
            #"{"a":1}"#, toolID: "json", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(session.text, #"{"a":1}"#)
        XCTAssertEqual(replaced, #"{"a":1}"#)

        ProgrammingLauncherSeed.apply(
            "1700000000", toolID: "time", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(time.input, "1700000000")

        ProgrammingLauncherSeed.apply(
            "https://example.com", toolID: "url", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(url.input, "https://example.com")
        XCTAssertEqual(url.direction, .decode)
        XCTAssertEqual(url.mode, .uri)

        ProgrammingLauncherSeed.apply(
            "a=1", toolID: "url", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(url.mode, .component)

        ProgrammingLauncherSeed.apply(
            "0 9 * * *", toolID: "cron", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(cron.input, "0 9 * * *")

        let encoded = Data("hello world".utf8).base64EncodedString()
        ProgrammingLauncherSeed.apply(
            encoded, toolID: "base64", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(base64.input, encoded)
        XCTAssertEqual(base64.direction, .decode)
        XCTAssertEqual(base64.alphabet, .standard)

        ProgrammingLauncherSeed.apply(
            "header.payload.signature", toolID: "jwt", session: session, jwt: jwt, url: url, time: time, cron: cron, base64: base64
        )
        XCTAssertEqual(jwt.mode, .decode)
        XCTAssertEqual(jwt.session.token, "header.payload.signature")
    }
}
