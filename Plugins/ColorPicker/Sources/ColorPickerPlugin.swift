import AppKit
import SwiftUI
import MacToolsPluginKit

public final class ColorPickerPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        ColorPickerPluginProvider(context: context)
    }
}

@MainActor
private struct ColorPickerPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [ColorPickerPlugin(context: context, localization: PluginLocalization(bundle: context.resourceBundle))]
    }
}

@MainActor
final class ColorPickerPlugin: MacToolsPlugin, PluginSettingsPresenting, PluginActionProviding, PluginLauncherActionProviding, PluginWorkspaceWindowPresenting, PluginPreferencesPagePresenting, PluginActionShortcutSettingsProviding, PluginRuntimeLocalizationRefreshing {
    private enum ActionID {
        static let pick = "pick"
    }

    private enum ControlID {
        static let pick = "execute"
        static let copy = "copy-color"
        static let shortcutAnchor = "shortcut-anchor"
        static let copyOnPick = "copy-on-pick"
        static let copyFormat = "copy-format"
        static let uppercaseHex = "uppercase-hex"
        static let clearHistory = "clear-history"
    }

    let session: ColorPickerSession
    private let localization: PluginLocalization
    private var workspacePresenter: PluginWorkspaceWindowPresenter?
    private var flowGeneration = 0
    private var isColorWindowVisible = false
    var onPresentWindow: (() -> Void)?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var requestSettingsPresentation: (() -> Void)?

    init(
        context: PluginRuntimeContext = PluginRuntimeContext(pluginID: "color-picker"),
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        sampler: any ScreenColorSampling = SystemScreenColorSampler(),
        copier: any ColorTextCopying = PasteboardColorTextCopying()
    ) {
        self.localization = localization
        session = ColorPickerSession(storage: context.storage, sampler: sampler, copier: copier)
        session.onChange = { [weak self] in
            self?.onStateChange?()
        }
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "color-picker",
            title: text("metadata.title", "取色"),
            iconName: "eyedropper",
            iconTint: session.current.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue, opacity: $0.alpha) }
                ?? Color(nsColor: .systemPink),
            order: 59,
            defaultDescription: text("metadata.description", "从屏幕取色，并识别颜色名称和色值")
        )
    }

    var panelItems: [PluginPanelItem] {
        [
            .row(
                id: "control",
                systemImage: "eyedropper",
                iconTint: metadata.iconTint,
                initialPlacement: .featurePanel,
                descriptor: PluginPanelRowDescriptor(
                    controlStyle: .button,
                    menuActionBehavior: .dismissBeforeHandling,
                    buttonTitleProvider: { [localization] in
                        localization.string("action.pick.title", defaultValue: "取色")
                    }
                ),
                state: rowState,
                action: { [weak self] in self?.handleAction($0) }
            ),
            .widget(
                id: "color",
                systemImage: "eyedropper",
                iconTint: metadata.iconTint,
                initialPlacement: .dashboard,
                descriptor: PluginPanelWidgetDescriptor(span: .fourByTwo),
                state: PluginPanelWidgetState(
                    subtitle: panelSubtitle,
                    isActive: session.current != nil,
                    isEnabled: !session.isSampling,
                    isAvailable: true,
                    errorMessage: nil
                ),
                content: { [weak self] context in
                    guard let self else { return AnyView(EmptyView()) }
                    return AnyView(ColorPickerWidget(
                        session: self.session,
                        localization: self.localization,
                        isPreview: context.isPreview,
                        onPick: {
                            guard !context.isPreview else { return }
                            context.dismiss()
                            Task { await self.pickThenPresent() }
                        }
                    ))
                }
            ),
        ]
    }

    var settingsPage: PluginSettingsPage? {
        .form(
            description: metadata.defaultDescription,
            sections: [
                PluginSettingsSection(id: ControlID.shortcutAnchor, rows: []),
                PluginSettingsSection(
                    id: "copy",
                    title: text("settings.copy.section", "复制"),
                    systemImage: "doc.on.doc",
                    rows: [
                        PluginSettingsRow(
                            id: ControlID.copyOnPick,
                            title: text("settings.copy.onPick", "取色后复制"),
                            description: text("settings.copy.onPick.description", "选取颜色后，把所选格式复制到剪贴板。"),
                            keywords: ["copy", "clipboard", "复制"],
                            control: .toggle(isOn: session.store.copyOnPick)
                        ),
                        PluginSettingsRow(
                            id: ControlID.copyFormat,
                            title: text("settings.copy.format", "复制格式"),
                            keywords: ["hex", "rgb", "hsl"],
                            control: .picker(
                                selectionID: session.store.format.rawValue,
                                options: ColorFormat.allCases.map {
                                    PluginSettingsOption(id: $0.rawValue, title: $0.title)
                                },
                                style: .menu
                            )
                        ),
                        PluginSettingsRow(
                            id: ControlID.uppercaseHex,
                            title: text("settings.copy.uppercase", "十六进制大写"),
                            description: text("settings.copy.uppercase.description", "HEX 色值使用大写字母。"),
                            keywords: ["hex", "uppercase"],
                            control: .toggle(isOn: session.store.uppercaseHex)
                        ),
                    ]
                ),
                PluginSettingsSection(
                    id: "history",
                    title: text("settings.history.section", "最近颜色"),
                    systemImage: "clock",
                    rows: [
                        PluginSettingsRow(
                            id: ControlID.clearHistory,
                            title: text("settings.history.clear", "清除最近颜色"),
                            description: text("settings.history.clear.description", "从这台 Mac 上移除已保存的颜色。"),
                            keywords: ["history", "clear", "最近颜色"],
                            control: .confirmationAction(
                                title: text("settings.history.clear", "清除最近颜色"),
                                role: .destructive,
                                confirmation: PluginSettingsConfirmation(
                                    title: text("settings.history.clear.confirm.title", "清除最近颜色？"),
                                    message: text("settings.history.clear.confirm.message", "已保存的颜色会从这台 Mac 上删除。"),
                                    confirmButtonTitle: text("settings.history.clear.confirm.confirm", "清除"),
                                    cancelButtonTitle: text("settings.history.clear.confirm.cancel", "取消")
                                )
                            )
                        ),
                    ]
                ),
            ]
        )
    }

    var actionShortcutSettingsConfiguration: PluginActionShortcutSettingsConfiguration {
        PluginActionShortcutSettingsConfiguration(
            title: text("settings.shortcuts.title", "快捷键"),
            description: text("settings.shortcuts.description", "为取色设置全局快捷键，默认不绑定。"),
            actionIDs: [ActionID.pick],
            placementAfterSectionID: ControlID.shortcutAnchor
        )
    }

    var actionDefinitions: [ActionDefinition] {
        [
            ActionDefinition(
                key: ActionKey(providerID: metadata.id, actionID: ActionID.pick),
                title: text("action.pick.title", "取色"),
                description: text("action.pick.description", "用系统取色器选取颜色，然后显示名称和色值。"),
                keywords: ["color", "picker", "eyedropper", "取色", "识别颜色"],
                systemImage: "eyedropper",
                capabilities: [.foregroundInteractive],
                executionTimeoutSeconds: 120
            ),
        ]
    }

    func launcherRole(for reference: ActionReference) -> LauncherActionRole? {
        reference.key.actionID == ActionID.pick ? .pluginFeature : nil
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        guard invocation.reference.key.actionID == ActionID.pick else {
            return ActionExecutionHandle { .failed(message: PluginKitLocalization.actionUnavailable) }
        }
        return ActionExecutionHandle { [weak self] in
            guard let self else { return .cancelled }
            return await self.pickThenPresent() ? .succeeded() : .cancelled
        } cancel: { [weak self] in
            self?.cancelPickFlow()
        }
    }

    func deactivate(reason: PluginDeactivationReason) {
        cancelPickFlow()
        workspacePresenter?.close()
        workspacePresenter = nil
    }

    func refreshLocalization() {
        session.noteLocaleChange()
        onStateChange?()
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case let .invokeAction(controlID) = action else { return }
        switch controlID {
        case ControlID.pick:
            Task { await pickThenPresent() }
        case ControlID.copy:
            session.copy(session.store.format)
        default:
            break
        }
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        switch action {
        case let .setBoolean(controlID, value):
            switch controlID {
            case ControlID.copyOnPick:
                session.setCopyOnPick(value)
            case ControlID.uppercaseHex:
                session.setUppercaseHex(value)
            default:
                break
            }
        case let .setSelection(controlID, optionID):
            guard controlID == ControlID.copyFormat, let format = ColorFormat(rawValue: optionID) else { return }
            session.setFormat(format)
        case let .invoke(controlID) where controlID == ControlID.clearHistory:
            session.clearHistory()
        default:
            break
        }
    }

    func presentPluginWorkspaceWindow() {
        isColorWindowVisible = true
        if let onPresentWindow {
            onPresentWindow()
            return
        }
        ensurePresenter().present()
    }

    func closePluginWorkspaceWindow() {
        workspacePresenter?.close()
    }

    func openPluginPreferencesNavigation() -> PluginWindowPageNavigation? {
        guard onPresentWindow == nil else { return nil }
        return ensurePresenter().openPluginPreferencesNavigation()
    }

    private var rowState: PluginPanelRowState {
        PluginPanelRowState(
            subtitle: panelSubtitle,
            isOn: false,
            isEnabled: !session.isSampling,
            isAvailable: true,
            detail: PluginPanelDetail(controls: detailControls),
            errorMessage: nil
        )
    }

    private var panelSubtitle: String {
        guard let current = session.current else {
            return text("panel.subtitle.empty", "尚未取色")
        }
        let match = ColorNameCatalog.match(current, locale: PluginRuntimeLocalization.locale)
        let name = match.isExact
            ? match.localizedName
            : localization.format("panel.name.approximate", defaultValue: "接近 %@", match.localizedName)
        return localization.format(
            "panel.subtitle.value",
            defaultValue: "%1$@ · %2$@",
            ColorTextCodec.hex(current, uppercase: session.store.uppercaseHex),
            name
        )
    }

    private var detailControls: [PluginPanelControl] {
        var controls: [PluginPanelControl] = []
        if session.current != nil {
            controls.append(actionControl(
                id: ControlID.copy,
                title: text("panel.action.copy", "复制色值"),
                systemImage: "doc.on.doc",
                behavior: .keepPresented
            ))
        }
        return controls
    }

    private func pickThenPresent() async -> Bool {
        guard !session.isSampling else { return false }
        flowGeneration += 1
        let generation = flowGeneration
        let restoreWindow = isColorWindowVisible
        closePluginWorkspaceWindow()
        let picked = await session.pick()
        guard generation == flowGeneration else { return false }
        if picked || restoreWindow {
            presentPluginWorkspaceWindow()
        }
        return picked
    }

    private func cancelPickFlow() {
        flowGeneration += 1
        session.cancelPick()
    }

    private func actionControl(
        id: String,
        title: String,
        systemImage: String,
        behavior: PluginMenuActionBehavior,
        showsLeadingDivider: Bool = false
    ) -> PluginPanelControl {
        PluginPanelControl(
            id: id,
            kind: .actionRow,
            options: [],
            selectedOptionID: nil,
            dateValue: nil,
            minimumDate: nil,
            displayedComponents: nil,
            datePickerStyle: nil,
            sectionTitle: nil,
            actionTitle: title,
            actionIconSystemName: systemImage,
            actionBehavior: behavior,
            showsLeadingDivider: showsLeadingDivider,
            isEnabled: true
        )
    }

    private func ensurePresenter() -> PluginWorkspaceWindowPresenter {
        if let workspacePresenter { return workspacePresenter }
        let presenter = PluginWorkspaceWindowPresenter(
            title: metadata.title,
            contentSize: NSSize(width: 560, height: 620),
            minimumSize: NSSize(width: 460, height: 480),
            onClose: { [weak self] in
                self?.isColorWindowVisible = false
            },
            content: { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(ColorPickerWorkspace(session: self.session, localization: self.localization) {
                    Task { await self.pickThenPresent() }
                })
            }
        )
        workspacePresenter = presenter
        return presenter
    }

    private func text(_ key: String, _ defaultValue: String) -> String {
        localization.string(key, defaultValue: defaultValue)
    }
}
