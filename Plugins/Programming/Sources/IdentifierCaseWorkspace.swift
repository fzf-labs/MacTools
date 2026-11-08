import MacToolsPluginKit
import SwiftUI

@MainActor
final class IdentifierCaseDraft: ObservableObject {
    @Published var input = ""

    func discard() {
        input = ""
    }
}

@MainActor
struct IdentifierCaseWorkspace: View {
    @ObservedObject var draft: IdentifierCaseDraft
    @State private var copiedID: String?
    @State private var hoveredID: String?
    let localization: PluginLocalization

    var body: some View {
        VStack(spacing: 0) {
            editor
            Divider()
            results
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: draft.input) { _, _ in copiedID = nil }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                Text(localization.string("case.input", defaultValue: "标识符"))
                    .font(PluginTypography.sectionTitle.font)
                Spacer()
                if !draft.input.isEmpty {
                    Button(localization.string("clear", defaultValue: "清除")) { draft.input = "" }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(.secondary)
                }
            }
            ZStack(alignment: .topLeading) {
                if draft.input.isEmpty {
                    Text(localization.string("case.input.placeholder", defaultValue: "每行一个标识符，例如 user_name"))
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                }
                ProgrammingPlainEditor(
                    text: $draft.input,
                    accessibilityLabel: localization.string("case.input.placeholder", defaultValue: "每行一个标识符，例如 user_name")
                )
            }
            .frame(height: 140)
            .pluginSettingsCardBackground(.recessed)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    @ViewBuilder
    private var results: some View {
        if draft.input.utf8.count > IdentifierCase.maximumBytes {
            status(
                localization.string("case.limit", defaultValue: "文本超过 1 MB"),
                localization.string("case.limit.description", defaultValue: "缩短文本后即可转换。")
            )
        } else if draft.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status(
                localization.string("case.empty.title", defaultValue: "转换命名风格"),
                localization.string(
                    "case.empty.description",
                    defaultValue: "按空格、下划线、连字符和驼峰切分，一次给出五种写法。"
                )
            )
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(IdentifierStyle.allCases.enumerated()), id: \.element.id) { index, style in
                        row(style)
                        if index < IdentifierStyle.allCases.count - 1 {
                            Divider().padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)
                        }
                    }
                }
                .pluginSettingsCardBackground(.standard)
                .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            }
        }
    }

    private func row(_ style: IdentifierStyle) -> some View {
        let value = IdentifierCase.convert(draft.input, to: style) ?? ""
        let copied = copiedID == style.id
        let title = styleTitle(style)
        let copyTitle = localization.format("time.copy.row", defaultValue: "复制%@", title)
        return HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Text(title)
                .font(PluginTypography.body.font)
                .frame(width: 132, alignment: .leading)
                .padding(.top, 2)
            Text(value)
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: "⌘\(style.shortcut)")
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(PluginSettingsTheme.Palette.keycapBackground, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
            Button {
                JWTClipboard.copy(value)
                copiedID = style.id
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .keyboardShortcut(KeyEquivalent(style.shortcut), modifiers: .command)
            .help(copied ? localization.string("copied", defaultValue: "已复制") : copyTitle)
            .accessibilityLabel(copied ? localization.string("copied", defaultValue: "已复制") : copyTitle)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.interactiveRowVertical)
        .background(hoveredID == style.id ? PluginSettingsTheme.Palette.sidebarHoverBackground : Color.clear)
        .onHover { hovering in
            if hovering {
                hoveredID = style.id
            } else if hoveredID == style.id {
                hoveredID = nil
            }
        }
    }

    private func styleTitle(_ style: IdentifierStyle) -> String {
        switch style {
        case .camel:
            localization.string("case.style.camel", defaultValue: "小驼峰")
        case .pascal:
            localization.string("case.style.pascal", defaultValue: "大驼峰")
        case .snake:
            localization.string("case.style.snake", defaultValue: "下划线")
        case .kebab:
            localization.string("case.style.kebab", defaultValue: "连字符")
        case .constant:
            localization.string("case.style.constant", defaultValue: "常量")
        }
    }

    private func status(_ title: String, _ description: String) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Image(systemName: "textformat.abc")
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
