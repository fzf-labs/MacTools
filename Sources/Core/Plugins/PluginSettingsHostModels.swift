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
    let globalShortcutIDs: Set<String>
    let actionShortcutSettingsConfiguration: PluginActionShortcutSettingsConfiguration?
    let shortcutSettingsGroups: [PluginShortcutSettingsGroupConfiguration]
    let shortcutDefinitionFirstSettingsGroupIDs: Set<String>
    let collapsibleShortcutSettingsGroupIDs: Set<String>
    let collapsibleActionSettingsGroupIDs: Set<String>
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
        // Older packages declare this launch row for hosts that still render it.
        return sections.filter { $0.id != PluginWorkspaceWindowControl.sectionID }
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

    var integratedShortcutGroupIDs: Set<String> {
        page?.body.integratedShortcutGroupIDs ?? []
    }

    var standaloneShortcutSettingsGroups: [PluginShortcutSettingsGroupConfiguration] {
        let localDefinitionIDs = Set(shortcutItems.filter { !globalShortcutIDs.contains($0.id) }.map(\.id))
        return shortcutSettingsGroups.compactMap { group in
            guard !integratedShortcutGroupIDs.contains(group.id),
                  group.shortcutDefinitionIDs.contains(where: {
                      localDefinitionIDs.contains("\(pluginID).shortcut.\($0)")
                  }) else { return nil }
            return PluginShortcutSettingsGroupConfiguration(
                id: group.id, title: group.title, description: group.description, systemImage: group.systemImage,
                shortcutDefinitionIDs: group.shortcutDefinitionIDs, placementAfterSectionID: group.placementAfterSectionID
            )
        }
    }

    var remainingShortcutItems: [ShortcutSettingsItem] {
        let configuredItemIDs = shortcutSettingsGroups.reduce(into: Set<String>()) { result, group in
            result.formUnion(group.shortcutDefinitionIDs.map { "\(pluginID).shortcut.\($0)" })
        }
        return shortcutItems.filter { item in
            if globalShortcutIDs.contains(item.id) { return false }
            if configuredItemIDs.contains(item.id) {
                return false
            }
            guard let groupID = item.settingsGroupID else {
                return true
            }
            return !integratedShortcutGroupIDs.contains(groupID)
        }
    }

}

struct PluginSettingsContentViewItem: Identifiable {
    let id: String
    let content: AnyView
}
