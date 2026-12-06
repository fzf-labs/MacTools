import Foundation

@testable import ClipboardHistoryPlugin

@main
struct ClipboardFragmentSearchBenchmark {
    static func main() {
        let stem = String(repeating: "a", count: 13)
        let leading = Array(repeating: "aaaaaa", count: 24).joined(separator: " ")
        let hit = item(leading + " z" + stem + "b xy")
        let miss = item(leading + " z" + stem + "b middle xy")
        let ordinary = item("Café, tripod example note")
        report("late fragment", item: hit, query: stem + "bxy", iterations: 1_000)
        report("unreachable fragment", item: miss, query: stem + "bxy", iterations: 1_000)
        report("ordinary substring", item: ordinary, query: "tripod", iterations: 30_000)
    }

    private static func item(_ text: String) -> ClipboardHistoryItem {
        .init(id: UUID(), text: text, capturedAt: .distantPast,
              sourceApplication: nil, isPinned: false, lastUsedAt: nil)
    }

    private static func report(_ workload: String, item: ClipboardHistoryItem, query: String, iterations: Int) {
        let prepared = ClipboardHistorySearch.PreparedQuery(query)
        let index = item.searchIndex
        var hits = 0
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iterations {
            if ClipboardHistorySearch.matches(index: index, query: prepared) { hits += 1 }
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print(String(format: "%@: %.3f ms, %d matches out of %d", workload, elapsed, hits, iterations))
    }
}
