import AppKit
import MacToolsPluginKit
import SwiftUI

public final class LANFileSharePluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        LANFileSharePluginProvider(context: context)
    }
}

@MainActor
private struct LANFileSharePluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        let localization = PluginLocalization(bundle: context.resourceBundle)
        return [LANFileSharePlugin(localization: localization, storage: context.storage)]
    }
}

@MainActor
final class LANFileSharePlugin: MacToolsPlugin, PluginSettingsPresenting, PluginWorkspaceWindowPresenting,
    PluginPreferencesPagePresenting, PluginRuntimeLocalizationRefreshing, PluginPortablePreferencesProviding,
    PluginPortablePreferencesRestorationReporting, PluginPersistentPreferencesChangeSignaling {
    let model: LANFileShareModel
    private let localization: PluginLocalization
    private let persistentPreferencesChanges = PluginPersistentPreferencesChangeEmitter()

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var requestSettingsPresentation: (() -> Void)?
    var onPersistentPreferencesChange: (() -> Void)? {
        get { persistentPreferencesChanges.onChange }
        set { persistentPreferencesChanges.onChange = newValue }
    }

    init(localization: PluginLocalization, storage: any PluginStorage, localOnly: Bool = false) {
        self.localization = localization
        model = LANFileShareModel(localization: localization, storage: storage, localOnly: localOnly)
        model.onHostStateChange = { [weak self] in self?.onStateChange?() }
        model.onPreferencesPersisted = { [weak self] in self?.persistentPreferencesChanges.didPersist() }
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "lan-file-share",
            title: localization.string("metadata.title", defaultValue: "局域网传文件"),
            iconName: "antenna.radiowaves.left.and.right",
            iconTint: Color(nsColor: .systemBlue),
            order: 76,
            defaultDescription: localization.string(
                "metadata.description",
                defaultValue: "选择要分享的文件，同一局域网里的设备用浏览器打开地址即可下载。"
            )
        )
    }

    var panelItems: [PluginPanelItem] {
        let state = rowState
        let descriptor = PluginPanelRowDescriptor(
            controlStyle: .button,
            menuActionBehavior: .dismissBeforeHandling,
            buttonTitleProvider: { [localization] in
                localization.string("panel.action.open", defaultValue: "分享")
            }
        )
        return [
            .row(
                id: "control",
                initialPlacement: .featurePanel,
                descriptor: descriptor,
                state: state,
                action: { [weak self] in self?.handleAction($0) }
            ),
            .iconWidget(
                id: "quick-control",
                title: metadata.title,
                systemImage: metadata.iconName,
                control: .button,
                state: state,
                menuActionBehavior: descriptor.menuActionBehavior,
                action: { [weak self] in self?.handleAction($0) }
            ),
        ]
    }

    var settingsPage: PluginSettingsPage? {
        let workspace = PluginWorkspaceWindowControl.settingsPage(
            localization: localization,
            description: metadata.defaultDescription
        )
        guard case let .form(sections) = workspace.body else { return workspace }
        return .form(description: workspace.description, sections: sections + [portSection])
    }

    func activate(context: PluginRuntimeContext) {
        model.startPathMonitoring()
        onStateChange?()
    }

    func deactivate(reason: PluginDeactivationReason) {
        model.stopSharing()
        model.stopPathMonitoring()
        if reason.requiresStateCleanup {
            model.clearSelections()
        }
    }

    func refresh() {
        model.refreshAddresses()
        onStateChange?()
    }

    func refreshLocalization() {
        onStateChange?()
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case .invokeAction("execute") = action else { return }
        presentPluginWorkspaceWindow()
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        switch action {
        case .invoke(PluginWorkspaceWindowControl.openID):
            presentPluginWorkspaceWindow()
        case let .setText(controlID, value, phase):
            guard controlID == portControlID, phase == .committed else { return }
            model.portText = value
            model.commitPortText()
        default:
            break
        }
    }

    func presentPluginWorkspaceWindow() {
        workspacePresenter.present()
    }

    func closePluginWorkspaceWindow() {
        workspacePresenter.close()
    }

    func openPluginPreferencesNavigation() -> PluginWindowPageNavigation? {
        workspacePresenter.openPluginPreferencesNavigation()
    }

    func makePortablePreferencesBackup() -> Data? {
        model.makePortablePreferencesBackup()
    }

    func restorePortablePreferences(from data: Data) {
        _ = restorePortablePreferencesReportingResult(from: data)
    }

    func restorePortablePreferencesReportingResult(from data: Data) -> Bool {
        model.restorePortablePreferences(from: data)
    }

    private var rowState: PluginPanelRowState {
        var state = PluginPanelRowState(
            subtitle: subtitle,
            isOn: model.isSharing,
            isEnabled: true,
            isAvailable: true,
            detail: nil,
            errorMessage: rowError
        )
        if model.isSharing {
            state.indicator = PluginPanelRowIndicator(
                text: localization.string("panel.indicator.sharing", defaultValue: "分享中"),
                systemImage: "antenna.radiowaves.left.and.right"
            )
        }
        return state
    }

    private var subtitle: String {
        if model.isSharing, let url = model.primaryURL {
            return localization.format("panel.subtitle.sharing", defaultValue: "正在分享 %@", url)
        }
        switch model.fileCount {
        case 0:
            return localization.string("panel.subtitle.idle", defaultValue: "选择文件，用浏览器下载")
        case 1:
            return localization.string("panel.subtitle.ready.one", defaultValue: "1 个文件待分享")
        default:
            return localization.format("panel.subtitle.ready.other", defaultValue: "%d 个文件待分享", model.fileCount)
        }
    }

    private var rowError: String? {
        switch model.notice {
        case .portInvalid, .portUnavailable, .shareFailed:
            return model.notice?.text(localization)
        default:
            return nil
        }
    }

    private var portSection: PluginSettingsSection {
        PluginSettingsSection(
            id: "share-port",
            title: localization.string("settings.port.section", defaultValue: "访问"),
            systemImage: "network",
            rows: [
                PluginSettingsRow(
                    id: portControlID,
                    title: localization.string("settings.port.title", defaultValue: "端口"),
                    description: localization.string(
                        "settings.port.description",
                        defaultValue: "浏览器通过这个端口访问分享页面。分享进行中时不能修改。"
                    ),
                    keywords: ["port", "端口"],
                    isEnabled: !model.isSharing && !model.isStarting,
                    control: .textField(value: model.portText, prompt: String(LANFileShareModel.defaultPort), isRequired: true)
                )
            ]
        )
    }

    private lazy var workspacePresenter = PluginWorkspaceWindowPresenter(
        title: metadata.title,
        contentSize: NSSize(width: 800, height: 660),
        minimumSize: NSSize(width: 680, height: 520),
        content: { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                LANFileShareWorkspace(model: self.model) { [weak self] in
                    self?.requestSettingsPresentation?()
                }
            )
        }
    )

    private let portControlID = "port"
}
