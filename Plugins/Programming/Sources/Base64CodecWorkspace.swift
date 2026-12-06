import MacToolsPluginKit
import SwiftUI

@MainActor
final class Base64CodecDraft: ObservableObject {
    @Published var input = ""
    @Published var direction: Base64Direction = .encode
    @Published var alphabet: Base64Alphabet = .standard

    var outcome: TextCodecOutcome {
        Base64Codec.convert(input, alphabet: alphabet, direction: direction)
    }

    var suggestsDecode: Bool {
        guard direction == .encode else { return false }
        if Base64Codec.looksLikeEncoded(input, alphabet: alphabet) { return true }
        return Base64Codec.looksLikeEncoded(input, alphabet: alphabet == .standard ? .url : .standard)
    }

    func canDecodeAnotherLayer(in text: String) -> Bool {
        guard direction == .decode else { return false }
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
        guard let output = outcome.text, canDecodeAnotherLayer(in: output) else { return }
        input = output
    }
}

@MainActor
struct Base64CodecWorkspace: View {
    @ObservedObject var draft: Base64CodecDraft
    @State private var copied = false
    let localization: PluginLocalization

    var body: some View {
        TextCodecWorkspace(
            kind: .base64, input: $draft.input, copied: $copied, outcome: draft.outcome,
            isEncoding: draft.direction == .encode, modeDetail: detail, suggestion: suggestion,
            localization: localization, endsWithNewline: draft.endsWithNewline,
            removeTrailingNewlines: draft.removeTrailingNewlines, swap: draft.swap,
            canDecodeAnotherLayer: draft.canDecodeAnotherLayer(in:),
            decodeAnotherLayer: draft.decodeAnotherLayer
        ) {
            pickers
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

    private var pickers: some View {
        Group {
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
        }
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

    private var suggestion: TextCodecSuggestion? {
        guard draft.suggestsDecode else { return nil }
        return TextCodecSuggestion(
            symbol: "textformat",
            text: localization.string("base64.suggest", defaultValue: "这段文本像是 Base64"),
            actionTitle: localization.string("base64.suggest.action", defaultValue: "改为解码"),
            action: { draft.direction = .decode }
        )
    }
}
