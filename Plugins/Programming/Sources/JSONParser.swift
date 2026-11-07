import Foundation

struct JSONParseError: Error, Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        case invalidSyntax
        case trailingComma, expectedKey, expectedColon, expectedValue, expectedSeparator
        case unclosedContainer, invalidString, trailingContent
        case inputTooLarge
        case nestingTooDeep
    }

    let reason: Reason
    let offset: Int
    let line: Int
    let column: Int

    func markedRange(in source: NSString) -> NSRange? {
        guard offset < source.length else { return nil }
        let unit = source.character(at: offset)
        guard unit != 0x0A, unit != 0x0D else { return nil }
        return source.rangeOfComposedCharacterSequence(at: offset)
    }
}

final class JSONNode: NSObject, Sendable {
    enum Kind: String, Sendable {
        case object, array, string, number, boolean, null
    }

    let kind: Kind
    let range: NSRange
    let key: NSRange?
    let children: [JSONNode]

    init(kind: Kind, range: NSRange, key: NSRange?, children: [JSONNode]) {
        self.kind = kind
        self.range = range
        self.key = key
        self.children = children
    }
}

struct JSONDocument: Sendable {
    struct Token: Sendable {
        enum Kind: Sendable {
            case punctuation, key, string, number, literal
        }

        let kind: Kind
        let range: NSRange
    }

    let source: String
    let root: JSONNode
    let tokens: [Token]

    func rendered(pretty: Bool) throws -> String {
        let text = source as NSString
        var output = ""
        output.reserveCapacity(text.length)
        var depth = 0
        for (index, token) in tokens.enumerated() {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let value = text.substring(with: token.range)
            guard pretty, token.kind == .punctuation else {
                output.append(value)
                continue
            }
            switch value {
            case "{", "[":
                output.append(value)
                depth += 1
                let next = text.character(at: tokens[index + 1].range.location)
                if next != 0x7D && next != 0x5D {
                    output.append(Self.indent(depth))
                }
            case "}", "]":
                depth -= 1
                let previous = text.character(at: tokens[index - 1].range.location)
                if previous != 0x7B && previous != 0x5B {
                    output.append(Self.indent(depth))
                }
                output.append(value)
            case ",":
                output.append("," + Self.indent(depth))
            default:
                output.append(": ")
            }
            guard output.utf8.count <= JSONParser.maximumBytes else {
                throw JSONParseError(reason: .inputTooLarge, offset: 0, line: 1, column: 1)
            }
        }
        guard output.utf8.count <= JSONParser.maximumBytes else {
            throw JSONParseError(reason: .inputTooLarge, offset: 0, line: 1, column: 1)
        }
        return output
    }

    func node(at offset: Int) -> JSONNode? {
        guard NSLocationInRange(offset, root.range) else { return nil }
        var node = root
        while let index = childIndex(in: node, at: offset) {
            let child = node.children[index]
            guard offset < NSMaxRange(child.range) else { break }
            node = child
        }
        return node
    }

    func path(to target: JSONNode) throws -> String? {
        let text = source as NSString
        var node = root
        var path = "$"
        while node !== target {
            try Task.checkCancellation()
            guard let index = childIndex(in: node, at: target.range.location) else { return nil }
            let child = node.children[index]
            guard NSMaxRange(child.range) >= NSMaxRange(target.range) else { return nil }
            if let key = child.key {
                let raw = text.substring(with: key)
                let decoded = Self.decodedString(raw)
                for (index, sibling) in node.children.enumerated() where sibling !== child {
                    if index.isMultiple(of: 1024) { try Task.checkCancellation() }
                    guard let siblingKey = sibling.key else { continue }
                    let candidate = Self.decodedString(text.substring(with: siblingKey))
                    if decoded.utf8.elementsEqual(candidate.utf8) { return nil }
                }
                path += "[" + raw + "]"
            } else {
                path += "[\(index)]"
            }
            node = child
        }
        return path
    }

    private func childIndex(in node: JSONNode, at offset: Int) -> Int? {
        var low = 0
        var high = node.children.count
        while low < high {
            let mid = (low + high) / 2
            let child = node.children[mid]
            let start = child.key?.location ?? child.range.location
            if start <= offset { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
    }

    static func decodedString(_ raw: String) -> String {
        guard raw.contains("\\") else { return String(raw.dropFirst().dropLast()) }
        return (try? JSONDecoder().decode(String.self, from: Data(raw.utf8))) ?? raw
    }

    private static func indent(_ depth: Int) -> String {
        "\n" + String(repeating: " ", count: depth * 2)
    }
}

struct JSONParser {
    static let maximumBytes = 5 * 1024 * 1024
    static let maximumDepth = 128

    private let input: [UInt16]
    private var tokens: [JSONDocument.Token] = []
    private var offset = 0
    private var nextCancellationCheck = 0

    static func parse(_ source: String) throws -> JSONDocument {
        guard source.utf8.count <= maximumBytes else {
            throw JSONParseError(reason: .inputTooLarge, offset: 0, line: 1, column: 1)
        }
        var parser = Self(input: Array(source.utf16))
        if parser.current == 0xFEFF { parser.offset += 1 }
        parser.skipWhitespace()
        let root = try parser.parseValue(depth: 0, key: nil)
        parser.skipWhitespace()
        guard parser.current == nil else { throw parser.error(.trailingContent) }
        try Task.checkCancellation()
        return JSONDocument(source: source, root: root, tokens: parser.tokens)
    }

    private var current: UInt16? {
        offset < input.count ? input[offset] : nil
    }

    private mutating func parseValue(depth: Int, key: NSRange?) throws -> JSONNode {
        try checkCancellation()
        let start = offset
        let kind: JSONNode.Kind
        var children: [JSONNode] = []
        switch current {
        case 0x7B, 0x5B:
            guard depth < Self.maximumDepth else { throw error(.nestingTooDeep) }
            let isObject = current == 0x7B
            kind = isObject ? .object : .array
            let end: UInt16 = isObject ? 0x7D : 0x5D
            punctuation()
            skipWhitespace()
            if current != end {
                while true {
                    skipWhitespace()
                    var childKey: NSRange?
                    if isObject {
                        guard current == 0x22 else {
                            throw error(current == nil ? .unclosedContainer : .expectedKey)
                        }
                        childKey = try parseString(kind: .key)
                        skipWhitespace()
                        guard current == 0x3A else { throw error(.expectedColon) }
                        punctuation()
                        skipWhitespace()
                    }
                    children.append(try parseValue(depth: depth + 1, key: childKey))
                    skipWhitespace()
                    if current == end { break }
                    guard current == 0x2C else {
                        throw error(current == nil ? .unclosedContainer : .expectedSeparator)
                    }
                    let commaOffset = offset
                    punctuation()
                    skipWhitespace()
                    if current == end { throw error(.trailingComma, at: commaOffset) }
                }
            }
            punctuation()
        case 0x22:
            kind = .string
            _ = try parseString(kind: .string)
        case 0x74:
            kind = .boolean
            try literal("true")
        case 0x66:
            kind = .boolean
            try literal("false")
        case 0x6E:
            kind = .null
            try literal("null")
        case 0x2D?, (0x30...0x39)?:
            kind = .number
            try parseNumber()
        default:
            throw error(.expectedValue)
        }
        return JSONNode(kind: kind, range: span(from: start), key: key, children: children)
    }

    private mutating func parseString(kind: JSONDocument.Token.Kind) throws -> NSRange {
        guard current == 0x22 else { throw error(.invalidString) }
        let start = offset
        offset += 1
        while let character = current {
            try checkCancellation()
            switch character {
            case 0x22:
                offset += 1
                let range = span(from: start)
                tokens.append(.init(kind: kind, range: range))
                return range
            case 0x00...0x1F:
                throw error(.invalidString)
            case 0x5C:
                offset += 1
                switch current {
                case 0x22, 0x2F, 0x5C, 0x62, 0x66, 0x6E, 0x72, 0x74:
                    offset += 1
                case 0x75:
                    offset += 1
                    for _ in 0..<4 {
                        switch current {
                        case (0x30...0x39)?, (0x41...0x46)?, (0x61...0x66)?: offset += 1
                        default: throw error(.invalidString)
                        }
                    }
                default:
                    throw error(.invalidString)
                }
            default:
                offset += 1
            }
        }
        throw error(.invalidString)
    }

    private mutating func parseNumber() throws {
        let start = offset
        if current == 0x2D { offset += 1 }
        if current == 0x30 {
            offset += 1
        } else {
            try digits()
        }
        if current == 0x2E {
            offset += 1
            try digits()
        }
        if current == 0x65 || current == 0x45 {
            offset += 1
            if current == 0x2B || current == 0x2D { offset += 1 }
            try digits()
        }
        tokens.append(.init(kind: .number, range: span(from: start)))
    }

    private mutating func digits() throws {
        let start = offset
        while case (0x30...0x39)? = current {
            try checkCancellation()
            offset += 1
        }
        guard offset != start else { throw error(.invalidSyntax) }
    }

    private mutating func literal(_ value: String) throws {
        let start = offset
        for character in value.utf16 {
            guard current == character else { throw error(.invalidSyntax) }
            offset += 1
        }
        tokens.append(.init(kind: .literal, range: span(from: start)))
    }

    private mutating func punctuation() {
        tokens.append(.init(kind: .punctuation, range: NSRange(location: offset, length: 1)))
        offset += 1
    }

    private mutating func skipWhitespace() {
        while current == 0x20 || current == 0x09 || current == 0x0A || current == 0x0D {
            offset += 1
        }
    }

    private func span(from start: Int) -> NSRange {
        NSRange(location: start, length: offset - start)
    }

    private mutating func checkCancellation() throws {
        if offset >= nextCancellationCheck {
            try Task.checkCancellation()
            nextCancellationCheck = offset + 1024
        }
    }

    private func error(_ reason: JSONParseError.Reason, at position: Int? = nil) -> JSONParseError {
        let offset = position ?? self.offset
        var line = 1
        var column = 1
        var previousWasCR = false
        for character in input.prefix(offset) {
            if character == 0x0D || (character == 0x0A && !previousWasCR) {
                line += 1
                column = 1
            } else if character != 0x0A && !(0xDC00...0xDFFF).contains(character) {
                column += 1
            }
            previousWasCR = character == 0x0D
        }
        return JSONParseError(reason: reason, offset: offset, line: line, column: column)
    }
}
