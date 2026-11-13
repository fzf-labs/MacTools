import AppKit
import MacToolsPluginKit
import SwiftUI

public final class HostsPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        HostsPluginProvider(context: context)
    }
}

@MainActor
private struct HostsPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [HostsPlugin(context: context)]
    }
}

@MainActor
final class HostsPlugin: MacToolsPlugin, PluginWorkspaceWindowPresenting, PluginRuntimeLocalizationRefreshing {
    private let localization: PluginLocalization
    private let session: HostsSession
    private var workspacePresenter: PluginWorkspaceWindowPresenter?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    init(context: PluginRuntimeContext) {
        let localization = PluginLocalization(bundle: context.resourceBundle)
        self.localization = localization
        let directory = context.supportDirectory
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("MacToolsHosts", isDirectory: true)
        session = HostsSession(
            directory: directory,
            hostsPath: SystemHostsFileIO.hostsPath,
            fileIO: SystemHostsFileIO(),
            localization: localization
        )
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "hosts",
            title: localization.string("metadata.title", defaultValue: "Hosts"),
            iconName: "network",
            iconTint: Color(nsColor: .systemTeal),
            order: 74,
            defaultDescription: localization.string(
                "metadata.description",
                defaultValue: "管理多组 Hosts，并把启用的方案写入系统文件"
            )
        )
    }

    var panelItems: [PluginPanelItem] {
        [
            .row(
                id: "control",
                initialPlacement: .featurePanel,
                descriptor: PluginPanelRowDescriptor(
                    controlStyle: .button,
                    menuActionBehavior: .dismissBeforeHandling,
                    buttonTitleProvider: { [localization] in
                        localization.string("panel.button.open", defaultValue: "打开")
                    }
                ),
                state: PluginPanelRowState(
                    subtitle: localization.string(
                        "panel.subtitle",
                        defaultValue: "切换方案并写入系统 Hosts"
                    ),
                    isOn: false,
                    isEnabled: true,
                    isAvailable: true,
                    detail: nil,
                    errorMessage: nil
                ),
                action: { [weak self] action in
                    guard case .invokeAction = action else { return }
                    self?.presentPluginWorkspaceWindow()
                }
            ),
        ]
    }

    var settingsPage: PluginSettingsPage? {
        PluginWorkspaceWindowControl.settingsPage(
            localization: localization,
            description: localization.string(
                "configuration.description",
                defaultValue: "维护多组 Hosts 方案。写入时保留标记之外的原有内容。"
            )
        )
    }

    var shortcutDefinitions: [PluginShortcutDefinition] {
        [
            PluginShortcutDefinition(
                id: "open-hosts",
                title: localization.string("shortcut.title", defaultValue: "打开 Hosts"),
                description: metadata.defaultDescription,
                actionID: PluginWorkspaceWindowControl.openID,
                scope: .global,
                defaultBinding: nil,
                isRequired: false
            ),
        ]
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        guard case .invoke(PluginWorkspaceWindowControl.openID) = action else { return }
        presentPluginWorkspaceWindow()
    }

    func handleShortcutAction(id: String) {
        guard id == PluginWorkspaceWindowControl.openID else { return }
        presentPluginWorkspaceWindow()
    }

    func presentPluginWorkspaceWindow() {
        presenter().present()
    }

    func closePluginWorkspaceWindow() {
        workspacePresenter?.close()
    }

    func deactivate(reason: PluginDeactivationReason) {
        closePluginWorkspaceWindow()
    }

    func refresh() {
        Task { await session.reloadSystem() }
    }

    func refreshLocalization() {
        session.objectWillChange.send()
        onStateChange?()
    }

    private func presenter() -> PluginWorkspaceWindowPresenter {
        if let workspacePresenter { return workspacePresenter }
        let created = PluginWorkspaceWindowPresenter(
            title: metadata.title,
            contentSize: NSSize(width: 980, height: 680),
            minimumSize: NSSize(width: 820, height: 540),
            usesIntegratedToolbar: true,
            onClose: { [weak self] in self?.workspacePresenter = nil },
            content: { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(HostsWindow(session: self.session))
            }
        )
        workspacePresenter = created
        return created
    }
}
