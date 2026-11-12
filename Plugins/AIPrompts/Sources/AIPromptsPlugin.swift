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

    enum PasteReadiness: Equatable {
        case checking
        case ready
        case needsPermission
        case noField
    }

    enum Notice: Equatable {
        case copied
        case clipboardChanged
        case copyFailed
        case saveFailed
        case copiedUsageNotSaved
        case exported
        case exportFailed
        case imported(Int)
        case importUnchanged
        case importFailed
    }

    let localization: PluginLocalization
    private let library: PromptLibrary
    private let paste = PromptPaste(access: SystemPromptPasteAccess())
    private var target: PromptPaste<SystemPromptPasteAccess>.Target?
    private var originPID: pid_t?
    private var handoffPID: pid_t?
    private var presentationID: UUID?
    private var captureToken = UUID()
    private var pasteResolution: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?

    @Published private(set) var prompts: [SavedPrompt] = []
    @Published private(set) var isLoaded = false
    @Published private(set) var loadFailed = false
    @Published private(set) var loadFailure: PromptLibrary.StorageError?
    @Published private(set) var busy = false
    @Published private(set) var pasteReadiness: PasteReadiness = .noField

    var canPaste: Bool { pasteReadiness == .ready }
    var canRecoverLibrary: Bool { loadFailure == .invalid || loadFailure == .unreadable }
    @Published private(set) var focusRequest: UInt = 0
    @Published var query = ""
    @Published var selection: UUID?
    @Published var editor: SavedPrompt?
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
        contentSize: Self.launcherContentSize(),
        minimumSize: NSSize(width: 520, height: 340),
        onClose: { [weak self] in self?.endPresentation() },
        content: { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(AIPromptsView(plugin: self))
        }
    )

    /// Outer frame matches `LauncherWindowLayout`: 680×440.
    private static func launcherContentSize() -> NSSize {
        let frame = NSRect(x: 0, y: 0, width: 680, height: 440)
        return NSWindow.contentRect(
            forFrameRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        ).size
    }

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
        guard presentationID != nil else {
            onStateChange?()
            return
        }
        if paste.access.isTrusted {
            if target != nil { pasteReadiness = .ready }
        } else if target != nil || pasteReadiness == .ready {
            discardTarget()
            pasteReadiness = .needsPermission
        }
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
        captureToken = UUID()
        let token = captureToken
        let frontPID = paste.access.frontmostPID
        let trusted = paste.access.isTrusted
        pasteReadiness = .checking
        pasteResolution?.cancel()
        // Read the caret before the window activates MacTools and the other app hides it.
        pasteResolution = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.resolvePasteTarget(token, frontPID: frontPID, trusted: trusted)
            guard self.presentationID != nil else { return }
            self.presenter.present()
            self.requestSearchFocus()
            if !self.isLoaded && !self.loadFailed { Task { await self.load() } }
        }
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
                self.captureToken = UUID()
                self.discardTarget()
                self.originPID = nil
                self.pasteReadiness = .noField
            }
        }
    }

    private func endPresentation() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
        presentationID = nil
        captureToken = UUID()
        pasteResolution?.cancel()
        discardTarget()
        originPID = nil
        handoffPID = nil
        pasteReadiness = .noField
        query = ""
        selection = nil
        editor = nil
        notice = nil
    }

    private func resolvePasteTarget(_ token: UUID, frontPID: pid_t?, trusted: Bool) async {
        guard captureToken == token, presentationID != nil else { return }
        guard let pid = frontPID, pid != paste.access.hostPID else {
            if trusted, target != nil {
                pasteReadiness = .ready
            } else if !trusted {
                discardTarget()
                pasteReadiness = .needsPermission
            } else {
                pasteReadiness = .noField
            }
            return
        }
        guard trusted else {
            discardTarget()
            originPID = pid
            pasteReadiness = .needsPermission
            return
        }
        originPID = pid
        guard let focus = await paste.access.focusedInput(in: pid) else {
            guard captureToken == token, presentationID != nil else { return }
            replaceTarget(nil)
            return
        }
        guard captureToken == token, presentationID != nil, !Task.isCancelled else {
            paste.access.discard(focus)
            return
        }
        if let front = paste.access.frontmostPID, front != paste.access.hostPID, front != pid {
            paste.access.discard(focus)
            discardTarget()
            originPID = nil
            pasteReadiness = .noField
            return
        }
        guard await paste.access.elementStillFocused(focus, in: pid) else {
            paste.access.discard(focus)
            replaceTarget(nil)
            return
        }
        replaceTarget(.init(pid: pid, focus: focus))
    }

    private func replaceTarget(_ captured: PromptPaste<SystemPromptPasteAccess>.Target?) {
        if let target { paste.access.discard(target.focus) }
        target = captured
        pasteReadiness = captured == nil ? .noField : .ready
    }

    private func discardTarget() {
        if let target { paste.access.discard(target.focus) }
        target = nil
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
            loadFailure = nil
            reconcileSelection()
        } catch let error as PromptLibrary.StorageError {
            loadFailed = true
            loadFailure = error
        } catch {
            loadFailed = true
            loadFailure = .unreadable
        }
    }

    func startEmptyLibrary() async {
        guard canRecoverLibrary, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            prompts = try await library.quarantineAndStartEmpty()
            isLoaded = true
            loadFailed = false
            loadFailure = nil
            notice = nil
            reconcileSelection()
        } catch {
            notice = .saveFailed
        }
    }

    func exportLibrary(to url: URL) async {
        guard isLoaded, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try PromptLibrary.exportData(prompts).write(to: url, options: .atomic)
            notice = .exported
        } catch {
            notice = .exportFailed
        }
    }

    func importLibrary(from url: URL) async {
        guard !busy else { return }
        let imported: [SavedPrompt]
        do {
            imported = try await library.prompts(at: url)
        } catch {
            notice = .importFailed
            return
        }
        if !isLoaded {
            guard !imported.isEmpty else {
                notice = .importUnchanged
                return
            }
            await replaceUnreadableLibrary(with: imported)
            return
        }
        guard let merged = PromptLibrary.merging(existing: prompts, imported: imported) else {
            notice = .importFailed
            return
        }
        guard merged.changed > 0 else {
            notice = .importUnchanged
            return
        }
        guard await persist(merged.prompts) else {
            notice = .saveFailed
            return
        }
        notice = .imported(merged.changed)
        reconcileSelection()
    }

    func duplicate(_ prompt: SavedPrompt) async {
        guard isLoaded, !busy else { return }
        var copy = prompt
        copy.id = UUID()
        copy.title = PromptLibrary.copiedTitle(
            prompt.title,
            suffix: text("duplicate.suffix", "副本"),
            taken: Set(prompts.map(\.title))
        )
        copy.isFavorite = false
        copy.usedAt = nil
        copy.editedAt = .now
        var updated = prompts
        updated.append(copy)
        guard await persist(updated) else {
            notice = .saveFailed
            return
        }
        if !matches.contains(where: { $0.id == copy.id }) { query = "" }
        selection = copy.id
        notice = nil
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
        let token = captureToken
        Task {
            await pasteResolution?.value
            guard token == captureToken, !busy, let presentationID,
                  let prompt = matches.first(where: { $0.id == selection }) else { return }
            notice = nil
            await output(prompt.body, prompt: prompt, copyOnly: copyOnly, presentationID: presentationID)
        }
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
                    discardTarget()
                    pasteReadiness = .noField
                }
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

    private func replaceUnreadableLibrary(with imported: [SavedPrompt]) async {
        busy = true
        defer { busy = false }
        do {
            if loadFailed { try await library.quarantineIfPresent() }
            try await library.save(imported)
            prompts = imported
            isLoaded = true
            loadFailed = false
            loadFailure = nil
            notice = imported.isEmpty ? .importUnchanged : .imported(imported.count)
            reconcileSelection()
        } catch {
            notice = .importFailed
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
