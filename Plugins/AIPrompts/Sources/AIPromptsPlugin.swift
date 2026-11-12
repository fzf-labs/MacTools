import AppKit
import ApplicationServices
import MacToolsPluginKit
import SwiftUI

public final class AIPromptsPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        AIPromptsPluginProvider(context: context)
    }
}

@MainActor
private struct AIPromptsPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [AIPromptsPlugin(context: context)]
    }
}

@MainActor
final class AIPromptsPlugin: ObservableObject, MacToolsPlugin, PluginWorkspaceWindowPresenting,
    AccessibilityPermissionRefreshing {
    private enum ID {
        static let openShortcut = "open-library"
        static let rowAction = "execute"
        static let accessibility = "accessibility"
    }

    struct Fill {
        let prompt: SavedPrompt
        let template: PromptTemplate
        var values: [String: String] = [:]
        var attempted = false
        var copyOnly: Bool

        var missing: [String] {
            template.fields.filter { (values[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }

    enum Notice {
        case copied
        case clipboardChanged
        case copyFailed
        case saveFailed
        case copiedUsageNotSaved
    }

    let localization: PluginLocalization
    private let library: PromptLibrary
    private let paste = PromptPaste(access: SystemPromptPasteAccess())
    private var target: PromptPaste<SystemPromptPasteAccess>.Target?
    private var originPID: pid_t?
    private var handoffPID: pid_t?
    private var presentationID: UUID?
    private var activationObserver: NSObjectProtocol?

    @Published private(set) var prompts: [SavedPrompt] = []
    @Published private(set) var isLoaded = false
    @Published private(set) var loadFailed = false
    @Published private(set) var busy = false
    @Published private(set) var canPaste = false
    @Published private(set) var focusRequest: UInt = 0
    @Published var query = ""
    @Published var selection: UUID?
    @Published var editor: SavedPrompt?
    @Published var fill: Fill?
    @Published var notice: Notice?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    init(context: PluginRuntimeContext) {
        localization = PluginLocalization(bundle: context.resourceBundle)
        library = PromptLibrary(directory: context.supportDirectory)
    }

    private lazy var presenter = PluginWorkspaceWindowPresenter(
        title: metadata.title,
        contentSize: NSSize(width: 670, height: 420),
        minimumSize: NSSize(width: 520, height: 340),
        onClose: { [weak self] in self?.endPresentation() },
        content: { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(AIPromptsView(plugin: self))
        }
    )

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "ai-prompts",
            title: text("metadata.title", "提示词"),
            iconName: "text.bubble",
            iconTint: Color(nsColor: .systemIndigo),
            order: 90,
            defaultDescription: text("metadata.description", "保存、查找并复用常用 AI 提示词")
        )
    }

    var panelItems: [PluginPanelItem] {
        [.row(
            id: "library",
            initialPlacement: .featurePanel,
            descriptor: PluginPanelRowDescriptor(
                controlStyle: .button,
                menuActionBehavior: .dismissBeforeHandling,
                buttonTitleProvider: { [localization] in
                    localization.string("action.open", defaultValue: "打开")
                }
            ),
            state: PluginPanelRowState(
                subtitle: metadata.defaultDescription, isOn: false, isEnabled: true,
                isAvailable: true, detail: nil, errorMessage: nil
            ),
            action: { [weak self] action in
                guard case .invokeAction(controlID: ID.rowAction) = action else { return }
                self?.presentPluginWorkspaceWindow()
            }
        )]
    }

    var settingsPage: PluginSettingsPage? {
        PluginWorkspaceWindowControl.settingsPage(localization: localization, description: metadata.defaultDescription)
    }

    var shortcutDefinitions: [PluginShortcutDefinition] {
        [PluginShortcutDefinition(
            id: ID.openShortcut, title: text("shortcut.title", "打开提示词"),
            description: metadata.defaultDescription, actionID: PluginWorkspaceWindowControl.openID,
            scope: .global, defaultBinding: nil, isRequired: false
        )]
    }

    var permissionRequirements: [PluginPermissionRequirement] {
        [PluginPermissionRequirement(
            id: ID.accessibility, kind: .accessibility,
            title: text("permission.title", "辅助功能"),
            description: text("permission.description", "用于将提示词粘贴到原输入框。")
        )]
    }

    func permissionState(for permissionID: String) -> PluginPermissionState {
        let granted = permissionID != ID.accessibility || paste.access.isTrusted
        return PluginPermissionState(isGranted: granted, footnote: granted ? nil : text(
            "permission.footnote", "搜索、编辑和复制无需授权。"
        ))
    }

    func handlePermissionAction(id: String) {
        guard id == ID.accessibility else { return }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshAccessibilityPermission()
    }

    func refreshAccessibilityPermission() {
        canPaste = target != nil && paste.access.isTrusted
        onStateChange?()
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
        guard handoffPID == nil else { return }
        if presentationID == nil {
            presentationID = UUID()
            beginObservingActivation()
        }
        if let pid = paste.access.frontmostPID, pid != paste.access.hostPID {
            originPID = pid
            target = paste.captureTarget()
            canPaste = target != nil
        }
        presenter.present()
        requestSearchFocus()
        if !isLoaded && !loadFailed { Task { await load() } }
    }

    func closePluginWorkspaceWindow() {
        presenter.close()
    }

    func cancelPresentation() {
        let origin = originPID
        presenter.close()
        if let origin, paste.access.frontmostPID == paste.access.hostPID {
            _ = paste.access.activate(origin)
        }
    }

    func deactivate(reason: PluginDeactivationReason) {
        closePluginWorkspaceWindow()
    }

    private func beginObservingActivation() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid, pid != self.paste.access.hostPID, pid != self.handoffPID,
                      self.paste.access.frontmostPID == pid else { return }
                self.target = nil
                self.originPID = nil
                self.canPaste = false
            }
        }
    }

    private func endPresentation() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
        presentationID = nil
        target = nil
        originPID = nil
        handoffPID = nil
        canPaste = false
        query = ""
        selection = nil
        editor = nil
        fill = nil
        notice = nil
    }

    func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }

    var matches: [SavedPrompt] {
        SavedPrompt.search(prompts, query: query, locale: PluginRuntimeLocalization.locale)
    }

    func load() async {
        guard !isLoaded, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            prompts = try await library.load(examples: examples)
            isLoaded = true
            loadFailed = false
            reconcileSelection()
        } catch {
            loadFailed = true
        }
    }

    func reconcileSelection() {
        if !matches.contains(where: { $0.id == selection }) { selection = matches.first?.id }
    }

    func requestSearchFocus() {
        focusRequest &+= 1
    }

    func moveSelection(by offset: Int) {
        let results = matches
        guard !results.isEmpty else { return }
        let index = results.firstIndex(where: { $0.id == selection })
        selection = results[index.map { min(max($0 + offset, 0), results.count - 1) } ?? 0].id
    }

    func beginEditing(_ prompt: SavedPrompt? = nil) {
        guard isLoaded, !busy else { return }
        notice = nil
        editor = prompt ?? SavedPrompt(title: "", body: "")
    }

    func saveEditor(_ draft: SavedPrompt) async -> Bool {
        var prompt = draft
        prompt.title = prompt.title.trimmingCharacters(in: .whitespacesAndNewlines)
        prompt.editedAt = .now
        var updated = prompts
        if let index = updated.firstIndex(where: { $0.id == prompt.id }) {
            updated[index] = prompt
        } else {
            updated.append(prompt)
        }
        guard await persist(updated) else { return false }
        if !matches.contains(where: { $0.id == prompt.id }) { query = "" }
        selection = prompt.id
        return true
    }

    func toggleFavorite(_ prompt: SavedPrompt) async {
        guard let index = prompts.firstIndex(where: { $0.id == prompt.id }) else { return }
        var updated = prompts
        updated[index].isFavorite.toggle()
        notice = await persist(updated) ? nil : .saveFailed
    }

    func delete(_ prompt: SavedPrompt) async {
        guard await persist(prompts.filter { $0.id != prompt.id }) else {
            notice = .saveFailed
            return
        }
        notice = nil
        reconcileSelection()
    }

    func useSelection(copyOnly: Bool) {
        guard !busy, let presentationID, let prompt = matches.first(where: { $0.id == selection }) else { return }
        notice = nil
        let template = PromptTemplate(prompt.body)
        if template.fields.isEmpty {
            Task { await output(prompt.body, prompt: prompt, copyOnly: copyOnly, presentationID: presentationID) }
        } else {
            fill = Fill(prompt: prompt, template: template, copyOnly: copyOnly)
        }
    }

    func submitFill(copyOnly: Bool) {
        guard !busy, let fill, let presentationID else { return }
        guard fill.missing.isEmpty else {
            self.fill?.attempted = true
            return
        }
        Task {
            await output(
                fill.template.render(fill.values), prompt: fill.prompt,
                copyOnly: copyOnly || fill.copyOnly, presentationID: presentationID
            )
        }
    }

    func cancelFill() {
        fill = nil
        notice = nil
        requestSearchFocus()
    }

    private func output(_ content: String, prompt: SavedPrompt, copyOnly: Bool, presentationID: UUID) async {
        guard !busy, self.presentationID == presentationID else { return }
        busy = true
        let pasteTarget = copyOnly || !canPaste ? nil : target
        handoffPID = pasteTarget?.pid
        let outcome = await paste.output(
            content, target: pasteTarget,
            isCurrent: { [weak self] in self?.presentationID == presentationID },
            isTargetCurrent: { [weak self] in self?.target != nil }
        )
        handoffPID = nil
        busy = false
        guard self.presentationID == presentationID else { return }
        switch outcome {
        case .pasted, .copied:
            if outcome == .pasted {
                presenter.close()
            } else {
                if pasteTarget != nil {
                    target = nil
                    canPaste = false
                }
                cancelFill()
                notice = .copied
            }
            var updated = prompts
            if let index = updated.firstIndex(where: { $0.id == prompt.id }) {
                updated[index].usedAt = .now
                if !(await persist(updated)), self.presentationID == presentationID {
                    notice = .copiedUsageNotSaved
                }
            }
        case .clipboardChanged:
            notice = .clipboardChanged
        case .writeFailed:
            notice = .copyFailed
        case .cancelled:
            break
        }
    }

    private func persist(_ updated: [SavedPrompt]) async -> Bool {
        guard isLoaded, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await library.save(updated)
            prompts = updated
            return true
        } catch {
            return false
        }
    }

    private var examples: [SavedPrompt] {
        [
            SavedPrompt(
                title: text("example.polish.title", "润色文字"),
                body: text("example.polish.body", "请润色下面的文字，让它清楚、自然，保留原意。\n\n{{原文}}")
            ),
            SavedPrompt(
                title: text("example.actions.title", "提取行动项"),
                body: text("example.actions.body", "请从下面的内容提取最多三条行动项。若提及负责人或截止时间，请一并列出。\n\n{{原文}}")
            ),
            SavedPrompt(
                title: text("example.compare.title", "比较两个方案"),
                body: text("example.compare.body", "请比较以下两个方案的优缺点和适用场景。\n\n方案一：{{方案一}}\n\n方案二：{{方案二}}")
            ),
        ]
    }
}
