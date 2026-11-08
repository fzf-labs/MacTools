import Foundation

enum JSONStructuralDiff {
    struct Change: Equatable, Sendable {
        let path: String
        let before: String?
        let after: String?
    }

    static func compare(_ left: String, _ right: String) throws -> [Change] {
        let a = try JSONTools.checkedDocument(left)
        let b = try JSONTools.checkedDocument(right)
        let aText = left as NSString, bText = right as NSString
        var changes: [Change] = []
        var outputBytes = 0
        func append(_ path: String, _ before: JSONNode?, _ after: JSONNode?) throws {
            guard changes.count < 1000 else { throw ProgrammingFailure.tooManyResults }
            let old = before.map { aText.substring(with: $0.range) }
            let new = after.map { bText.substring(with: $0.range) }
            outputBytes += path.utf8.count + (old?.utf8.count ?? 0) + (new?.utf8.count ?? 0)
            guard outputBytes <= JSONParser.maximumBytes else { throw ProgrammingFailure.tooLarge }
            changes.append(Change(path: path, before: old, after: new))
        }
        func members(_ node: JSONNode, _ text: NSString) throws -> [(String, JSONNode)] {
            try node.children.map { (try JSONTools.string(text.substring(with: $0.key!)), $0) }
        }
        func visit(_ a: JSONNode, _ b: JSONNode, _ path: String) throws {
            try Task.checkCancellation()
            guard a.kind == b.kind else { try append(path, a, b); return }
            switch a.kind {
            case .object:
                let old = try members(a, aText), new = try members(b, bText)
                let oldMap = Dictionary(uniqueKeysWithValues: old.map { (Data($0.0.utf8), $0.1) })
                let newMap = Dictionary(uniqueKeysWithValues: new.map { (Data($0.0.utf8), $0.1) })
                for (key, child) in old {
                    let childPath = path + "[" + JSONTools.quoted(key) + "]"
                    if let other = newMap[Data(key.utf8)] { try visit(child, other, childPath) }
                    else { try append(childPath, child, nil) }
                }
                for (key, child) in new where oldMap[Data(key.utf8)] == nil {
                    try append(path + "[" + JSONTools.quoted(key) + "]", nil, child)
                }
            case .array:
                for index in 0..<max(a.children.count, b.children.count) {
                    let path = path + "[\(index)]"
                    if index < a.children.count && index < b.children.count { try visit(a.children[index], b.children[index], path) }
                    else { try append(path, index < a.children.count ? a.children[index] : nil, index < b.children.count ? b.children[index] : nil) }
                }
            default:
                var old = aText.substring(with: a.range), new = bText.substring(with: b.range)
                if a.kind == .number {
                    old = JSONTools.normalizedNumber(old); new = JSONTools.normalizedNumber(new)
                } else if a.kind == .string {
                    old = try JSONTools.string(old); new = try JSONTools.string(new)
                }
                if !old.utf8.elementsEqual(new.utf8) { try append(path, a, b) }
            }
        }
        try visit(a.root, b.root, "$")
        return changes
    }

}
