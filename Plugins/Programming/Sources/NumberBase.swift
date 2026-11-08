import Foundation

struct NumberBaseRendering: Equatable, Sendable, Identifiable {
    let radix: Int
    let text: String
    var id: Int { radix }
}

struct NumberBaseValue: Equatable, Sendable {
    let renderings: [NumberBaseRendering]
}

enum NumberBaseOutcome: Equatable, Sendable {
    case empty
    case invalid
    case overflow
    case value(NumberBaseValue)
}

enum NumberBase {
    /// Bases shown together. 2, 8, 10, and 16 stay prefixed; the others are plain digits.
    static let outputRadices = [2, 3, 4, 8, 10, 12, 16, 32, 36]

    static func convert(_ text: String) -> NumberBaseOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard !trimmed.hasPrefix("-") && !trimmed.hasPrefix("+") else { return .invalid }

        let radix: Int
        let digits: Substring
        if trimmed.count >= 2, trimmed.hasPrefix("0") {
            switch trimmed[trimmed.index(trimmed.startIndex, offsetBy: 1)] {
            case "x", "X":
                radix = 16
                digits = trimmed.dropFirst(2)
            case "b", "B":
                radix = 2
                digits = trimmed.dropFirst(2)
            case "o", "O":
                radix = 8
                digits = trimmed.dropFirst(2)
            default:
                radix = inferredRadix(trimmed)
                digits = Substring(trimmed)
            }
        } else {
            radix = inferredRadix(trimmed)
            digits = Substring(trimmed)
        }

        switch parse(digits, radix: radix) {
        case .invalid:
            return .invalid
        case .overflow:
            return .overflow
        case .value(let number):
            return .value(NumberBaseValue(renderings: outputRadices.map { radix in
                NumberBaseRendering(radix: radix, text: render(number, radix: radix))
            }))
        }
    }

    private static func render(_ number: UInt64, radix: Int) -> String {
        let digits = String(number, radix: radix)
        switch radix {
        case 2: return "0b" + digits
        case 8: return "0o" + digits
        case 16: return "0x" + digits
        default: return digits
        }
    }

    private static func inferredRadix(_ text: String) -> Int {
        var highest = 0
        for character in text where character != "_" {
            guard let digit = digitValue(character) else { continue }
            highest = max(highest, digit)
        }
        if highest >= 16 { return 36 }
        if highest >= 10 { return 16 }
        return 10
    }

    private enum ParseResult {
        case invalid
        case overflow
        case value(UInt64)
    }

    private static func parse(_ digits: Substring, radix: Int) -> ParseResult {
        var value: UInt64 = 0
        var sawDigit = false
        for character in digits {
            if character == "_" { continue }
            guard let digit = digitValue(character), digit < radix else { return .invalid }
            let (scaled, scaleOverflow) = value.multipliedReportingOverflow(by: UInt64(radix))
            if scaleOverflow { return .overflow }
            let (sum, addOverflow) = scaled.addingReportingOverflow(UInt64(digit))
            if addOverflow { return .overflow }
            value = sum
            sawDigit = true
        }
        return sawDigit ? .value(value) : .invalid
    }

    private static func digitValue(_ character: Character) -> Int? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return nil }
        switch scalar.value {
        case 48...57: return Int(scalar.value - 48)
        case 65...90: return Int(scalar.value - 55)
        case 97...122: return Int(scalar.value - 87)
        default: return nil
        }
    }
}
