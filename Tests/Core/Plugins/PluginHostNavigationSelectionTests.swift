import AppKit
import SwiftUI
import XCTest
import MacToolsPluginKit
@testable import MacTools

@MainActor
final class PluginHostNavigationSelectionTests: XCTestCase {
    private let suiteName = "PluginHostNavigationSelectionTests"

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testSetPanelNavigationSelectionValueForwardsNavigationAction() {
        let plugin = MockNavigationPlugin()
        let host = makeHost(plugin: plugin)

        host.setPanelNavigationSelectionValue(
            "display-2",
            controlID: "display-navigation",
            for: host.testEntry(pluginID: plugin.metadata.id, kind: .row).id
        )

        XCTAssertEqual(
            plugin.receivedActions,
            [.setNavigationSelection(controlID: "display-navigation", optionID: "display-2")]
        )
        XCTAssertNotEqual(
            plugin.receivedActions,
            [.setSelection(controlID: "display-navigation", optionID: "display-2")]
        )
    }

    func testClearPanelNavigationSelectionForwardsClearAction() {
        let plugin = MockNavigationPlugin()
        let host = makeHost(plugin: plugin)

        host.clearPanelNavigationSelection(
            controlID: "display-navigation",
            for: host.testEntry(pluginID: plugin.metadata.id, kind: .row).id
        )

        XCTAssertEqual(
            plugin.receivedActions,
            [.clearNavigationSelection(controlID: "display-navigation")]
        )
    }

    func testNavigationListControlKindIsDistinctFromSelectList() {
        let kind = PluginPanelControlKind.navigationList

        if case .selectList = kind {
            XCTFail("Expected navigationList to be distinct from selectList")
        }
    }

    func testInvokePanelActionForwardsInvokeActionToPlugin() {
        let plugin = MockNavigationPlugin()
        let host = makeHost(plugin: plugin)

        host.invokePanelAction(controlID: "open-system-settings", for: host.testEntry(pluginID: plugin.metadata.id, kind: .row).id)

        XCTAssertEqual(
            plugin.receivedActions,
            [.invokeAction(controlID: "open-system-settings")]
        )
    }

    func testPresentPluginMarketplaceRequestsMarketplaceSettings() {
        let plugin = MockNavigationPlugin()
        let host = makeHost(plugin: plugin)
        var requests: [AppPresentationRequest] = []
        host.appPresentationHandler = { requests.append($0) }

        host.presentPluginMarketplace()

        XCTAssertEqual(requests, [.settings(.pluginMarketplace)])
    }

    func testPresentPluginConfigurationRequestsSpecificConfiguration() {
        let plugin = MockNavigationPlugin()
        let host = makeHost(plugin: plugin)
        var requests: [AppPresentationRequest] = []
        host.appPresentationHandler = { requests.append($0) }

        host.presentPluginSettings(pluginID: plugin.metadata.id)

        XCTAssertEqual(requests, [.settings(.pluginConfiguration(plugin.metadata.id))])
    }

    func testWorkspaceRemainsAvailableWithoutItsLegacySettingsRow() throws {
        let plugin = MockWorkspaceNavigationPlugin()
        let host = makeHost(plugin: plugin)
        var requests: [AppPresentationRequest] = []
        host.appPresentationHandler = { requests.append($0) }

        let item = try XCTUnwrap(host.pluginSettingsItems.first { $0.pluginID == plugin.metadata.id })
        XCTAssertFalse(item.hostSections.contains { $0.id == PluginWorkspaceWindowControl.sectionID })
        XCTAssertFalse(host.hasPluginSettingsSearchTarget(.init(
            pluginID: item.pluginID, entryID: PluginWorkspaceWindowControl.openID
        )))

        XCTAssertTrue(host.presentPluginWorkspaceWindow(pluginID: item.pluginID))
        XCTAssertTrue(plugin.isWindowOpen)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertFalse(host.presentPluginPreferences(pluginID: plugin.metadata.id))

        host.presentPluginSettings(pluginID: plugin.metadata.id)
        XCTAssertEqual(requests, [.settings(.pluginConfiguration(plugin.metadata.id))])

        host.deactivateAllPlugins()
        XCTAssertFalse(plugin.isWindowOpen)
    }

    func testWorkSurfaceCanStillOpenPluginPreferences() {
        let plugin = MockWorkspaceNavigationPlugin(hasPreferences: true)
        let host = makeHost(plugin: plugin)
        let pluginID = plugin.metadata.id
        var requests: [AppPresentationRequest] = []
        host.appPresentationHandler = { requests.append($0) }

        plugin.requestSettingsPresentation?()
        XCTAssertFalse(plugin.isWindowOpen)
        XCTAssertEqual(requests, [.settings(.pluginPreferences(pluginID))])
    }

    func testLauncherSearchOpensAutoInputPreferencesDirectly() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let plugin = MockAutoInputPreferencesPlugin(pluginID: "auto-input", title: "自动切换输入法")
        let host = makeHost(plugins: [plugin], defaults: defaults)
        LauncherPreferences(defaults: defaults).update {
            $0.disabledSources = ["applications", "system-settings"]
        }
        let launcher = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        let opened = expectation(description: "Open the plugin preferences window")
        var requests: [AppPresentationRequest] = []
        host.appPresentationHandler = {
            requests.append($0)
            opened.fulfill()
        }

        launcher.present()
        defer { launcher.reset() }
        launcher.query = "自动切换输入法"
        let result = try XCTUnwrap(launcher.results.first { $0.id == "preferences.auto-input" })
        launcher.selectedID = result.id
        launcher.activate()
        await fulfillment(of: [opened], timeout: 2)

        XCTAssertEqual(requests, [.settings(.pluginPreferences("auto-input"))])
    }

    private func makeHost(plugin: MockNavigationPlugin) -> PluginHost {
        makeHost(plugins: [plugin])
    }

    private func makeHost(
        plugins: [any MacToolsPlugin],
        defaults: UserDefaults? = nil,
        resetDefaults: Bool = true
    ) -> PluginHost {
        let defaults = defaults ?? UserDefaults(suiteName: suiteName)!
        if resetDefaults {
            defaults.removePersistentDomain(forName: suiteName)
        }

        return PluginHost(
            plugins: plugins,
            shortcutStore: ShortcutStore(userDefaults: defaults),
            pluginOrderingStore: PluginOrderingStore(userDefaults: defaults),
            preferencesBackupStore: PreferencesBackupStore(userDefaults: defaults),
            globalShortcutManager: GlobalShortcutManager()
        )
    }
}

@MainActor
private class MockNavigationPlugin: MacToolsPlugin, PluginSettingsPresenting {
    var panelItems: [PluginPanelItem] {
        return [
            .row(id: "control", initialPlacement: .featurePanel,
                 descriptor: rowDescriptor, state: rowState,
                 action: { [weak self] in self?.handleAction($0) }),
        ]
    }

    let metadata: PluginMetadata

    init(pluginID: String = "mock-navigation", title: String = "Mock Navigation") {
        metadata = PluginMetadata(
            id: pluginID,
            title: title,
            iconName: "display",
            iconTint: Color(nsColor: .systemBlue),
            order: 1,
            defaultDescription: "Mock navigation plugin"
        )
    }

    let rowDescriptor = PluginPanelRowDescriptor(
        controlStyle: .disclosure,
        menuActionBehavior: .keepPresented
    )

    var requestSettingsPresentation: (() -> Void)?
    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var receivedActions: [PluginPanelAction] = []

    var rowState: PluginPanelRowState {
        PluginPanelRowState(
            subtitle: "Mock",
            isOn: false,
            isEnabled: true,
            isAvailable: true,
            detail: PluginPanelDetail(primaryControls: [], secondaryPanel: nil),
            errorMessage: nil
        )
    }

    var permissionRequirements: [PluginPermissionRequirement] { [] }
    var shortcutDefinitions: [PluginShortcutDefinition] { [] }
    var settingsPage: PluginSettingsPage? {
        .workspace { _ in EmptyView() }
    }

    func refresh() {}

    func handleAction(_ action: PluginPanelAction) {
        receivedActions.append(action)
    }

    func permissionState(for permissionID: String) -> PluginPermissionState {
        PluginPermissionState(isGranted: true, footnote: nil)
    }

    func handlePermissionAction(id: String) {}
    func handleSettingsAction(_ action: PluginSettingsAction) {}
    func handleShortcutAction(id: String) {}
}


@MainActor
private final class MockWorkspaceNavigationPlugin: MockNavigationPlugin, PluginWorkspaceWindowPresenting {
    private(set) var isWindowOpen = false
    private let hasPreferences: Bool

    init(hasPreferences: Bool = false) {
        self.hasPreferences = hasPreferences
        super.init()
    }

    override var settingsPage: PluginSettingsPage? {
        let workspace = PluginWorkspaceWindowControl.settingsPage(
            localization: PluginLocalization(bundle: .main),
            description: nil
        )
        guard hasPreferences, case let .form(sections) = workspace.body else { return workspace }
        return .form(sections: sections + [
            PluginSettingsSection(id: "behavior", rows: [
                PluginSettingsRow(id: "collect", title: "Collect history", control: .toggle(isOn: true)),
            ]),
        ])
    }

    func presentPluginWorkspaceWindow() {
        isWindowOpen = true
    }

    func closePluginWorkspaceWindow() {
        isWindowOpen = false
    }
}

@MainActor
private final class MockAutoInputPreferencesPlugin: MockNavigationPlugin {
    override var settingsPage: PluginSettingsPage? {
        .form(sections: [
            PluginSettingsSection(id: "behavior", rows: [
                PluginSettingsRow(id: "remember", title: "Remember input source", control: .toggle(isOn: true)),
            ]),
        ])
    }
}
