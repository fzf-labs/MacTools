import Foundation

/// A presentation of validated JSON that retains the original numeric and string tokens.
struct JWTJSONDocument: Sendable {
    struct Token: Sendable {
        enum Kind: Sendable {
            case punctuation, key, string, number, literal
        }

        let kind: Kind
        let range: NSRange
    }

    struct Field: Identifiable, Sendable {
        let id: Int
        let key: String
        let kind: Token.Kind
        let rawValue: String
        let formattedValue: String

        var isContainer: Bool { rawValue.hasPrefix("{") || rawValue.hasPrefix("[") }

        var value: String {
            kind == .string ? JWTJSONDocument.decodedString(rawValue) : rawValue
        }

        var date: Date? {
            guard kind == .number, let seconds = Double(rawValue),
                  (-62_135_596_800...253_402_300_799).contains(seconds)
            else { return nil }
            return Date(timeIntervalSince1970: seconds)
        }
    }

    let source: String
    let formatted: String
    let fields: [Field]

    init(validatedSource source: String) throws {
        let tokens = try Self.tokens(in: source)
        let text = source as NSString
        self.source = source
        formatted = try Self.format(tokens[...], text: text)
        var fields: [Field] = []
        var index = 1
        while index + 2 < tokens.count {
            try Task.checkCancellation()
            let key = tokens[index]
            index += 2
            let start = index
            var depth = 0
            while index < tokens.count {
                let value = text.substring(with: tokens[index].range)
                if depth == 0 && (value == "," || value == "}") { break }
                if value == "{" || value == "[" { depth += 1 }
                if value == "}" || value == "]" { depth -= 1 }
                index += 1
            }
            guard index > start else { break }
            let range = NSRange(
                location: tokens[start].range.location,
                length: NSMaxRange(tokens[index - 1].range) - tokens[start].range.location
            )
            fields.append(Field(
                id: key.range.location,
                key: Self.decodedString(text.substring(with: key.range)),
                kind: tokens[start].kind,
                rawValue: text.substring(with: range),
                formattedValue: try Self.format(tokens[start..<index], text: text)
            ))
            index += 1
        }
        self.fields = fields
    }

    func field(_ key: String) -> Field? {
        fields.last { $0.key == key }
    }

    /// Lexical ranges also support highlighting partially edited JSON.
    static func tokens(in source: String) throws -> [Token] {
        let input = Array(source.utf16)
        var tokens: [Token] = []
        var index = 0
        while index < input.count {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let byte = input[index]
            if isWhitespace(byte) { index += 1; continue }
            if index == 0 && byte == 0xFEFF { index += 1; continue }
            let start = index
            let kind: Token.Kind
            switch byte {
            case 0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C:
                kind = .punctuation
                index += 1
            case 0x22:
                index += 1
                while index < input.count {
                    if input[index] == 0x5C {
                        index = min(index + 2, input.count)
                    } else if input[index] == 0x22 {
                        index += 1
                        break
                    } else {
                        index += 1
                    }
                }
                var next = index
                while next < input.count && isWhitespace(input[next]) { next += 1 }
                kind = next < input.count && input[next] == 0x3A ? .key : .string
            default:
                kind = byte == 0x2D || (0x30...0x39).contains(byte) ? .number : .literal
                repeat {
                    index += 1
                } while index < input.count && !isWhitespace(input[index])
                    && ![0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C, 0x22].contains(input[index])
            }
            tokens.append(Token(kind: kind, range: NSRange(location: start, length: index - start)))
        }
        return tokens
    }

    private static func decodedString(_ raw: String) -> String {
        (try? JSONDecoder().decode(String.self, from: Data(raw.utf8))) ?? raw
    }

    private static func format(_ tokens: ArraySlice<Token>, text: NSString) throws -> String {
        var output = ""
        var length = 0
        var depth = 0
        var previous = ""
        for index in tokens.indices {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let token = tokens[index]
            let value = text.substring(with: token.range)
            var prefix = ""
            var suffix = ""
            if token.kind == .punctuation {
                switch value {
                case "{", "[":
                    depth += 1
                    let next = index + 1
                    if next < tokens.endIndex {
                        let nextValue = text.substring(with: tokens[next].range)
                        if nextValue != "}" && nextValue != "]" { suffix = indentation(depth) }
                    }
                case "}", "]":
                    depth -= 1
                    if previous != "{" && previous != "[" { prefix = indentation(depth) }
                case ",":
                    suffix = indentation(depth)
                case ":":
                    suffix = " "
                default:
                    break
                }
            }
            length += prefix.utf16.count + token.range.length + suffix.utf16.count
            // Bound expanded whitespace for unusually deep or dense tokens.
            guard length <= 1_048_576 else {
                guard let first = tokens.first, let last = tokens.last else { return "" }
                return text.substring(with: NSRange(
                    location: first.range.location, length: NSMaxRange(last.range) - first.range.location
                ))
            }
            output += prefix + value + suffix
            previous = value
        }
        return output
    }

    private static func indentation(_ depth: Int) -> String {
        "\n" + String(repeating: " ", count: min(max(depth, 0), 32) * 2)
    }

    private static func isWhitespace(_ value: UInt16) -> Bool {
        value == 0x20 || value == 0x09 || value == 0x0A || value == 0x0D
    }
}
