import Carbon
import Foundation
import MacToolsPluginKit

@testable import MacTools

@main
struct LauncherRankingBenchmark {
    @MainActor
    static func main() throws {
        for count in [150, 750] {
            try run(count: count)
        }
    }

    @MainActor
    private static func run(count: Int) throws {
        let suite = "LauncherRankingBenchmark-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        LauncherPreferences(defaults: defaults).update {
            $0.disabledSources = ["applications", "system-operations", "plugin-features"]
        }
        let host = PluginHost(
            plugins: [], shortcutStore: .init(userDefaults: defaults),
            pluginOrderingStore: .init(userDefaults: defaults),
            preferencesBackupStore: PreferencesBackupStore(userDefaults: defaults),
            globalShortcutManager: GlobalShortcutManager(registrar: BenchmarkShortcutRegistrar())
        )
        let pages = (0..<count).map { number in
            LauncherSystemSetting(
                id: String(number), title: "\(number.isMultiple(of: 2) ? "显示器" : "Display") \(number)",
                systemImage: "display", extensionName: "Fixture", bundleID: "test.launcher",
                keywords: ["configuration", "panel", "brightness"], minimumMajorVersion: 14
            )
        }
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { pages })
        defer { model.reset() }
        let openTime = measure {
            model.present()
            precondition(model.results.isEmpty)
        }
        model.query = "display"
        precondition(model.results.count == min(100, count / 2))

        let short = ["dis", "display", "显示器", "configuration", "missing"]
        let paste = String(repeating: "a diagnostic excerpt 附录 à propos ", count: 1_024)
        let shortTimes = short.map { query in measure { model.query = query } }
        precondition(model.results.isEmpty)
        let pasteTimes = (0..<5).map { suffix in
            let query = paste + String(suffix)
            return measure { model.query = query }
        }
        precondition(model.results.isEmpty)

        let homeTimes = (0..<5).map { _ in
            model.query = "display"
            return measure { model.query = "" }
        }
        report(count, "first open", openTime)
        report(count, "short queries", shortTimes.sorted()[2])
        report(count, "\(paste.utf8.count)-byte paste", pasteTimes.sorted()[2])
        report(count, "empty home", homeTimes.sorted()[2])
    }

    private static func measure(_ operation: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        operation()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private static func report(_ count: Int, _ workload: String, _ time: Double) {
        print(String(format: "%d rows, %@: %.3f ms", count, workload, time))
    }
}

@MainActor
private final class BenchmarkShortcutRegistrar: CarbonHotKeyRegistering {
    func register(binding: ShortcutBinding, signature: OSType, carbonID: UInt32)
        -> Result<EventHotKeyRef, GlobalShortcutRegistrationError> {
        .failure(.invalidBinding)
    }

    func unregister(_ reference: EventHotKeyRef) {}
}
