import AppKit
import Accessibility
import MacToolsPluginKit
import SwiftUI
import UniformTypeIdentifiers

struct AIPromptsView: View {
    @ObservedObject var plugin: AIPromptsPlugin
    @State private var pendingDeletion: SavedPrompt?
    @State private var confirmReset = false

    var body: some View {
        libraryPage
            .padding(12)
        .onChange(of: plugin.query) {
            plugin.notice = nil
            plugin.reconcileSelection()
        }
        .onChange(of: noticeMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        .onChange(of: plugin.pasteReadiness) { _, _ in
            guard plugin.notice == nil, let message = pasteStatusMessage else { return }
            AccessibilityNotification.Announcement(message).post()
        }
        .alert(plugin.text("reset.title", "新建空白库？"), isPresented: $confirmReset) {
            Button(plugin.text("action.resetLibrary", "新建空白库"), role: .destructive) {
                Task { await plugin.startEmptyLibrary() }
            }
            Button(plugin.text("action.cancel", "取消"), role: .cancel) {}
        } message: {
            Text(plugin.text("reset.message", "损坏的文件会保留在同目录下。"))
        }
        .sheet(item: $plugin.editor, onDismiss: plugin.requestSearchFocus) { draft in
            PromptEditorView(plugin: plugin, original: draft)
                .environment(\.locale, PluginRuntimeLocalization.locale)
                .environment(\.layoutDirection, PluginRuntimeLocalization.locale.language.characterDirection
                    == .rightToLeft ? .rightToLeft : .leftToRight)
        }
        .alert(plugin.text("delete.title", "删除提示词？"), isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { prompt in
            Button(plugin.text("action.delete", "删除"), role: .destructive) {
                Task { await plugin.delete(prompt) }
            }
            Button(plugin.text("action.cancel", "取消"), role: .cancel) {}
        } message: { prompt in
            Text(verbatim: prompt.title)
        }
    }

    private var libraryPage: some View {
        let search = plugin.text("search.placeholder", "搜索提示词")
        let matches = plugin.matches
        let selected = matches.first(where: { $0.id == plugin.selection })
        return VStack(spacing: 10) {
            PluginPaletteSearchToolbar(
                text: $plugin.query,
                placeholder: search,
                accessibilityLabel: search,
                accessibilityIdentifier: "mactools.ai-prompts.search",
                clearAccessibilityLabel: plugin.text("search.clear", "清除搜索"),
                focusRequestID: plugin.focusRequest,
                alternateSubmitModifier: .command,
                onCommand: searchCommand
            ) {
                Button {
                    plugin.beginEditing()
                } label: {
                    Label(plugin.text("action.new", "新建"), systemImage: "plus")
                        .modifier(PromptToolbarLabel())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!plugin.isLoaded || plugin.busy)

                Button {
                    plugin.useSelection(copyOnly: true)
                } label: {
                    Text(plugin.text("action.copy", "复制"))
                        .modifier(PromptToolbarLabel())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(plugin.canPaste || plugin.pasteReadiness == .checking
                    ? KeyboardShortcut(.return, modifiers: .command) : .defaultAction)
                .disabled(selected == nil || plugin.busy)

                managementMenu(selected)
            }

            if plugin.loadFailed {
                VStack(spacing: 8) {
                    Text(loadFailureMessage)
                        .multilineTextAlignment(.center)
                    if plugin.canRecoverLibrary {
                        Button(plugin.text("action.resetLibrary", "新建空白库")) { confirmReset = true }
                        Button(plugin.text("action.import", "导入…"), action: importLibrary)
                    }
                    Button(plugin.text("action.retry", "重试")) {
                        Task { await plugin.load() }
                    }
                    if let message = noticeMessage {
                        Text(message)
                            .font(PluginTypography.detail.font)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(plugin.busy)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !plugin.isLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if matches.isEmpty {
                Text(plugin.prompts.isEmpty
                    ? plugin.text("library.empty", "还没有提示词")
                    : plugin.text("search.empty", "没有匹配的提示词"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 10) {
                    results(matches).frame(minWidth: 165, idealWidth: 218, maxWidth: 245)
                    Divider()
                    if let selected { preview(selected) }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .onExitCommand(perform: plugin.cancelPresentation)
    }

    private func results(_ matches: [SavedPrompt]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches) { prompt in
                        Button {
                            guard !plugin.busy else { return }
                            plugin.selection = prompt.id
                            plugin.notice = nil
                            plugin.useSelection(copyOnly: false)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    if prompt.isFavorite {
                                        Image(systemName: "star.fill").accessibilityHidden(true)
                                    }
                                    Text(verbatim: prompt.title)
                                        .font(PluginTypography.sectionTitle.font)
                                        .lineLimit(1)
                                }
                                Text(verbatim: prompt.summary).font(PluginTypography.detail.font)
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .pluginPaletteSelectableRow(isSelected: plugin.selection == prompt.id)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(plugin.selection == prompt.id ? .isSelected : [])
                        .accessibilityValue(rowValue(prompt))
                        .contextMenu { managementActions(prompt) }
                        .id(prompt.id)
                    }
                }
                .padding(2)
            }
            .onChange(of: plugin.selection, initial: true) { _, selection in
                if let selection { proxy.scrollTo(selection) }
            }
        }
    }

    private func preview(_ prompt: SavedPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: prompt.title)
                .font(PluginTypography.sectionTitle.font)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                Text(verbatim: prompt.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            .pluginSettingsCardBackground(.recessed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func managementMenu(_ prompt: SavedPrompt?) -> some View {
        let title = plugin.text("action.more", "更多操作")
        return Menu {
            Button(plugin.text("action.export", "导出…"), action: exportLibrary)
            Button(plugin.text("action.import", "导入…"), action: importLibrary)
            if let prompt {
                Divider()
                managementActions(prompt)
            }
        } label: {
            Label(title, systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .fixedSize()
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .modifier(PromptToolbarLabel(horizontalPadding: 0))
        .disabled(!plugin.isLoaded || plugin.busy)
    }

    @ViewBuilder
    private func managementActions(_ prompt: SavedPrompt) -> some View {
        Button(plugin.text("action.edit", "编辑")) { plugin.beginEditing(prompt) }
            .disabled(plugin.busy)
        Button(plugin.text("action.duplicate", "制作副本")) {
            Task { await plugin.duplicate(prompt) }
        }
        .disabled(plugin.busy)
        Button(prompt.isFavorite ? plugin.text("action.unfavorite", "取消收藏") : plugin.text("action.favorite", "收藏")) {
            Task { await plugin.toggleFavorite(prompt) }
        }
        .disabled(plugin.busy)
        Button(plugin.text("action.delete", "删除"), role: .destructive) {
            pendingDeletion = prompt
        }
        .disabled(plugin.busy)
    }

    private var noticeMessage: String? {
        switch plugin.notice {
        case .copied: plugin.text("notice.copied", "已复制")
        case .clipboardChanged: plugin.text("notice.clipboardChanged", "剪贴板已变化，请重试。")
        case .copyFailed: plugin.text("notice.copyFailed", "复制失败，请重试。")
        case .saveFailed: plugin.text("notice.saveFailed", "保存失败，请重试。")
        case .copiedUsageNotSaved: plugin.text("notice.usageNotSaved", "已复制。最近使用记录未保存。")
        case .exported: plugin.text("notice.exported", "已导出")
        case .exportFailed: plugin.text("notice.exportFailed", "导出失败，请重试。")
        case .imported(let count):
            plugin.localization.format("notice.imported", defaultValue: "已导入 %d 条提示词。", count)
        case .importUnchanged: plugin.text("notice.importUnchanged", "没有新的提示词。")
        case .importFailed: plugin.text("notice.importFailed", "无法导入这个文件。")
        case nil: nil
        }
    }

    private var pasteStatusMessage: String? {
        switch plugin.pasteReadiness {
        case .checking: plugin.text("paste.checking", "正在确认输入框…")
        case .ready: plugin.text("paste.ready", "将插入到原光标处")
        case .needsPermission: plugin.text("paste.needsPermission", "需要辅助功能才能粘贴，回车会复制。")
        case .noField: plugin.text("paste.noField", "未定位到可粘贴的输入框，回车会复制。")
        }
    }

    private var loadFailureMessage: String {
        switch plugin.loadFailure {
        case .invalid: plugin.text("load.invalid", "提示词文件已损坏。")
        case .directoryUnavailable: plugin.text("load.unavailable", "无法保存提示词。")
        case .unreadable, nil: plugin.text("load.failed", "无法读取提示词。")
        }
    }

    private func rowValue(_ prompt: SavedPrompt) -> String {
        prompt.isFavorite ? plugin.text("library.favorite", "已收藏") : ""
    }

    private func exportLibrary() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = plugin.text("export.filename", "提示词.json")
        present(panel) { url in Task { await plugin.exportLibrary(to: url) } }
    }

    private func importLibrary() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        present(panel) { url in Task { await plugin.importLibrary(from: url) } }
    }

    private func present(_ panel: NSSavePanel, onSelection: @escaping (URL) -> Void) {
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { onSelection(url) }
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func searchCommand(_ command: PluginPaletteSearchCommand) {
        switch command {
        case .moveSelection(let offset): plugin.moveSelection(by: offset)
        case .submit: plugin.useSelection(copyOnly: false)
        case .alternateSubmit: plugin.useSelection(copyOnly: true)
        case .cancel: plugin.cancelPresentation()
        }
    }
}

private struct PromptToolbarLabel: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    var horizontalPadding: CGFloat = PluginPaletteMetrics.searchHorizontalPadding

    func body(content: Content) -> some View {
        let size = PluginPaletteMetrics.toolbarControlSize
        let shape = RoundedRectangle(cornerRadius: PluginPaletteMetrics.searchCornerRadius, style: .continuous)
        content
            .font(PluginTypography.control.font)
            .opacity(isEnabled ? 1 : 0.5)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: size.width)
            .frame(height: size.height)
            .background(Color(nsColor: PluginPaletteChrome.searchBackground(isFocused: false)), in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.primary.opacity(isEnabled ? 0.7 : 0.3), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
    }
}

private struct PromptEditorView: View {
    @ObservedObject var plugin: AIPromptsPlugin
    let original: SavedPrompt
    @State private var draft: SavedPrompt
    @State private var confirmDiscard = false
    @State private var saveFailed = false
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(plugin: AIPromptsPlugin, original: SavedPrompt) {
        self.plugin = plugin
        self.original = original
        _draft = State(initialValue: original)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(original.title.isEmpty ? plugin.text("editor.new", "新建提示词") : plugin.text("editor.edit", "编辑提示词"))
                .font(PluginTypography.sectionTitle.font)
                .accessibilityAddTraits(.isHeader)
            TextField(plugin.text("editor.title", "标题"), text: $draft.title)
                .focused($titleFocused)
            Text(plugin.text("editor.body", "正文"))
                .font(PluginTypography.sectionTitle.font)
            TextEditor(text: $draft.body)
                .font(PluginTypography.body.font)
                .scrollContentBackground(.hidden)
                .modifier(PluginWorkspaceEditorSurface())
                .accessibilityLabel(plugin.text("editor.body", "正文"))
            Text(plugin.text("editor.variables", "用 {{名称}} 做标记。粘贴时会原样保留，之后再改。"))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if saveFailed {
                    Text(plugin.text("notice.saveFailed", "保存失败，请重试。"))
                        .foregroundStyle(Color(nsColor: .systemRed))
                }
                Spacer()
                Button(plugin.text("action.cancel", "取消"), action: requestDismiss)
                    .keyboardShortcut(.cancelAction)
                    .disabled(plugin.busy)
                Button(plugin.text("action.save", "保存"), action: save)
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .padding()
        .frame(width: 460, height: 370)
        .interactiveDismissDisabled()
        .onAppear { titleFocused = true }
        .onExitCommand(perform: requestDismiss)
        .alert(plugin.text("editor.unsaved", "保存更改？"), isPresented: $confirmDiscard) {
            Button(plugin.text("action.save", "保存"), action: save).disabled(!canSave)
            Button(plugin.text("editor.discard", "丢弃更改"), role: .destructive) { dismiss() }
            Button(plugin.text("action.cancel", "取消"), role: .cancel) {}
        }
    }

    private var canSave: Bool {
        !plugin.busy && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func requestDismiss() {
        guard !plugin.busy else { return }
        if draft == original { dismiss() } else { confirmDiscard = true }
    }

    private func save() {
        Task {
            if await plugin.saveEditor(draft) {
                dismiss()
            } else {
                saveFailed = true
            }
        }
    }
}
