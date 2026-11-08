import XCTest
@testable import ProgrammingPlugin

final class RandomTokenTests: XCTestCase {
    func testLengthCountAndAlphabetsFollowTheEntropy() {
        var entropy = RepeatingTokenEntropy(bytes: [0x0a, 0x1b, 0x2c, 0x3d, 0x4e, 0x5f])
        let hex = RandomToken.generate(alphabet: .hex, length: 5, count: 2, entropy: &entropy)
        XCTAssertEqual(hex, ["0a1b2", "3d4e5"])

        entropy = RepeatingTokenEntropy(bytes: Array(0..<32))
        let encoded = RandomToken.generate(alphabet: .base64, length: 8, count: 1, entropy: &entropy)
        XCTAssertEqual(encoded.count, 1)
        XCTAssertEqual(encoded[0].count, 8)
        XCTAssertFalse(encoded[0].contains("="))

        entropy = RepeatingTokenEntropy(bytes: Array(repeating: 0xfb, count: 16))
        let url = RandomToken.generate(alphabet: .base64URL, length: 8, count: 1, entropy: &entropy)[0]
        XCTAssertFalse(url.contains("+"))
        XCTAssertFalse(url.contains("/"))
        XCTAssertFalse(url.contains("="))

        entropy = RepeatingTokenEntropy(bytes: [0, 61, 62, 247])
        let letters = RandomToken.generate(alphabet: .alphanumeric, length: 4, count: 1, entropy: &entropy)[0]
        XCTAssertEqual(letters.count, 4)
        XCTAssertTrue(letters.allSatisfy { $0.isLetter || $0.isNumber })
    }

    func testClampsLengthAndCount() {
        var entropy = RepeatingTokenEntropy(bytes: [1])
        let tokens = RandomToken.generate(alphabet: .hex, length: 10_000, count: 100, entropy: &entropy)
        XCTAssertEqual(tokens.count, RandomToken.maximumCount)
        XCTAssertTrue(tokens.allSatisfy { $0.count == RandomToken.maximumLength })
        entropy = RepeatingTokenEntropy(bytes: [1])
        let one = RandomToken.generate(alphabet: .alphanumeric, length: 0, count: 0, entropy: &entropy)
        XCTAssertEqual(one.count, 1)
        XCTAssertEqual(one[0].count, RandomToken.minimumLength)
    }
}

private struct RepeatingTokenEntropy: RandomTokenEntropy {
    let bytes: [UInt8]
    var index = 0

    mutating func byte() -> UInt8 {
        let value = bytes[index % bytes.count]
        index += 1
        return value
    }
}
