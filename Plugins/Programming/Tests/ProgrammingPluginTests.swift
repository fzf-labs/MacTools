import MacToolsPluginKit
import XCTest
@testable import ProgrammingPlugin
@testable import MacTools

final class ProgrammingPluginTests: XCTestCase {
    @MainActor
    func testLauncherListsEachToolAsItsOwnWindow() throws {
        let id = "com.mactools.plugin.programming"
        let suite = "ProgrammingPluginTests.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let storage = UserDefaultsPluginStorage(pluginID: id, userDefaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let context = PluginRuntimeContext(pluginID: id, storage: storage)
        let plugins = try ProgrammingPluginFactory.makeProvider(context: context).makePlugins()
        let plugin = try XCTUnwrap(plugins.first)
        XCTAssertEqual(plugins.count, 1)
        XCTAssertEqual(plugin.panelItems.map(\.id), ["zsh-config", "zsh-config-quick-control", "xcode-clean", "container-indicator"])
        XCTAssertEqual(plugin.permissionRequirements.map(\.id), ["automation"])
        XCTAssertNotNil(plugin.settingsPage)
        let host = makePluginHostForTests(
            plugins: plugins, suiteName: suite, loadDynamicPluginsOnInit: false
        )

        let results = LauncherCatalogSnapshot.make(host: host, category: .pluginFeatures)
            .filter { $0.pluginID == id }
        let actionIDs = results.map { result -> String in
            guard case let .action(reference) = result.target else {
                XCTFail("Programming tools should open their own windows.")
                return ""
            }
            return reference.key.actionID
        }
        XCTAssertEqual(actionIDs, [
            "json", "jwt", "url", "time", "cron", "hash", "uuid", "qr",
            "base64", "radix", "case", "diff", "regex", "random", "mock-data", "text", "string", "sql",
            "zsh-config", "xcode-clean", "container-indicator", "scan-and-review",
        ])
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("json") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("jwt") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("时间") || $0.title.localizedCaseInsensitiveContains("time") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("cron") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("uuid") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("url") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("哈希") || $0.title.localizedCaseInsensitiveContains("hash") })
        XCTAssertTrue(results.contains { $0.title.localizedCaseInsensitiveContains("二维码") || $0.title.localizedCaseInsensitiveContains("qr") })
    }
}
