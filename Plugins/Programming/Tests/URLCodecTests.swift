import XCTest
@testable import ProgrammingPlugin

final class URLCodecTests: XCTestCase {
    func testMatchesJavaScriptEncoders() {
        XCTAssertEqual(URLCodec.encode("a b~!*'()", mode: .component), "a%20b~!*'()")
        XCTAssertEqual(URLCodec.encode("a b~!*'()", mode: .form), "a+b%7E%21*%27%28%29")
        XCTAssertEqual(
            URLCodec.encode("https://example.com/a b?q=你好&x=1+2#frag", mode: .uri),
            "https://example.com/a%20b?q=%E4%BD%A0%E5%A5%BD&x=1+2#frag"
        )
        XCTAssertEqual(URLCodec.encode(" ", mode: .component), "%20")
        XCTAssertEqual(URLCodec.encode(" ", mode: .form), "+")
        XCTAssertEqual(URLCodec.encode(" a ", mode: .form), "+a+")
        XCTAssertEqual(URLCodec.encode("\n", mode: .component), "%0A")
        XCTAssertEqual(URLCodec.encode("\r\n", mode: .uri), "%0D%0A")
    }

    func testRoundTripPreservesText() {
        let samples = [
            "plain",
            "a b",
            "你好",
            "😀",
            "a+b&c=d?",
            "line\nbreak\r\n",
            "~!*'();/?:@&=+$,#[]{}",
            "100%",
            " ",
            "％",
            "\u{0}e\u{301}+%/𝄞",
        ]
        for mode in URLCodecMode.allCases {
            for sample in samples {
                let encoded = URLCodec.encode(sample, mode: mode)
                XCTAssertEqual(URLCodec.decode(encoded, mode: mode).map { Array($0.utf8) },
                               Array(sample.utf8), "\(mode.rawValue) \(sample)")
            }
        }
    }

    func testDecodeLeavesLiteralTextAndHonorsPlusOnlyForForms() {
        XCTAssertEqual(URLCodec.decode("你%20好", mode: .component), "你 好")
        XCTAssertEqual(URLCodec.decode("%2f", mode: .component), "/")
        XCTAssertEqual(URLCodec.decode("%2F", mode: .uri), "/")
        XCTAssertEqual(URLCodec.decode("a+b%20c", mode: .form), "a b c")
        XCTAssertEqual(URLCodec.decode("a+b%20c", mode: .component), "a+b c")
        XCTAssertEqual(URLCodec.decode("a+b%20c", mode: .uri), "a+b c")
        XCTAssertEqual(URLCodec.decode("%25", mode: .component), "%")
    }

    func testDecodePreservesLiteralGraphemesAndOnlyConsumesOneEscapeLayer() {
        for mode in URLCodecMode.allCases {
            let input = "%\u{301}41+\u{301}e\u{301}"
            XCTAssertEqual(URLCodec.decode(input, mode: mode).map { Array($0.utf8) }, Array(input.utf8))
            XCTAssertNil(URLCodec.decode("%4\u{301}", mode: mode))
            XCTAssertEqual(URLCodec.decode("\u{0}%252B%2B", mode: mode), "\u{0}%2B+")
        }
    }

    func testDecodeConsumesLeadingByteOrderMarkInLiteralAndEscapedInput() {
        for mode in URLCodecMode.allCases {
            XCTAssertEqual(URLCodec.decode("\u{FEFF}文字", mode: mode), "文字")
            XCTAssertEqual(URLCodec.decode("%EF%BB%BFvalue", mode: mode), "value")
            XCTAssertEqual(URLCodec.decode("before\u{FEFF}after", mode: mode), "before\u{FEFF}after")
        }
    }

    func testRejectsIncompleteOrInvalidSequences() {
        let samples = ["%", "%2", "%ZZ", "%2G", "%C0%80", "%ED%A0%80", "%80", "%C3", "ok%"]
        for sample in samples {
            XCTAssertNil(URLCodec.decode(sample, mode: .component), sample)
            XCTAssertEqual(
                URLCodec.convert(sample, mode: .component, direction: .decode),
                .invalid,
                sample
            )
        }
        XCTAssertFalse(URLCodec.containsPercentEscape("100%"))
        XCTAssertFalse(URLCodec.containsPercentEscape("%2"))
        XCTAssertTrue(URLCodec.containsPercentEscape("%20"))
        XCTAssertTrue(URLCodec.containsPercentEscape("a%2Fb"))
    }

    func testEmptyAndOversizedInput() {
        XCTAssertEqual(URLCodec.convert("", mode: .uri, direction: .encode), .empty)
        XCTAssertEqual(URLCodec.convert("", mode: .form, direction: .decode), .empty)
        XCTAssertEqual(URLCodec.convert(" ", mode: .component, direction: .encode), .value("%20"))

        let oversized = String(repeating: "a", count: URLCodec.maximumBytes + 5)
        XCTAssertEqual(URLCodec.limited(oversized).utf8.count, URLCodec.maximumBytes + 1)
        XCTAssertEqual(
            URLCodec.convert(oversized, mode: .component, direction: .encode),
            .tooLarge
        )
        XCTAssertEqual(URLCodec.limited("short"), "short")
    }

    func testOversizedPasteStopsOnTheFirstUTF8BoundaryAboveTheLimit() {
        let prefix = String(repeating: "é", count: URLCodec.maximumBytes / 2)
        for scalar in ["b", "é", "界", "🦊", "\u{301}"] {
            let firstOverLimit = prefix + scalar
            let result = URLCodec.limited(firstOverLimit + "extra text")
            XCTAssertTrue(result.utf8.elementsEqual(firstOverLimit.utf8))
            XCTAssertEqual(URLCodec.convert(result, mode: .component, direction: .encode), .tooLarge)
        }
    }

    @MainActor
    func testPasteOfPercentEncodingSwitchesToDecode() {
        let draft = URLCodecDraft()
        draft.input = "a%20b"
        draft.inputChanged(from: "", to: "a%20b")
        XCTAssertEqual(draft.direction, .decode)
        XCTAssertEqual(draft.outcome, .value("a b"))

        draft.discard()
        draft.input = "a b"
        draft.inputChanged(from: "", to: "a b")
        XCTAssertEqual(draft.direction, .encode)
        XCTAssertEqual(draft.outcome, .value("a%20b"))

        draft.input = "a%20b"
        draft.inputChanged(from: "a", to: "a%20b")
        XCTAssertEqual(draft.direction, .encode)
        XCTAssertEqual(draft.suggestion, .decode)

        draft.direction = .decode
        draft.inputChanged(from: "", to: "a%20b")
        XCTAssertEqual(draft.direction, .decode)
        XCTAssertNotEqual(draft.suggestion, .decode)
    }

    @MainActor
    func testSwapAndNestedDecode() {
        let draft = URLCodecDraft()
        draft.input = "a b"
        draft.swap()
        XCTAssertEqual(draft.direction, .decode)
        XCTAssertEqual(draft.input, "a%20b")
        XCTAssertEqual(draft.outcome, .value("a b"))

        draft.direction = .decode
        draft.input = "%"
        draft.swap()
        XCTAssertEqual(draft.input, "%")
        XCTAssertEqual(draft.direction, .decode)
        XCTAssertEqual(draft.outcome, .invalid)

        draft.input = "a%2520b"
        XCTAssertEqual(draft.outcome, .value("a%20b"))
        XCTAssertTrue(draft.canDecodeAnotherLayer)
        draft.decodeAnotherLayer()
        XCTAssertEqual(draft.input, "a%20b")
        XCTAssertEqual(draft.outcome, .value("a b"))
        XCTAssertFalse(draft.canDecodeAnotherLayer)
    }

    @MainActor
    func testDraftResetsAndTrimsOnlyTrailingNewlines() {
        let draft = URLCodecDraft()
        draft.mode = .form
        draft.direction = .decode
        draft.input = "a\r\n\n"
        XCTAssertTrue(draft.endsWithNewline)
        draft.removeTrailingNewlines()
        XCTAssertEqual(draft.input, "a")
        XCTAssertFalse(draft.endsWithNewline)
        draft.input = "hello\r\n"
        XCTAssertTrue(draft.endsWithNewline)
        draft.removeTrailingNewlines()
        XCTAssertEqual(draft.input, "hello")

        draft.chooseMode(.uri)
        XCTAssertFalse(draft.modeFollowsPaste)
        draft.input = " +"
        draft.mode = .uri
        draft.discard()
        XCTAssertEqual(draft.input, "")
        XCTAssertEqual(draft.mode, .component)
        XCTAssertEqual(draft.direction, .encode)
        XCTAssertTrue(draft.modeFollowsPaste)
        XCTAssertEqual(draft.outcome, .empty)
    }

    @MainActor
    func testEmptyPasteKeepsAnAddressAndDropsOneTrailingNewline() {
        let draft = URLCodecDraft()
        let address = "https://example.com/search?q=你好 world\r\n"
        draft.input = address
        draft.inputChanged(from: "", to: address)
        XCTAssertEqual(draft.input, "https://example.com/search?q=你好 world")
        XCTAssertEqual(draft.mode, .uri)
        XCTAssertEqual(draft.direction, .encode)
        XCTAssertEqual(
            draft.outcome,
            .value("https://example.com/search?q=%E4%BD%A0%E5%A5%BD%20world")
        )

        draft.discard()
        let query = "q=你好&lang=zh"
        draft.input = query
        draft.inputChanged(from: "", to: query)
        XCTAssertEqual(draft.mode, .uri)
        XCTAssertEqual(draft.outcome, .value("q=%E4%BD%A0%E5%A5%BD&lang=zh"))

        draft.discard()
        draft.input = "a=b"
        draft.inputChanged(from: "", to: "a=b")
        XCTAssertEqual(draft.mode, .component)
        XCTAssertEqual(draft.outcome, .value("a%3Db"))

        draft.discard()
        draft.input = "\n"
        draft.inputChanged(from: "", to: "\n")
        XCTAssertEqual(draft.input, "\n")
    }

    @MainActor
    func testChosenModeOffersAddressEncodingInsteadOfReplacingIt() {
        let draft = URLCodecDraft()
        draft.chooseMode(.form)
        let address = "https://example.com/a b"
        draft.input = address
        draft.inputChanged(from: "", to: address)
        XCTAssertEqual(draft.mode, .form)
        XCTAssertEqual(draft.direction, .encode)
        XCTAssertEqual(draft.suggestion, .address)

        let encoded = "https://example.com/?q=%E4%BD%A0"
        draft.discard()
        draft.input = encoded
        draft.inputChanged(from: "", to: encoded)
        XCTAssertEqual(draft.direction, .decode)
        XCTAssertEqual(draft.mode, .component)
        XCTAssertNotEqual(draft.suggestion, .address)
        XCTAssertEqual(draft.outcome, .value("https://example.com/?q=你"))
    }
}
