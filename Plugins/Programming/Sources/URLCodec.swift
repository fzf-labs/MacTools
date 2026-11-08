import Foundation

/// Local percent-encoding for one value, one form field, or a whole address.
///
/// Parameter mode matches `encodeURIComponent`. Form mode matches the
/// `application/x-www-form-urlencoded` serializer. Address mode matches `encodeURI`.
enum URLCodec {
    static let maximumBytes = 1_048_576

    static func convert(
        _ text: String,
        mode: URLCodecMode,
        direction: URLCodecDirection
    ) -> URLCodecOutcome {
        guard !text.isEmpty else { return .empty }
        guard text.utf8.count <= maximumBytes else { return .tooLarge }
        switch direction {
        case .encode:
            return .value(encode(text, mode: mode))
        case .decode:
            guard let decoded = decode(text, mode: mode) else { return .invalid }
            return .value(decoded)
        }
    }

    static func encode(_ text: String, mode: URLCodecMode) -> String {
        let allowed = allowedCharacters(mode)
        var encoded = ""
        encoded.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if mode == .form, byte == 0x20 {
                encoded.append("+")
            } else if byte < 128, allowed[Int(byte)] {
                encoded.append(Character(UnicodeScalar(byte)))
            } else {
                encoded.append("%")
                encoded.append(hexDigits[Int(byte >> 4)])
                encoded.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return encoded
    }

    static func decode(_ text: String, mode: URLCodecMode) -> String? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "+", mode == .form {
                bytes.append(0x20)
                index = text.index(after: index)
                continue
            }
            if character == "%" {
                guard let (byte, next) = percentByte(in: text, at: index) else { return nil }
                bytes.append(byte)
                index = next
                continue
            }
            bytes.append(contentsOf: String(character).utf8)
            index = text.index(after: index)
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    static func containsPercentEscape(_ text: String) -> Bool {
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "%", percentByte(in: text, at: index) != nil {
                return true
            }
            index = text.index(after: index)
        }
        return false
    }

    /// A full link or a query string should keep `?`, `&`, `=`, and `#`.
    static func looksLikeAddress(_ text: String) -> Bool {
        if text.contains("://") || text.contains("?") { return true }
        return text.contains("&") && text.contains("=")
    }

    static func suggestedEncodeMode(_ text: String) -> URLCodecMode {
        looksLikeAddress(text) ? .uri : .component
    }

    /// Drops one pasted trailing newline without erasing a newline-only value.
    static func droppingOneTrailingNewline(_ text: String) -> String {
        var scalars = text.unicodeScalars
        guard let last = scalars.last else { return text }
        if last == "\n" {
            scalars.removeLast()
            if scalars.last == "\r" {
                scalars.removeLast()
            }
        } else if last == "\r" {
            scalars.removeLast()
        } else {
            return text
        }
        guard !scalars.isEmpty else { return text }
        return String(scalars)
    }

    /// Keeps an oversized paste from reaching the editor, while staying over the limit.
    static func limited(_ text: String) -> String {
        guard text.utf8.count > maximumBytes else { return text }
        return String(text.prefix(maximumBytes + 1))
    }

    private static func percentByte(in text: String, at index: String.Index) -> (UInt8, String.Index)? {
        guard text[index] == "%" else { return nil }
        let highIndex = text.index(after: index)
        guard highIndex < text.endIndex else { return nil }
        let lowIndex = text.index(after: highIndex)
        guard lowIndex < text.endIndex else { return nil }
        guard let high = hexValue(text[highIndex]), let low = hexValue(text[lowIndex]) else { return nil }
        return ((high << 4) | low, text.index(after: lowIndex))
    }

    private static func hexValue(_ character: Character) -> UInt8? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 48...57: return UInt8(scalar.value - 48)
        case 65...70: return UInt8(scalar.value - 55)
        case 97...102: return UInt8(scalar.value - 87)
        default: return nil
        }
    }

    private static func allowedCharacters(_ mode: URLCodecMode) -> [Bool] {
        switch mode {
        case .component: componentAllowed
        case .form: formAllowed
        case .uri: uriAllowed
        }
    }

    private static let hexDigits = Array("0123456789ABCDEF")
    private static let componentAllowed = allowance("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    private static let formAllowed = allowance("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.*")
    private static let uriAllowed = allowance("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'();/?:@&=+$,#")

    private static func allowance(_ characters: String) -> [Bool] {
        var table = [Bool](repeating: false, count: 128)
        for scalar in characters.unicodeScalars where scalar.value < 128 {
            table[Int(scalar.value)] = true
        }
        return table
    }
}

enum URLCodecMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case component
    case form
    case uri

    var id: String { rawValue }
}

enum URLCodecDirection: String, Equatable, Sendable {
    case encode
    case decode
}

enum URLCodecOutcome: Equatable, Sendable {
    case empty
    case value(String)
    case invalid
    case tooLarge
}
