import AppKit
import Combine
import MacToolsPluginKit

@MainActor
enum LauncherCatalogSnapshot {
    static func pluginChanges(in host: PluginHost) -> AnyPublisher<Void, Never> {
        Publishers.Merge3(
            host.$actionCatalogEntries.dropFirst().map { _ in () },
            host.$pluginSettingsItems.dropFirst().map { _ in () },
            host.actionInputRegistry.$items.dropFirst().map { _ in () }
        ).eraseToAnyPublisher()
    }

    static func make(host: PluginHost, category: LauncherCategory? = nil,
                     settings: (() -> [LauncherSystemSetting])? = nil) -> [LauncherResult] {
        var output: [LauncherResult] = []
        if category == nil || category == .applications {
            let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
            output += host.applicationCatalog.items.map { app in
                .init(id: "application." + app.id, title: app.name,
                      subtitle: running.contains(app.id) ? LauncherText.running : app.url.deletingLastPathComponent().path,
                      systemImage: "app", keywords: app.alternateNames, category: .applications, pluginID: nil, target: .application(app))
            }
        }
        if category == nil || category == .systemSettings {
            output += (settings?() ?? host.systemSettingsCatalog.items).map { page in
                .init(id: "system-setting." + page.id, title: page.title, subtitle: "", systemImage: page.systemImage,
                      keywords: page.keywords, category: .systemSettings, pluginID: nil, target: .systemSetting(page))
            }
        }
        if category == nil || category == .systemOperations {
            output += LauncherSystemAction.allCases.map { command in
                .init(id: command.identity, title: command.title, subtitle: "macOS",
                      systemImage: command.systemImage, keywords: command.keywords,
                      category: .systemOperations, pluginID: nil, target: .action(command.reference))
            }
        }
        if category == nil || category == .pluginFeatures {
            output += host.actionCatalogEntries.compactMap { pluginAction($0, host: host) }
            output += host.actionInputRegistry.items.compactMap { item in
                guard host.launcherRole(for: .init(key: item.id)) == .pluginFeature,
                      let pluginTitle = host.launcherPluginTitle(item.id.providerID) else { return nil }
                return .init(id: "input." + item.id.id, title: item.definition.title, subtitle: pluginTitle,
                             systemImage: item.definition.systemImage, keywords: item.definition.keywords + item.descriptor.aliases + [pluginTitle],
                             category: .pluginFeatures, pluginID: item.id.providerID, target: .input(item))
            }
            output += host.launcherWorkspaces.map(workspace)
            output += host.launcherPreferencePages.map { page in
                let title = AppL10n.pluginPreferencesTitle(page.title)
                return .init(id: "preferences." + page.pluginID, title: title, subtitle: page.description,
                             systemImage: "gearshape", keywords: [page.title, page.pluginID],
                             category: .pluginFeatures, pluginID: page.pluginID, target: .pluginPreferences(page.pluginID))
            }
        }
        var seen = Set<String>()
        return output.filter { seen.insert($0.id).inserted }
    }

    static func pluginAction(_ entry: ActionCatalogEntry, host: PluginHost) -> LauncherResult? {
        let reference = entry.reference
        guard host.launcherRole(for: reference) == .pluginFeature,
              let definition = host.actionRegistry.definition(for: reference.key),
              ActionRegistry.parameterValidationFailure(reference.parameters, for: definition) == nil,
              let pluginTitle = host.launcherPluginTitle(reference.key.providerID) else { return nil }
        return .init(id: LauncherIdentity.action(reference), title: entry.title, subtitle: pluginTitle,
                     systemImage: definition.systemImage, keywords: definition.keywords + [pluginTitle],
                     category: .pluginFeatures, pluginID: reference.key.providerID, target: .action(reference))
    }

    static func workspace(_ page: PluginSettingsPageItem) -> LauncherResult {
        .init(id: "workspace." + page.id, title: page.title, subtitle: "", systemImage: page.iconName,
              keywords: [], category: .pluginFeatures, pluginID: page.id, target: .workspace(page.id))
    }
}
