import Combine
import Foundation
import MacToolsPluginKit

struct SettingsSidebarPluginOrderItem: Equatable {
    let id: String
    let title: String
}

@MainActor
final class SettingsSidebarPreferencesStore: ObservableObject {
    private enum DefaultsKey {
        static let retiredSortMode = "settings.sidebar.pluginSortMode"
        static let retiredCustomOrder = "settings.sidebar.customPluginOrder"
        static let appSectionExpanded = "settings.sidebar.appSectionExpanded"
        static let customizeSectionExpanded = "settings.sidebar.customizeSectionExpanded"
        static let launcherSectionExpanded = "settings.sidebar.launcherSectionExpanded"
        static let pluginSettingsSectionExpanded = "settings.sidebar.pluginSettingsSectionExpanded"
    }

    @Published private(set) var isAppSectionExpanded: Bool
    @Published private(set) var isCustomizeSectionExpanded: Bool
    @Published private(set) var isLauncherSectionExpanded: Bool
    @Published private(set) var isPluginSettingsSectionExpanded: Bool

    private let userDefaults: UserDefaults
    private let locale: () -> Locale

    init(
        userDefaults: UserDefaults = .standard,
        locale: @escaping () -> Locale = { PluginRuntimeLocalization.locale }
    ) {
        self.userDefaults = userDefaults
        self.locale = locale
        isAppSectionExpanded = Self.storedSectionExpansion(
            forKey: DefaultsKey.appSectionExpanded,
            in: userDefaults
        )
        isCustomizeSectionExpanded = Self.storedSectionExpansion(
            forKey: DefaultsKey.customizeSectionExpanded,
            in: userDefaults
        )
        isLauncherSectionExpanded = Self.storedSectionExpansion(
            forKey: DefaultsKey.launcherSectionExpanded,
            in: userDefaults
        )
        isPluginSettingsSectionExpanded = Self.storedSectionExpansion(
            forKey: DefaultsKey.pluginSettingsSectionExpanded,
            in: userDefaults
        )
        userDefaults.removeObject(forKey: DefaultsKey.retiredSortMode)
        userDefaults.removeObject(forKey: DefaultsKey.retiredCustomOrder)
    }

    func setSection(_ section: SettingsSidebarSection, expanded: Bool) {
        let key: String
        switch section {
        case .app:
            guard isAppSectionExpanded != expanded else { return }
            isAppSectionExpanded = expanded
            key = DefaultsKey.appSectionExpanded
        case .customize:
            guard isCustomizeSectionExpanded != expanded else { return }
            isCustomizeSectionExpanded = expanded
            key = DefaultsKey.customizeSectionExpanded
        case .launcher:
            guard isLauncherSectionExpanded != expanded else { return }
            isLauncherSectionExpanded = expanded
            key = DefaultsKey.launcherSectionExpanded
        case .pluginSettings:
            guard isPluginSettingsSectionExpanded != expanded else { return }
            isPluginSettingsSectionExpanded = expanded
            key = DefaultsKey.pluginSettingsSectionExpanded
        }
        userDefaults.set(expanded, forKey: key)
    }

    func orderedPluginIDs(for items: [SettingsSidebarPluginOrderItem]) -> [String] {
        items.enumerated().sorted { lhs, rhs in
            let comparison = compareNames(lhs.element.title, rhs.element.title)
            if comparison == .orderedSame {
                return lhs.offset < rhs.offset
            }
            return comparison == .orderedAscending
        }
        .map(\.element.id)
    }

    private static func storedSectionExpansion(
        forKey key: String,
        in userDefaults: UserDefaults
    ) -> Bool {
        guard userDefaults.object(forKey: key) != nil else { return true }
        return userDefaults.bool(forKey: key)
    }

    private func compareNames(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(
            rhs,
            options: [.caseInsensitive, .numeric],
            range: nil,
            locale: locale()
        )
    }
}
