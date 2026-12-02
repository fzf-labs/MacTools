import MacToolsPluginKit
import SwiftUI
import XCTest
@testable import MacTools

/// Each published action stays on its own function row. A shortcut with no action
/// stays out of this list.
@MainActor
final class PluginHostFunctionRowsTests: XCTestCase {
    private let suiteName = "PluginHostFunctionRowsTests.\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testPluginWithoutSettingsPageGetsSynthesizedRows() {
        let plugin = FunctionRowsTestPlugin(
            id: "clipboard-tools",
            definitions: [
                makeDefinition(pluginID: "clipboard-tools", actionID: "copy-latest"),
                makeDefinition(pluginID: "clipboard-tools", actionID: "clear-history"),
            ]
        )
        let host = makePluginHostForTests(plugins: [plugin], suiteName: suiteName)

        guard let item = host.pluginSettingsItems.first(where: {
            $0.pluginID == "clipboard-tools"
        }) else {
            return XCTFail("A plugin with published actions must get a synthesized settings page")
        }

        XCTAssertNil(item.page)
        XCTAssertTrue(item.hasPluginContent)
        XCTAssertEqual(item.functionRows.count, 2)
        XCTAssertEqual(Set(item.functionRows.map(\.id)).count, 2)
        XCTAssertTrue(item.functionRows.allSatisfy { $0.references.count == 1 })
        XCTAssertEqual(
            Set(item.functionRows.flatMap(\.references)),
            Set(host.actionCatalogEntries.filter {
                $0.reference.key.providerID == "clipboard-tools"
            }.map(\.reference))
        )
    }

    func testFallbackKeepsDynamicInstancesSeparate() throws {
        let pluginID = "app-volume"
        let definition = makeDefinition(
            pluginID: pluginID,
            actionID: "set-volume",
            parameters: [ActionParameterDefinition(id: "app", title: "App", kind: .string)]
        )
        let instances = ["Safari", "Music", "Zoom"]
        let entries = try instances.map { app in
            ActionCatalogEntry(
                reference: ActionReference(
                    key: definition.key,
                    parameters: try ActionParameterSet(["app": .string(app)])
                ),
                title: "\(app) Volume"
            )
        }
        let plugin = FunctionRowsTestPlugin(
            id: pluginID,
            definitions: [definition],
            catalogEntries: entries
        )
        let host = makePluginHostForTests(plugins: [plugin], suiteName: suiteName)

        XCTAssertTrue(host.actionRegistryIssues.isEmpty)
        let rows = host.pluginSettingsItems.first(where: { $0.pluginID == pluginID })?.functionRows ?? []
        XCTAssertEqual(rows.count, 3, "Each dynamic instance needs its own row")
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.references.count == 1 })
        XCTAssertEqual(Set(rows.flatMap(\.references)), Set(entries.map(\.reference)))

        let idsByReference = Dictionary(uniqueKeysWithValues: rows.map { ($0.references[0], $0.id) })
        plugin.entries = Array(entries.reversed())
        host.refreshActionPresentations(providerIDs: [pluginID])
        let reorderedRows = host.pluginSettingsItems.first { $0.pluginID == pluginID }?.functionRows ?? []
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: reorderedRows.map { ($0.references[0], $0.id) }),
            idsByReference
        )

        plugin.entries = []
        host.refreshActionPresentations(providerIDs: [pluginID])
        XCTAssertTrue(host.pluginSettingsItems.first { $0.pluginID == pluginID }?.functionRows.isEmpty ?? true)
    }

    func testRetainedSettingsNonePluginGetsRowsAndRowsAreSearchable() {
        // Phase 5 kept the nine `settings: none` plugins that the host does not cover.
        // The temporary retirement exclusion is gone, so they now receive a synthesized
        // page with function rows just like any other plugin without an authored form.
        let retained = FunctionRowsTestPlugin(
            id: "night-shift",
            definitions: [makeDefinition(pluginID: "night-shift", actionID: "set-enabled")]
        )
        let noActions = FunctionRowsTestPlugin(id: "hide-notch", definitions: [])
        let host = makePluginHostForTests(
            plugins: [retained, noActions],
            suiteName: suiteName
        )

        XCTAssertNotNil(host.pluginSettingsItems.first { $0.pluginID == "night-shift" })
        XCTAssertNil(host.pluginSettingsItems.first { $0.pluginID == "hide-notch" })

        guard let row = host.pluginSettingsItems.first(where: { $0.pluginID == "night-shift" })?.functionRows.first else {
            return XCTFail("The retained plugin needs a function row")
        }
        XCTAssertTrue(host.hasPluginSettingsSearchTarget(
            PluginSettingsSearchTarget(pluginID: row.pluginID, entryID: row.id)
        ))
    }

    func testWindowPluginWithoutActionsGetsLauncherOpenFunction() {
        let plugin = WorkspaceFunctionRowsTestPlugin(id: "key-stats", definitions: [])
        let withActions = WorkspaceFunctionRowsTestPlugin(
            id: "disk-clean",
            definitions: [makeDefinition(pluginID: "disk-clean", actionID: "scan-and-review")]
        )
        let host = makePluginHostForTests(plugins: [plugin, withActions], suiteName: suiteName)

        let rows = host.pluginSettingsItems.first { $0.pluginID == "key-stats" }?.functionRows ?? []
        XCTAssertEqual(rows.map(\.id), ["key-stats.function.workspace"])
        XCTAssertEqual(rows.first?.opensWorkspace, true)
        XCTAssertEqual(rows.first?.references, [])
        XCTAssertEqual(rows.first?.title, "key-stats")
        XCTAssertTrue(host.canOpenLauncherWorkspace("key-stats"))
        XCTAssertTrue(host.hasPluginSettingsSearchTarget(
            PluginSettingsSearchTarget(pluginID: "key-stats", entryID: "key-stats.function.workspace")
        ))

        let actionRows = host.pluginSettingsItems.first { $0.pluginID == "disk-clean" }?.functionRows ?? []
        XCTAssertEqual(actionRows.map(\.opensWorkspace), [true, false])
        XCTAssertEqual(actionRows.first?.id, "disk-clean.function.workspace")
        XCTAssertEqual(actionRows.first?.title, "disk-clean")
    }

    func testWorkspaceOpenFunctionOwnsItsGlobalShortcut() throws {
        let plugin = WorkspaceFunctionRowsTestPlugin(id: "prompt-library", definitions: [])
        plugin.shortcutDefinitions = [
            PluginShortcutDefinition(
                id: "open-library", title: "Open Library", description: "",
                actionID: PluginWorkspaceWindowControl.openID, scope: .global,
                defaultBinding: nil, isRequired: false
            ),
            PluginShortcutDefinition(
                id: "other", title: "Other", description: "", actionID: "other",
                scope: .global, defaultBinding: nil, isRequired: false
            ),
        ]
        let host = makePluginHostForTests(plugins: [plugin], suiteName: suiteName)
        let shortcutID = "prompt-library.shortcut.open-library"
        let binding = ShortcutBinding(keyCode: 17, modifiers: [.control, .option, .shift, .command])
        let store = ShortcutStore(userDefaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        store.setCustomization(.custom(binding), for: shortcutID)
        host.refreshAll()

        let item = try XCTUnwrap(host.pluginSettingsItems.first { $0.pluginID == plugin.metadata.id })
        let row = try XCTUnwrap(item.functionRows.first)
        XCTAssertTrue(row.opensWorkspace)
        XCTAssertEqual(row.shortcutDefinitionIDs, ["open-library"])
        XCTAssertEqual(item.functionRows.dropFirst().map(\.shortcutDefinitionIDs), [["other"]])
        XCTAssertTrue(item.embeddedShortcutItems.isEmpty)
        XCTAssertEqual(
            item.shortcutItems.first { $0.id == shortcutID }?.bindingText,
            ShortcutFormatter.displayString(for: binding)
        )
    }

    func testPluginsWithPreferencesGetOpenSettingsFunction() {
        let preferencesOnly = PreferencesFunctionRowsTestPlugin(id: "trackpad-gestures", definitions: [])
        let withActions = PreferencesFunctionRowsTestPlugin(
            id: "middle-click",
            definitions: [makeDefinition(pluginID: "middle-click", actionID: "toggle")]
        )
        let host = makePluginHostForTests(plugins: [preferencesOnly, withActions], suiteName: suiteName)

        let rows = host.pluginSettingsItems.first { $0.pluginID == "trackpad-gestures" }?.functionRows ?? []
        XCTAssertEqual(rows.map(\.id), ["trackpad-gestures.function.preferences"])
        XCTAssertEqual(rows.first?.opensPreferences, true)
        XCTAssertEqual(rows.first?.opensWorkspace, false)
        XCTAssertEqual(rows.first?.references, [])
        XCTAssertTrue(rows.first?.title.contains(preferencesOnly.metadata.title) == true)
        XCTAssertTrue(host.hasPluginSettingsSearchTarget(
            PluginSettingsSearchTarget(pluginID: "trackpad-gestures", entryID: "trackpad-gestures.function.preferences")
        ))

        var openedEntries: [String?] = []
        host.appPresentationHandler = { presentation in
            if case let .settings(.pluginPreferences(pluginID, entryID)) = presentation,
               pluginID == "trackpad-gestures" {
                openedEntries.append(entryID)
            }
        }
        let navigation = SettingsNavigationCoordinator(pluginHost: host)
        for entryID in ["trackpad-gestures.function.preferences", "enabled"] {
            XCTAssertTrue(navigation.navigateFromSearch(
                to: .plugins(.configuration("trackpad-gestures")),
                target: .plugin(.init(pluginID: "trackpad-gestures", entryID: entryID)),
                openPluginPreferences: host.presentPluginPreferences(for:)
            ))
        }
        XCTAssertEqual(openedEntries, [nil, "enabled"])
        XCTAssertEqual(navigation.destination, .general)
        XCTAssertNil(navigation.searchRevealRequest)

        let actionRows = host.pluginSettingsItems.first { $0.pluginID == "middle-click" }?.functionRows ?? []
        XCTAssertEqual(actionRows.map(\.opensPreferences), [false, true])
        XCTAssertEqual(actionRows.last?.id, "middle-click.function.preferences")
    }

    private func makeDefinition(
        pluginID: String,
        actionID: String,
        parameters: [ActionParameterDefinition] = []
    ) -> ActionDefinition {
        ActionDefinition(
            key: ActionKey(providerID: pluginID, actionID: actionID),
            title: actionID,
            description: "Test action",
            systemImage: "bolt",
            parameters: parameters,
            externalInvocationPolicy: .allowed,
            capabilities: [.background, .foregroundInteractive]
        )
    }
}

@MainActor
private class FunctionRowsTestPlugin:
    MacToolsPlugin,
    PluginActionProviding
{
    let metadata: PluginMetadata
    let definitions: [ActionDefinition]
    var entries: [ActionCatalogEntry]?
    var shortcutDefinitions: [PluginShortcutDefinition] = []
    var settingsPage: PluginSettingsPage? { nil }

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    init(
        id: String,
        definitions: [ActionDefinition],
        catalogEntries: [ActionCatalogEntry]? = nil
    ) {
        metadata = PluginMetadata(
            id: id,
            title: id,
            iconName: "bolt",
            iconTint: Color(nsColor: .systemBlue),
            order: 1,
            defaultDescription: "Function rows test plugin"
        )
        self.definitions = definitions
        self.entries = catalogEntries
    }

    var actionDefinitions: [ActionDefinition] { definitions }

    var actionCatalogEntries: [ActionCatalogEntry] {
        entries ?? definitions.compactMap { definition in
            guard definition.parameters.isEmpty else { return nil }
            return ActionCatalogEntry(
                reference: ActionReference(key: definition.key),
                title: definition.title
            )
        }
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        ActionExecutionHandle { .succeeded() }
    }
}

@MainActor
private final class WorkspaceFunctionRowsTestPlugin: FunctionRowsTestPlugin, PluginWorkspaceWindowPresenting {
    override var settingsPage: PluginSettingsPage? {
        PluginWorkspaceWindowControl.settingsPage(localization: PluginLocalization(bundle: .main), description: nil)
    }

    func presentPluginWorkspaceWindow() {}
    func closePluginWorkspaceWindow() {}
}

@MainActor
private final class PreferencesFunctionRowsTestPlugin: FunctionRowsTestPlugin {
    override var settingsPage: PluginSettingsPage? {
        .form(sections: [
            PluginSettingsSection(
                id: "rules",
                title: "Rules",
                systemImage: "gearshape",
                rows: [
                    PluginSettingsRow(
                        id: "enabled",
                        title: "Enabled",
                        control: .toggle(isOn: true)
                    )
                ]
            )
        ])
    }
}
