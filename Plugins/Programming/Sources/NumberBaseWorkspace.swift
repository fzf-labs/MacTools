import MacToolsPluginKit
import SwiftUI

@MainActor
final class NumberBaseDraft: ObservableObject {
    @Published var input = ""

    func discard() {
        input = ""
    }
}

@MainActor
struct NumberBaseWorkspace: View {
    @ObservedObject var draft: NumberBaseDraft
    @FocusState private var fieldFocused: Bool
    @State private var copiedID: String?
    @State private var hoveredID: String?
    let localization: PluginLocalization

    var body: some View {
        let outcome = NumberBase.convert(draft.input)
        VStack(spacing: 0) {
            inputBar
            Divider()
            switch outcome {
            case .empty:
                status(
                    symbol: "number.circle",
                    tint: AnyShapeStyle(.secondary),
                    title: localization.string("radix.empty.title", defaultValue: "粘贴一个非负整数"),
                    description: localization.string(
                        "radix.empty.description",
                        defaultValue: "默认按十进制读取。识别 0x、0b、0o。含 a–f 时按十六进制，含 g–z 时按三十六进制。"
                    )
                )
            case .invalid:
                status(
                    symbol: "exclamationmark.triangle",
                    tint: AnyShapeStyle(.red),
                    title: localization.string("radix.error", defaultValue: "无法识别这个数字"),
                    description: localization.string(
                        "radix.error.description",
                        defaultValue: "只接受当前进制里的数字，下划线可以忽略。"
                    )
                )
            case .overflow:
                status(
                    symbol: "exclamationmark.triangle",
                    tint: AnyShapeStyle(.red),
                    title: localization.string("radix.overflow", defaultValue: "超过 64 位无符号范围"),
                    description: localization.string(
                        "radix.overflow.description",
                        defaultValue: "最大是 18446744073709551615。"
                    )
                )
            case .value(let value):
                ScrollView {
                    results(value)
                        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { fieldFocused = true }
        .onChange(of: draft.input) { _, newValue in
            copiedID = nil
            let flattened = newValue
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            if flattened != newValue {
                draft.input = flattened
            }
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var inputBar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: "number.circle")
                .pluginSettingsRowIconStyle()
            TextField(
                "",
                text: $draft.input,
                prompt: Text(localization.string("radix.input.placeholder", defaultValue: "整数、0x、0b 或 0o"))
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.tertiary)
            )
            .textFieldStyle(.plain)
            .font(PluginTypography.code.font)
            .focused($fieldFocused)
            .autocorrectionDisabled()
            .accessibilityLabel(localization.string("radix.input.placeholder", defaultValue: "整数、0x、0b 或 0o"))
            if !draft.input.isEmpty {
                Button {
                    draft.input = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.string("clear", defaultValue: "清除"))
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
        .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
        .background(PluginSettingsTheme.Palette.fieldBackground, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
        .overlay {
            RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func results(_ value: NumberBaseValue) -> some View {
        let rows = resultRows(value)
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                resultRow(row)
                if index < rows.count - 1 {
                    Divider().padding(.leading, 46)
                }
            }
        }
        .pluginSettingsCardBackground(.standard)
    }

    private func resultRows(_ value: NumberBaseValue) -> [NumberBaseRow] {
        value.renderings.enumerated().map { index, rendering in
            NumberBaseRow(
                id: "base-\(rendering.radix)",
                title: rowTitle(rendering.radix),
                value: rendering.text,
                symbol: symbol(for: rendering.radix),
                shortcut: Character(String(index + 1))
            )
        }
    }

    private func rowTitle(_ radix: Int) -> String {
        switch radix {
        case 2: return localization.string("radix.row.binary", defaultValue: "二进制")
        case 8: return localization.string("radix.row.octal", defaultValue: "八进制")
        case 10: return localization.string("radix.row.decimal", defaultValue: "十进制")
        case 16: return localization.string("radix.row.hex", defaultValue: "十六进制")
        default: return localization.format("radix.row.base", defaultValue: "%lld 进制", Int64(radix))
        }
    }

    private func symbol(for radix: Int) -> String {
        switch radix {
        case 2: return "01.square"
        case 10: return "number"
        case 16: return "number.square"
        default: return "number.circle"
        }
    }

    private func resultRow(_ row: NumberBaseRow) -> some View {
        let copied = copiedID == row.id
        let title = localization.format("time.copy.row", defaultValue: "复制%@", row.title)
        return HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: row.symbol)
                .pluginSettingsRowIconStyle()
            Text(row.title)
                .font(PluginTypography.body.font)
                .lineLimit(1)
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            Text(row.value)
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .lineLimit(1)
            shortcutBadge(row.shortcut)
            Button {
                JWTClipboard.copy(row.value)
                copiedID = row.id
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .keyboardShortcut(KeyEquivalent(row.shortcut), modifiers: .command)
            .help(copied ? localization.string("copied", defaultValue: "已复制") : title)
            .accessibilityLabel(copied ? localization.string("copied", defaultValue: "已复制") : title)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .background(hoveredID == row.id ? PluginSettingsTheme.Palette.sidebarHoverBackground : Color.clear)
        .onHover { hovering in
            if hovering {
                hoveredID = row.id
            } else if hoveredID == row.id {
                hoveredID = nil
            }
        }
    }

    private func shortcutBadge(_ shortcut: Character) -> some View {
        Text(verbatim: "⌘\(shortcut)")
            .font(PluginTypography.caption.font)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(PluginSettingsTheme.Palette.keycapBackground, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
    }

    private func status(symbol: String, tint: AnyShapeStyle, title: String, description: String) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(tint)
                .frame(width: 56, height: 56)
                .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Circle())
            Text(title)
                .font(PluginTypography.sectionTitle.font)
                .multilineTextAlignment(.center)
            Text(description)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NumberBaseRow: Identifiable {
    let id: String
    let title: String
    let value: String
    let symbol: String
    let shortcut: Character
}
