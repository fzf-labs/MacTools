import Foundation
import Yams

enum JSONConversions {
    enum Failure: Error { case invalidInput, outputTooLarge }

    enum Output: Sendable {
        case escaped, unescaped, xml, yaml, typeScript

        func render(_ document: JSONDocument) throws -> String {
            let source = document.source as NSString
            switch self {
            case .escaped:
                let result = try JSONConversions.quote(document.source)
                try JSONConversions.checkSize(result)
                return result
            case .unescaped:
                guard document.root.kind == .string else { throw Failure.invalidInput }
                let literal = source.substring(with: document.root.range)
                let decoded = try JSONDecoder().decode(String.self, from: Data(literal.utf8))
                return try JSONParser.parse(decoded).rendered(pretty: true)
            case .xml:
                var output = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                try JSONConversions.writeXML(document.root, source: source, tag: "json", into: &output, depth: 0)
                return output
            case .yaml:
                let node = try JSONConversions.makeYAMLNode(document.root, source: source)
                let result = try Yams.serialize(node: node, indent: 2, allowUnicode: true)
                try JSONConversions.checkSize(result)
                return result
            case .typeScript:
                let result = "type Root = " + (try JSONConversions.type(of: document.root, source: source, depth: 0)) + ";"
                try JSONConversions.checkSize(result)
                return result
            }
        }
    }

    static func importPasted(_ source: String) throws -> String? {
        guard source.utf8.count <= JSONParser.maximumBytes else { return nil }
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let document = try? JSONParser.parse(source) {
            let formatted = try document.rendered(pretty: true)
            return formatted == source ? nil : formatted
        }

        // Keep malformed JSON visible so the editor can diagnose it instead of importing it as YAML.
        let first = trimmed.drop(while: { $0 == "\u{FEFF}" || $0.isWhitespace }).first
        guard first != "{", first != "[" else { return nil }

        let converted: String
        if trimmed.hasPrefix("<") {
            converted = try fromXML(trimmed)
        } else if let params = try fromURLParameters(trimmed) {
            converted = params
        } else {
            guard looksLikeYAML(trimmed), let yaml = try Yams.compose(yaml: trimmed) else { return nil }
            guard yaml.sequence != nil || yaml.mapping != nil else { return nil }
            var output = ""
            try writeYAMLNode(yaml, into: &output, depth: 0)
            converted = output
        }
        return try JSONParser.parse(converted).rendered(pretty: true)
    }

    private static func looksLikeYAML(_ source: String) -> Bool {
        source.contains(":") || source.hasPrefix("-") || source.hasPrefix("%YAML")
    }

    private static func fromURLParameters(_ source: String) throws -> String? {
        let query: String
        if let parts = URLComponents(string: source), parts.scheme != nil, parts.host != nil {
            guard let encoded = parts.percentEncodedQuery else { return nil }
            query = encoded
        } else {
            guard !source.contains(where: \.isWhitespace) else { return nil }
            query = source.hasPrefix("?") ? String(source.dropFirst()) : source
        }

        let pairs = query.split(separator: "&", omittingEmptySubsequences: true)
        guard !pairs.isEmpty, pairs.allSatisfy({ $0.contains("=") }) else { return nil }
        var keys: [String] = []
        var values: [String: [String]] = [:]
        for pair in pairs {
            try Task.checkCancellation()
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts[0].replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                  let value = parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                  !key.isEmpty else { throw Failure.invalidInput }
            if values[key] == nil { keys.append(key) }
            values[key, default: []].append(value)
        }
        var output = "{"
        for (index, key) in keys.enumerated() {
            let items = values[key] ?? []
            if index > 0 { output += "," }
            let encoded = try items.map(quote)
            output += try quote(key) + ":" + (encoded.count == 1 ? encoded[0] : "[" + encoded.joined(separator: ",") + "]")
            try checkSize(output)
        }
        return output + "}"
    }

    private static func makeYAMLNode(_ node: JSONNode, source: NSString) throws -> Node {
        try Task.checkCancellation()
        switch node.kind {
        case .object:
            var seenKeys = Set<Data>()
            let members: [(Node, Node)] = try node.children.map { child in
                guard let key = child.key else { throw Failure.invalidInput }
                let name = try yamlString(source.substring(with: key))
                guard seenKeys.insert(Data(name.utf8)).inserted else { throw Failure.invalidInput }
                return (Node(name, Tag(.str), .doubleQuoted), try makeYAMLNode(child, source: source))
            }
            return Node(members, .implicit, .block)
        case .array:
            return Node(try node.children.map { try makeYAMLNode($0, source: source) }, .implicit, .block)
        case .string:
            return Node(try yamlString(source.substring(with: node.range)), Tag(.str), .doubleQuoted)
        case .number, .boolean, .null:
            return Node(source.substring(with: node.range), .implicit, .plain)
        }
    }

    private static func yamlString(_ literal: String) throws -> String {
        try JSONDecoder().decode(String.self, from: Data(literal.utf8))
    }

    private static func writeYAMLNode(_ node: Node, into output: inout String, depth: Int) throws {
        try Task.checkCancellation()
        guard depth <= JSONParser.maximumDepth else { throw Failure.invalidInput }
        switch node {
        case let .mapping(mapping):
            output += "{"
            for (index, pair) in mapping.enumerated() {
                guard case let .scalar(key) = pair.key else { throw Failure.invalidInput }
                if index > 0 { output += "," }
                output += try quote(key.string) + ":"
                try writeYAMLNode(pair.value, into: &output, depth: depth + 1)
            }
            output += "}"
        case let .sequence(sequence):
            output += "["
            for (index, element) in sequence.enumerated() {
                if index > 0 { output += "," }
                try writeYAMLNode(element, into: &output, depth: depth + 1)
            }
            output += "]"
        case let .scalar(scalar):
            switch node.tag {
            case Tag(.null): output += "null"
            case Tag(.bool):
                guard let boolean = node.bool else { throw Failure.invalidInput }
                output += boolean ? "true" : "false"
            case Tag(.int), Tag(.float):
                let raw = scalar.string.replacingOccurrences(of: "_", with: "")
                let number = raw.hasPrefix("+") ? String(raw.dropFirst()) : raw
                if (try? JSONParser.parse(number))?.root.kind == .number {
                    output += number
                } else if let integer = node.int, node.tag == Tag(.int) {
                    output += String(integer)
                } else if let decimal = node.float, decimal.isFinite, node.tag == Tag(.float) {
                    output += String(decimal)
                } else {
                    throw Failure.invalidInput
                }
            default: output += try quote(scalar.string)
            }
        case .alias:
            throw Failure.invalidInput
        }
        try checkSize(output)
    }

    private static func fromXML(_ source: String) throws -> String {
        guard !source.contains("<!DOCTYPE") else { throw Failure.invalidInput }
        let reader = XMLReader()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), let root = reader.root else { throw Failure.invalidInput }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    private final class XMLReader: NSObject, XMLParserDelegate {
        struct Element {
            let name: String
            let attributes: [String: String]
            var text = ""
            var children: [String: [Any]] = [:]
        }
        private var stack: [Element] = []
        private(set) var root: [String: Any]?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes attributeDict: [String: String]) {
            guard stack.count < JSONParser.maximumDepth, !Task.isCancelled else {
                parser.abortParsing()
                return
            }
            stack.append(Element(name: elementName, attributes: attributeDict))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            guard let element = stack.popLast() else { return }
            var fields = element.children.mapValues { values -> Any in
                values.count == 1 ? values[0] : values
            }
            let text = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !element.attributes.isEmpty { fields["@attributes"] = element.attributes }
            if !fields.isEmpty, !text.isEmpty { fields["#text"] = text }
            let value: Any = fields.isEmpty ? element.text : fields
            if stack.isEmpty {
                root = [element.name: value]
            } else {
                stack[stack.count - 1].children[element.name, default: []].append(value)
            }
        }
    }

    private static func writeXML(_ node: JSONNode, source: NSString, tag: String,
                                 member: String? = nil, into output: inout String, depth: Int) throws {
        try Task.checkCancellation()
        let indentation = String(repeating: "  ", count: depth)
        output += indentation + "<" + tag
        if let member { output += " name=\"" + (try xmlEscape(member)) + "\"" }
        if node.kind == .null {
            output += " nil=\"true\" />\n"
        } else if node.kind == .object || node.kind == .array {
            output += ">\n"
            for child in node.children {
                let name = child.key.map { JSONDocument.decodedString(source.substring(with: $0)) }
                try writeXML(child, source: source, tag: name == nil ? "item" : "member",
                             member: name, into: &output, depth: depth + 1)
            }
            output += indentation + "</" + tag + ">\n"
        } else {
            let raw = source.substring(with: node.range)
            let value = node.kind == .string ? JSONDocument.decodedString(raw) : raw
            output += ">" + (try xmlEscape(value)) + "</" + tag + ">\n"
        }
        try checkSize(output)
    }

    private static func xmlEscape(_ text: String) throws -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x26: result += "&amp;"
            case 0x3C: result += "&lt;"
            case 0x3E: result += "&gt;"
            case 0x22: result += "&quot;"
            case 0x09, 0x0A, 0x0D: result += "&#\(scalar.value);"
            case 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: result.unicodeScalars.append(scalar)
            default: throw Failure.invalidInput
            }
        }
        return result
    }

    private static func type(of node: JSONNode, source: NSString, depth: Int) throws -> String {
        try Task.checkCancellation()
        switch node.kind {
        case .string, .number, .boolean, .null:
            return node.kind.rawValue
        case .array:
            var seen: Set<String> = []
            var union = ""
            for child in node.children {
                let rendered = try type(of: child, source: source, depth: depth)
                if seen.insert(rendered).inserted {
                    union += (union.isEmpty ? "" : " | ") + rendered
                    try checkSize(union)
                }
            }
            return "Array<" + (union.isEmpty ? "unknown" : union) + ">"
        case .object:
            var keys: [String] = []
            var fields: [String: JSONNode] = [:]
            for child in node.children {
                guard let key = child.key else { continue }
                let name = JSONDocument.decodedString(source.substring(with: key))
                if fields[name] == nil { keys.append(name) }
                fields[name] = child
            }
            let padding = String(repeating: "  ", count: depth)
            var output = "{\n"
            for key in keys {
                guard let child = fields[key] else { continue }
                output += try padding + "  " + quote(key) + ": " + type(of: child, source: source, depth: depth + 1) + ";\n"
                try checkSize(output)
            }
            return output + padding + "}"
        }
    }

    private static func quote(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(text), as: UTF8.self)
    }

    private static func checkSize(_ text: String) throws {
        guard text.utf8.count <= JSONParser.maximumBytes else { throw Failure.outputTooLarge }
    }
}
