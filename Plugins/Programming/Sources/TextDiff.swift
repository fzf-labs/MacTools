import Foundation

struct TextDiffRow: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case context
        case added
        case removed
    }

    let id: Int
    let kind: Kind
    let text: String
    let leftNumber: Int?
    let rightNumber: Int?
}

struct TextDiffHunk: Equatable, Identifiable, Sendable {
    let id: Int
    let lines: [TextDiffRow]
}

struct TextDiffResult: Equatable, Sendable {
    let added: Int
    let removed: Int
    let hunks: [TextDiffHunk]
    let truncated: Bool
}

enum TextDiffOutcome: Equatable, Sendable {
    case empty
    case tooLarge
    case same
    case value(TextDiffResult)
}

enum TextDiff {
    static let maximumBytes = 1_048_576
    static let contextLines = 3
    /// Changed regions larger than this are shown as one replacement block.
    static let maximumDetailedLines = 800
    static let maximumDisplayedChanges = 2_000

    static func compare(_ left: String, _ right: String) -> TextDiffOutcome {
        if left.isEmpty && right.isEmpty { return .empty }
        guard left.utf8.count <= maximumBytes, right.utf8.count <= maximumBytes else { return .tooLarge }
        let leftLines = lines(left)
        let rightLines = lines(right)
        if leftLines == rightLines { return .same }
        let edits = editScript(leftLines, rightLines)
        return .value(render(edits))
    }

    static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var source = text
        if source.hasSuffix("\r\n") {
            source.removeLast(2)
        } else if source.hasSuffix("\n") || source.hasSuffix("\r") {
            source.removeLast()
        }
        return source.components(separatedBy: .newlines)
    }

    private struct Edit {
        enum Kind {
            case equal
            case insert
            case delete
        }

        let kind: Kind
        let text: String
    }

    private static func editScript(_ left: [String], _ right: [String]) -> [Edit] {
        let prefix = commonPrefixCount(left, right)
        let suffix = commonSuffixCount(left, right, prefix: prefix)
        let leftMiddle = Array(left[prefix..<(left.count - suffix)])
        let rightMiddle = Array(right[prefix..<(right.count - suffix)])
        var edits = left[..<prefix].map { Edit(kind: .equal, text: $0) }
        if leftMiddle.count <= maximumDetailedLines && rightMiddle.count <= maximumDetailedLines {
            edits.append(contentsOf: myers(leftMiddle, rightMiddle))
        } else {
            edits.append(contentsOf: leftMiddle.map { Edit(kind: .delete, text: $0) })
            edits.append(contentsOf: rightMiddle.map { Edit(kind: .insert, text: $0) })
        }
        edits.append(contentsOf: left.suffix(suffix).map { Edit(kind: .equal, text: $0) })
        return edits
    }

    private static func commonPrefixCount(_ left: [String], _ right: [String]) -> Int {
        let limit = min(left.count, right.count)
        var count = 0
        while count < limit && left[count] == right[count] {
            count += 1
        }
        return count
    }

    private static func commonSuffixCount(_ left: [String], _ right: [String], prefix: Int) -> Int {
        var count = 0
        while count < left.count - prefix && count < right.count - prefix &&
            left[left.count - 1 - count] == right[right.count - 1 - count] {
            count += 1
        }
        return count
    }

    private static func myers(_ left: [String], _ right: [String]) -> [Edit] {
        let rowCount = left.count
        let columnCount = right.count
        if rowCount == 0 { return right.map { Edit(kind: .insert, text: $0) } }
        if columnCount == 0 { return left.map { Edit(kind: .delete, text: $0) } }
        let max = rowCount + columnCount
        let offset = max
        var frontier = Array(repeating: 0, count: 2 * max + 1)
        frontier[offset + 1] = 0
        var trace: [[Int]] = []
        trace.reserveCapacity(max + 1)

        for distance in 0...max {
            trace.append(frontier)
            var next = frontier
            for diagonal in stride(from: -distance, through: distance, by: 2) {
                let xStart: Int
                if diagonal == -distance ||
                    (diagonal != distance && frontier[offset + diagonal - 1] < frontier[offset + diagonal + 1]) {
                    xStart = frontier[offset + diagonal + 1]
                } else {
                    xStart = frontier[offset + diagonal - 1] + 1
                }
                var x = xStart
                var y = x - diagonal
                while x < rowCount && y < columnCount && left[x] == right[y] {
                    x += 1
                    y += 1
                }
                next[offset + diagonal] = x
                if x >= rowCount && y >= columnCount {
                    return backtrack(trace, left: left, right: right, offset: offset)
                }
            }
            frontier = next
        }
        return left.map { Edit(kind: .delete, text: $0) } + right.map { Edit(kind: .insert, text: $0) }
    }

    private static func backtrack(
        _ trace: [[Int]],
        left: [String],
        right: [String],
        offset: Int
    ) -> [Edit] {
        var x = left.count
        var y = right.count
        var reversed: [Edit] = []
        for distance in stride(from: trace.count - 1, through: 0, by: -1) {
            let frontier = trace[distance]
            let diagonal = x - y
            let previousDiagonal: Int
            if diagonal == -distance ||
                (diagonal != distance && frontier[offset + diagonal - 1] < frontier[offset + diagonal + 1]) {
                previousDiagonal = diagonal + 1
            } else {
                previousDiagonal = diagonal - 1
            }
            let previousX = frontier[offset + previousDiagonal]
            let previousY = previousX - previousDiagonal
            while x > previousX && y > previousY {
                x -= 1
                y -= 1
                reversed.append(Edit(kind: .equal, text: left[x]))
            }
            if distance > 0 {
                if x == previousX {
                    y -= 1
                    reversed.append(Edit(kind: .insert, text: right[y]))
                } else {
                    x -= 1
                    reversed.append(Edit(kind: .delete, text: left[x]))
                }
            }
        }
        return reversed.reversed()
    }

    private struct NumberedEdit {
        let kind: TextDiffRow.Kind
        let text: String
        let leftNumber: Int?
        let rightNumber: Int?
    }

    private static func render(_ edits: [Edit]) -> TextDiffResult {
        var leftNumber = 1
        var rightNumber = 1
        var numbered: [NumberedEdit] = []
        numbered.reserveCapacity(edits.count)
        var added = 0
        var removed = 0
        for edit in edits {
            switch edit.kind {
            case .equal:
                numbered.append(NumberedEdit(
                    kind: .context, text: edit.text, leftNumber: leftNumber, rightNumber: rightNumber
                ))
                leftNumber += 1
                rightNumber += 1
            case .delete:
                numbered.append(NumberedEdit(
                    kind: .removed, text: edit.text, leftNumber: leftNumber, rightNumber: nil
                ))
                leftNumber += 1
                removed += 1
            case .insert:
                numbered.append(NumberedEdit(
                    kind: .added, text: edit.text, leftNumber: nil, rightNumber: rightNumber
                ))
                rightNumber += 1
                added += 1
            }
        }

        let changes = numbered.indices.filter { numbered[$0].kind != .context }
        guard let firstChange = changes.first else {
            return TextDiffResult(added: 0, removed: 0, hunks: [], truncated: false)
        }
        var included = changes
        var truncated = false
        if included.count > maximumDisplayedChanges {
            included = Array(included.prefix(maximumDisplayedChanges))
            truncated = true
        }
        var windows: [Range<Int>] = []
        var start = max(0, firstChange - contextLines)
        var end = min(numbered.count, (included.first ?? firstChange) + contextLines + 1)
        for index in included {
            let nextStart = max(0, index - contextLines)
            if nextStart <= end {
                end = min(numbered.count, index + contextLines + 1)
            } else {
                windows.append(start..<end)
                start = nextStart
                end = min(numbered.count, index + contextLines + 1)
            }
        }
        windows.append(start..<end)

        let hunks = windows.enumerated().map { offset, window in
            TextDiffHunk(id: offset, lines: window.map { index in
                let line = numbered[index]
                return TextDiffRow(
                    id: index,
                    kind: line.kind,
                    text: line.text,
                    leftNumber: line.leftNumber,
                    rightNumber: line.rightNumber
                )
            })
        }
        return TextDiffResult(added: added, removed: removed, hunks: hunks, truncated: truncated)
    }
}
