import SwiftUI
import MacToolsPluginKit

struct PluginSettingsPageItem: Identifiable {
    let id: String
    let pluginID: String
    let title: String
    let description: String
    let iconName: String
    let iconTint: Color
    let page: PluginSettingsPage?
    let permissionCards: [PluginPermissionCard]
    let missingPermissionCardIDs: Set<String>
    let shortcutItems: [ShortcutSettingsItem]
    let actionShortcutSettingsConfiguration: PluginActionShortcutSettingsConfiguration?
    let shortcutSettingsGroups: [PluginShortcutSettingsGroupConfiguration]
    /// Host-derived function rows. They are rendered by the host even when the plugin
    /// returned no settings page.
    let functionRows: [PluginFunctionRowItem]

    var layout: PluginSettingsLayout {
        page?.body.layout ?? .form
    }

    var sections: [PluginSettingsSection] {
        guard case let .form(sections) = page?.body else {
            return []
        }
        return sections.filter { section in
            if case .shortcutGroup = section.content { return false }
            return section.id != PluginWorkspaceWindowControl.sectionID
        }
    }

    /// One edge-to-edge custom section that draws the System Settings sidebar itself.
    var usesSystemSettingsChrome: Bool {
        guard preferenceSections.count == 1,
              let section = preferenceSections.first,
              section.presentation == .edgeToEdge,
              case .custom = section.content else {
            return false
        }
        return section.id == "translator-split-preferences" || section.id == "screen-recording-system-settings"
    }

    /// Ordinary preference sections rendered with the shared System Settings sidebar.
    /// Plugins that draw that chrome themselves use `usesSystemSettingsChrome`.
    var usesHostSystemSettingsLayout: Bool {
        guard !usesSystemSettingsChrome, !preferenceSections.isEmpty else { return false }
        switch pluginID {
        case "image-batch", "invoice-assistant", "color-picker", "lan-file-share", "clipboard",
             "launchpad", "window-switcher", "duo-status", "wallpaper", "auto-input", "voice-control":
            return true
        default:
            return false
        }
    }

    var preferenceSections: [PluginSettingsSection] {
        sections.filter { section in
            guard section.isVisible, section.id != functionShortcutEditor?.id else {
                return false
            }
            switch section.content {
            case let .rows(rows):
                return rows.contains(where: \.isVisible) || section.headerAccessory != nil
            case .custom:
                return true
            case .shortcutGroup:
                return false
            }
        }
    }

    var hostSections: [PluginSettingsSection] {
        let preferenceIDs = Set(preferenceSections.map(\.id))
        return sections.filter { $0.isVisible && $0.id != functionShortcutEditor?.id && !preferenceIDs.contains($0.id) }
    }

    var functionShortcutEditor: PluginSettingsSection? {
        // Window Switcher suspends its event tap while its own recorder is open.
        guard pluginID == "window-switcher" else { return nil }
        return sections.first { $0.isVisible && $0.id == "shortcut-hotkeys" }
    }

    func preferenceAnchor(for entryID: String) -> String? {
        for section in preferenceSections {
            if section.id == entryID {
                return entryID
            }
            switch section.content {
            case let .rows(rows):
                if rows.contains(where: { $0.isVisible && $0.id == entryID }) { return entryID }
            case let .custom(content):
                if content.embeddedShortcutGroupIDs.contains(entryID) { return entryID }
            case .shortcutGroup:
                break
            }
        }
        return nil
    }

    func hasHostSearchAnchor(for entryID: String) -> Bool {
        permissionCards.contains { $0.id == entryID }
            || functionRows.contains { $0.id == entryID }
            || functionShortcutEditor?.id == entryID
            || shortcutItems.contains { $0.id == entryID || $0.settingsGroupID == entryID }
            || hostSections.contains { section in
                if section.id == entryID { return true }
                if case let .rows(rows) = section.content {
                    return rows.contains { $0.isVisible && $0.id == entryID }
                }
                return false
            }
    }

    var hasPluginContent: Bool {
        // A page synthesized from host-owned function rows is still navigable and searchable.
        page != nil || !functionRows.isEmpty || !permissionCards.isEmpty
    }

    var missingPermissionCards: [PluginPermissionCard] {
        permissionCards.filter { missingPermissionCardIDs.contains($0.id) }
    }

    var workspaceScrolling: PluginSettingsWorkspaceScrolling {
        guard case let .workspace(workspace) = page?.body else {
            return .selfManaged
        }
        return workspace.scrolling
    }

    var embeddedShortcutItems: [ShortcutSettingsItem] {
        let rowShortcutIDs = Set(functionRows.flatMap(\.shortcutDefinitionIDs).map { "\(pluginID).shortcut.\($0)" })
        return shortcutItems.filter { !rowShortcutIDs.contains($0.id) }
    }

}

struct PluginSettingsContentViewItem: Identifiable {
    let id: String
    let content: AnyView
}
