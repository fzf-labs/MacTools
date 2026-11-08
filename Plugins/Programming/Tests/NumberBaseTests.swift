import XCTest
@testable import ProgrammingPlugin

final class NumberBaseTests: XCTestCase {
    func testConvertsAcrossBasesAndRecognizesPrefixes() {
        assertTexts("255", [2: "0b11111111", 8: "0o377", 10: "255", 16: "0xff", 36: "73"])
        assertTexts("0x10", [2: "0b10000", 8: "0o20", 10: "16", 16: "0x10"])
        assertTexts("0b1010", [2: "0b1010", 8: "0o12", 10: "10", 16: "0xa"])
        assertTexts("0o10", [2: "0b1000", 8: "0o10", 10: "8", 16: "0x8"])
        assertTexts("ff", [2: "0b11111111", 8: "0o377", 10: "255", 16: "0xff"])
        assertTexts("10", [2: "0b1010", 8: "0o12", 10: "10", 16: "0xa"])
        assertTexts("1_000", [2: "0b1111101000", 8: "0o1750", 10: "1000", 16: "0x3e8"])
        assertTexts("0", [2: "0b0", 3: "0", 4: "0", 8: "0o0", 10: "0", 12: "0", 16: "0x0", 32: "0", 36: "0"])
        assertTexts("z", [10: "35", 36: "z"])
        assertTexts("12g", [10: "1384", 36: "12g"])
    }

    func testRejectsEmptyInvalidAndOverflowingValues() {
        XCTAssertEqual(NumberBase.convert("  "), .empty)
        XCTAssertEqual(NumberBase.convert(""), .empty)
        for sample in ["-1", "+1", "0x", "0b2", "0o8", "0x1.2", "0xg"] {
            XCTAssertEqual(NumberBase.convert(sample), .invalid, sample)
        }
        XCTAssertEqual(NumberBase.convert("18446744073709551616"), .overflow)
        XCTAssertEqual(NumberBase.convert("0x10000000000000000"), .overflow)
        assertTexts("18446744073709551615", [
            2: "0b" + String(repeating: "1", count: 64),
            8: "0o1777777777777777777777",
            10: "18446744073709551615",
            16: "0xffffffffffffffff",
        ])
    }

    private func assertTexts(_ input: String, _ expected: [Int: String], file: StaticString = #filePath, line: UInt = #line) {
        guard case .value(let value) = NumberBase.convert(input) else {
            XCTFail("Expected a value for \(input)", file: file, line: line)
            return
        }
        XCTAssertEqual(value.renderings.map(\.radix), NumberBase.outputRadices, file: file, line: line)
        for (radix, text) in expected {
            XCTAssertEqual(value.renderings.first { $0.radix == radix }?.text, text, "radix \(radix)", file: file, line: line)
        }
    }
}
