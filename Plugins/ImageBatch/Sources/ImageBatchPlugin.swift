import AppKit
import MacToolsPluginKit
import SwiftUI

public final class ImageBatchPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        ImageBatchPluginProvider(context: context)
    }
}

@MainActor
private struct ImageBatchPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [
            ImageBatchPlugin(
                localization: PluginLocalization(bundle: context.resourceBundle),
                storage: context.storage
            )
        ]
    }
}

@MainActor
final class ImageBatchPlugin: MacToolsPlugin, PluginWorkspaceWindowPresenting, PluginPreferencesPagePresenting, PluginSettingsPresenting, PluginRuntimeLocalizationRefreshing {
    private enum ControlID {
        static let filenameSuffix = "filename-suffix"
        static let chooseOutputFolder = "choose-output-folder"
        static let revealOutputFolder = "reveal-output-folder"
        static let resetOutputFolder = "reset-output-folder"
    }

    let session: ImageBatchSession
    private let localization: PluginLocalization
    private var workspacePresenter: PluginWorkspaceWindowPresenter?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var requestSettingsPresentation: (() -> Void)?

    init(
        localization: PluginLocalization,
        storage: any PluginStorage = UserDefaultsPluginStorage(pluginID: "image-batch")
    ) {
        self.localization = localization
        self.session = ImageBatchSession(storage: storage)
        self.session.onChange = { [weak self] in
            self?.onStateChange?()
        }
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "image-batch",
            title: localization.string("metadata.title", defaultValue: "图片处理"),
            iconName: "photo.stack",
            iconTint: Color(nsColor: .systemBlue),
            order: 65,
            defaultDescription: localization.string(
                "metadata.description",
                defaultValue: "批量压缩、转换格式、调整尺寸、添加水印、圆角、补边留白、裁剪、旋转、翻转与合并导出"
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
                        defaultValue: "批量处理图片，压缩、格式转换、改尺寸与合并"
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

        let suffix = session.filenameSuffix
        let example = suffix.isEmpty
            ? nil
            : "导出示例  照片.jpg → 照片\(ImageBatchEngine.effectiveFilenameSuffix(suffix)).jpg"
        let outputSection = PluginSettingsSection(
            id: "output-settings",
            title: "输出设置",
            systemImage: "folder.badge.gearshape",
            rows: [
                outputFolderRow,
                PluginSettingsRow(
                    id: ControlID.filenameSuffix,
                    title: "文件名后缀",
                    description: "添加在扩展名前，修改会自动保存。",
                    keywords: ["suffix", "filename", "后缀"],
                    help: example,
                    control: .textField(value: suffix, prompt: nil, isRequired: false)
                )
            ]
        )

        return .form(description: workspace.description, sections: sections + [outputSection])
    }

    private var outputFolderRow: PluginSettingsRow {
        let folder = session.customOutputFolderURL
        return PluginSettingsRow(
            id: ControlID.chooseOutputFolder,
            title: "输出位置",
            keywords: ["output", "folder", "保存位置", "恢复默认"],
            help: folder == nil ? "默认保存到原图所在文件夹内的「已处理」子文件夹。合并时以队列第一张图片为准。" : nil,
            error: session.outputFolderError,
            control: .folderLocation(PluginSettingsFolderLocation(
                folder: folder,
                defaultTitle: localization.string("settings.folder.default", defaultValue: "跟随原图"),
                chooseTitle: localization.string("settings.folder.choose", defaultValue: "选择文件夹…"),
                revealTitle: localization.string("settings.folder.reveal", defaultValue: "在访达中显示"),
                copyTitle: localization.string("settings.folder.copy", defaultValue: "复制路径"),
                resetTitle: localization.string("settings.folder.reset", defaultValue: "恢复默认"),
                revealActionID: ControlID.revealOutputFolder,
                resetActionID: ControlID.resetOutputFolder
            ))
        )
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case .invokeAction = action else { return }
        presentPluginWorkspaceWindow()
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        switch action {
        case .invoke(PluginWorkspaceWindowControl.openID):
            presentPluginWorkspaceWindow()
        case .invoke(ControlID.chooseOutputFolder):
            chooseOutputFolder()
        case .invoke(ControlID.revealOutputFolder):
            if let folder = session.customOutputFolderURL {
                NSWorkspace.shared.open(folder)
            }
        case .invoke(ControlID.resetOutputFolder):
            session.setCustomOutputFolder(nil)
        case let .setText(controlID, value, _):
            guard controlID == ControlID.filenameSuffix else { return }
            session.setFilenameSuffix(value)
        default:
            break
        }
    }

    private func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = session.customOutputFolderURL
        panel.prompt = "选择输出文件夹"

        let selectFolder: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.session.setCustomOutputFolder(url)
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            panel.beginSheetModal(for: window, completionHandler: selectFolder)
        } else {
            panel.begin(completionHandler: selectFolder)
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
        session.close(clearQueue: reason.requiresStateCleanup)
    }

    func refreshLocalization() {
        onStateChange?()
    }

    private func ensurePresenter() -> PluginWorkspaceWindowPresenter {
        if let workspacePresenter { return workspacePresenter }
        let presenter = PluginWorkspaceWindowPresenter(
            title: metadata.title,
            contentSize: NSSize(width: 1060, height: 700),
            minimumSize: NSSize(width: 780, height: 500),
            onClose: { [weak self] in
                self?.session.close()
            },
            content: { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(ImageBatchWorkspaceView(session: self.session, openSettings: { [weak self] in
                    self?.requestSettingsPresentation?()
                }))
            }
        )
        workspacePresenter = presenter
        return presenter
    }
}
