import MacToolsPluginKit
import SwiftUI

struct TextCodecSuggestion {
    let symbol: String
    let text: String
    let actionTitle: String
    let action: () -> Void
}

@MainActor
struct TextCodecWorkspace<Pickers: View>: View {
    enum Kind { case base64, url }

    let kind: Kind
    @Binding var input: String
    @Binding var copied: Bool
    let outcome: TextCodecOutcome
    let isEncoding: Bool
    let modeDetail: String
    let suggestion: TextCodecSuggestion?
    let localization: PluginLocalization
    let endsWithNewline: Bool
    let removeTrailingNewlines: () -> Void
    let swap: () -> Void
    let canDecodeAnotherLayer: (String) -> Bool
    let decodeAnotherLayer: () -> Void
    @ViewBuilder var pickers: Pickers

    var body: some View {
        let inputCount = Int64(input.count)
        VStack(spacing: 0) {
            toolbar
            Divider()
            VSplitView {
                inputPane(inputCount)
                    .frame(minHeight: 160)
                outputPane(inputCount)
                    .frame(minHeight: 160)
            }
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                pickers
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                let title = localization.string("url.swap", defaultValue: "交换")
                Button(action: swap) { Label(title, systemImage: "arrow.up.arrow.down") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(outcome.text == nil)
                    .fixedSize()
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .help(localization.string("url.swap.help", defaultValue: "交换文本和结果"))
                    .accessibilityLabel(title)
            }
            Text(modeDetail)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func inputPane(_ inputCount: Int64) -> some View {
        pane {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                paneTitle(
                    kind == .url ? localization.string("url.input", defaultValue: "文本")
                        : localization.string("base64.input", defaultValue: "文本"),
                    stats: input.isEmpty ? nil : localization.format("url.stats", defaultValue: "%lld 个字符", inputCount)
                )
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                if endsWithNewline {
                    borderlessButton(
                        localization.string("hash.trimNewline", defaultValue: "去掉末尾换行"),
                        systemImage: "delete.left", action: removeTrailingNewlines
                    )
                }
                if !input.isEmpty {
                    borderlessButton(localization.string("clear", defaultValue: "清除"), systemImage: "xmark") { input = "" }
                }
            }
            if let suggestion {
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    Image(systemName: suggestion.symbol)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(suggestion.text)
                        .font(PluginTypography.detail.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                    Button(suggestion.actionTitle, action: suggestion.action)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                }
            }
            editor($input, editable: true, placeholder: inputPlaceholder, accessibilityLabel: inputPlaceholder)
        }
    }

    private func outputPane(_ inputCount: Int64) -> some View {
        pane {
            let text = outcome.text
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                paneTitle(outputTitle, stats: text.map {
                    localization.format("url.stats.change", defaultValue: "%lld → %lld", inputCount, Int64($0.count))
                })
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                if let text, canDecodeAnotherLayer(text) {
                    decodeLayerButton
                }
                copyButton(text)
            }
            outputBody
        }
    }

    @ViewBuilder
    private var outputBody: some View {
        switch (outcome, kind) {
        case (.empty, .base64):
            editor(.constant(""), editable: false, placeholder: localization.string("base64.output.placeholder", defaultValue: "结果会显示在这里"), accessibilityLabel: outputTitle)
        case (.empty, .url):
            editor(.constant(""), editable: false, placeholder: localization.string("url.output.placeholder", defaultValue: "结果会显示在这里"), accessibilityLabel: outputTitle)
        case (.value(let text), _):
            editor(.constant(text), editable: false, placeholder: "", accessibilityLabel: outputTitle)
        case (.invalid, .base64):
            error(
                localization.string("base64.error.invalid", defaultValue: "有无法解码的 Base64"),
                description: localization.string("base64.error.invalid.hint", defaultValue: "只接受当前字母表里的字符，并且结果必须是 UTF-8 文本。")
            )
        case (.invalid, .url):
            error(
                localization.string("url.error.invalid", defaultValue: "有无法解码的百分号编码"),
                description: localization.string("url.error.invalid.hint", defaultValue: "百分号后需要两位十六进制数，并且能组成有效的 UTF-8 文本。")
            )
        case (.tooLarge, .base64):
            error(
                localization.string("base64.limit", defaultValue: "文本超过 1 MB"),
                description: localization.string("base64.limit.description", defaultValue: "缩短文本后即可编解码。")
            )
        case (.tooLarge, .url):
            error(
                localization.string("url.limit", defaultValue: "文本超过 1 MB"),
                description: localization.string("url.limit.description", defaultValue: "缩短文本后即可编解码。")
            )
        }
    }

    private func pane<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent, content: content)
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func paneTitle(_ title: String, stats: String?) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(title).font(PluginTypography.sectionTitle.font)
            if let stats {
                Text(stats)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }

    private func editor(_ text: Binding<String>, editable: Bool, placeholder: String, accessibilityLabel: String) -> some View {
        let limitText: ((String) -> String)? = kind == .url ? { URLCodec.limited($0) } : nil
        let editor = ProgrammingPlainEditor(
            text: text,
            isEditable: editable,
            accessibilityLabel: accessibilityLabel,
            limitText: limitText,
            focusesOnceOnAppear: kind == .url
        )
        return ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty, !placeholder.isEmpty {
                Text(placeholder)
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.tertiary)
                    .padding(10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            editor
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pluginSettingsCardBackground(.recessed)
    }

    private func error(_ title: String, description: String) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(.red)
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

    private func borderlessButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: systemImage) }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    @ViewBuilder
    private var decodeLayerButton: some View {
        let title = kind == .url ? localization.string("url.again", defaultValue: "再解一层")
            : localization.string("base64.again", defaultValue: "再解一层")
        let button = Button(action: decodeAnotherLayer) { Label(title, systemImage: "arrow.turn.down.right") }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        if kind == .url { button.help(title) } else { button }
    }

    private func copyButton(_ text: String?) -> some View {
        let title = copied ? localization.string("copied", defaultValue: "已复制")
            : localization.string("url.copy", defaultValue: "复制")
        return Button {
            guard let text else { return }
            JWTClipboard.copy(text)
            copied = true
        } label: {
            Label(title, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(text == nil)
        .fixedSize()
        .keyboardShortcut(.return, modifiers: .command)
        .help(title)
        .accessibilityLabel(title)
    }

    private var inputPlaceholder: String {
        switch (kind, isEncoding) {
        case (.base64, true): localization.string("base64.input.placeholder.encode", defaultValue: "输入或粘贴要编码的文本")
        case (.base64, false): localization.string("base64.input.placeholder.decode", defaultValue: "输入或粘贴要解码的文本")
        case (.url, true): localization.string("url.input.placeholder.encode", defaultValue: "输入或粘贴要编码的文本")
        case (.url, false): localization.string("url.input.placeholder.decode", defaultValue: "输入或粘贴要解码的文本")
        }
    }

    private var outputTitle: String {
        kind == .url ? localization.string("url.output", defaultValue: "结果")
            : localization.string("base64.output", defaultValue: "结果")
    }
}
