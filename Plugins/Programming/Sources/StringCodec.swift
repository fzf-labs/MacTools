import Foundation

enum StringCodec {
    enum Operation: String, CaseIterable, Sendable {
        case escape, unescape, unicodeEncode, unicodeDecode, htmlEncode, htmlDecode
    }

    static func convert(_ input: String, operation: Operation) throws -> String {
        try ProgrammingFailure.checkSize(input)
        let result: String
        switch operation {
        case .escape:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            result = String(String(decoding: try encoder.encode(input), as: UTF8.self).dropFirst().dropLast())
        case .unescape: result = try decodeEscapes(input, unicodeOnly: false)
        case .unicodeDecode: result = try decodeEscapes(input, unicodeOnly: true)
        case .unicodeEncode:
            result = input.utf16.map { unit in
                unit < 128 ? String(UnicodeScalar(unit)!) : String(format: "\\u%04X", unit)
            }.joined()
        case .htmlEncode:
            result = input.unicodeScalars.map { character in
                switch character {
                case "&": "&amp;"
                case "<": "&lt;"
                case ">": "&gt;"
                case "\"": "&quot;"
                case "'": "&#39;"
                default: String(character)
                }
            }.joined()
        case .htmlDecode: result = try decodeEntities(input)
        }
        try ProgrammingFailure.checkSize(result, maximum: 6 * 1_048_576)
        return result
    }

    private static func decodeEscapes(_ input: String, unicodeOnly: Bool) throws -> String {
        let units = Array(input.utf16)
        var output = ""
        var index = 0
        func hexUnit(at start: Int) throws -> UInt16 {
            guard start + 4 <= units.count else { throw ProgrammingFailure.invalidEscape }
            var value: UInt16 = 0
            for unit in units[start..<(start + 4)] {
                let digit: UInt16
                switch unit {
                case 48...57: digit = unit - 48
                case 65...70: digit = unit - 55
                case 97...102: digit = unit - 87
                default: throw ProgrammingFailure.invalidEscape
                }
                value = (value << 4) | digit
            }
            return value
        }
        while index < units.count {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            if units[index] != 92 {
                let start = index
                while index < units.count, units[index] != 92 { index += 1 }
                output += String(decoding: units[start..<index], as: UTF16.self)
                continue
            }
            guard index + 1 < units.count else {
                if unicodeOnly { output += "\\"; break }
                throw ProgrammingFailure.invalidEscape
            }
            let escape = units[index + 1]
            if escape == 117 {
                let high = try hexUnit(at: index + 2)
                index += 6
                let value: UInt32
                if (0xD800...0xDBFF).contains(high) {
                    guard index + 6 <= units.count, units[index] == 92, units[index + 1] == 117 else {
                        throw ProgrammingFailure.invalidEscape
                    }
                    let low = try hexUnit(at: index + 2)
                    guard (0xDC00...0xDFFF).contains(low) else { throw ProgrammingFailure.invalidEscape }
                    value = 0x10000 + (UInt32(high - 0xD800) << 10) + UInt32(low - 0xDC00)
                    index += 6
                } else {
                    guard !(0xDC00...0xDFFF).contains(high) else { throw ProgrammingFailure.invalidEscape }
                    value = UInt32(high)
                }
                guard let scalar = UnicodeScalar(value) else { throw ProgrammingFailure.invalidEscape }
                output.unicodeScalars.append(scalar)
                continue
            }
            index += 2
            if unicodeOnly {
                output += String(decoding: [92, escape], as: UTF16.self)
                continue
            }
            switch escape {
            case 34: output += "\""
            case 47: output += "/"
            case 92: output += "\\"
            case 98: output += "\u{8}"
            case 102: output += "\u{C}"
            case 110: output += "\n"
            case 114: output += "\r"
            case 116: output += "\t"
            default: throw ProgrammingFailure.invalidEscape
            }
        }
        return output
    }

    /// Decode one layer of semicolon-terminated HTML5 references; keep unknown names verbatim.
    private static func decodeEntities(_ input: String) throws -> String {
        var output = ""
        var cursor = input.startIndex
        while cursor < input.endIndex {
            try Task.checkCancellation()
            guard input[cursor] == "&" else {
                let end = input[cursor...].firstIndex(of: "&") ?? input.endIndex
                output += input[cursor..<end]
                cursor = end
                continue
            }
            let start = input.index(after: cursor)
            let window = input[start...].prefix(40)
            guard let end = window.firstIndex(of: ";") else {
                output += "&"; cursor = start; continue
            }
            let name = String(input[start..<end])
            guard name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "#") }) else {
                output += "&"; cursor = start; continue
            }
            if name.hasPrefix("#") {
                let hex = name.hasPrefix("#x") || name.hasPrefix("#X")
                let digits = name.dropFirst(hex ? 2 : 1)
                guard !digits.isEmpty, digits.allSatisfy({ hex ? $0.isHexDigit && $0.isASCII : $0.isASCII && $0.isNumber }),
                      let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = UnicodeScalar(value), value != 0 else {
                    throw ProgrammingFailure.invalidEntity
                }
                output.unicodeScalars.append(scalar)
            } else if let decoded = HTMLEntities.values[name] {
                output += decoded
            } else {
                output += input[cursor...end]
            }
            cursor = input.index(after: end)
        }
        return output
    }
}
