import Foundation

/// Shared structural operations preserve original number tokens and compare decoded keys.
enum JSONTools {
    static func checkedDocument(_ source: String) throws -> JSONDocument {
        let document = try JSONParser.parse(source)
        let text = source as NSString
        func visit(_ node: JSONNode) throws {
            try Task.checkCancellation()
            var keys = Set<Data>()
            for child in node.children {
                if let range = child.key {
                    let key = try string(text.substring(with: range))
                    guard keys.insert(Data(key.utf8)).inserted else { throw ProgrammingFailure.duplicateKey }
                }
                try visit(child)
            }
            if node.kind == .string { _ = try string(text.substring(with: node.range)) }
        }
        try visit(document.root)
        return document
    }

    static func string(_ literal: String) throws -> String {
        do { return try JSONDecoder().decode(String.self, from: Data(literal.utf8)) }
        catch { throw ProgrammingFailure.invalidEscape }
    }

    static func quoted(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }

    /// Canonical decimal representation without converting JSON numbers to floating point.
    static func normalizedNumber(_ raw: String) -> String {
        let parts = raw.lowercased().split(separator: "e", omittingEmptySubsequences: false)
        let negative = parts[0].hasPrefix("-")
        let mantissa = negative ? parts[0].dropFirst() : parts[0][...]
        let fraction = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        var digits = mantissa.filter { $0 != "." }
        digits.removeAllLeadingZeros()
        guard !digits.isEmpty else { return "0" }
        var shift = -(fraction.count == 2 ? fraction[1].count : 0)
        while digits.last == "0" { digits.removeLast(); shift += 1 }
        let exponent = parts.count == 2 ? String(parts[1]) : "0"
        return (negative ? "-" : "") + digits + "e" + add(exponent, shift)
    }

    private static func add(_ exponent: String, _ adjustment: Int) -> String {
        func split(_ value: String) -> (Bool, [Int]) {
            let negative = value.hasPrefix("-")
            let digits = value.filter { $0 != "-" && $0 != "+" }.drop(while: { $0 == "0" })
            return (negative && !digits.isEmpty, digits.isEmpty ? [0] : digits.map { $0.wholeNumberValue! })
        }
        let (leftNegative, left) = split(exponent)
        let (rightNegative, right) = split(String(adjustment))
        if leftNegative == rightNegative {
            var output: [Int] = [], carry = 0
            let a = Array(left.reversed()), b = Array(right.reversed())
            for index in 0..<max(a.count, b.count) {
                let sum = (index < a.count ? a[index] : 0) + (index < b.count ? b[index] : 0) + carry
                output.append(sum % 10); carry = sum / 10
            }
            if carry > 0 { output.append(carry) }
            let value = output.reversed().map(String.init).joined()
            return leftNegative && value != "0" ? "-" + value : value
        }
        let leftLarger = left.count != right.count ? left.count > right.count : !left.lexicographicallyPrecedes(right)
        let a = Array((leftLarger ? left : right).reversed())
        let b = Array((leftLarger ? right : left).reversed())
        var output: [Int] = [], borrow = 0
        for index in a.indices {
            var difference = a[index] - (index < b.count ? b[index] : 0) - borrow
            borrow = difference < 0 ? 1 : 0
            if difference < 0 { difference += 10 }
            output.append(difference)
        }
        while output.count > 1 && output.last == 0 { output.removeLast() }
        let value = output.reversed().map(String.init).joined()
        return value != "0" && (leftLarger ? leftNegative : rightNegative) ? "-" + value : value
    }
}

private extension String {
    mutating func removeAllLeadingZeros() {
        self = String(drop(while: { $0 == "0" }))
    }
}
