import Foundation

enum JSONPathQuery {
    private enum Step { case key(String), index(Int), wildcard, descendant(String?) }

    static func evaluate(_ source: String, path: String, lines: Bool = false) throws -> String {
        try ProgrammingFailure.checkSize(path, maximum: 4096)
        let steps = try parse(path)
        let document = try JSONTools.checkedDocument(source)
        let text = source as NSString
        var nodes = [document.root]
        func key(_ node: JSONNode) throws -> String? {
            try node.key.map { try JSONTools.string(text.substring(with: $0)) }
        }
        func matching(_ a: String?, _ b: String) -> Bool { a?.utf8.elementsEqual(b.utf8) == true }
        for step in steps {
            try Task.checkCancellation()
            var next: [JSONNode] = []
            func append(_ node: JSONNode) throws {
                guard next.count < 10_000 else { throw ProgrammingFailure.tooManyResults }
                next.append(node)
            }
            func descend(_ node: JSONNode, name: String?) throws {
                try Task.checkCancellation()
                for child in node.children {
                    if let name {
                        if node.kind == .object, matching(try key(child), name) { try append(child) }
                    } else { try append(child) }
                    try descend(child, name: name)
                }
            }
            for node in nodes {
                switch step {
                case .key(let name):
                    if node.kind == .object {
                        for child in node.children where matching(try key(child), name) { try append(child) }
                    }
                case .index(let offset):
                    let index = offset < 0 ? node.children.count + offset : offset
                    if node.kind == .array, index >= 0, index < node.children.count { try append(node.children[index]) }
                case .wildcard:
                    for child in node.children { try append(child) }
                case .descendant(let name): try descend(node, name: name)
                }
            }
            nodes = next
        }
        var output = lines ? "" : "["
        var bytes = output.utf8.count
        for (index, node) in nodes.enumerated() {
            try Task.checkCancellation()
            let raw = text.substring(with: node.range)
            let value = lines && node.kind == .string ? try JSONTools.string(raw) : raw
            let separator = index > 0 ? (lines ? "\n" : ",") : ""
            bytes += value.utf8.count + separator.utf8.count
            guard bytes < JSONParser.maximumBytes else { throw ProgrammingFailure.tooLarge }
            output += separator + value
        }
        if lines { return output }
        output += "]"
        return try JSONParser.parse(output).rendered(pretty: true)
    }

    private static func parse(_ path: String) throws -> [Step] {
        let chars = Array(path.trimmingCharacters(in: .whitespacesAndNewlines))
        guard chars.first == "$" else { throw ProgrammingFailure.invalidPath }
        var index = 1, steps: [Step] = []
        func name() throws -> String {
            let start = index
            while index < chars.count, chars[index] != ".", chars[index] != "[", !chars[index].isWhitespace {
                guard chars[index].isLetter || chars[index].isNumber || chars[index] == "_" || chars[index] == "$" else {
                    throw ProgrammingFailure.invalidPath
                }
                index += 1
            }
            guard index > start, !chars[start].isNumber else { throw ProgrammingFailure.invalidPath }
            return String(chars[start..<index])
        }
        while index < chars.count {
            guard steps.count < 128 else { throw ProgrammingFailure.invalidPath }
            if chars[index] == "." {
                index += 1
                let recursive = index < chars.count && chars[index] == "."
                if recursive { index += 1 }
                if index < chars.count && chars[index] == "*" {
                    index += 1; steps.append(recursive ? .descendant(nil) : .wildcard)
                } else {
                    let field = try name()
                    steps.append(recursive ? .descendant(field) : .key(field))
                }
            } else if chars[index] == "[" {
                index += 1
                guard index < chars.count else { throw ProgrammingFailure.invalidPath }
                if chars[index] == "\"" || chars[index] == "'" {
                    let quote = chars[index]
                    index += 1
                    var literal = "\"", closed = false
                    while index < chars.count {
                        let char = chars[index]; index += 1
                        if char == quote { closed = true; break }
                        if char == "\\" {
                            guard index < chars.count else { throw ProgrammingFailure.invalidPath }
                            let escaped = chars[index]; index += 1
                            literal += quote == "'" && escaped == "'" ? "'" : "\\" + String(escaped)
                        } else { literal += char == "\"" ? "\\\"" : String(char) }
                    }
                    literal += "\""
                    guard closed, let field = try? JSONTools.string(literal) else { throw ProgrammingFailure.invalidPath }
                    steps.append(.key(field))
                } else if chars[index] == "*" {
                    index += 1; steps.append(.wildcard)
                } else {
                    let start = index
                    if chars[index] == "-" { index += 1 }
                    while index < chars.count, chars[index].isASCII, chars[index].isNumber { index += 1 }
                    guard let offset = Int(String(chars[start..<index])), offset != Int.min else { throw ProgrammingFailure.invalidPath }
                    steps.append(.index(offset))
                }
                guard index < chars.count, chars[index] == "]" else { throw ProgrammingFailure.invalidPath }
                index += 1
            } else { throw ProgrammingFailure.invalidPath }
        }
        return steps
    }
}
