import Foundation
import Security

enum RandomTokenAlphabet: String, CaseIterable, Identifiable, Equatable, Sendable {
    case hex
    case base64
    case base64URL
    case alphanumeric

    var id: String { rawValue }
}

protocol RandomTokenEntropy {
    mutating func byte() -> UInt8
}

struct SystemRandomTokenEntropy: RandomTokenEntropy {
    mutating func byte() -> UInt8 {
        var value: UInt8 = 0
        let status = SecRandomCopyBytes(kSecRandomDefault, 1, &value)
        if status == errSecSuccess { return value }
        var generator = SystemRandomNumberGenerator()
        return UInt8.random(in: 0...255, using: &generator)
    }
}

enum RandomToken {
    static let minimumLength = 1
    static let maximumLength = 128
    static let maximumCount = 20

    static func generate(
        alphabet: RandomTokenAlphabet,
        length: Int,
        count: Int
    ) -> [String] {
        var entropy = SystemRandomTokenEntropy()
        return generate(alphabet: alphabet, length: length, count: count, entropy: &entropy)
    }

    static func generate(
        alphabet: RandomTokenAlphabet,
        length: Int,
        count: Int,
        entropy: inout some RandomTokenEntropy
    ) -> [String] {
        let length = min(max(length, minimumLength), maximumLength)
        let count = min(max(count, 1), maximumCount)
        return (0..<count).map { _ in token(alphabet: alphabet, length: length, entropy: &entropy) }
    }

    private static func token(
        alphabet: RandomTokenAlphabet,
        length: Int,
        entropy: inout some RandomTokenEntropy
    ) -> String {
        switch alphabet {
        case .hex:
            let byteCount = (length + 1) / 2
            let hex = (0..<byteCount).map { _ in String(format: "%02x", entropy.byte()) }.joined()
            return String(hex.prefix(length))
        case .base64, .base64URL:
            let byteCount = ((length + 3) / 4) * 3
            let data = Data((0..<byteCount).map { _ in entropy.byte() })
            var encoded = data.base64EncodedString()
            if alphabet == .base64URL {
                encoded = encoded
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
            }
            encoded = encoded.replacingOccurrences(of: "=", with: "")
            return String(encoded.prefix(length))
        case .alphanumeric:
            let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            var output = ""
            var rejected = 0
            output.reserveCapacity(length)
            while output.count < length {
                let value = entropy.byte()
                if value < 248 || rejected >= 16 {
                    output.append(characters[Int(value) % characters.count])
                    rejected = 0
                } else {
                    rejected += 1
                }
            }
            return output
        }
    }
}
