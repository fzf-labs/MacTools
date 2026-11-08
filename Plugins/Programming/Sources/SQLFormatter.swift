import Foundation

/// A lexical formatter: it never executes SQL or rewrites a literal, identifier, or comment.
enum SQLFormatter {
    enum Dialect: String, CaseIterable, Sendable { case mysql, postgresql }
    struct Token: Equatable, Sendable {
        enum Kind: Sendable { case word, literal, symbol, comment, lineComment }
        let text: String
        let kind: Kind
        var separated = false
        var newlineBefore = false
        var keyword: String { kind == .word ? text.uppercased() : "" }
    }

    static func format(_ input: String, dialect: Dialect) throws -> String {
        let tokens = try tokenize(input, dialect: dialect)
        var output = "", line = "", depth = 0
        var previous: Token?
        let clauses: Set<String> = ["SELECT", "FROM", "WHERE", "HAVING", "LIMIT", "OFFSET", "RETURNING", "VALUES", "SET", "UNION", "EXCEPT", "INTERSECT"]
        func flush() {
            guard !line.isEmpty else { return }
            if !output.isEmpty { output += "\n" }
            output += String(repeating: "  ", count: depth) + line
            line = ""
        }
        for (index, token) in tokens.enumerated() {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let nextKeyword = index + 1 < tokens.count ? tokens[index + 1].keyword : ""
            let startsClause = clauses.contains(token.keyword) ||
                (["GROUP", "ORDER", "PARTITION"].contains(token.keyword) && nextKeyword == "BY") ||
                (["LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS"].contains(token.keyword) && ["JOIN", "OUTER"].contains(nextKeyword)) ||
                (token.keyword == "JOIN" && !["LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS"].contains(previous?.keyword ?? ""))
            if startsClause || ["AND", "OR"].contains(token.keyword) ||
                (dialect == .postgresql && token.newlineBefore && token.kind == .literal && previous?.kind == .literal) { flush() }
            if token.text == ")" {
                guard depth > 0 else { throw ProgrammingFailure.unbalancedSQL }
                depth -= 1
            }
            if token.kind == .comment || token.kind == .lineComment {
                flush()
                line += token.text
                flush()
            } else {
                let noSpaceBefore = [",", ";", ")", ".", "::"].contains(token.text)
                let noSpaceAfter = ["(", ".", "::"].contains(previous?.text ?? "")
                // Preserve token adjacency for prefixes, exponents, and custom operators.
                if !line.isEmpty && (token.separated || previous?.text == ",") && !noSpaceBefore && !noSpaceAfter { line += " " }
                line += token.text
                if token.text == "(" {
                    depth += 1
                    guard depth <= 128 else { throw ProgrammingFailure.tooLarge }
                }
                if token.text == ";" { flush() }
            }
            previous = token
        }
        guard depth == 0 else { throw ProgrammingFailure.unbalancedSQL }
        flush()
        try ProgrammingFailure.checkSize(output, maximum: 5 * 1_048_576)
        return output
    }

    static func tokenize(_ input: String, dialect: Dialect) throws -> [Token] {
        try ProgrammingFailure.checkSize(input)
        let chars = Array(input)
        var index = 0, tokens: [Token] = []
        var separated = false, newlineBefore = false
        func matches(_ value: String, at offset: Int) -> Bool {
            let expected = Array(value)
            guard offset + expected.count <= chars.count else { return false }
            return chars[offset..<(offset + expected.count)].elementsEqual(expected)
        }
        while index < chars.count {
            if index.isMultiple(of: 512) { try Task.checkCancellation() }
            if chars[index].isWhitespace {
                separated = true
                newlineBefore = newlineBefore || String(chars[index]).contains(where: { $0.isNewline })
                index += 1
                continue
            }
            let start = index
            var kind: Token.Kind = .symbol
            let isDashComment = matches("--", at: index) &&
                (dialect == .postgresql || index + 2 == chars.count || chars[index + 2].isWhitespace)
            if isDashComment || (dialect == .mysql && chars[index] == "#") {
                kind = .lineComment
                while index < chars.count, chars[index] != "\n", chars[index] != "\r", chars[index] != "\r\n" { index += 1 }
            } else if matches("/*", at: index) {
                kind = .comment
                index += 2
                var nesting = 1
                while index < chars.count && nesting > 0 {
                    if dialect == .postgresql && matches("/*", at: index) { nesting += 1; index += 2 }
                    else if matches("*/", at: index) { nesting -= 1; index += 2 }
                    else { index += 1 }
                }
                guard nesting == 0 else { throw ProgrammingFailure.unclosedSQL }
            } else if dialect == .postgresql && chars[index] == "$",
                      let end = chars[(index + 1)...].firstIndex(of: "$"),
                      (end == index + 1 || (!chars[index + 1].isNumber && chars[(index + 1)..<end].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }))) {
                kind = .literal
                let delimiter = String(chars[index...end])
                index = end + 1
                var closed = false
                while index < chars.count {
                    if matches(delimiter, at: index) { index += delimiter.count; closed = true; break }
                    index += 1
                }
                guard closed else { throw ProgrammingFailure.unclosedSQL }
            } else if chars[index] == "'" || chars[index] == "\"" || (dialect == .mysql && chars[index] == "`") ||
                        (dialect == .postgresql && ["E", "e"].contains(chars[index]) && index + 1 < chars.count && chars[index + 1] == "'") {
                kind = .literal
                let escapePrefix = chars[index] != "'" && chars[index] != "\"" && chars[index] != "`"
                if escapePrefix { index += 1 }
                let quote = chars[index]
                index += 1
                var closed = false
                while index < chars.count {
                    if chars[index] == "\\" && (dialect == .mysql || escapePrefix) && quote != "`" {
                        index += 2
                    } else if chars[index] == quote {
                        index += 1
                        if index < chars.count && chars[index] == quote { index += 1 }
                        else { closed = true; break }
                    } else { index += 1 }
                }
                guard closed else { throw ProgrammingFailure.unclosedSQL }
            } else if chars[index].isLetter || chars[index].isNumber || chars[index] == "_" || chars[index] == "$" {
                kind = .word
                index += 1
                while index < chars.count, chars[index].isLetter || chars[index].isNumber || chars[index] == "_" || chars[index] == "$" { index += 1 }
            } else {
                let operators = ["->>", "#>>", "<=>", "::", "->", "#>", ">=", "<=", "<>", "!=", "||", "&&", ":=", "@>", "<@", "?&", "?|", "<<", ">>"]
                if let op = operators.first(where: { matches($0, at: index) }) { index += op.count }
                else { index += 1 }
            }
            guard tokens.count < 100_000 else { throw ProgrammingFailure.tooLarge }
            tokens.append(Token(text: String(chars[start..<index]), kind: kind, separated: separated, newlineBefore: newlineBefore))
            separated = false; newlineBefore = false
        }
        return tokens
    }
}
