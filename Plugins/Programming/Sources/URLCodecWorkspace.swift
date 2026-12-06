import MacToolsPluginKit
import SwiftUI

@MainActor
final class URLCodecDraft: ObservableObject {
    enum Suggestion { case decode, address }

    let parameters = URLParameterDraft()
    @Published var input = ""
    @Published var direction: URLCodecDirection = .encode
    @Published var mode: URLCodecMode = .component
    private(set) var modeFollowsPaste = true

    var outcome: TextCodecOutcome {
        URLCodec.convert(input, mode: mode, direction: direction)
    }

    var suggestion: Suggestion? {
        guard direction == .encode else { return nil }
        if hasDecodableEscape(in: input) { return .decode }
        return mode != .uri && URLCodec.looksLikeAddress(input) ? .address : nil
    }

    var canDecodeAnotherLayer: Bool {
        outcome.text.map(canDecodeAnotherLayer(in:)) ?? false
    }

    func canDecodeAnotherLayer(in text: String) -> Bool {
        direction == .decode && hasDecodableEscape(in: text)
    }

    private func hasDecodableEscape(in text: String) -> Bool {
        guard text.utf8.count <= URLCodec.maximumBytes, URLCodec.containsPercentEscape(text),
              let decoded = URLCodec.convert(text, mode: mode, direction: .decode).text else { return false }
        return decoded != text
    }

    var endsWithNewline: Bool {
        guard let last = input.unicodeScalars.last else { return false }
        return last == "\n" || last == "\r"
    }

    func discard() {
        parameters.discard()
        input = ""
        direction = .encode
        mode = .component
        modeFollowsPaste = true
    }

    func chooseMode(_ mode: URLCodecMode) {
        modeFollowsPaste = false
        self.mode = mode
    }

    func removeTrailingNewlines() {
        var scalars = input.unicodeScalars
        while let last = scalars.last, last == "\n" || last == "\r" {
            scalars.removeLast()
        }
        input = String(scalars)
    }

    /// A paste into an empty field drops one trailing newline, decodes percent-encoding,
    /// or keeps a full address intact unless a mode was chosen by hand.
    func inputChanged(from old: String, to new: String) {
        guard old.isEmpty, !new.isEmpty else { return }
        let text = URLCodec.droppingOneTrailingNewline(new)
        if text != new {
            input = text
        }
        guard direction == .encode else { return }
        if hasDecodableEscape(in: text) {
            direction = .decode
            return
        }
        guard modeFollowsPaste else { return }
        let suggested = URLCodec.suggestedEncodeMode(text)
        if suggested != mode {
            mode = suggested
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
struct URLCodecWorkspace: View {
    @ObservedObject var draft: URLCodecDraft
    @State private var copied = false
    @State private var showsParameters = false
    let localization: PluginLocalization

    var body: some View {
        VStack(spacing: 0) {
            Picker(localization.string("mode.title", defaultValue: "模式"), selection: $showsParameters) {
                Text(localization.string("params.codec", defaultValue: "编解码")).tag(false)
                Text(localization.string("params.edit", defaultValue: "参数编辑")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            .padding(.top, 10).padding(.bottom, 6)
            if showsParameters {
                URLParameterWorkspace(draft: draft, localization: localization, parameters: draft.parameters)
            } else {
                TextCodecWorkspace(
                    kind: .url, input: $draft.input, copied: $copied, outcome: draft.outcome,
                    isEncoding: draft.direction == .encode, modeDetail: modeDetail, suggestion: suggestion,
                    localization: localization, endsWithNewline: draft.endsWithNewline,
                    removeTrailingNewlines: draft.removeTrailingNewlines, swap: draft.swap,
                    canDecodeAnotherLayer: draft.canDecodeAnotherLayer(in:),
                    decodeAnotherLayer: draft.decodeAnotherLayer
                ) {
                    pickers
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: draft.input) { old, new in
            copied = false
            draft.inputChanged(from: old, to: new)
        }
        .onChange(of: draft.mode) { _, _ in copied = false }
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
                Text(localization.string("encode", defaultValue: "编码")).tag(URLCodecDirection.encode)
                Text(localization.string("decode", defaultValue: "解码")).tag(URLCodecDirection.decode)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityLabel(localization.string("mode.title", defaultValue: "模式"))

            Picker(localization.string("url.mode", defaultValue: "编码方式"), selection: Binding(
                get: { draft.mode },
                set: { draft.chooseMode($0) }
            )) {
                Text(localization.string("url.mode.component", defaultValue: "参数")).tag(URLCodecMode.component)
                Text(localization.string("url.mode.form", defaultValue: "表单")).tag(URLCodecMode.form)
                Text(localization.string("url.mode.uri", defaultValue: "网址")).tag(URLCodecMode.uri)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityLabel(localization.string("url.mode", defaultValue: "编码方式"))
            .help(modeDetail)
        }
    }

    private var modeDetail: String {
        switch (draft.direction, draft.mode) {
        case (.encode, .component):
            return localization.string(
                "url.detail.component.encode",
                defaultValue: "编码一个参数值。空格变为 %20。"
            )
        case (.encode, .form):
            return localization.string(
                "url.detail.form.encode",
                defaultValue: "编码一个表单字段。空格变为 +。"
            )
        case (.encode, .uri):
            return localization.string(
                "url.detail.uri.encode",
                defaultValue: "编码整段网址，并保留 ://、?、&、= 和 #。"
            )
        case (.decode, .form):
            return localization.string(
                "url.detail.form.decode",
                defaultValue: "解码表单字段。加号和 %20 都会变成空格。"
            )
        case (.decode, _):
            return localization.string(
                "url.detail.percent.decode",
                defaultValue: "解码百分号编码。加号保持不变。"
            )
        }
    }

    private var suggestion: TextCodecSuggestion? {
        switch draft.suggestion {
        case .decode:
            TextCodecSuggestion(
                symbol: "percent",
                text: localization.string("url.suggest", defaultValue: "这段文本含有百分号编码"),
                actionTitle: localization.string("url.suggest.action", defaultValue: "改为解码"),
                action: { draft.direction = .decode }
            )
        case .address:
            TextCodecSuggestion(
                symbol: "percent",
                text: localization.string("url.suggest.address", defaultValue: "这段文本像是完整网址"),
                actionTitle: localization.string("url.suggest.address.action", defaultValue: "按网址编码"),
                action: { draft.chooseMode(.uri) }
            )
        case nil:
            nil
        }
    }
}
