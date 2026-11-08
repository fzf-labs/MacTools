import XCTest
@testable import ProgrammingPlugin

final class TextHashTests: XCTestCase {
    func testHelloWorldMatchesCommonDigests() throws {
        let result = try value(TextHash.compute("hello world"))
        let hex = Dictionary(uniqueKeysWithValues: result.digests.map {
            ($0.algorithm, $0.text(format: .hexadecimal, uppercase: false))
        })
        XCTAssertEqual(hex[.md5], "5eb63bbbe01eeed093cb22bb8f5acdc3")
        XCTAssertEqual(hex[.sha1], "2aae6c35c94fcfb415dbe95f408b9ce91ee846ed")
        XCTAssertEqual(hex[.sha224], "2f05477fc24bb4faefd86517156dafdecec45b8ad3cf2522a563582b")
        XCTAssertEqual(hex[.sha256], "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9")
        XCTAssertEqual(hex[.sha384], "fdbd8e75a67f29f701a4e040385e2e23986303ea10239211af907fcbb83578b3e417cb71ce646efd0819dd8c088de1bd")
        XCTAssertEqual(hex[.sha512], "309ecc489c12d6eb4cc40f50c902f2b4d0ed77ee511a7c7a9bcd3ca86d4cd86f989dd35bc5ff499670da34255b45b0cfd830e81f605dcf7dc5542e93ae9cd76f")
        XCTAssertEqual(hex[.sha3_256], "644bcc7e564373040999aac89e7622f3ca71fba1d972fd94a31c3bfbf24e3938")
        XCTAssertEqual(hex[.sha3_512], "840006653e9ac9e95117a15c915caab81662918e925de9e004f774ff82d7079a40d4d27b1b372657c61d46d470304c88c788b3a4527ad074d1dccbee5dbaa99a")
        XCTAssertEqual(hex[.ripemd160], "98c615784ccb5fe5936fbc0cbe9dfdb408d92f0f")
        XCTAssertEqual(
            result.digests.first { $0.algorithm == .md5 }?.text(format: .base64, uppercase: false),
            "XrY7u+Ae7tCTyyK7j1rNww=="
        )
        XCTAssertEqual(hex[.md5]?.uppercased(), result.digests[0].text(format: .hexadecimal, uppercase: true))
        XCTAssertTrue(result.report(format: .hexadecimal, uppercase: false).contains("SHA-256: \(hex[.sha256]!)"))
    }

    func testUTF8AndLongerInputUseTheRawBytes() throws {
        let greeting = try value(TextHash.compute("你好"))
        XCTAssertEqual(
            greeting.digests.first { $0.algorithm == .sha256 }?.text(format: .hexadecimal, uppercase: false),
            "670d9743542cae3ea7ebe36af56bd53648b0a1126162e78d81a32934a711302e"
        )
        let repeated = try value(TextHash.compute(String(repeating: "a", count: 200)))
        XCTAssertEqual(
            repeated.digests.first { $0.algorithm == .sha3_256 }?.text(format: .hexadecimal, uppercase: false),
            "cce34485baf2bf2aca99b94833892a4f52896d3d153f7b840cc4f9fe695f1387"
        )
        XCTAssertEqual(
            repeated.digests.first { $0.algorithm == .ripemd160 }?.text(format: .hexadecimal, uppercase: false),
            "2a5b424394c0fce2665d4e0b077e998d2d62160a"
        )
    }

    func testChunkedFileHasherMatchesTheOneShotDigests() throws {
        let hello = Data("hello world".utf8)
        let chunked = TextHash.hashChunks(hello, chunkSize: 3)
        let direct = try value(TextHash.compute("hello world"))
        for algorithm in TextHashAlgorithm.allCases {
            XCTAssertEqual(
                chunked.digests.first { $0.algorithm == algorithm }?.bytes,
                direct.digests.first { $0.algorithm == algorithm }?.bytes,
                algorithm.title
            )
        }
        let repeated = Data(repeating: 0x61, count: 500)
        let split = TextHash.hashChunks(repeated, chunkSize: 64)
        let whole = try value(TextHash.compute(String(repeating: "a", count: 500)))
        XCTAssertEqual(
            split.digests.first { $0.algorithm == .sha3_512 }?.bytes,
            whole.digests.first { $0.algorithm == .sha3_512 }?.bytes
        )
        XCTAssertEqual(
            split.digests.first { $0.algorithm == .ripemd160 }?.bytes,
            whole.digests.first { $0.algorithm == .ripemd160 }?.bytes
        )

        let empty = TextHash.hashChunks(Data(), chunkSize: 16)
        XCTAssertEqual(empty.digests.first { $0.algorithm == .sha256 }?.text(format: .hexadecimal, uppercase: false),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        guard case .failure(.unreadable) = TextHash.hashFile(at: directory) else {
            return XCTFail("Expected an unreadable directory")
        }

        let file = directory.appendingPathComponent("hello.txt")
        try hello.write(to: file)
        let hashed = try TextHash.hashFile(at: file).get()
        XCTAssertEqual(hashed.1, UInt64(hello.count))
        XCTAssertEqual(
            hashed.0.digests.first { $0.algorithm == .sha256 }?.bytes,
            direct.digests.first { $0.algorithm == .sha256 }?.bytes
        )
    }

    func testBlankInputAndTheSizeLimit() {
        XCTAssertEqual(TextHash.compute(""), .empty)
        let oversized = String(repeating: "a", count: TextHash.maximumBytes + 1)
        XCTAssertEqual(TextHash.compute(oversized), .tooLarge)
        let plain = TextHash.compute("hello world")
        let newline = TextHash.compute("hello world\n")
        XCTAssertNotEqual(digest(.md5, plain), digest(.md5, newline))
    }

    func testVerificationIgnoresCaseSpacingAndHexPrefixes() throws {
        let result = try value(TextHash.compute("hello world"))
        XCTAssertEqual(TextHash.verify(expected: "", result: result), .idle)
        XCTAssertEqual(TextHash.verify(expected: "5eb6", result: result), .idle)
        XCTAssertEqual(TextHash.verify(expected: "not a hash!", result: result), .invalid)
        XCTAssertEqual(
            TextHash.verify(expected: "5E:B6:3B:BB:E0:1E:EE:D0:93:CB:22:BB:8F:5A:CD:C3", result: result),
            .match(.md5)
        )
        XCTAssertEqual(
            TextHash.verify(expected: "0xB94D27B9934D3E08A52E52D7DA7DABFAC484EFE37A5380EE9088F7ACE2EFCDE9", result: result),
            .match(.sha256)
        )
        XCTAssertEqual(TextHash.verify(expected: "XrY7u+Ae7tCTyyK7j1rNww==", result: result), .match(.md5))
        XCTAssertEqual(
            TextHash.verify(expected: "5eb63bbbe01eeed093cb22bb8f5acdc4", result: result),
            .mismatch
        )
    }

    private func value(_ outcome: TextHashOutcome) throws -> TextHashResult {
        guard case .value(let result) = outcome else {
            XCTFail("Expected a digest result")
            throw CancellationError()
        }
        return result
    }

    private func digest(_ algorithm: TextHashAlgorithm, _ outcome: TextHashOutcome) -> Data? {
        guard case .value(let result) = outcome else { return nil }
        return result.digests.first { $0.algorithm == algorithm }?.bytes
    }
}
