import Carbon
import Foundation
import MacToolsPluginKit
import SwiftUI
@testable import MacTools

@MainActor
private final class BenchmarkPlugin: MacToolsPlugin, PluginPanelStateChangeProviding, PluginActionProviding {
    let metadata: PluginMetadata
    var onStateChange: (() -> Void)?
    var onPanelStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var isActive = false

    init(index: Int) {
        let id = "benchmark-\(index)"
        metadata = .init(id: id, title: id, iconName: "gauge", iconTint: .accentColor,
                         order: index, defaultDescription: "")
    }

    var panelItems: [PluginPanelItem] {
        [.widget(id: "widget", initialPlacement: .dashboard, descriptor: .init(span: .oneByOne),
                 state: .init(subtitle: "", isActive: isActive, isEnabled: true,
                              isAvailable: true, errorMessage: nil),
                 content: { _ in AnyView(EmptyView()) })]
    }

    var settingsPage: PluginSettingsPage? {
        .form(description: "", sections: [])
    }

    var actionDefinitions: [ActionDefinition] {
        [.init(key: .init(providerID: metadata.id, actionID: "open"), title: "Open",
               description: "", systemImage: "gauge", capabilities: [.foregroundInteractive])]
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        ActionExecutionHandle { .succeeded() }
    }
}

@main
struct PluginHostBenchmark {
    @MainActor
    static func main() async {
        for count in [0, 10, 30, 66] {
            await measure(pluginCount: count)
        }
    }

    @MainActor
    private static func measure(pluginCount: Int) async {
        let suite = "MacToolsPluginHostBenchmark-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let plugins = (0..<pluginCount).map(BenchmarkPlugin.init)
        let host = PluginHost(
            plugins: plugins, shortcutStore: .init(userDefaults: defaults),
            pluginOrderingStore: .init(userDefaults: defaults),
            preferencesBackupStore: PreferencesBackupStore(userDefaults: defaults),
            globalShortcutManager: GlobalShortcutManager(registrar: BenchmarkShortcutRegistrar()),
            pluginStateChangeRebuildDelay: .zero
        )

        var full: [Double] = []
        var incremental: [Double] = []
        var panelOnly: [Double] = []
        for iteration in 0..<35 {
            var start = ContinuousClock.now
            host.refreshAll()
            if iteration >= 5 { full.append(milliseconds(since: start)) }

            guard let plugin = plugins.first else { continue }
            for change in [iteration.isMultiple(of: 2), !iteration.isMultiple(of: 2)] {
                plugin.isActive.toggle()
                start = .now
                if change { plugin.onPanelStateChange?() } else { plugin.onStateChange?() }
                await host.waitForScheduledPluginStateRebuildForTests()
                let elapsed = milliseconds(since: start)
                precondition(host.hasActivePlugin == plugin.isActive, "The host did not commit the widget change.")
                guard iteration >= 5 else { continue }
                if change { panelOnly.append(elapsed) } else { incremental.append(elapsed) }
            }
        }
        let measurements = [("full", full), ("incremental", incremental), ("panel-only", panelOnly)]
        for (name, values) in measurements where !values.isEmpty {
            let sorted = values.sorted()
            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            let p95 = sorted[Int((Double(sorted.count) * 0.95).rounded(.up)) - 1]
            print(String(format: "%d plugins, %@, median %.3f ms, P95 %.3f ms, n=%d",
                         pluginCount, name, median, p95, sorted.count))
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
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
