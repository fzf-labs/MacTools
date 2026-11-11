import AppKit
import MacToolsPluginKit
import SwiftUI

public final class KillProcessPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        KillProcessPluginProvider(context: context)
    }
}

@MainActor
private struct KillProcessPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [
            KillProcessPlugin(
                localization: PluginLocalization(bundle: context.resourceBundle),
                storage: context.storage
            ),
        ]
    }
}

@MainActor
final class KillProcessPlugin: MacToolsPlugin, PluginWorkspaceWindowPresenting, PluginRuntimeLocalizationRefreshing {
    let session: KillProcessSession
    private let localization: PluginLocalization
    private var workspacePresenter: PluginWorkspaceWindowPresenter?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    init(
        localization: PluginLocalization,
        storage: any PluginStorage = UserDefaultsPluginStorage(pluginID: "kill-process"),
        session: KillProcessSession? = nil
    ) {
        self.localization = localization
        self.session = session ?? KillProcessSession(localization: localization, storage: storage)
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "kill-process",
            title: localization.string("metadata.title", defaultValue: "进程管理"),
            iconName: "xmark.octagon",
            iconTint: Color(nsColor: .systemRed),
            order: 95,
            defaultDescription: localization.string(
                "metadata.description",
                defaultValue: "搜索并结束卡住的进程"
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
                        defaultValue: "按名称、PID 或路径查找进程"
                    ),
                    isOn: false,
                    isEnabled: true,
                    isAvailable: true,
                    detail: nil,
                    errorMessage: nil
                ),
                action: { [weak self] action in
                    self?.handleAction(action)
                }
            ),
        ]
    }

    var settingsPage: PluginSettingsPage? {
        PluginWorkspaceWindowControl.settingsPage(
            localization: localization,
            description: metadata.defaultDescription
        )
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case .invokeAction = action else { return }
        presentPluginWorkspaceWindow()
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        guard case .invoke(PluginWorkspaceWindowControl.openID) = action else { return }
        presentPluginWorkspaceWindow()
    }

    func presentPluginWorkspaceWindow() {
        presenter().present()
    }

    func closePluginWorkspaceWindow() {
        session.stopMonitoring()
        workspacePresenter?.close()
    }

    func deactivate(reason: PluginDeactivationReason) {
        closePluginWorkspaceWindow()
    }

    func refreshLocalization() {
        session.reloadCopy(localization)
        onStateChange?()
    }

    private func presenter() -> PluginWorkspaceWindowPresenter {
        if let workspacePresenter { return workspacePresenter }
        let created = PluginWorkspaceWindowPresenter(
            title: metadata.title,
            contentSize: NSSize(width: 860, height: 560),
            minimumSize: NSSize(width: 680, height: 420),
            onClose: { [weak self] in
                self?.session.stopMonitoring()
                self?.workspacePresenter = nil
            },
            content: { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(KillProcessWindow(session: self.session))
            }
        )
        workspacePresenter = created
        return created
    }
}
