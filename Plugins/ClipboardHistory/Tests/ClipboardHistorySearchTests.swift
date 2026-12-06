import XCTest
@testable import ClipboardHistoryPlugin

final class ClipboardHistorySearchTests: XCTestCase {
    func testRepeatedWordsCannotHideAValidLateFragment() {
        for length in [8, 13, 31, 72] {
            let stem = String(repeating: "a", count: length)
            let leading = Array(repeating: "aaaaaa", count: 24).joined(separator: " ")
            for ending in ["xy", String(repeating: "x", count: 30) + "y"] {
                let query = stem + "b" + ending
                XCTAssertTrue(ClipboardHistorySearch.matches(text: leading + " z" + stem + "b " + ending, query: query))
            }
            XCTAssertFalse(ClipboardHistorySearch.matches(text: leading + " z" + stem + "b middle xy", query: stem + "bxy"))
        }
    }

    func testCompactQueriesAgreeWithOrderedFragmentEnumeration() {
        let terms = ["aba", "bba", "baa", "aa"]
        for first in terms {
            for middle in terms {
                for last in terms {
                    let words = [first, middle, last]
                    let text = words.joined(separator: " ")
                    for query in ["aa", "bba", "abba", "abab", "aabba", "abbba", "aaabba", "bbaaaa", "baaaba"] {
                        let expected = words.contains { $0.contains(query) }
                            || acceptsFragments(query[...], in: words, after: nil)
                        XCTAssertEqual(ClipboardHistorySearch.matches(text: text, query: query), expected, "\(words), \(query)")
                    }
                }
            }
        }
    }

    private func acceptsFragments(_ remaining: Substring, in words: [String], after previous: Int?) -> Bool {
        for index in words.indices where previous.map({ index > $0 }) ?? true {
            let minimum = previous.map { index == $0 + 1 ? 1 : 3 } ?? 1
            guard remaining.count >= minimum else { continue }
            for length in minimum...remaining.count {
                let fragment = remaining.prefix(length)
                let matches = words[index].hasPrefix(fragment)
                    || (previous == nil && length >= 2 && words[index].contains(fragment))
                if matches {
                    let tail = remaining.dropFirst(length)
                    if tail.isEmpty {
                        if previous != nil { return true }
                    } else if acceptsFragments(tail, in: words, after: index) {
                        return true
                    }
                }
            }
        }
        return false
    }
}
