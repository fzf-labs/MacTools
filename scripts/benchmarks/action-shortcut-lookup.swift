import Foundation
import MacToolsPluginKit
@testable import MacTools

@main
@MainActor
struct ActionShortcutLookupBenchmark {
    static func main() {
        let usesUserDefaults = CommandLine.arguments.contains("--user-defaults")
        for count in [32, 256, 512] {
            let suite = "MacTools.ShortcutBenchmark.\(UUID())"
            let suiteDefaults = usesUserDefaults ? UserDefaults(suiteName: suite) : nil
            defer { suiteDefaults?.removePersistentDomain(forName: suite) }
            let defaults: any ActionShortcutAssignmentPersisting = if let suiteDefaults {
                suiteDefaults
            } else {
                MemoryDefaults()
            }
            let store = ActionShortcutAssignmentStore(defaults: defaults)
            let records = (0..<count).map { index in
                ActionShortcutAssignmentRecord(
                    reference: ActionReference(key: ActionKey(providerID: "fixture", actionID: "action-\(index)")),
                    binding: ShortcutBinding(keyCode: UInt16(index % 32), modifiers: [.command, .option])
                )
            }
            precondition(store.replaceAll(records) == .committed)
            let unknown = ActionReference(key: ActionKey(providerID: "fixture", actionID: "missing"))
            let queries = records.map(\.reference) + [unknown]
            var samples: [Double] = []
            for _ in 0..<3 {
                let start = DispatchTime.now().uptimeNanoseconds
                var matches = 0
                for _ in 0..<4 {
                    for reference in queries {
                        if store.assignment(for: reference) != nil { matches += 1 }
                    }
                }
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                precondition(matches == count * 4)
            }
            print(String(format: "%d stored assignments, %d lookups: %.3f ms", count,
                         queries.count * 4, samples.sorted()[1]))
        }
    }
}

@MainActor
private final class MemoryDefaults: ActionShortcutAssignmentPersisting {
    private var values: [String: Any] = [:]

    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}
