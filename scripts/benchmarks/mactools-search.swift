import Carbon
import Foundation
import MacToolsPluginKit
@testable import MacTools

@main
@MainActor
struct MainProgramSearchAndLookupBenchmark {
    static func main() {
        benchmarkSearchIndex()
        benchmarkShortcutAssignmentLookup()
        benchmarkStoreCaches()
    }

    private static func benchmarkSearchIndex() {
        for count in [128, 512, 1024] {
            let items = (0..<count).map { index in
                let reference = ActionReference(
                    key: ActionKey(providerID: "bench-plugin-\(index % 16)", actionID: "action-\(index)")
                )
                return MacToolsSearchResult(
                    id: "bench.\(index)",
                    kind: .command,
                    title: "Toggle Feature \(index) Volume Brightness",
                    subtitle: "Plugin \(index % 16)",
                    detail: "Runs workflow step \(index) quickly",
                    keywords: ["feature", "plugin\(index % 16)", "toggle", "action\(index)"],
                    systemImage: "bolt",
                    action: .executeAction(reference),
                    confirmation: nil,
                    suggestionPriority: index < 8 ? index : nil
                )
            }
            let index = MacToolsSearchIndex(items: items)
            let recents = (0..<30).map { i in
                ActionReference(key: ActionKey(providerID: "bench-plugin-\(i % 16)", actionID: "action-\(i * 3)"))
            }
            let queries = ["t", "to", "toggle", "feature 42", "plugin8 brightness", "nonexistent"]
            var samples: [Double] = []
            var totalMatched = 0
            for _ in 0..<25 {
                let start = DispatchTime.now().uptimeNanoseconds
                for query in queries {
                    totalMatched &+= index.results(matching: query, recentReferences: recents).count
                }
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                samples.append(elapsed)
            }
            printStats("search-\(count)-items-6queries", samples: samples, detail: "matched=\(totalMatched)")
        }
    }

    private static func benchmarkShortcutAssignmentLookup() {
        for count in [64, 256, 512] {
            let provider = NSObject()
            let registry = ActionRegistry()
            var definitions: [ActionDefinition] = []
            var catalogEntries: [ActionCatalogEntry] = []
            var references: [ActionReference] = []
            for index in 0..<count {
                let key = ActionKey(providerID: "bench-provider", actionID: "action-\(index)")
                let reference = ActionReference(key: key)
                definitions.append(
                    ActionDefinition(
                        key: key,
                        title: "Action \(index)",
                        description: "Benchmark action \(index)",
                        systemImage: "keyboard",
                        externalInvocationPolicy: .allowed,
                        capabilities: [.foregroundInteractive]
                    )
                )
                catalogEntries.append(ActionCatalogEntry(reference: reference, title: "Action \(index)"))
                references.append(reference)
            }
            registry.synchronize([
                ActionProviderRegistration(
                    providerID: "bench-provider",
                    identity: ObjectIdentifier(provider),
                    definitions: definitions,
                    catalogEntries: catalogEntries,
                    availability: { _ in .available },
                    begin: { _ in .success(ActionExecutionHandle { .succeeded() }) }
                )
            ])
            let defaults = MemoryActionDefaults()
            let store = ActionShortcutAssignmentStore(defaults: defaults)
            let records = references.enumerated().map { index, reference in
                ActionShortcutAssignmentRecord(
                    reference: reference,
                    binding: ShortcutBinding(
                        keyCode: UInt16(index % 40),
                        modifiers: [.command, .option, index.isMultiple(of: 2) ? .shift : .control]
                    )
                )
            }
            store.replaceAll(records)
            let registrar = BenchCarbonRegistrar()
            let manager = GlobalShortcutManager(registrar: registrar)
            let service = ShortcutAssignmentService(
                registry: registry,
                store: store,
                shortcutManager: manager
            )
            var syncSamples: [Double] = []
            for _ in 0..<15 {
                let start = DispatchTime.now().uptimeNanoseconds
                service.synchronize(reservedRegistrations: [], reservedOwnerDescriptions: [:])
                syncSamples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            var lookupSamples: [Double] = []
            var hitCount = 0
            for _ in 0..<30 {
                let start = DispatchTime.now().uptimeNanoseconds
                for reference in references {
                    hitCount &+= service.settingsItems(for: reference).count
                }
                lookupSamples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            printStats("shortcut-sync-\(count)", samples: syncSamples)
            printStats("shortcut-lookup-\(count)", samples: lookupSamples, detail: "hits=\(hitCount)")
        }
    }

    private static func benchmarkStoreCaches() {
        let suite = "MacTools.StoreCacheBench.\(UUID().uuidString)"
        guard let userDefaults = UserDefaults(suiteName: suite) else { return }
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let recentStore = CommandPaletteRecentStore(defaults: userDefaults)
        for index in 0..<30 {
            _ = recentStore.recordSuccessful(
                ActionReference(key: ActionKey(providerID: "bench", actionID: "act-\(index)"))
            )
        }
        var recentSamples: [Double] = []
        var recentCount = 0
        for _ in 0..<30 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<20 {
                recentCount &+= recentStore.resolvedReferences(using: { $0 }).count
            }
            recentSamples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        printStats("recent-store-20reads", samples: recentSamples, detail: "count=\(recentCount)")

        let shortcutStore = ShortcutStore(userDefaults: userDefaults)
        let keys = (0..<128).map { "bench.shortcut.\($0)" }
        for (index, key) in keys.enumerated() {
            shortcutStore.setCustomization(
                .custom(ShortcutBinding(keyCode: UInt16(index % 40), modifiers: [.command, .shift])),
                for: key
            )
        }
        var customizationSamples: [Double] = []
        var sum = 0
        for _ in 0..<30 {
            let start = DispatchTime.now().uptimeNanoseconds
            for key in keys {
                if case .custom = shortcutStore.customization(for: key) { sum &+= 1 }
            }
            customizationSamples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        printStats("shortcut-store-128reads", samples: customizationSamples, detail: "custom=\(sum)")
    }

    private static func printStats(_ label: String, samples: [Double], detail: String = "") {
        let sorted = samples.sorted()
        let median = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let suffix = detail.isEmpty ? "" : " (\(detail))"
        print(String(format: "%@: median %.3f ms, P95 %.3f ms, n=%d%@", label, median, p95, samples.count, suffix))
    }
}

private final class MemoryActionDefaults: ActionShortcutAssignmentPersisting {
    private var storage: [String: Any] = [:]
    func object(forKey defaultName: String) -> Any? { storage[defaultName] }
    func data(forKey defaultName: String) -> Data? { storage[defaultName] as? Data }
    func bool(forKey defaultName: String) -> Bool { storage[defaultName] as? Bool ?? false }
    func set(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
    func removeObject(forKey defaultName: String) { storage.removeValue(forKey: defaultName) }
}

private final class BenchCarbonRegistrar: CarbonHotKeyRegistering {
    private var nextID: Int = 1
    func register(
        binding _: ShortcutBinding,
        signature _: OSType,
        carbonID _: UInt32
    ) -> Result<EventHotKeyRef, GlobalShortcutRegistrationError> {
        defer { nextID &+= 1 }
        guard let token = EventHotKeyRef(bitPattern: nextID) else {
            return .failure(.invalidBinding)
        }
        return .success(token)
    }
    func unregister(_ reference: EventHotKeyRef) {}
}
