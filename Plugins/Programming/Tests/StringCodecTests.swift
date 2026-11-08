import XCTest
@testable import ProgrammingPlugin

final class StringCodecTests: XCTestCase {
    func testStringAndUnicodeRoundTripsIncludingSurrogatePairs() throws {
        let input = "你好 😀\n\t\"a\"\\path/"
        let escaped = try StringCodec.convert(input, operation: .escape)
        XCTAssertEqual(try StringCodec.convert(escaped, operation: .unescape), input)
        let unicode = try StringCodec.convert(input, operation: .unicodeEncode)
        XCTAssertTrue(unicode.contains("\\uD83D\\uDE00"))
        XCTAssertEqual(try StringCodec.convert(unicode, operation: .unicodeDecode), input)
        XCTAssertEqual(try StringCodec.convert(#"\n\u4F60"#, operation: .unicodeDecode), #"\n你"#)
        XCTAssertEqual(try StringCodec.convert(#"\\u4F60"#, operation: .unescape), #"\u4F60"#)
    }

    func testRejectsInvalidEscapesWithoutProducingPartialResults() {
        for value in [#"\x41"#, #"\uZZZZ"#, #"\uD800"#, #"\uDC00"#, #"\uD800\u0041"#, "\\"] {
            XCTAssertThrowsError(try StringCodec.convert(value, operation: .unescape), value)
        }
    }

    func testHTMLNamedNumericAndSingleLayerDecoding() throws {
        XCTAssertEqual(try StringCodec.convert("<&\"'你好>", operation: .htmlEncode), "&lt;&amp;&quot;&#39;你好&gt;")
        XCTAssertEqual(try StringCodec.convert("&amp;lt;&nbsp;&euro;&#x1F600;&#20320;&unknown;", operation: .htmlDecode), "&lt;\u{A0}€😀你&unknown;")
        XCTAssertEqual(try StringCodec.convert("&&amp; &bad &lt;", operation: .htmlDecode), "&& &bad <")
        XCTAssertEqual(try StringCodec.convert("&NotEqualTilde;", operation: .htmlDecode), "\u{2242}\u{338}")
        for value in ["&#xD800;", "&#1114112;", "&#0;", "&#xZZ;"] {
            XCTAssertThrowsError(try StringCodec.convert(value, operation: .htmlDecode))
        }
        XCTAssertThrowsError(try StringCodec.convert(String(repeating: "a", count: 1_048_577), operation: .escape))
    }
}
