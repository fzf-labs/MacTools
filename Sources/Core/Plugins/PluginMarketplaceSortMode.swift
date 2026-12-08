import Foundation
import MacToolsPluginKit

/// Display-only sort modes for the plugin marketplace list.
/// Does not affect menu-bar feature order or installed-plugin preferences.
enum PluginMarketplaceSortMode: String, CaseIterable, Identifiable {
    /// Not installed first. Raw value kept for existing UserDefaults.
    case notInstalledFirst = "statusThenName"
    /// Installed-oriented order: updates and issues first, then settled installs.
    case installedFirst = "installedThenName"
    case nameAscending
    case nameDescending

    static let userDefaultsKey = "plugin.marketplace.sortMode"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .notInstalledFirst:
            return AppL10n.plugins("plugin.marketplace.sort.notInstalledFirst", defaultValue: "未安装优先")
        case .installedFirst:
            return AppL10n.plugins("plugin.marketplace.sort.installedFirst", defaultValue: "已安装优先")
        case .nameAscending:
            return AppL10n.plugins("plugin.marketplace.sort.nameAscending", defaultValue: "名称（升序）")
        case .nameDescending:
            return AppL10n.plugins("plugin.marketplace.sort.nameDescending", defaultValue: "名称（降序）")
        }
    }

    /// Rank for `.notInstalledFirst` (lower appears first):
    /// not installed → updates → needs attention → settled installs.
    static func notInstalledFirstSortRank(for item: PluginManagementItem) -> Int {
        switch item.state {
        case .available, .localDevelopment:
            return 0
        case .updateAvailable:
            return 1
        case .restartRequired, .failed, .incompatible, .revoked:
            return 2
        case .installed:
            return 3
        }
    }

    /// Rank for `.installedFirst` (lower appears first):
    /// updates → needs attention → settled installs → not installed.
    /// Prioritizes management actions over pure reverse of not-installed-first.
    static func installedFirstSortRank(for item: PluginManagementItem) -> Int {
        switch item.state {
        case .updateAvailable:
            return 0
        case .restartRequired, .failed, .incompatible, .revoked:
            return 1
        case .installed:
            return 2
        case .available, .localDevelopment:
            return 3
        }
    }

    /// Backwards-compatible alias used by existing tests/callers.
    static func statusSortRank(for item: PluginManagementItem) -> Int {
        notInstalledFirstSortRank(for: item)
    }

    static func sorted(
        _ items: [PluginManagementItem],
        by mode: PluginMarketplaceSortMode,
        locale: Locale = PluginRuntimeLocalization.locale
    ) -> [PluginManagementItem] {
        guard items.count > 1 else { return items }
        let includesRank = mode == .notInstalledFirst || mode == .installedFirst
        let ascending = mode != .nameDescending
        let entries = items.map { item in
            SortEntry(
                item: item,
                rank: includesRank ? effectiveStatusRank(for: item, mode: mode) : 0,
                foldedTitle: foldedTitle(item.title, locale: locale)
            )
        }
        return entries.sorted { lhs, rhs in
            compareEntries(lhs, rhs, ascending: ascending, locale: locale) == .orderedAscending
        }.map(\.item)
    }

    static func compare(
        _ lhs: PluginManagementItem,
        _ rhs: PluginManagementItem,
        mode: PluginMarketplaceSortMode,
        locale: Locale = PluginRuntimeLocalization.locale
    ) -> ComparisonResult {
        let includesRank = mode == .notInstalledFirst || mode == .installedFirst
        let ascending = mode != .nameDescending
        return compareEntries(
            SortEntry(
                item: lhs,
                rank: includesRank ? effectiveStatusRank(for: lhs, mode: mode) : 0,
                foldedTitle: foldedTitle(lhs.title, locale: locale)
            ),
            SortEntry(
                item: rhs,
                rank: includesRank ? effectiveStatusRank(for: rhs, mode: mode) : 0,
                foldedTitle: foldedTitle(rhs.title, locale: locale)
            ),
            ascending: ascending,
            locale: locale
        )
    }

    /// Rank used by status-based modes after applying mode-specific grouping.
    static func effectiveStatusRank(
        for item: PluginManagementItem,
        mode: PluginMarketplaceSortMode
    ) -> Int {
        switch mode {
        case .notInstalledFirst:
            return notInstalledFirstSortRank(for: item)
        case .installedFirst:
            return installedFirstSortRank(for: item)
        case .nameAscending, .nameDescending:
            return notInstalledFirstSortRank(for: item)
        }
    }

    private struct SortEntry {
        let item: PluginManagementItem
        let rank: Int
        let foldedTitle: String
    }

    private static func foldedTitle(_ title: String, locale: Locale) -> String {
        // Fold case/diacritics/width explicitly before comparing so POSIX/C locales
        // do not violate strict weak ordering when String.compare partially folds case.
        title.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: locale
        )
    }

    private static func compareEntries(
        _ lhs: SortEntry,
        _ rhs: SortEntry,
        ascending: Bool,
        locale: Locale
    ) -> ComparisonResult {
        if lhs.rank != rhs.rank {
            return lhs.rank < rhs.rank ? .orderedAscending : .orderedDescending
        }
        let titleOrder = lhs.foldedTitle.compare(
            rhs.foldedTitle,
            options: .numeric,
            range: nil,
            locale: locale
        )
        if titleOrder != .orderedSame {
            return ascending ? titleOrder : inverted(titleOrder)
        }

        // IDs are stable, non-localized identifiers. A literal comparison ensures the
        // list has a deterministic order when localized titles compare as equal.
        let idOrder = lhs.item.id.compare(rhs.item.id, options: .literal)
        return ascending ? idOrder : inverted(idOrder)
    }

    /// Inverts ascending/descending while preserving `.orderedSame`.
    private static func inverted(_ order: ComparisonResult) -> ComparisonResult {
        switch order {
        case .orderedAscending:
            return .orderedDescending
        case .orderedDescending:
            return .orderedAscending
        case .orderedSame:
            return .orderedSame
        }
    }
}
