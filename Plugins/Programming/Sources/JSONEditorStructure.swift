import Foundation

struct JSONEditorStructure: Sendable {
    struct Fold: Sendable {
        let line: Int
        let hidden: NSRange
    }

    let id = UUID()
    let lineStarts: [Int]
    let folds: [Fold]

    static let empty = Self(lineStarts: [0], folds: [])

    static func make(source: String, document: JSONDocument?) throws -> Self {
        var starts = [0]
        var offset = 0
        var previousWasCR = false
        for unit in source.utf16 {
            offset += 1
            switch unit {
            case 0x0D: starts.append(offset)
            case 0x0A where previousWasCR: starts[starts.count - 1] = offset
            case 0x0A: starts.append(offset)
            default: break
            }
            previousWasCR = unit == 0x0D
            if offset.isMultiple(of: 4096) { try Task.checkCancellation() }
        }

        var folds: [Fold] = []
        func collect(_ node: JSONNode) throws {
            guard node.kind == .object || node.kind == .array else { return }
            try Task.checkCancellation()
            let line = lineIndex(for: node.range.location, in: starts)
            let end = NSMaxRange(node.range) - 1
            if line != lineIndex(for: end, in: starts), folds.last?.line != line {
                let start = node.range.location + 1
                folds.append(Fold(line: line, hidden: NSRange(location: start, length: end - start)))
            }
            for child in node.children { try collect(child) }
        }
        if let document, starts.count > 1 { try collect(document.root) }
        return Self(lineStarts: starts, folds: folds)
    }

    func lineIndex(for offset: Int) -> Int {
        Self.lineIndex(for: offset, in: lineStarts)
    }

    func fold(on line: Int) -> Fold? {
        var low = 0
        var high = folds.count
        while low < high {
            let mid = (low + high) / 2
            if folds[mid].line < line { low = mid + 1 } else { high = mid }
        }
        return low < folds.count && folds[low].line == line ? folds[low] : nil
    }

    private static func lineIndex(for offset: Int, in starts: [Int]) -> Int {
        var low = 1
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }
}
