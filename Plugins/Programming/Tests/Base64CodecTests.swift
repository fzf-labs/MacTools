import XCTest
@testable import ProgrammingPlugin

final class Base64CodecTests: XCTestCase {
    func testKnownVectorsAndURLAlphabet() {
        XCTAssertEqual(Base64Codec.encode("hello", alphabet: .standard), "aGVsbG8=")
        XCTAssertEqual(Base64Codec.encode("hello", alphabet: .url), "aGVsbG8")
        XCTAssertEqual(Base64Codec.encode("f", alphabet: .standard), "Zg==")
        XCTAssertEqual(Base64Codec.encode("fo", alphabet: .url), "Zm8")
        XCTAssertEqual(Base64Codec.decode("aGVsbG8", alphabet: .standard), "hello")
        XCTAssertEqual(Base64Codec.decode("aGVsbG8=", alphabet: .url), "hello")
        XCTAssertEqual(Base64Codec.decode("Zm8", alphabet: .url), "fo")
    }

    func testRoundTripPreservesText() {
        let samples = ["plain", "你好", "😀", "a+b/c=", "line\nbreak", " ", "~"]
        for alphabet in Base64Alphabet.allCases {
            for sample in samples {
                let encoded = Base64Codec.encode(sample, alphabet: alphabet)
                XCTAssertEqual(Base64Codec.decode(encoded, alphabet: alphabet), sample, "\(alphabet) \(sample)")
                XCTAssertEqual(
                    Base64Codec.convert(sample, alphabet: alphabet, direction: .encode),
                    .value(encoded)
                )
            }
        }
    }

    func testURLAlphabetOmitsPaddingAndReplacesTheExtraCharacters() {
        let sample = String(repeating: "ÿ", count: 8)
        let standard = Base64Codec.encode(sample, alphabet: .standard)
        let url = Base64Codec.encode(sample, alphabet: .url)
        XCTAssertTrue(standard.contains("+") || standard.contains("/"))
        XCTAssertFalse(url.contains("+"))
        XCTAssertFalse(url.contains("/"))
        XCTAssertFalse(url.contains("="))
        XCTAssertEqual(Base64Codec.decode(url, alphabet: .url), sample)
        XCTAssertEqual(Base64Codec.decode(standard, alphabet: .standard), sample)
    }

    func testDecodeIgnoresASCIIWhitespaceAndRejectsInvalidInput() {
        XCTAssertEqual(Base64Codec.convert("aGVs\nbG8=", alphabet: .standard, direction: .decode), .value("hello"))
        XCTAssertEqual(Base64Codec.convert(" \n\t", alphabet: .standard, direction: .decode), .empty)
        XCTAssertEqual(Base64Codec.convert("", alphabet: .standard, direction: .encode), .empty)
        for sample in ["@", "a", "a===", "aGVsbG8===", "/w==", "aGVs-bG8", "++++"] {
            XCTAssertEqual(
                Base64Codec.convert(sample, alphabet: .standard, direction: .decode),
                .invalid,
                sample
            )
        }
        XCTAssertEqual(Base64Codec.convert("aGVs+bG8", alphabet: .url, direction: .decode), .invalid)
    }

    func testSizeLimit() {
        let oversized = String(repeating: "a", count: Base64Codec.maximumBytes + 1)
        XCTAssertEqual(Base64Codec.convert(oversized, alphabet: .standard, direction: .encode), .tooLarge)
        XCTAssertFalse(Base64Codec.looksLikeEncoded(oversized, alphabet: .standard))
    }

    func testLooksLikeEncodedText() {
        XCTAssertTrue(Base64Codec.looksLikeEncoded("aGVsbG8=", alphabet: .standard))
        XCTAssertTrue(Base64Codec.looksLikeEncoded("aGVsbG8", alphabet: .url))
        XCTAssertFalse(Base64Codec.looksLikeEncoded("hello", alphabet: .standard))
        XCTAssertEqual(Base64Codec.droppingOneTrailingNewline("aGVsbG8=\n"), "aGVsbG8=")
        XCTAssertEqual(Base64Codec.droppingOneTrailingNewline("aGVsbG8=\n\n"), "aGVsbG8=\n")
    }
}
