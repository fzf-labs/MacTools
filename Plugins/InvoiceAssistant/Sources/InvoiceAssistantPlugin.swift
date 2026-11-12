import AppKit
import MacToolsPluginKit
import SwiftUI

public final class InvoiceAssistantPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        InvoiceAssistantPluginProvider(context: context)
    }
}

@MainActor
private struct InvoiceAssistantPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [
            InvoiceAssistantPlugin(
                localization: PluginLocalization(bundle: context.resourceBundle),
                storage: context.storage
            )
        ]
    }
}

@MainActor
final class InvoiceAssistantPlugin: MacToolsPlugin, PluginWorkspaceWindowPresenting, PluginPreferencesPagePresenting, PluginSettingsPresenting, PluginRuntimeLocalizationRefreshing {
    private enum ControlID {
        static let filenameTemplate = "filename-template"
    }

    let session: InvoiceAssistantSession
    private let localization: PluginLocalization
    private var workspacePresenter: PluginWorkspaceWindowPresenter?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var requestSettingsPresentation: (() -> Void)?

    init(
        localization: PluginLocalization,
        storage: any PluginStorage = UserDefaultsPluginStorage(pluginID: "invoice-assistant")
    ) {
        self.localization = localization
        self.session = InvoiceAssistantSession(storage: storage)
        self.session.onChange = { [weak self] in
            self?.onStateChange?()
        }
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "invoice-assistant",
            title: localization.string("metadata.title", defaultValue: "发票助手"),
            iconName: "yensign.circle",
            iconTint: Color(nsColor: .systemBlue),
            order: 66,
            defaultDescription: localization.string(
                "metadata.description",
                defaultValue: "在本地合并打印、提取信息、重命名并整理发票，支持 PDF、OFD 与 XML"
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
                        defaultValue: "合并打印、提取、重命名和整理发票"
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
            )
        ]
    }

    var settingsPage: PluginSettingsPage? {
        let workspace = PluginWorkspaceWindowControl.settingsPage(
            localization: localization,
            description: metadata.defaultDescription
        )
        guard case let .form(sections) = workspace.body else { return workspace }
        let naming = PluginSettingsSection(
            id: "naming",
            title: "文件名",
            systemImage: "textformat",
            footer: "重命名和划分文件夹都会使用这个模板。",
            rows: [
                PluginSettingsRow(
                    id: ControlID.filenameTemplate,
                    title: "文件名模板",
                    description: "可用 {日期} {销售方} {购买方} {价税合计} {发票号码} {原文件名}。",
                    keywords: ["template", "filename", "模板", "重命名"],
                    control: .textField(value: session.filenameTemplate, prompt: InvoiceFileName.defaultTemplate, isRequired: false)
                )
            ]
        )
        return .form(description: workspace.description, sections: sections + [naming])
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case .invokeAction = action else { return }
        presentPluginWorkspaceWindow()
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        switch action {
        case .invoke(PluginWorkspaceWindowControl.openID):
            presentPluginWorkspaceWindow()
        case let .setText(controlID, value, phase):
            guard controlID == ControlID.filenameTemplate, phase == .committed else { return }
            session.setFilenameTemplate(value)
        default:
            break
        }
    }

    func presentPluginWorkspaceWindow() {
        ensurePresenter().present()
    }

    func closePluginWorkspaceWindow() {
        workspacePresenter?.close()
    }

    func openPluginPreferencesNavigation() -> PluginWindowPageNavigation? {
        ensurePresenter().openPluginPreferencesNavigation()
    }

    func deactivate(reason: PluginDeactivationReason) {
        closePluginWorkspaceWindow()
        session.close()
    }

    func refreshLocalization() {
        onStateChange?()
    }

    private func ensurePresenter() -> PluginWorkspaceWindowPresenter {
        if let workspacePresenter { return workspacePresenter }
        let presenter = PluginWorkspaceWindowPresenter(
            title: metadata.title,
            contentSize: NSSize(width: 1080, height: 720),
            minimumSize: NSSize(width: 860, height: 560),
            onClose: { [weak self] in
                self?.session.close()
            },
            content: { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(InvoiceAssistantWorkspaceView(session: self.session, openSettings: { [weak self] in
                    self?.requestSettingsPresentation?()
                }))
            }
        )
        workspacePresenter = presenter
        return presenter
    }
}
