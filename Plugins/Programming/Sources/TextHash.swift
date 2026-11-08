import Foundation

enum TextHashFormat: String, Equatable, Sendable {
    case hexadecimal
    case base64
}

enum TextHashAlgorithm: String, CaseIterable, Identifiable, Equatable, Sendable {
    case md5
    case sha1
    case sha224
    case sha256
    case sha384
    case sha512
    case sha3_256
    case sha3_512
    case ripemd160

    var id: String { rawValue }

    var title: String {
        switch self {
        case .md5: "MD5"
        case .sha1: "SHA-1"
        case .sha224: "SHA-224"
        case .sha256: "SHA-256"
        case .sha384: "SHA-384"
        case .sha512: "SHA-512"
        case .sha3_256: "SHA3-256"
        case .sha3_512: "SHA3-512"
        case .ripemd160: "RIPEMD-160"
        }
    }

    var bitLength: Int {
        switch self {
        case .md5: 128
        case .sha1, .ripemd160: 160
        case .sha224: 224
        case .sha256, .sha3_256: 256
        case .sha384: 384
        case .sha512, .sha3_512: 512
        }
    }

    /// Command-1 through Command-9, in the order the results are shown.
    var shortcut: Character {
        let index = (Self.allCases.firstIndex(of: self) ?? 0) + 1
        return Character(String(index))
    }

    func digest(_ data: Data) -> Data {
        switch self {
        case .md5: TextHashDigests.md5(data)
        case .sha1: TextHashDigests.sha1(data)
        case .sha224: TextHashDigests.sha224(data)
        case .sha256: TextHashDigests.sha256(data)
        case .sha384: TextHashDigests.sha384(data)
        case .sha512: TextHashDigests.sha512(data)
        case .sha3_256: TextHashDigests.sha3(data, outputBytes: 32)
        case .sha3_512: TextHashDigests.sha3(data, outputBytes: 64)
        case .ripemd160: TextHashDigests.ripemd160(data)
        }
    }
}

struct TextHashDigest: Equatable, Identifiable, Sendable {
    let algorithm: TextHashAlgorithm
    let bytes: Data

    var id: String { algorithm.id }

    func text(format: TextHashFormat, uppercase: Bool) -> String {
        switch format {
        case .hexadecimal:
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            return uppercase ? hex.uppercased() : hex
        case .base64:
            return bytes.base64EncodedString()
        }
    }
}

struct TextHashResult: Equatable, Sendable {
    let digests: [TextHashDigest]

    func report(format: TextHashFormat, uppercase: Bool) -> String {
        digests.map { "\($0.algorithm.title): \($0.text(format: format, uppercase: uppercase))" }
            .joined(separator: "\n")
    }
}

enum TextHashFileFailure: Error, Equatable, Sendable {
    case unreadable
}

enum TextHashOutcome: Equatable, Sendable {
    case empty
    case tooLarge
    case value(TextHashResult)
}

enum TextHashVerification: Equatable, Sendable {
    case idle
    case invalid
    case mismatch
    case match(TextHashAlgorithm)
}

enum TextHash {
    /// A megabyte of UTF-8 is enough for source, tokens, and pasted logs.
    static let maximumBytes = 1_048_576

    static func compute(_ text: String) -> TextHashOutcome {
        guard !text.isEmpty else { return .empty }
        let data = Data(text.utf8)
        guard data.count <= maximumBytes else { return .tooLarge }
        return .value(TextHashResult(digests: TextHashAlgorithm.allCases.map {
            TextHashDigest(algorithm: $0, bytes: $0.digest(data))
        }))
    }

    /// Hashes file bytes without loading the whole file. An empty file still has a digest.
    static func hashFile(at url: URL) -> Result<(TextHashResult, UInt64), TextHashFileFailure> {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .failure(.unreadable) }
        defer { try? handle.close() }
        let hasher = TextHashDigests.makeFileHasher()
        do {
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                hasher.update(chunk)
            }
        } catch {
            return .failure(.unreadable)
        }
        return .success((hasher.finalize(), hasher.byteCount))
    }

    static func hashChunks(_ data: Data, chunkSize: Int) -> TextHashResult {
        let hasher = TextHashDigests.makeFileHasher()
        let size = max(chunkSize, 1)
        var offset = 0
        while offset < data.count {
            let end = min(offset + size, data.count)
            hasher.update(data.subdata(in: offset..<end))
            offset = end
        }
        return hasher.finalize()
    }

    /// Compare a pasted digest with the current text. Spaces, colons, and a leading `0x` are ignored.
    static func verify(expected: String, result: TextHashResult) -> TextHashVerification {
        let trimmed = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .idle }
        var token = trimmed.filter { !$0.isWhitespace && $0 != ":" }
        if token.lowercased().hasPrefix("0x") {
            token.removeFirst(2)
        }
        if token.contains("-") {
            let withoutDashes = token.replacingOccurrences(of: "-", with: "")
            if withoutDashes.allSatisfy(\.isHexDigit) {
                token = withoutDashes
            }
        }
        guard !token.isEmpty else { return .idle }

        let hexCandidate = token.allSatisfy(\.isHexDigit) ? token.lowercased() : nil
        if let hex = hexCandidate,
           knownHexLengths.contains(hex.count),
           let data = dataFromHex(hex),
           let match = result.digests.first(where: { $0.bytes == data }) {
            return .match(match.algorithm)
        }
        if knownBase64Lengths.contains(token.count),
           let data = dataFromBase64(token),
           let match = result.digests.first(where: { $0.bytes == data }) {
            return .match(match.algorithm)
        }

        if let hex = hexCandidate {
            if hex.count > longestHexLength { return .invalid }
            return knownHexLengths.contains(hex.count) ? .mismatch : .idle
        }
        guard token.allSatisfy(isBase64Character) else { return .invalid }
        if token.count > longestBase64Length { return .invalid }
        return knownBase64Lengths.contains(token.count) ? .mismatch : .idle
    }

    private static let knownHexLengths: Set<Int> = [32, 40, 56, 64, 96, 128]
    private static let knownBase64Lengths: Set<Int> = [24, 28, 40, 44, 64, 88]
    private static let longestHexLength = 128
    private static let longestBase64Length = 88

    private static func dataFromHex(_ hex: String) -> Data? {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    private static func dataFromBase64(_ value: String) -> Data? {
        var normalized = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: normalized)
    }

    private static func isBase64Character(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || "+/=-_".contains(character)
    }
}
