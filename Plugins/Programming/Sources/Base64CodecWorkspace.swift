import AppKit
import MacToolsPluginKit
import SwiftUI

@MainActor
final class Base64CodecDraft: ObservableObject {
    @Published var input = ""
    @Published var direction: Base64Direction = .encode
    @Published var alphabet: Base64Alphabet = .standard

    var outcome: Base64Outcome {
        Base64Codec.convert(input, alphabet: alphabet, direction: direction)
    }

    var suggestsDecode: Bool {
        guard direction == .encode else { return false }
        if Base64Codec.looksLikeEncoded(input, alphabet: alphabet) { return true }
        return Base64Codec.looksLikeEncoded(input, alphabet: alphabet == .standard ? .url : .standard)
    }

    var canDecodeAnotherLayer: Bool {
        guard direction == .decode, case .value(let text) = outcome else { return false }
        return Base64Codec.looksLikeEncoded(text, alphabet: alphabet)
    }

    var endsWithNewline: Bool {
        guard let last = input.unicodeScalars.last else { return false }
        return last == "\n" || last == "\r"
    }

    func discard() {
        input = ""
        direction = .encode
        alphabet = .standard
    }

    func removeTrailingNewlines() {
        var scalars = input.unicodeScalars
        while let last = scalars.last, last == "\n" || last == "\r" {
            scalars.removeLast()
        }
        input = String(scalars)
    }

    /// A paste into an empty field drops one trailing newline and decodes Base64 text.
    func inputChanged(from old: String, to new: String) {
        guard old.isEmpty, !new.isEmpty else { return }
        let text = Base64Codec.droppingOneTrailingNewline(new)
        if text != new {
            input = text
        }
        guard direction == .encode else { return }
        if Base64Codec.looksLikeEncoded(text, alphabet: alphabet) {
            direction = .decode
            return
        }
        let other: Base64Alphabet = alphabet == .standard ? .url : .standard
        if Base64Codec.looksLikeEncoded(text, alphabet: other) {
            alphabet = other
            direction = .decode
        }
    }

    func swap() {
        guard case .value(let output) = outcome else { return }
        direction = direction == .encode ? .decode : .encode
        input = output
    }

    func decodeAnotherLayer() {
        guard canDecodeAnotherLayer, case .value(let output) = outcome else { return }
        input = output
    }
}

@MainActor
struct Base64CodecWorkspace: View {
    @ObservedObject var draft: Base64CodecDraft
    @State private var copied = false
    let localization: PluginLocalization

    var body: some View {
        let outcome = draft.outcome
        VStack(spacing: 0) {
            toolbar
            Divider()
            VSplitView {
                inputPane
                    .frame(minHeight: 160)
                outputPane(outcome)
                    .frame(minHeight: 160)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: draft.input) { old, new in
            copied = false
            draft.inputChanged(from: old, to: new)
        }
        .onChange(of: draft.alphabet) { _, _ in copied = false }
        .onChange(of: draft.direction) { _, _ in copied = false }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Picker(localization.string("mode.title", defaultValue: "模式"), selection: $draft.direction) {
                    Text(localization.string("encode", defaultValue: "编码")).tag(Base64Direction.encode)
                    Text(localization.string("decode", defaultValue: "解码")).tag(Base64Direction.decode)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityLabel(localization.string("mode.title", defaultValue: "模式"))

                Picker(localization.string("base64.alphabet", defaultValue: "字母表"), selection: $draft.alphabet) {
                    Text(localization.string("base64.alphabet.standard", defaultValue: "标准")).tag(Base64Alphabet.standard)
                    Text(localization.string("base64.alphabet.url", defaultValue: "URL")).tag(Base64Alphabet.url)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityLabel(localization.string("base64.alphabet", defaultValue: "字母表"))

                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                swapButton
            }
            Text(detail)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var detail: String {
        switch (draft.direction, draft.alphabet) {
        case (.encode, .standard):
            localization.string("base64.detail.standard.encode", defaultValue: "按标准 Base64 编码，并保留末尾的等号。")
        case (.encode, .url):
            localization.string("base64.detail.url.encode", defaultValue: "按 URL 安全的 Base64 编码，不加等号。")
        case (.decode, .standard):
            localization.string("base64.detail.standard.decode", defaultValue: "解码标准 Base64。缺少的等号会自动补上。")
        case (.decode, .url):
            localization.string("base64.detail.url.decode", defaultValue: "解码 URL 安全的 Base64。缺少的等号会自动补上。")
        }
    }

    private var inputPane: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                paneTitle(
                    localization.string("base64.input", defaultValue: "文本"),
                    stats: draft.input.isEmpty
                        ? nil
                        : localization.format("url.stats", defaultValue: "%lld 个字符", Int64(draft.input.count))
                )
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                if draft.endsWithNewline {
                    borderlessButton(
                        localization.string("hash.trimNewline", defaultValue: "去掉末尾换行"),
                        systemImage: "delete.left",
                        action: draft.removeTrailingNewlines
                    )
                }
                if !draft.input.isEmpty {
                    borderlessButton(
                        localization.string("clear", defaultValue: "清除"),
                        systemImage: "xmark",
                        action: { draft.input = "" }
                    )
                }
            }
            if draft.suggestsDecode {
                suggestion(
                    text: localization.string("base64.suggest", defaultValue: "这段文本像是 Base64"),
                    actionTitle: localization.string("base64.suggest.action", defaultValue: "改为解码"),
                    action: { draft.direction = .decode }
                )
            }
            editor(
                text: $draft.input,
                isEditable: true,
                placeholder: inputPlaceholder,
                accessibilityLabel: inputPlaceholder
            )
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func suggestion(text: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: "textformat")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
        }
    }

    private func outputPane(_ outcome: Base64Outcome) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                paneTitle(
                    localization.string("base64.output", defaultValue: "结果"),
                    stats: outputStats(outcome)
                )
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                if draft.canDecodeAnotherLayer {
                    Button(action: draft.decodeAnotherLayer) {
                        Label(
                            localization.string("base64.again", defaultValue: "再解一层"),
                            systemImage: "arrow.turn.down.right"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }
                copyButton(outcome)
            }
            outputBody(outcome)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func outputBody(_ outcome: Base64Outcome) -> some View {
        switch outcome {
        case .empty:
            editor(
                text: .constant(""),
                isEditable: false,
                placeholder: localization.string("base64.output.placeholder", defaultValue: "结果会显示在这里"),
                accessibilityLabel: localization.string("base64.output", defaultValue: "结果")
            )
        case .value(let text):
            editor(
                text: .constant(text),
                isEditable: false,
                placeholder: "",
                accessibilityLabel: localization.string("base64.output", defaultValue: "结果")
            )
        case .invalid:
            status(
                symbol: "exclamationmark.triangle",
                tint: AnyShapeStyle(.red),
                title: localization.string("base64.error.invalid", defaultValue: "有无法解码的 Base64"),
                description: localization.string(
                    "base64.error.invalid.hint",
                    defaultValue: "只接受当前字母表里的字符，并且结果必须是 UTF-8 文本。"
                )
            )
        case .tooLarge:
            status(
                symbol: "exclamationmark.triangle",
                tint: AnyShapeStyle(.red),
                title: localization.string("base64.limit", defaultValue: "文本超过 1 MB"),
                description: localization.string("base64.limit.description", defaultValue: "缩短文本后即可编解码。")
            )
        }
    }

    private func editor(
        text: Binding<String>,
        isEditable: Bool,
        placeholder: String,
        accessibilityLabel: String
    ) -> some View {
        ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty, !placeholder.isEmpty {
                Text(placeholder)
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.tertiary)
                    .padding(10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            ProgrammingPlainEditor(
                text: text,
                isEditable: isEditable,
                accessibilityLabel: accessibilityLabel
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pluginSettingsCardBackground(.recessed)
    }

    private func status(symbol: String, tint: AnyShapeStyle, title: String, description: String) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(PluginTypography.body.font)
                .multilineTextAlignment(.center)
            Text(description)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pluginSettingsCardBackground(.recessed)
    }

    private func paneTitle(_ title: String, stats: String?) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(title)
                .font(PluginTypography.sectionTitle.font)
            if let stats {
                Text(stats)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }

    private var swapButton: some View {
        let title = localization.string("url.swap", defaultValue: "交换")
        let enabled: Bool
        if case .value = draft.outcome {
            enabled = true
        } else {
            enabled = false
        }
        return Button(action: draft.swap) {
            Label(title, systemImage: "arrow.up.arrow.down")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!enabled)
        .fixedSize()
        .keyboardShortcut(.return, modifiers: [.command, .shift])
        .help(localization.string("url.swap.help", defaultValue: "交换文本和结果"))
        .accessibilityLabel(title)
    }

    private func copyButton(_ outcome: Base64Outcome) -> some View {
        let title = copied
            ? localization.string("copied", defaultValue: "已复制")
            : localization.string("url.copy", defaultValue: "复制")
        let enabled: Bool
        if case .value = outcome {
            enabled = true
        } else {
            enabled = false
        }
        return Button {
            guard case .value(let text) = outcome else { return }
            JWTClipboard.copy(text)
            copied = true
        } label: {
            Label(title, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(!enabled)
        .fixedSize()
        .keyboardShortcut(.return, modifiers: .command)
        .help(title)
        .accessibilityLabel(title)
    }

    private var inputPlaceholder: String {
        switch draft.direction {
        case .encode:
            localization.string("base64.input.placeholder.encode", defaultValue: "输入或粘贴要编码的文本")
        case .decode:
            localization.string("base64.input.placeholder.decode", defaultValue: "输入或粘贴要解码的文本")
        }
    }

    private func outputStats(_ outcome: Base64Outcome) -> String? {
        guard case .value(let text) = outcome else { return nil }
        return localization.format(
            "url.stats.change",
            defaultValue: "%lld → %lld",
            Int64(draft.input.count),
            Int64(text.count)
        )
    }

    private func borderlessButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(.secondary)
        .fixedSize()
    }
}
