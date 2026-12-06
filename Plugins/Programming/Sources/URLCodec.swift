import Darwin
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
    ) -> TextCodecOutcome {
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
        let form = mode == .form
        var encoded: [UInt8] = []
        encoded.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if form, byte == 0x20 {
                encoded.append(0x2B)
            } else if byte < 128, allowed[Int(byte)] {
                encoded.append(byte)
            } else {
                encoded.append(0x25)
                encoded.append(hexDigits[Int(byte >> 4)])
                encoded.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    static func decode(_ text: String, mode: URLCodecMode) -> String? {
        let form = mode == .form
        var text = text
        if !containsMarker(in: &text, includingPlus: form) {
            // The UTF-8 initializer consumes an initial byte order mark.
            if text.unicodeScalars.first == "\u{FEFF}" {
                return String(bytes: text.utf8, encoding: .utf8)
            }
            return text
        }

        // Keep the character-boundary rules for escapes next to non-ASCII text.
        guard text.utf8.allSatisfy({ $0 < 128 }) else {
            return decodeCharacters(text, mode: mode)
        }
        return text.withUTF8 { source in
            var bytes: [UInt8] = []
            bytes.reserveCapacity(source.count)
            var index = 0
            while index < source.count {
                let byte = source[index]
                if byte == 0x25 {
                    guard source.count - index >= 3,
                          let high = hexValue(source[index + 1]),
                          let low = hexValue(source[index + 2]) else { return nil }
                    bytes.append((high << 4) | low)
                    index += 3
                } else {
                    bytes.append(form && byte == 0x2B ? 0x20 : byte)
                    index += 1
                }
            }
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    private static func decodeCharacters(_ text: String, mode: URLCodecMode) -> String? {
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
        var text = text
        guard containsMarker(in: &text, includingPlus: false) else { return false }
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "%", percentByte(in: text, at: index) != nil {
                return true
            }
            index = text.index(after: index)
        }
        return false
    }

    private static func containsMarker(in text: inout String, includingPlus: Bool) -> Bool {
        text.withUTF8 { bytes in
            guard let start = bytes.baseAddress else { return false }
            return memchr(start, 0x25, bytes.count) != nil
                || (includingPlus && memchr(start, 0x2B, bytes.count) != nil)
        }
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

    /// Keeps the shortest complete UTF-8 prefix that still shows the size-limit message.
    static func limited(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.count > maximumBytes else { return text }
        var end = bytes.index(bytes.startIndex, offsetBy: maximumBytes + 1)
        while end != bytes.endIndex, bytes[end] & 0xC0 == 0x80 {
            bytes.formIndex(after: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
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
        guard let byte = character.asciiValue else { return nil }
        return hexValue(byte)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: return byte - 48
        case 65...70: return byte - 55
        case 97...102: return byte - 87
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

    private static let hexDigits = Array("0123456789ABCDEF".utf8)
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
