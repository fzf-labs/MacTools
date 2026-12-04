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
    AccessibilityPermissionRefreshing, PluginFocusedWindowTargetConsuming {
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
    private var saveTask: Task<Bool, Never>?
    private var presentationUsageScores: [UUID: Double] = [:]
    private let paste = PromptPaste(access: SystemPromptPasteAccess())
    private var target: PromptPaste<SystemPromptPasteAccess>.Target?
    private var originPID: pid_t?
    private var handoffPID: pid_t?
    private var presentationID: UUID?
    private var captureToken = UUID()
    private var pasteResolution: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private var panel: AIPromptsPanel?
    private var nativeOriginPID: pid_t?
    private var outsideInputMonitor: Any?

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
    var focusedWindowTargetProvider: (() -> PluginFocusedWindowTarget?)?

    init(context: PluginRuntimeContext) {
        localization = PluginLocalization(bundle: context.resourceBundle)
        library = PromptLibrary(directory: context.supportDirectory)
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
            if target != nil || nativeOriginPID != nil { pasteReadiness = .ready }
        } else {
            discardNativeOrigin()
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
        if panel?.isKeyWindow == true {
            requestSearchFocus()
            return
        }
        let startsPresentation = presentationID == nil
        if startsPresentation {
            presentationID = UUID()
            beginObservingActivation()
        }
        captureToken = UUID()
        let token = captureToken
        let frontPID = paste.access.frontmostPID
        let sourcePID = startsPresentation && frontPID == paste.access.hostPID
            ? focusedWindowTargetProvider?()?.application.processIdentifier : frontPID
        let trusted = paste.access.isTrusted
        discardNativeOrigin()
        if let frontPID, frontPID != paste.access.hostPID, trusted, !paste.access.secureInputEnabled {
            trackNativeOrigin(frontPID)
        }
        pasteReadiness = .checking
        pasteResolution?.cancel()
        // Read the caret before the picker becomes the key window.
        pasteResolution = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.resolvePasteTarget(token, sourcePID: sourcePID, trusted: trusted)
            // Include a usage save still finishing from the previous window.
            if self.panel == nil { _ = await self.saveTask?.value }
            guard !Task.isCancelled, self.presentationID != nil else { return }
            self.presentPanel()
            if !self.isLoaded && !self.loadFailed { Task { await self.load() } }
        }
    }

    func closePluginWorkspaceWindow() {
        if let panel { panel.close() } else { endPresentation() }
    }

    func cancelPresentation() {
        let origin = originPID
        closePluginWorkspaceWindow()
        if let origin, paste.access.frontmostPID == paste.access.hostPID {
            _ = paste.access.activate(origin)
        }
    }

    func deactivate(reason: PluginDeactivationReason) {
        closePluginWorkspaceWindow()
    }

    func activateForManagement() {
        discardNativeOrigin()
        if paste.access.frontmostPID != paste.access.hostPID {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func presentPanel() {
        let isNew = panel == nil
        let window = panel ?? AIPromptsPanel(plugin: self)
        if isNew {
            updatePresentationUsageScores()
            reconcileSelection()
            window.onClose = { [weak self] in self?.endPresentation() }
            window.onResignKey = { [weak self] in
                guard let self, handoffPID == nil else { return }
                discardNativeOrigin()
            }
            window.onSubmit = { [weak self] copyOnly in
                self?.useSelection(copyOnly: copyOnly)
            }
            panel = window
        }
        window.present(centering: isNew)
        requestSearchFocus()
    }

    private func trackNativeOrigin(_ pid: pid_t) {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        guard let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleOutsideInput(event) }
        }) else { return }
        outsideInputMonitor = monitor
        nativeOriginPID = pid
    }

    private func handleOutsideInput(_ event: NSEvent) {
        // Clicking in the external IME candidate bar completes composition in the search field.
        if event.type != .keyDown,
           panel?.isKeyWindow == true,
           (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true {
            return
        }
        discardNativeOrigin()
    }

    private func discardNativeOrigin() {
        if let outsideInputMonitor { NSEvent.removeMonitor(outsideInputMonitor) }
        outsideInputMonitor = nil
        nativeOriginPID = nil
        if pasteReadiness == .ready, target == nil { pasteReadiness = .noField }
    }

    private func beginObservingActivation() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid,
                      self.paste.access.frontmostPID == pid else { return }
                guard pid != self.nativeOriginPID else { return }
                self.discardNativeOrigin()
                guard pid != self.paste.access.hostPID, pid != self.handoffPID else { return }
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
        panel = nil
        discardNativeOrigin()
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

    private func resolvePasteTarget(_ token: UUID, sourcePID: pid_t?, trusted: Bool) async {
        guard captureToken == token, presentationID != nil else { return }
        guard let pid = sourcePID, pid != paste.access.hostPID else {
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
        let captured = await paste.captureTarget(in: pid) {
            captureToken == token && presentationID != nil
        }
        guard captureToken == token, presentationID != nil, !Task.isCancelled else {
            if let captured { paste.access.discard(captured.focus) }
            return
        }
        replaceTarget(captured)
    }

    private func replaceTarget(_ captured: PromptPaste<SystemPromptPasteAccess>.Target?) {
        if let target { paste.access.discard(target.focus) }
        target = captured
        pasteReadiness = captured != nil || nativeOriginPID != nil ? .ready : .noField
    }

    private func discardTarget() {
        if let target { paste.access.discard(target.focus) }
        target = nil
    }

    func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }

    var matches: [SavedPrompt] {
        SavedPrompt.search(
            prompts, query: query, locale: PluginRuntimeLocalization.locale,
            usageScores: presentationUsageScores
        )
    }

    private func updatePresentationUsageScores() {
        let now = Date.now
        presentationUsageScores = Dictionary(uniqueKeysWithValues: prompts.map {
            ($0.id, $0.decayedUsageScore(at: now))
        })
    }

    func load() async {
        guard !isLoaded, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            prompts = try await library.load(examples: examples)
            updatePresentationUsageScores()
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
        copy.usageScore = nil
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
        activateForManagement()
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
        let nativePID = copyOnly || panel?.isKeyWindow != true ? nil : nativeOriginPID
        let destinationPID = nativePID ?? pasteTarget?.pid
        handoffPID = destinationPID
        let outcome = await paste.output(
            content, target: pasteTarget,
            nativeOrigin: nativePID,
            isNativeOriginCurrent: { [weak self] in self?.nativeOriginPID == nativePID && nativePID != nil },
            releaseKeyboardFocus: { [weak self] in self?.panel?.orderOut(nil) },
            isCurrent: { [weak self] in self?.presentationID == presentationID },
            isTargetCurrent: { [weak self] in self?.target != nil }
        )
        handoffPID = nil
        busy = false
        guard self.presentationID == presentationID else { return }
        if outcome != .pasted, outcome != .pasteDispatched, panel?.isVisible == false {
            let frontPID = paste.access.frontmostPID
            if frontPID == destinationPID || frontPID == paste.access.hostPID {
                presentPanel()
            } else {
                closePluginWorkspaceWindow()
                return
            }
        }
        switch outcome {
        case .pasted, .pasteDispatched, .copied:
            if outcome != .copied {
                closePluginWorkspaceWindow()
            } else {
                if destinationPID != nil {
                    discardNativeOrigin()
                    discardTarget()
                    pasteReadiness = .noField
                }
                notice = .copied
            }
            var updated = prompts
            if let index = updated.firstIndex(where: { $0.id == prompt.id }) {
                updated[index].recordUse(at: .now)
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
            updatePresentationUsageScores()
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
        let save = Task {
            defer {
                saveTask = nil
                busy = false
            }
            do {
                try await library.save(updated)
                prompts = updated
                return true
            } catch {
                return false
            }
        }
        saveTask = save
        return await save.value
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
