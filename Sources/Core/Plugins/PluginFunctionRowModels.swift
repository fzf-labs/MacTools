import Foundation
import MacToolsPluginKit

/// A host-derived function row for a plugin settings page.
///
/// The host builds these from published actions. Every window plugin also gets
/// one row for the Launcher entry that opens its window. Plugins never construct
/// this type, so a page stays current when actions change at runtime.
struct PluginFunctionRowItem: Identifiable, Hashable {
    let id: String
    let pluginID: String
    let title: String
    let detail: String?
    let systemImage: String
    let references: [ActionReference]
    let shortcutDefinitionIDs: Set<String>
    let state: PluginFunctionRowState
    /// Opens the plugin window. This row matches the Launcher workspace entry and
    /// may own no action, which is how a window-only plugin still has a function.
    let opensWorkspace: Bool
    /// Opens the plugin preferences window from Functions, including when the
    /// plugin also publishes actions.
    let opensPreferences: Bool

    func addingShortcutDefinitions(_ ids: Set<String>) -> Self {
        Self(id: id, pluginID: pluginID, title: title, detail: detail, systemImage: systemImage,
             references: references,
             shortcutDefinitionIDs: shortcutDefinitionIDs.union(ids), state: state,
             opensWorkspace: opensWorkspace, opensPreferences: opensPreferences)
    }
}

enum PluginFunctionRowState: Hashable {
    case available
    case unavailable(String)

    var reason: String? {
        if case let .unavailable(reason) = self { return reason }
        return nil
    }
}
