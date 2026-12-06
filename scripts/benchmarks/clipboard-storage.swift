import Foundation
@testable import ClipboardHistoryPlugin

@main
struct ClipboardStorageBenchmark {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacTools-ClipboardProbe-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = SyntheticKeyStore()
        let store = IncrementalEncryptedClipboardHistoryStore(
            databaseURL: root.appendingPathComponent("fixture.sqlite3"), keyStore: keys
        )
        let count = 5_000
        var items = (0..<count).map { index in
            ClipboardHistoryItem(id: UUID(), text: "Synthetic clipboard record \(index)",
                                 capturedAt: Date(timeIntervalSince1970: Double(index)),
                                 sourceApplication: nil, isPinned: false, lastUsedAt: nil)
        }
        try measure("Initial insert", count: count) { try store.save(items) }
        let initial = items
        for index in items.indices {
            items[index].lastUsedAt = Date(timeIntervalSince1970: 50_000)
        }
        let edits = ClipboardHistoryMutation.between(initial, items)
        try measure("Metadata batch", count: count) { try store.saveChanges(items, applying: edits) }
        try measure("Single metadata updates", count: 100) {
            for index in 0..<100 {
                let before = items[index]
                items[index].lastUsedAt = Date(timeIntervalSince1970: 60_000 + Double(index))
                try store.saveChanges(items, applying: .init(changes: [
                    .init(id: before.id, before: before, after: items[index]),
                ]))
            }
        }
        let loaded = try store.load()
        precondition(loaded.count == items.count)
        precondition(Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0.lastUsedAt) })
            == Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.lastUsedAt) }))
    }

    private static func measure(_ label: String, count: Int, _ body: () throws -> Void) rethrows {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print(String(format: "%@ (%d): %.3f ms", label, count, elapsed))
    }
}

private struct SyntheticKeyStore: ClipboardHistoryKeyStoring {
    func loadKey() throws -> Data? { Data(repeating: 0x42, count: 32) }
    func saveKey(_ data: Data) throws {}
    func deleteKey() throws {}
}
