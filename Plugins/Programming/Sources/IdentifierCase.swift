import Foundation

enum IdentifierStyle: String, CaseIterable, Identifiable, Equatable, Sendable {
    case camel
    case pascal
    case snake
    case kebab
    case constant

    var id: String { rawValue }

    /// Command-1 through Command-5, in the order the results are shown.
    var shortcut: Character {
        let index = (Self.allCases.firstIndex(of: self) ?? 0) + 1
        return Character(String(index))
    }
}

enum IdentifierCase {
    static let maximumBytes = 1_048_576

    static func convert(_ text: String, to style: IdentifierStyle) -> String? {
        guard text.utf8.count <= maximumBytes else { return nil }
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { convertLine(String($0), to: style) }
            .joined(separator: "\n")
    }

    static func convertLine(_ line: String, to style: IdentifierStyle) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let words = words(in: trimmed)
        guard !words.isEmpty else { return trimmed }
        switch style {
        case .camel:
            return words.enumerated().map { index, word in
                index == 0 ? word : capitalized(word)
            }.joined()
        case .pascal:
            return words.map(capitalized).joined()
        case .snake:
            return words.joined(separator: "_")
        case .kebab:
            return words.joined(separator: "-")
        case .constant:
            return words.joined(separator: "_").uppercased()
        }
    }

    private static func words(in identifier: String) -> [String] {
        var words: [String] = []
        var current = ""
        let characters = Array(identifier)
        for index in characters.indices {
            let character = characters[index]
            if character == "_" || character == "-" || character.isWhitespace {
                append(&words, current)
                current = ""
                continue
            }
            if character.isUppercase, !current.isEmpty {
                let previous = current[current.index(before: current.endIndex)]
                let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
                if previous.isLowercase || previous.isNumber || nextIsLower {
                    append(&words, current)
                    current = ""
                }
            }
            current.append(character)
        }
        append(&words, current)
        return words.map { $0.lowercased() }
    }

    private static func append(_ words: inout [String], _ word: String) {
        guard !word.isEmpty else { return }
        words.append(word)
    }

    private static func capitalized(_ word: String) -> String {
        guard let first = word.first else { return word }
        return first.uppercased() + word.dropFirst()
    }
}
