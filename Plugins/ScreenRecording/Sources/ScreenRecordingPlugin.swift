import AppKit
import MacToolsPluginKit
import SwiftUI

public final class ScreenRecordingPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        ScreenRecordingPluginProvider(context: context)
    }
}

@MainActor
private struct ScreenRecordingPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [ScreenRecordingPlugin(context: context)]
    }
}

@MainActor
final class ScreenRecordingPlugin: MacToolsPlugin, PluginActionProviding, PluginLauncherActionProviding, PluginActionPermissionProviding, PluginActionShortcutSettingsProviding, PluginLegacyActionShortcutProviding, PluginSettingsPresenting, DisplayTopologyRefreshing {
    var panelItems: [PluginPanelItem] {
        [
            .row(id: "control", initialPlacement: .featurePanel,
                 descriptor: rowDescriptor, state: rowState,
                 action: { [weak self] in self?.handleAction($0) }),
        ]
    }

    private enum ID {
        static let plugin = "screen-recording"
        static let record = "record"
        static let shortcutPlacement = "shortcut-placement"
        static let execute = "execute"
        static let permission = "screen-recording"
        static let folder = "save-folder"
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: ID.plugin,
            title: session.string("overlay.mode.record", "录屏"),
            iconName: "record.circle",
            iconTint: Color(nsColor: .systemRed),
            order: 106,
            defaultDescription: session.string("metadata.recording.summary", "录制区域、显示器、窗口或应用")
        )
    }
    var requestSettingsPresentation: (() -> Void)?
    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    private let session: ScreenRecordingSession
    private let screenAccess: @MainActor () -> Bool
    private let requestScreenAccess: @MainActor () -> Void
    private let toggle: @MainActor () -> Void
    private let folderPicker: @MainActor (URL) -> URL?
    private let revealFolder: @MainActor (URL) throws -> Void
    private var isGranted: Bool
    private var isActive = true
    private var lastError: String?

    init(
        context: PluginRuntimeContext = PluginRuntimeContext(pluginID: "screen-recording"),
        defaults: UserDefaults = .standard,
        screenAccess: @escaping @MainActor () -> Bool = { CGPreflightScreenCaptureAccess() },
        requestScreenAccess: @escaping @MainActor () -> Void = ScreenRecordingPlugin.openScreenCaptureSettings,
        toggle: (@MainActor () -> Void)? = nil,
        folderPicker: (@MainActor (URL) -> URL?)? = nil,
        revealFolder: @escaping @MainActor (URL) throws -> Void = { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    ) {
        let session = ScreenRecordingSession(context: context, defaults: defaults)
        self.session = session
        self.screenAccess = screenAccess
        self.requestScreenAccess = requestScreenAccess
        self.toggle = toggle ?? { [weak session] in session?.toggle() }
        self.revealFolder = revealFolder
        self.folderPicker = folderPicker ?? { folder in
            Self.chooseFolder(folder)
        }
        self.isGranted = screenAccess()
        session.onStateChange = { [weak self] in self?.onStateChange?() }
        session.onError = { [weak self] message in
            self?.lastError = message
            self?.onStateChange?()
        }
        session.onOpenSettings = { [weak self] in self?.requestSettingsPresentation?() }
    }

    var rowDescriptor: PluginPanelRowDescriptor {
        PluginPanelRowDescriptor(
            controlStyle: .button,
            menuActionBehavior: .dismissBeforeHandling,
            buttonTitle: session.isRecording
                ? session.string("panel.stopRecording", "停止录屏")
                : session.string("overlay.mode.record", "录屏")
        )
    }

    var rowState: PluginPanelRowState {
        PluginPanelRowState(
            subtitle: panelSubtitle,
            isOn: session.isRecording,
            isEnabled: isActive && supportsRecording && (!session.isBusy || session.isRecording || session.isPreparingCapture),
            isAvailable: supportsRecording,
            detail: nil,
            errorMessage: lastError
        )
    }

    var permissionRequirements: [PluginPermissionRequirement] {
        [PluginPermissionRequirement(
            id: ID.permission,
            kind: .screenRecording,
            title: session.string("permission.screenRecording.title", "屏幕录制"),
            description: session.string("record.permission.purpose", "用于录制屏幕。录像只保存在本机。")
        )]
    }

    var actionDefinitions: [ActionDefinition] {
        [
            ActionDefinition(
                key: ActionKey(providerID: ID.plugin, actionID: ID.record),
                title: session.string("overlay.mode.record", "录屏"),
                description: session.string("action.record.description", "选择录制目标后开始；录制中再次按下停止。"),
                keywords: [metadata.title, "record", "video"],
                systemImage: "record.circle",
                externalInvocationPolicy: .unavailable,
                capabilities: [.foregroundInteractive]
            ),
        ]
    }

    func launcherRole(for reference: ActionReference) -> LauncherActionRole? {
        reference.key.providerID == ID.plugin && reference.key.actionID == ID.record ? .pluginFeature : nil
    }

    var shortcutDefinitions: [PluginShortcutDefinition] {
        actionDefinitions.map { definition in
            PluginShortcutDefinition(
                id: definition.key.actionID,
                title: definition.title,
                description: definition.description,
                actionID: definition.key.actionID,
                scope: .global,
                defaultBinding: nil,
                isRequired: false
            )
        }
    }

    var settingsPage: PluginSettingsPage? {
        .form(description: metadata.defaultDescription, sections: [
            PluginSettingsSection(id: ID.shortcutPlacement, rows: []),
            PluginSettingsSection(
                id: "output",
                title: session.string("settings.output.title", "保存"),
                systemImage: "folder",
                footer: session.string("record.settings.output", "录像自动保存为 MOV。")
            ) { [weak self, session] _ in
                ScreenRecordingSaveFolderView(
                    folder: session.saveFolder,
                    title: session.string("settings.folder.title", "保存位置"),
                    chooseTitle: session.string("settings.folder.choose", "选择文件夹…"),
                    revealTitle: session.string("settings.folder.reveal", "在访达中显示"),
                    copyTitle: session.string("settings.folder.copy", "复制路径"),
                    choose: { self?.handleSettingsAction(.invoke(controlID: ID.folder)) },
                    reveal: { self?.showSaveFolder() }
                )
            },
        ])
    }

    var actionShortcutSettingsConfiguration: PluginActionShortcutSettingsConfiguration {
        PluginActionShortcutSettingsConfiguration(
            title: session.string("settings.shortcuts.title", "快捷键"),
            description: session.string("settings.shortcuts.description", "设置常用功能的全局快捷键，默认不绑定。"),
            actionIDs: [ID.record],
            placementAfterSectionID: ID.shortcutPlacement
        )
    }

    var legacyActionShortcutAssignments: [LegacyActionShortcutAssignment] {
        shortcutDefinitions.compactMap { definition in
            guard let binding = shortcutBindingResolver?(definition.id) else { return nil }
            return LegacyActionShortcutAssignment(
                reference: ActionReference(key: ActionKey(providerID: ID.plugin, actionID: definition.actionID)),
                binding: binding,
                legacyShortcutDefinitionID: definition.id
            )
        }
    }

    func legacyActionShortcutsDidMigrate() {}

    func refresh() {
        let granted = screenAccess()
        guard granted != isGranted else { return }
        isGranted = granted
        if granted { lastError = nil } else { session.cancel() }
        onStateChange?()
    }

    func activate(context: PluginRuntimeContext) {
        isActive = true
        refresh()
        session.prepare()
        onStateChange?()
    }

    func refreshDisplayTopology() {
        guard isActive else { return }
        session.refreshDisplayTopology()
    }

    func deactivate(reason: PluginDeactivationReason) {
        isActive = false
        session.cancel()
        lastError = nil
        onStateChange?()
    }

    func permissionState(for permissionID: String) -> PluginPermissionState {
        PluginPermissionState(
            isGranted: permissionID != ID.permission || isGranted,
            footnote: permissionID == ID.permission && !isGranted ? permissionGuidance : nil
        )
    }

    func handlePermissionAction(id: String) {
        guard id == ID.permission else { return }
        requestScreenAccess()
        refresh()
    }

    func permissionRequirementIDs(for actionKey: ActionKey) -> [String] {
        isKnownAction(actionKey) ? [ID.permission] : []
    }

    func actionAvailability(for reference: ActionReference) -> ActionAvailability {
        guard isKnownAction(reference.key), reference.schemaVersion == 1, isActive else {
            return .unavailable(PluginKitLocalization.actionUnavailable)
        }
        guard supportsRecording else {
            return .unavailable(session.string("record.requiresNewerSystem", "录屏需要 macOS 15 或更高版本"))
        }
        if session.isRecording || session.isPreparingCapture { return .available }
        guard isGranted else { return .unavailable(permissionGuidance) }
        guard !session.isBusy else { return .unavailable(panelSubtitle) }
        return .available
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        ActionExecutionHandle { [weak self] in
            guard let self, !Task.isCancelled else { return .cancelled }
            guard invocation.mode == .foreground, invocation.source != .automaticRule else {
                return .failed(message: PluginKitLocalization.actionUnavailable)
            }
            let availability = actionAvailability(for: invocation.reference)
            guard availability.isAvailable else {
                return .failed(message: availability.reason ?? PluginKitLocalization.actionUnavailable)
            }
            return beginRecording() ? .succeeded() : .failed(message: lastError ?? PluginKitLocalization.actionUnavailable)
        }
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case .invokeAction(ID.execute) = action else { return }
        beginRecording()
    }

    func handleShortcutAction(id: String) {
        guard id == ID.record else { return }
        beginRecording()
    }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        guard isActive else { return }
        guard case .invoke(ID.folder) = action,
              let folder = folderPicker(session.saveFolder), isActive, folder.isFileURL else { return }
        session.saveFolder = folder
    }

    private func showSaveFolder() {
        guard isActive else { return }
        do { try revealFolder(session.saveFolder) }
        catch { lastError = error.localizedDescription; onStateChange?() }
    }

    private var supportsRecording: Bool { session.supportsRecording }

    @discardableResult
    private func beginRecording() -> Bool {
        guard isActive else { return false }
        guard supportsRecording else {
            lastError = session.string("record.requiresNewerSystem", "录屏需要 macOS 15 或更高版本")
            onStateChange?()
            return false
        }
        isGranted = screenAccess()
        guard isGranted || session.isRecording else {
            lastError = permissionGuidance
            onStateChange?()
            requestPermissionGuidance?(ID.permission)
            return false
        }
        guard !session.isBusy || session.isRecording || session.isPreparingCapture else { return false }
        lastError = nil
        toggle()
        onStateChange?()
        return true
    }

    private var permissionGuidance: String {
        session.string("permission.screenRecording.guidance", "请在系统设置 → 隐私与安全性 → 录屏与系统录音（或录屏）中授权 MacTools。")
    }

    private var panelSubtitle: String {
        if !supportsRecording {
            return session.string("record.requiresNewerSystem", "录屏需要 macOS 15 或更高版本")
        }
        if session.isRecording {
            return session.string("panel.recording", "正在录屏，再次点击或使用录屏快捷键停止")
        }
        if session.isPreparingCapture || session.isBusy {
            return session.string("panel.recording.preparing", "正在准备录屏…")
        }
        return isGranted ? metadata.defaultDescription : permissionGuidance
    }

    private func isKnownAction(_ key: ActionKey) -> Bool {
        key.providerID == ID.plugin && key.actionID == ID.record
    }

    private static func openScreenCaptureSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    private static func chooseFolder(_ current: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = current
        PluginPresentationSafety.prepareForWindowOrdering(panel)
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private struct ScreenRecordingSaveFolderView: View {
    let folder: URL
    let title: String
    let chooseTitle: String
    let revealTitle: String
    let copyTitle: String
    let choose: () -> Void
    let reveal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            ViewThatFits(in: .horizontal) {
                PluginSettingsItem(title: title, systemImage: "folder") { buttons }
                VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                    Label(title, systemImage: "folder")
                        .font(PluginSettingsTheme.Typography.rowTitle)
                    buttons
                }
            }
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Text(folder.path)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(folder.path)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(folder.path, forType: .string)
                } label: {
                    Label(copyTitle, systemImage: "doc.on.doc")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help(copyTitle)
                .accessibilityLabel(copyTitle)
                .accessibilityIdentifier("screen-recording.settings.copyFolder")
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Button(chooseTitle, action: choose)
                .accessibilityIdentifier("screen-recording.settings.chooseFolder")
            Button(revealTitle, action: reveal)
                .accessibilityIdentifier("screen-recording.settings.revealFolder")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
    }
}

extension ScreenRecordingPlugin: PluginPortablePreferencesProviding, PluginPortablePreferencesRestorationReporting,
    PluginPersistentPreferencesChangeSignaling {
    var onPersistentPreferencesChange: (() -> Void)? {
        get { session.onPersistentPreferencesChange }
        set { session.onPersistentPreferencesChange = newValue }
    }

    func makePortablePreferencesBackup() -> Data? { session.portableBackup() }
    func restorePortablePreferences(from data: Data) { _ = restorePortablePreferencesReportingResult(from: data) }
    func restorePortablePreferencesReportingResult(from data: Data) -> Bool {
        guard session.restorePortableBackup(data) else { return false }
        onStateChange?()
        return true
    }
}
