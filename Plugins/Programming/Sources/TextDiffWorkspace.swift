import MacToolsPluginKit
import SwiftUI

@MainActor
final class TextDiffDraft: ObservableObject {
    @Published var left = ""
    @Published var right = ""
    @Published var jsonMode = false

    func discard() {
        left = ""
        right = ""
        jsonMode = false
    }
}

@MainActor
struct TextDiffWorkspace: View {
    @ObservedObject var draft: TextDiffDraft
    let localization: PluginLocalization

    var body: some View {
        VStack(spacing: 0) {
            Picker(localization.string("mode.title", defaultValue: "模式"), selection: $draft.jsonMode) {
                Text(localization.string("diff.text.mode", defaultValue: "文本")).tag(false)
                Text(localization.string("diff.json.mode", defaultValue: "JSON 结构")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240).padding(10)
            HSplitView {
                pane(
                    title: localization.string("diff.left", defaultValue: "原文"),
                    text: $draft.left,
                    placeholder: localization.string("diff.placeholder.left", defaultValue: "粘贴第一段文本")
                )
                pane(
                    title: localization.string("diff.right", defaultValue: "修改后"),
                    text: $draft.right,
                    placeholder: localization.string("diff.placeholder.right", defaultValue: "粘贴第二段文本")
                )
            }
            .frame(minHeight: 180)
            Divider()
            if draft.jsonMode {
                JSONDiffResultView(left: draft.left, right: draft.right, localization: localization)
            } else {
                result(TextDiff.compare(draft.left, draft.right))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func pane(title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                Text(title)
                    .font(PluginTypography.sectionTitle.font)
                Spacer()
                if !text.wrappedValue.isEmpty {
                    Button(localization.string("clear", defaultValue: "清除")) { text.wrappedValue = "" }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(.secondary)
                }
            }
            ZStack(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                }
                ProgrammingPlainEditor(text: text, accessibilityLabel: placeholder)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pluginSettingsCardBackground(.recessed)
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func result(_ outcome: TextDiffOutcome) -> some View {
        switch outcome {
        case .empty:
            note(
                localization.string("diff.empty", defaultValue: "粘贴两段文本"),
                localization.string("diff.empty.description", defaultValue: "按行标出增加和删除的内容。")
            )
        case .tooLarge:
            note(
                localization.string("diff.limit", defaultValue: "某一侧超过 1 MB"),
                localization.string("diff.limit.description", defaultValue: "缩短文本后即可对比。")
            )
        case .same:
            note(
                localization.string("diff.same", defaultValue: "两段文本相同"),
                localization.string("diff.same.description", defaultValue: "末尾的一个换行不会被算作差异。")
            )
        case .value(let diff):
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                HStack {
                    Text(localization.format(
                        "diff.stats",
                        defaultValue: "增加 %lld 行，删除 %lld 行",
                        Int64(diff.added),
                        Int64(diff.removed)
                    ))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    Spacer()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                        ForEach(diff.hunks) { hunk in
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(hunk.lines) { line in
                                    diffLine(line)
                                }
                            }
                            .pluginSettingsCardBackground(.standard)
                        }
                        if diff.truncated {
                            Text(localization.string("diff.truncated", defaultValue: "改动较多，只显示前面一部分。"))
                                .font(PluginTypography.caption.font)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func diffLine(_ line: TextDiffRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(marker(line.kind))
                .font(PluginTypography.code.font)
                .foregroundStyle(tint(line.kind))
                .frame(width: 12, alignment: .center)
            Text(line.text.isEmpty ? " " : line.text)
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
        .padding(.vertical, 2)
        .background(background(line.kind))
    }

    private func marker(_ kind: TextDiffRow.Kind) -> String {
        switch kind {
        case .context: " "
        case .added: "+"
        case .removed: "−"
        }
    }

    private func tint(_ kind: TextDiffRow.Kind) -> Color {
        switch kind {
        case .context: .secondary
        case .added: .green
        case .removed: .red
        }
    }

    private func background(_ kind: TextDiffRow.Kind) -> Color {
        switch kind {
        case .context: .clear
        case .added: Color.green.opacity(0.12)
        case .removed: Color.red.opacity(0.12)
        }
    }

    private func note(_ title: String, _ description: String) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Image(systemName: "plus.forwardslash.minus")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Circle())
            Text(title)
                .font(PluginTypography.sectionTitle.font)
            Text(description)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
