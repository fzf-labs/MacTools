import Foundation
import XCTest
@testable import MacTools

@MainActor
final class SettingsSidebarPreferencesStoreTests: XCTestCase {

    func testPluginSettingsStayInAscendingNameOrder() throws {
        let defaults = try makeDefaults()
        defaults.set("custom", forKey: "settings.sidebar.pluginSortMode")
        defaults.set(["calendar", "battery", "audio"], forKey: "settings.sidebar.customPluginOrder")
        let store = SettingsSidebarPreferencesStore(
            userDefaults: defaults,
            locale: { Locale(identifier: "en") }
        )

        XCTAssertEqual(
            store.orderedPluginIDs(for: [
                SettingsSidebarPluginOrderItem(id: "calendar", title: "Calendar"),
                SettingsSidebarPluginOrderItem(id: "battery", title: "Battery"),
                SettingsSidebarPluginOrderItem(id: "audio", title: "Audio"),
            ]),
            ["audio", "battery", "calendar"]
        )
        XCTAssertNil(defaults.object(forKey: "settings.sidebar.pluginSortMode"))
        XCTAssertNil(defaults.object(forKey: "settings.sidebar.customPluginOrder"))
    }

    func testNameOrderUsesNumericComparisonAndKeepsEqualTitlesStable() throws {
        let store = SettingsSidebarPreferencesStore(
            userDefaults: try makeDefaults(),
            locale: { Locale(identifier: "en") }
        )
        let items = [
            SettingsSidebarPluginOrderItem(id: "ten", title: "Plugin 10"),
            SettingsSidebarPluginOrderItem(id: "two", title: "Plugin 2"),
            SettingsSidebarPluginOrderItem(id: "first-audio", title: "Audio"),
            SettingsSidebarPluginOrderItem(id: "second-audio", title: "audio"),
        ]

        XCTAssertEqual(
            store.orderedPluginIDs(for: items),
            ["first-audio", "second-audio", "two", "ten"]
        )
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "SettingsSidebarPreferencesStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}
