import SwiftUI
import MacToolsPluginKit

struct AIAssistantPromptSettingsView: View {
    @StateObject private var editor: AIAssistantPromptEditor
    @State private var promptPendingDeletion: AIAssistantPrompt?

    let localization: PluginLocalization
    let shortcutItemProvider: (AIAssistantPrompt) -> ShortcutSettingsItem?

    init(
        prompts: [AIAssistantPrompt],
        localization: PluginLocalization,
        shortcutItemProvider: @escaping (AIAssistantPrompt) -> ShortcutSettingsItem?,
        onPromptsChanged: @escaping ([AIAssistantPrompt]) -> String?,
        onMakeNewPrompt: @escaping ([AIAssistantPrompt]) -> AIAssistantPrompt
    ) {
        self._editor = StateObject(wrappedValue: AIAssistantPromptEditor(
            prompts: prompts, localization: localization,
            persist: onPromptsChanged, makePrompt: onMakeNewPrompt
        ))
        self.localization = localization
        self.shortcutItemProvider = shortcutItemProvider
    }

    var body: some View {
        Form {
            Section {
                ForEach(Array(editor.prompts.enumerated()), id: \.element.id) { index, _ in
                    promptRow(index: index)
                }
            }

            HStack {
                Spacer()
                Button {
                    editor.addPrompt()
                } label: {
                    Label(localization.string("settings.promptList.add", defaultValue: "添加处理模板"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if let message = editor.message {
                Text(message)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(editor.messageIsError ? Color.red : Color.secondary)
                    .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            }
        }
        .alert(
            localization.string("settings.prompt.deleteConfirm.title", defaultValue: "删除处理模板？"),
            isPresented: Binding(
                get: { promptPendingDeletion != nil },
                set: { if !$0 { promptPendingDeletion = nil } }
            ),
            presenting: promptPendingDeletion
        ) { prompt in
            Button(localization.string("common.delete", defaultValue: "删除"), role: .destructive) {
                editor.deletePrompt(prompt.id)
                promptPendingDeletion = nil
            }
            Button(localization.string("common.cancel", defaultValue: "取消"), role: .cancel) {
                promptPendingDeletion = nil
            }
        } message: { prompt in
            Text(localization.format(
                "settings.prompt.deleteConfirm.message",
                defaultValue: "确定要删除「%@」吗？删除后快捷键与相关配置将一并失效，且无法恢复。",
                prompt.normalizedName
            ))
        }
    }

    private func promptRow(index: Int) -> some View {
        let prompt = editor.promptEditDrafts[editor.prompts[index].id] ?? editor.prompts[index]
        let isEditing = editor.isEditing(prompt.id)
        let isDisabled = !prompt.isEnabled

        return Group {
            if isEditing {
                editingPromptCard(index: index, prompt: prompt, isDisabled: isDisabled)
            } else {
                collapsedPromptCard(index: index, prompt: prompt, isDisabled: isDisabled)
            }
        }
    }

    // MARK: - Collapsed Card

    private func collapsedPromptCard(index: Int, prompt: AIAssistantPrompt, isDisabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Toggle(prompt.normalizedName, isOn: promptEnabledBinding(for: prompt))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Text(prompt.normalizedName)
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .foregroundStyle(isDisabled ? .secondary : .primary)
                    .lineLimit(1)

                // Temperature badge.
                Text(String(format: "%.1f", prompt.temperature))
                    .font(PluginSettingsTheme.Typography.monospacedValue)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())

                // Shortcut summary.
                if let item = shortcutItemProvider(prompt),
                   !item.bindingText.isEmpty {
                    Text(item.bindingText)
                        .font(PluginSettingsTheme.Typography.monospacedValue)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }

                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)

                Button {
                    editor.beginEditing(prompt.id)
                } label: {
                    Text(localization.string("settings.promptRow.edit", defaultValue: "编辑"))
                }
                .buttonStyle(.link)
                .controlSize(.small)

                iconButton("chevron.up", help: localization.string("settings.promptRow.moveUpHelp", defaultValue: "上移")) {
                    editor.movePrompt(prompt.id, offset: -1)
                }
                .disabled(index == 0)

                iconButton("chevron.down", help: localization.string("settings.promptRow.moveDownHelp", defaultValue: "下移")) {
                    editor.movePrompt(prompt.id, offset: 1)
                }
                .disabled(index == editor.prompts.count - 1)

                iconButton("trash", help: localization.string("settings.promptRow.deleteHelp", defaultValue: "删除")) {
                    promptPendingDeletion = prompt
                }
            }

            // Prompt preview.
            VStack(alignment: .leading, spacing: 3) {
                if let sys = prompt.systemPrompt, !sys.isEmpty {
                    Text(localization.format("settings.promptRow.systemPreview", defaultValue: "系统：%@", sys))
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(localization.format("settings.promptRow.templatePreview", defaultValue: "模板：%@", prompt.template))
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 32)
        }
    }

    // MARK: - Editing Card

    private func editingPromptCard(index: Int, prompt: AIAssistantPrompt, isDisabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Toggle(prompt.normalizedName, isOn: promptEnabledBinding(for: prompt, isEditing: true))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)

                TextField(
                    "",
                    text: promptBinding(for: prompt, keyPath: \.name),
                    prompt: Text(localization.string("settings.prompt.namePlaceholder", defaultValue: "模板名称"))
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 140, idealWidth: 180, maxWidth: 240)

                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)

                Button {
                    editor.save(prompt.id)
                } label: {
                    Text(localization.string("settings.prompt.save", defaultValue: "保存"))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                // Cancel always stays enabled so editing is never a trap.
                Button {
                    editor.cancel(prompt.id)
                } label: {
                    Text(localization.string("settings.prompt.cancel", defaultValue: "取消"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                iconButton("chevron.up", help: localization.string("settings.promptRow.moveUpHelp", defaultValue: "上移")) {
                    editor.movePrompt(prompt.id, offset: -1)
                }
                .disabled(isDisabled || index == 0)

                iconButton("chevron.down", help: localization.string("settings.promptRow.moveDownHelp", defaultValue: "下移")) {
                    editor.movePrompt(prompt.id, offset: 1)
                }
                .disabled(isDisabled || index == editor.prompts.count - 1)

                iconButton("trash", help: localization.string("settings.promptRow.deleteHelp", defaultValue: "删除")) {
                    promptPendingDeletion = prompt
                }
                .disabled(isDisabled)
            }

            VStack(alignment: .leading, spacing: 12) {
                // Temperature control.
                HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(localization.string("settings.prompt.temperature.title", defaultValue: "温度"))
                                .font(PluginSettingsTheme.Typography.rowTitle)

                            Text(String(format: "%.1f", promptBinding(for: prompt, keyPath: \.temperature).wrappedValue))
                                .font(PluginSettingsTheme.Typography.monospacedValue)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.12))
                                .clipShape(Capsule())
                        }

                        Text(localization.string("settings.prompt.temperature.description", defaultValue: "0-2，控制输出创造力与稳定性，默认 0.7。"))
                            .font(PluginSettingsTheme.Typography.rowDescription)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Slider(
                        value: promptBinding(for: prompt, keyPath: \.temperature),
                        in: 0.0 ... 2.0,
                        step: 0.1
                    )
                    .frame(width: 160)

                    Button {
                        promptBinding(for: prompt, keyPath: \.temperature).wrappedValue = 0.7
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(localization.string("settings.prompt.temperature.resetHelp", defaultValue: "重置温度为 0.7"))
                    .disabled(promptBinding(for: prompt, keyPath: \.temperature).wrappedValue == 0.7)
                    .opacity(promptBinding(for: prompt, keyPath: \.temperature).wrappedValue == 0.7 ? 0.3 : 1.0)
                }

                // System prompt.
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.string("settings.prompt.systemPrompt.title", defaultValue: "系统提示词 (System Prompt)"))
                        .font(PluginSettingsTheme.Typography.rowTitle)

                    ZStack(alignment: .topLeading) {
                        if (editor.promptEditDrafts[prompt.id]?.systemPrompt ?? "").isEmpty {
                            Text(localization.string("settings.prompt.systemPrompt.placeholder", defaultValue: "设定 AI 角色的背景人设、语气或格式规则（可选）..."))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondary.opacity(0.6))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 8)
                        }

                        TextEditor(text: promptSystemPromptBinding(for: prompt))
                            .font(.system(size: 12))
                            .scrollContentBackground(.hidden)
                            .padding(4)
                    }
                    .frame(height: 85)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                }

                // Prompt template.
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(localization.string("settings.prompt.template.title", defaultValue: "提示词模板 (Prompt Template)"))
                            .font(PluginSettingsTheme.Typography.rowTitle)
                        Spacer()
                        Text(localization.string("settings.prompt.template.required", defaultValue: "必须包含 {{text}}"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    ZStack(alignment: .topLeading) {
                        if editor.promptEditDrafts[prompt.id]?.template.isEmpty == true {
                            Text(localization.string("settings.prompt.template.placeholder", defaultValue: "请将以下内容翻译为英文：\n\n{{text}}"))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Color.secondary.opacity(0.6))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 8)
                        }

                        TextEditor(text: promptBinding(for: prompt, keyPath: \.template))
                            .font(.system(size: 12, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(4)
                    }
                    .frame(height: 85)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                }
            }
            .padding(.leading, 32)
        }
    }

    private func iconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func promptBinding<Value>(
        for prompt: AIAssistantPrompt,
        keyPath: WritableKeyPath<AIAssistantPrompt, Value>
    ) -> Binding<Value> {
        Binding(
            get: { editor.promptEditDrafts[prompt.id]?[keyPath: keyPath] ?? prompt[keyPath: keyPath] },
            set: { editor.updateDraft(prompt.id, keyPath: keyPath, value: $0) }
        )
    }

    private func promptSystemPromptBinding(for prompt: AIAssistantPrompt) -> Binding<String> {
        Binding(
            get: { editor.promptEditDrafts[prompt.id]?.systemPrompt ?? "" },
            set: { editor.updateDraft(prompt.id, keyPath: \.systemPrompt, value: $0.isEmpty ? nil : $0) }
        )
    }

    private func promptEnabledBinding(for prompt: AIAssistantPrompt, isEditing: Bool = false) -> Binding<Bool> {
        Binding(
            get: {
                if isEditing { return editor.promptEditDrafts[prompt.id]?.isEnabled ?? prompt.isEnabled }
                return editor.prompts.first { $0.id == prompt.id }?.isEnabled ?? prompt.isEnabled
            },
            set: {
                if isEditing {
                    editor.updateDraft(prompt.id, keyPath: \.isEnabled, value: $0)
                } else {
                    editor.setEnabled(prompt.id, $0)
                }
            }
        )
    }
}
