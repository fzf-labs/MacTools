import Combine
import Foundation
import MacToolsPluginKit

/// One model owns all five Settings pages. Navigation and text editing reuse source snapshots.
@MainActor
final class LauncherSettingsModel: ObservableObject {
    private struct FilterCacheKey: Hashable {
        let category: String
        let query: String
    }

    let host: PluginHost
    let preferences: LauncherPreferences
    let catalog: ApplicationCatalog
    @Published private(set) var revision: UInt = 0
    private var cached: [String: [LauncherResult]] = [:]
    private var filteredCache: (key: FilterCacheKey, entries: [LauncherResult])?
    private var subscriptions: Set<AnyCancellable> = []
    private var pendingCategories: Set<LauncherCategory> = []
    private var refreshTask: Task<Void, Never>?
    private let snapshot: (LauncherCategory?) -> [LauncherResult]

    init(host: PluginHost, defaults: UserDefaults = .standard,
         snapshot: ((LauncherCategory?) -> [LauncherResult])? = nil) {
        self.host = host
        catalog = host.applicationCatalog
        preferences = LauncherPreferences(defaults: defaults, onPersistentChange: { [weak host] in
            host?.preferencesBackupChangeReporter.didPersist(.application)
        })
        self.snapshot = snapshot ?? { [weak host] category in
            guard let host else { return [] }
            return LauncherCatalogSnapshot.make(host: host, category: category)
        }
        Publishers.Merge3(
            host.$actionCatalogEntries.dropFirst().map { _ in () },
            host.$pluginSettingsItems.dropFirst().map { _ in () },
            host.actionInputRegistry.$items.dropFirst().map { _ in () }
        ).sink { [weak self] in
            self?.scheduleInvalidation([.pluginFeatures])
        }.store(in: &subscriptions)
        catalog.objectWillChange.sink { [weak self] in self?.scheduleInvalidation([.applications]) }.store(in: &subscriptions)
        host.systemSettingsCatalog.objectWillChange.sink { [weak self] in self?.scheduleInvalidation([.systemSettings]) }.store(in: &subscriptions)
        preferences.objectWillChange.sink { [weak self] in
            self?.filteredCache = nil
        }.store(in: &subscriptions)
        PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            self?.scheduleInvalidation(Set(LauncherCategory.allCases))
        }.store(in: &subscriptions)
    }
    isolated deinit { refreshTask?.cancel() }

    func results(for category: LauncherCategory?) -> [LauncherResult] {
        let key = category?.rawValue ?? "all"
        if let existing = cached[key] { return existing }
        let entries = snapshot(category)
        cached[key] = entries
        return entries
    }

    func filteredResults(for category: LauncherCategory?, query: String) -> [LauncherResult] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = FilterCacheKey(category: category?.rawValue ?? "all", query: normalizedQuery)
        if let existing = filteredCache, existing.key == key {
            return existing.entries
        }

        let entries = results(for: category).filter { entry in
            normalizedQuery.isEmpty
                || entry.title.localizedCaseInsensitiveContains(normalizedQuery)
                || entry.subtitle.localizedCaseInsensitiveContains(normalizedQuery)
                || (preferences.personalization.aliases[entry.id]?
                    .localizedCaseInsensitiveContains(normalizedQuery) ?? false)
                || entry.keywords.contains {
                    $0.localizedCaseInsensitiveContains(normalizedQuery)
                }
        }.sorted {
            if $0.subtitle == $1.subtitle {
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            return $0.subtitle.localizedStandardCompare($1.subtitle) == .orderedAscending
        }

        filteredCache = (key: key, entries: entries)
        return entries
    }

    private func scheduleInvalidation(_ categories: Set<LauncherCategory>) {
        pendingCategories.formUnion(categories)
        guard refreshTask == nil else { return }
        refreshTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            for category in pendingCategories { cached[category.rawValue] = nil }
            cached["all"] = nil
            filteredCache = nil
            pendingCategories.removeAll()
            refreshTask = nil
            revision &+= 1
        }
    }
    #if DEBUG
    func waitForScheduledRefreshForTests() async { await refreshTask?.value }
    #endif
}
