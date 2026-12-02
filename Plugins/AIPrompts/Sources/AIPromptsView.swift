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
        .onChange(of: plugin.query) {
            plugin.notice = nil
            plugin.reconcileSelection()
        }
        .onChange(of: noticeMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        .onChange(of: plugin.pasteReadiness) { _, _ in
            guard plugin.notice == nil, plugin.selection != nil else { return }
            AccessibilityNotification.Announcement(pasteStatusMessage).post()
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
        let matches = plugin.matches
        let selected = matches.first { $0.id == plugin.selection }
        return HSplitView {
            sidebar(matches)
                .frame(minWidth: 180, idealWidth: 222, maxWidth: 246)
            detail(selected)
                .frame(minWidth: 300, maxWidth: .infinity)
        }
        .onExitCommand(perform: plugin.cancelPresentation)
    }

    private func sidebar(_ matches: [SavedPrompt]) -> some View {
        let search = plugin.text("search.placeholder", "搜索提示词")
        return VStack(spacing: 0) {
            PluginPaletteSearchBar(
                text: $plugin.query,
                placeholder: search,
                accessibilityLabel: search,
                accessibilityIdentifier: "mactools.ai-prompts.search",
                clearAccessibilityLabel: plugin.text("search.clear", "清除搜索"),
                focusRequestID: plugin.focusRequest,
                alternateSubmitModifier: .command,
                onCommand: searchCommand
            )
            .padding(.horizontal, 12)
            .frame(height: 56)

            Divider()

            results(matches)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func results(_ matches: [SavedPrompt]) -> some View {
        ScrollViewReader { proxy in
            List(selection: $plugin.selection) {
                ForEach(matches) { prompt in
                    Button {
                        plugin.selection = prompt.id
                        plugin.notice = nil
                        plugin.useSelection(copyOnly: false)
                    } label: {
                        resultLabel(prompt)
                    }
                    .buttonStyle(.plain)
                    .disabled(plugin.busy)
                    .accessibilityValue(rowValue(prompt))
                    .contextMenu { managementActions(prompt) }
                    .listRowSeparator(.hidden)
                    .tag(prompt.id)
                    .id(prompt.id)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .onChange(of: plugin.selection, initial: true) { previous, selection in
                if previous != selection, plugin.notice == .copied { plugin.notice = nil }
                if let selection { proxy.scrollTo(selection) }
            }
        }
    }

    private func resultLabel(_ prompt: SavedPrompt) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: prompt.title)
                    .font(PluginTypography.sectionTitle.font)
                if prompt.isFavorite {
                    Spacer(minLength: 4)
                    Image(systemName: "star.fill")
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            Text(verbatim: prompt.summary)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private func detail(_ prompt: SavedPrompt?) -> some View {
        VStack(spacing: 0) {
            detailHeader(prompt)
            Divider()

            detailContent(prompt)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func detailHeader(_ prompt: SavedPrompt?) -> some View {
        HStack(spacing: 12) {
            if let prompt {
                Text(verbatim: prompt.title)
                    .font(PluginTypography.pageTitle.font)
                    .lineLimit(2)
                    .help(prompt.title)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            managementMenu(prompt)
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .controlSize(.regular)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func detailContent(_ prompt: SavedPrompt?) -> some View {
        if plugin.loadFailed {
            ContentUnavailableView {
                Label(loadFailureMessage, systemImage: "exclamationmark.triangle")
            } actions: {
                Button(plugin.text("action.retry", "重试")) { Task { await plugin.load() } }
                    .buttonStyle(.borderedProminent)
                if plugin.canRecoverLibrary {
                    Button(plugin.text("action.import", "导入…"), action: importLibrary)
                    Button(plugin.text("action.resetLibrary", "新建空白库")) {
                        plugin.activateForManagement()
                        confirmReset = true
                    }
                }
            }
            .disabled(plugin.busy)
        } else if !plugin.isLoaded {
            ProgressView().controlSize(.regular)
        } else if let prompt {
            ScrollView {
                Text(verbatim: prompt.body)
                    .font(PluginTypography.body.font)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: 640, alignment: .topLeading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(prompt.id)
        } else if plugin.prompts.isEmpty {
            ContentUnavailableView(
                plugin.text("library.empty", "还没有提示词"),
                systemImage: "text.bubble"
            )
        } else if !plugin.query.isEmpty {
            ContentUnavailableView(
                plugin.text("search.empty", "没有匹配的提示词"),
                systemImage: "magnifyingglass"
            )
        }
    }

    private func managementMenu(_ prompt: SavedPrompt?) -> some View {
        let title = plugin.text("action.more", "更多操作")
        return Menu {
            Button(plugin.text("action.new", "新建")) {
                plugin.beginEditing()
            }
            .keyboardShortcut("n", modifiers: .command)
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
        .help(title)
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
            plugin.activateForManagement()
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

    private var pasteStatusMessage: String {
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
        plugin.activateForManagement()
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
        let title = plugin.text("editor.title", "标题")
        let body = plugin.text("editor.body", "正文")
        VStack(alignment: .leading, spacing: 14) {
            Text(original.title.isEmpty ? plugin.text("editor.new", "新建提示词") : plugin.text("editor.edit", "编辑提示词"))
                .font(PluginTypography.pageTitle.font)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(PluginTypography.sectionTitle.font)
                    .accessibilityHidden(true)
                TextField("", text: $draft.title)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(title)
                    .focused($titleFocused)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(body)
                    .font(PluginTypography.sectionTitle.font)
                    .accessibilityHidden(true)
                TextEditor(text: $draft.body)
                    .font(PluginTypography.body.font)
                    .scrollContentBackground(.hidden)
                    .modifier(PluginWorkspaceEditorSurface())
                    .accessibilityLabel(body)
                Text(plugin.text("editor.variables", "用 {{名称}} 做标记。粘贴时会原样保留，之后再改。"))
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                if saveFailed {
                    Text(plugin.text("notice.saveFailed", "保存失败，请重试。"))
                        .font(PluginTypography.detail.font)
                        .foregroundStyle(Color(nsColor: .systemRed))
                }
                Spacer()
                Button(plugin.text("action.cancel", "取消"), action: requestDismiss)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .disabled(plugin.busy)
                Button(plugin.text("action.save", "保存"), action: save)
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 480, height: 390)
        .background(Color(nsColor: .windowBackgroundColor))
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
