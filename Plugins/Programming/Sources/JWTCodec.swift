import CryptoKit
import Foundation

enum JWTCodec {
    struct Decoded: Sendable {
        let header: String
        let payload: String
    }

    enum Failure: Error, Equatable, Sendable {
        case inputTooLarge
        case invalidToken
        case encryptedToken
        case invalidHeader
        case invalidPayload
        case unsupportedHeader
        case shortSecret(Int)
    }

    private enum Algorithm: String {
        case hs256 = "HS256"
        case hs384 = "HS384"
        case hs512 = "HS512"

        var keyBytes: Int {
            switch self {
            case .hs256: SHA256.byteCount
            case .hs384: SHA384.byteCount
            case .hs512: SHA512.byteCount
            }
        }

        func signature(for input: Data, key: SymmetricKey) -> Data {
            switch self {
            case .hs256: Data(HMAC<SHA256>.authenticationCode(for: input, using: key))
            case .hs384: Data(HMAC<SHA384>.authenticationCode(for: input, using: key))
            case .hs512: Data(HMAC<SHA512>.authenticationCode(for: input, using: key))
            }
        }
    }

    static let maximumBytes = 256 * 1024

    static func decode(_ input: String) throws(Failure) -> Decoded {
        guard input.utf8.count <= maximumBytes else { throw Failure.inputTooLarge }
        let token = normalizedToken(input)
        let segments = token.split(separator: ".", maxSplits: 5, omittingEmptySubsequences: false)
        if segments.count == 5 { throw Failure.encryptedToken }
        guard segments.count == 3 else { throw Failure.invalidToken }

        guard let headerData = decodeSegment(segments[0]),
              let header = String(data: headerData, encoding: .utf8),
              let fields = jsonObject(header),
              let algorithm = fields["alg"] as? String, !algorithm.isEmpty
        else { throw Failure.invalidHeader }

        guard let payloadData = decodeSegment(segments[1]),
              let payload = String(data: payloadData, encoding: .utf8),
              jsonObject(payload) != nil
        else { throw Failure.invalidPayload }

        guard (algorithm == "none") == segments[2].isEmpty, decodeSegment(segments[2]) != nil
        else { throw Failure.invalidToken }

        return Decoded(header: header, payload: payload)
    }

    static func sign(header: String, payload: String, secret: String) throws(Failure) -> String {
        guard header.utf8.count + payload.utf8.count <= maximumBytes,
              secret.utf8.count <= maximumBytes
        else { throw Failure.inputTooLarge }

        guard let fields = jsonObject(header) else { throw Failure.invalidHeader }
        guard let name = fields["alg"] as? String, let algorithm = Algorithm(rawValue: name),
              fields["crit"] == nil, fields["b64"] == nil
        else { throw Failure.unsupportedHeader }
        guard jsonObject(payload) != nil else { throw Failure.invalidPayload }
        guard secret.utf8.count >= algorithm.keyBytes else { throw Failure.shortSecret(algorithm.keyBytes) }

        // Serialize the parsed header so the token contains exactly the algorithm used to sign it.
        guard let headerData = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
        else { throw Failure.invalidHeader }
        let signingInput = "\(encodeSegment(headerData)).\(encodeSegment(Data(payload.utf8)))"
        let key = SymmetricKey(data: Data(secret.utf8))
        let signature = algorithm.signature(for: Data(signingInput.utf8), key: key)
        let token = "\(signingInput).\(encodeSegment(signature))"
        guard token.utf8.count <= maximumBytes else { throw Failure.inputTooLarge }
        return token
    }

    static func normalizedToken(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return trimmed }
        return parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func jsonObject(_ text: String) -> [String: Any]? {
        let data = Data(text.utf8)
        guard !data.contains(0), !containsTrailingComma(data),
              let value = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        return value as? [String: Any]
    }

    // Foundation accepts trailing commas. Reject them before signing while preserving the original claim bytes.
    private static func containsTrailingComma(_ data: Data) -> Bool {
        var insideString = false
        var escaped = false
        var followsComma = false
        for byte in data {
            if insideString {
                if escaped {
                    escaped = false
                } else if byte == 0x5C {
                    escaped = true
                } else if byte == 0x22 {
                    insideString = false
                }
                continue
            }

            switch byte {
            case 0x09, 0x0A, 0x0D, 0x20:
                continue
            case 0x5D, 0x7D:
                if followsComma { return true }
            default:
                break
            }
            insideString = byte == 0x22
            followsComma = byte == 0x2C
        }
        return false
    }

    private static func encodeSegment(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func decodeSegment(_ segment: Substring) -> Data? {
        let padding = (4 - segment.utf8.count % 4) % 4
        let base64 = segment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: base64 + String(repeating: "=", count: padding)),
              encodeSegment(data) == segment
        else { return nil }
        return data
    }
}
