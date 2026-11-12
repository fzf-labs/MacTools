import AppKit
import Accessibility
import MacToolsPluginKit
import SwiftUI

struct AIPromptsView: View {
    @ObservedObject var plugin: AIPromptsPlugin
    @State private var pendingDeletion: SavedPrompt?
    @FocusState private var focusedVariable: String?

    var body: some View {
        VStack(spacing: 10) {
            if let fill = plugin.fill {
                fillPage(fill)
            } else {
                libraryPage
            }
        }
        .padding(12)
        .onChange(of: plugin.query) {
            plugin.notice = nil
            plugin.reconcileSelection()
        }
        .onChange(of: noticeMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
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
                .keyboardShortcut(plugin.canPaste ? KeyboardShortcut(.return, modifiers: .command) : .defaultAction)
                .disabled(selected == nil || plugin.busy)

                managementMenu(selected)
            }

            if plugin.loadFailed {
                VStack(spacing: 8) {
                    Text(plugin.text("load.failed", "无法读取提示词。"))
                    Button(plugin.text("action.retry", "重试")) {
                        Task { await plugin.load() }
                    }
                    .disabled(plugin.busy)
                }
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

            if plugin.notice != nil || (plugin.canPaste && selected != nil) {
                HStack {
                    notice
                    Spacer(minLength: 8)
                    if plugin.canPaste && selected != nil {
                        Button(plugin.text("action.paste", "粘贴")) { plugin.useSelection(copyOnly: false) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(plugin.busy)
                    }
                }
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
                            plugin.selection = prompt.id
                            plugin.notice = nil
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    if prompt.isFavorite {
                                        Image(systemName: "star.fill").accessibilityHidden(true)
                                    }
                                    Text(verbatim: prompt.title).font(PluginTypography.sectionTitle.font)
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
                        .accessibilityValue(prompt.isFavorite ? plugin.text("library.favorite", "已收藏") : "")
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
            if let prompt { managementActions(prompt) }
        } label: {
            Label(title, systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .fixedSize()
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .modifier(PromptToolbarLabel(horizontalPadding: 0))
        .disabled(prompt == nil || plugin.busy)
    }

    @ViewBuilder
    private func managementActions(_ prompt: SavedPrompt) -> some View {
        Button(plugin.text("action.edit", "编辑")) { plugin.beginEditing(prompt) }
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

    private func fillPage(_ fill: AIPromptsPlugin.Fill) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: fill.prompt.title)
                .font(PluginTypography.sectionTitle.font)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(fill.template.fields, id: \.self) { name in
                            Text(verbatim: name).font(PluginTypography.sectionTitle.font)
                            TextEditor(text: Binding(
                                get: { plugin.fill?.values[name] ?? "" },
                                set: { plugin.fill?.values[name] = $0 }
                            ))
                            .font(PluginTypography.body.font)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 56, idealHeight: 72)
                            .modifier(PluginWorkspaceEditorSurface())
                            .focused($focusedVariable, equals: name)
                            .accessibilityLabel(Text(verbatim: name))
                            if fill.attempted && fill.missing.contains(name) {
                                Text(plugin.text("fill.required", "请填写此项"))
                                    .font(PluginTypography.detail.font)
                                    .foregroundStyle(Color(nsColor: .systemRed))
                            }
                        }
                    }
                    .padding(2)
                }
                .frame(minWidth: 165, idealWidth: 230, maxWidth: 265)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(plugin.text("fill.preview", "预览"))
                        .font(PluginTypography.sectionTitle.font)
                        .accessibilityAddTraits(.isHeader)
                    ScrollView {
                        Text(verbatim: fill.template.render(fill.values.filter {
                            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(8)
                    }
                    .pluginSettingsCardBackground(.recessed)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(plugin.text("action.back", "返回")) { plugin.cancelFill() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(plugin.busy)
                notice
                Spacer(minLength: 8)
                Button(primaryTitle(copyOnly: fill.copyOnly)) { submitFill(copyOnly: false) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(plugin.canPaste && !fill.copyOnly
                        ? .defaultAction : KeyboardShortcut(.return, modifiers: .command))
                    .disabled(plugin.busy)
                if plugin.canPaste && !fill.copyOnly {
                    Button(plugin.text("action.copy", "复制")) { submitFill(copyOnly: true) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(plugin.busy)
                }
            }
        }
        .task(id: fill.prompt.id) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            focusedVariable = fill.template.fields.first
        }
        .onExitCommand { if !plugin.busy { plugin.cancelFill() } }
    }

    @ViewBuilder
    private var notice: some View {
        if let message = noticeMessage {
            Text(message).font(PluginTypography.detail.font).foregroundStyle(.secondary)
        }
    }

    private var noticeMessage: String? {
        switch plugin.notice {
        case .copied: plugin.text("notice.copied", "已复制")
        case .clipboardChanged: plugin.text("notice.clipboardChanged", "剪贴板已变化，请重试。")
        case .copyFailed: plugin.text("notice.copyFailed", "复制失败，请重试。")
        case .saveFailed: plugin.text("notice.saveFailed", "保存失败，请重试。")
        case .copiedUsageNotSaved: plugin.text("notice.usageNotSaved", "已复制。最近使用记录未保存。")
        case nil: nil
        }
    }

    private func primaryTitle(copyOnly: Bool) -> String {
        plugin.canPaste && !copyOnly ? plugin.text("action.paste", "粘贴") : plugin.text("action.copy", "复制")
    }

    private func submitFill(copyOnly: Bool) {
        focusedVariable = plugin.fill?.missing.first
        plugin.submitFill(copyOnly: copyOnly)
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
            Text(plugin.text("editor.variables", "用 {{名称}} 添加使用时要填写的变量。"))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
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
        .frame(width: 460, height: 325)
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
