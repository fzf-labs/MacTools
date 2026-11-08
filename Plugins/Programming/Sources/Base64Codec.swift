import Foundation

enum Base64Alphabet: String, CaseIterable, Identifiable, Equatable, Sendable {
    case standard
    case url

    var id: String { rawValue }
}

enum Base64Direction: String, Equatable, Sendable {
    case encode
    case decode
}

enum Base64Outcome: Equatable, Sendable {
    case empty
    case value(String)
    case invalid
    case tooLarge
}

enum Base64Codec {
    /// A megabyte of UTF-8 covers tokens, payloads, and short data URLs.
    static let maximumBytes = 1_048_576

    static func convert(
        _ text: String,
        alphabet: Base64Alphabet,
        direction: Base64Direction
    ) -> Base64Outcome {
        guard !text.isEmpty else { return .empty }
        guard text.utf8.count <= maximumBytes else { return .tooLarge }
        switch direction {
        case .encode:
            return .value(encode(text, alphabet: alphabet))
        case .decode:
            let compact = strippingASCIIWhitespace(text)
            guard !compact.isEmpty else { return .empty }
            guard let decoded = decode(compact, alphabet: alphabet) else { return .invalid }
            return .value(decoded)
        }
    }

    static func encode(_ text: String, alphabet: Base64Alphabet) -> String {
        let encoded = Data(text.utf8).base64EncodedString()
        switch alphabet {
        case .standard:
            return encoded
        case .url:
            return encoded
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
    }

    static func decode(_ text: String, alphabet: Base64Alphabet) -> String? {
        guard let data = decodeData(text, alphabet: alphabet) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func looksLikeEncoded(_ text: String, alphabet: Base64Alphabet) -> Bool {
        let compact = strippingASCIIWhitespace(text)
        guard compact.count >= 4, compact.utf8.count <= maximumBytes else { return false }
        guard let decoded = decode(compact, alphabet: alphabet), decoded != text else { return false }
        return true
    }

    static func droppingOneTrailingNewline(_ text: String) -> String {
        guard let last = text.unicodeScalars.last, last == "\n" || last == "\r" else { return text }
        return String(text.unicodeScalars.dropLast())
    }

    private static func decodeData(_ text: String, alphabet: Base64Alphabet) -> Data? {
        guard text.unicodeScalars.allSatisfy({ allowed($0, alphabet: alphabet) }) else { return nil }
        let padding = text.reversed().prefix { $0 == "=" }.count
        guard padding <= 2 else { return nil }
        let payload = padding == 0 ? text : String(text.dropLast(padding))
        guard !payload.contains("=") else { return nil }
        guard !payload.isEmpty else { return nil }
        guard payload.count % 4 != 1 else { return nil }

        var normalized = payload
        if alphabet == .url {
            normalized = normalized
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
        }
        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: normalized)
    }

    private static func allowed(_ scalar: Unicode.Scalar, alphabet: Base64Alphabet) -> Bool {
        if scalar == "=" { return true }
        switch alphabet {
        case .standard:
            return standardAlphabet.contains(scalar)
        case .url:
            return urlAlphabet.contains(scalar)
        }
    }

    private static func strippingASCIIWhitespace(_ text: String) -> String {
        String(text.unicodeScalars.filter { scalar in
            scalar != " " && scalar != "\n" && scalar != "\r" && scalar != "\t"
        })
    }

    private static let standardAlphabet = characterSet("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
    private static let urlAlphabet = characterSet("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    private static func characterSet(_ characters: String) -> Set<Unicode.Scalar> {
        Set(characters.unicodeScalars)
    }
}
