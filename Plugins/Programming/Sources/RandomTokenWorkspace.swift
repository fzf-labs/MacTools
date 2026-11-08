import MacToolsPluginKit
import SwiftUI

@MainActor
final class RandomTokenDraft: ObservableObject {
    @Published var alphabet: RandomTokenAlphabet = .hex
    @Published var lengthText = "32"
    @Published var countText = "5"
    @Published private(set) var tokens: [String] = []
    private(set) var length = 32
    private(set) var count = 5

    func prepare() {
        guard tokens.isEmpty else { return }
        regenerate()
    }

    func discard() {
        alphabet = .hex
        length = 32
        lengthText = "32"
        count = 5
        countText = "5"
        tokens = []
    }

    /// Keeps a half-typed length stable, then snaps an empty or out-of-range value back into 1...128.
    func normalizeLength(restoreEmpty: Bool) {
        applyNormalized(
            text: lengthText,
            applied: length,
            maximum: RandomToken.maximumLength,
            restoreEmpty: restoreEmpty
        ) { text, value in
            lengthText = text
            length = value
        }
    }

    /// Keeps a half-typed count stable, then snaps an empty or out-of-range value back into 1...20.
    func normalizeCount(restoreEmpty: Bool) {
        applyNormalized(
            text: countText,
            applied: count,
            maximum: RandomToken.maximumCount,
            restoreEmpty: restoreEmpty
        ) { text, value in
            countText = text
            count = value
        }
    }

    private func applyNormalized(
        text: String,
        applied: Int,
        maximum: Int,
        restoreEmpty: Bool,
        assign: (String, Int) -> Void
    ) {
        let next: (text: String, value: Int)
        if let raw = Int(text.filter(\.isNumber)), raw > 0 {
            let clamped = min(raw, maximum)
            next = (String(clamped), clamped)
        } else if restoreEmpty {
            next = (String(applied), applied)
        } else {
            return
        }
        let changed = next.value != applied
        if text != next.text || changed {
            assign(next.text, next.value)
        }
        if changed {
            regenerate()
        }
    }

    func regenerate() {
        tokens = RandomToken.generate(alphabet: alphabet, length: length, count: count)
    }
}

@MainActor
struct RandomTokenWorkspace: View {
    @ObservedObject var draft: RandomTokenDraft
    @State private var copiedID: String?
    @State private var hoveredIndex: Int?
    @State private var lengthEditToken = 0
    @State private var countEditToken = 0
    @FocusState private var lengthFocused: Bool
    @FocusState private var countFocused: Bool
    let localization: PluginLocalization

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            tokenList
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { draft.prepare() }
        .onChange(of: draft.alphabet) { _, _ in
            copiedID = nil
            draft.normalizeLength(restoreEmpty: true)
            draft.normalizeCount(restoreEmpty: true)
            draft.regenerate()
        }
        .onChange(of: draft.lengthText) { _, newValue in
            acceptDigits(newValue, into: \.lengthText, token: &lengthEditToken)
        }
        .onChange(of: draft.countText) { _, newValue in
            acceptDigits(newValue, into: \.countText, token: &countEditToken)
        }
        .onChange(of: lengthFocused) { _, focused in
            if !focused {
                draft.normalizeLength(restoreEmpty: true)
            }
        }
        .onChange(of: countFocused) { _, focused in
            if !focused {
                draft.normalizeCount(restoreEmpty: true)
            }
        }
        .task(id: lengthEditToken) {
            guard lengthEditToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            copiedID = nil
            draft.normalizeLength(restoreEmpty: false)
        }
        .task(id: countEditToken) {
            guard countEditToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            copiedID = nil
            draft.normalizeCount(restoreEmpty: false)
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Picker(localization.string("random.alphabet", defaultValue: "字符集"), selection: $draft.alphabet) {
                Text(localization.string("random.alphabet.hex", defaultValue: "十六进制")).tag(RandomTokenAlphabet.hex)
                Text(localization.string("random.alphabet.base64", defaultValue: "Base64")).tag(RandomTokenAlphabet.base64)
                Text(localization.string("random.alphabet.url", defaultValue: "URL Base64")).tag(RandomTokenAlphabet.base64URL)
                Text(localization.string("random.alphabet.alphanumeric", defaultValue: "字母数字")).tag(RandomTokenAlphabet.alphanumeric)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(localization.string("random.alphabet", defaultValue: "字符集"))

            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                quantityField(
                    title: localization.string("random.length", defaultValue: "长度"),
                    text: $draft.lengthText,
                    focused: $lengthFocused
                ) {
                    draft.normalizeLength(restoreEmpty: true)
                }
                quantityField(
                    title: localization.string("random.count", defaultValue: "数量"),
                    text: $draft.countText,
                    focused: $countFocused
                ) {
                    draft.normalizeCount(restoreEmpty: true)
                }
                Spacer()
                Button {
                    draft.normalizeLength(restoreEmpty: true)
                    draft.normalizeCount(restoreEmpty: true)
                    draft.regenerate()
                    copiedID = nil
                } label: {
                    Label(localization.string("random.regenerate", defaultValue: "重新生成"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("r", modifiers: .command)
                Button {
                    JWTClipboard.copy(draft.tokens.joined(separator: "\n"))
                    copiedID = "all"
                } label: {
                    Label(
                        copiedID == "all"
                            ? localization.string("copied", defaultValue: "已复制")
                            : localization.string("hash.copy.all", defaultValue: "复制全部"),
                        systemImage: copiedID == "all" ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(draft.tokens.isEmpty)
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func acceptDigits(
        _ text: String,
        into keyPath: ReferenceWritableKeyPath<RandomTokenDraft, String>,
        token: inout Int
    ) {
        let digits = String(text.filter(\.isNumber))
        if digits != text {
            draft[keyPath: keyPath] = digits
            return
        }
        token &+= 1
    }

    private func quantityField(
        title: String,
        text: Binding<String>,
        focused: FocusState<Bool>.Binding,
        submit: @escaping () -> Void
    ) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(title)
                .font(PluginTypography.body.font)
                .foregroundStyle(.secondary)
            TextField("", text: text)
                .textFieldStyle(.roundedBorder)
                .font(PluginTypography.code.font)
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .focused(focused)
                .autocorrectionDisabled()
                .accessibilityLabel(title)
                .onSubmit(submit)
        }
    }

    private var tokenList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(draft.tokens.enumerated()), id: \.offset) { index, token in
                    tokenRow(index: index, token: token)
                    if index < draft.tokens.count - 1 {
                        Divider().padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)
                    }
                }
            }
            .pluginSettingsCardBackground(.standard)
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        }
    }

    private func tokenRow(index: Int, token: String) -> some View {
        let copied = copiedID == String(index)
        let shortcut = index < 9 ? Character(String(index + 1)) : nil
        return HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Text(token)
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let shortcut {
                Text(verbatim: "⌘\(shortcut)")
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(PluginSettingsTheme.Palette.keycapBackground, in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
            }
            Button {
                JWTClipboard.copy(token)
                copiedID = String(index)
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .modifier(RandomTokenShortcut(shortcut: shortcut))
            .help(copied ? localization.string("copied", defaultValue: "已复制") : localization.string("url.copy", defaultValue: "复制"))
            .accessibilityLabel(copied ? localization.string("copied", defaultValue: "已复制") : localization.string("url.copy", defaultValue: "复制"))
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .background(hoveredIndex == index ? PluginSettingsTheme.Palette.sidebarHoverBackground : Color.clear)
        .onHover { hovering in
            if hovering {
                hoveredIndex = index
            } else if hoveredIndex == index {
                hoveredIndex = nil
            }
        }
    }
}

private struct RandomTokenShortcut: ViewModifier {
    let shortcut: Character?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let shortcut {
            content.keyboardShortcut(KeyEquivalent(shortcut), modifiers: .command)
        } else {
            content
        }
    }
}
