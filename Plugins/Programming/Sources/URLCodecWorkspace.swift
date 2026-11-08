import AppKit
import MacToolsPluginKit
import SwiftUI

@MainActor
final class URLCodecDraft: ObservableObject {
    let parameters = URLParameterDraft()
    @Published var input = ""
    @Published var direction: URLCodecDirection = .encode
    @Published var mode: URLCodecMode = .component
    private(set) var modeFollowsPaste = true

    var outcome: URLCodecOutcome {
        URLCodec.convert(input, mode: mode, direction: direction)
    }

    var suggestsDecode: Bool {
        guard direction == .encode, URLCodec.containsPercentEscape(input) else { return false }
        guard case .value(let decoded) = URLCodec.convert(input, mode: mode, direction: .decode) else { return false }
        return decoded != input
    }

    var suggestsAddress: Bool {
        guard direction == .encode, mode != .uri, !suggestsDecode else { return false }
        return URLCodec.looksLikeAddress(input)
    }

    var canDecodeAnotherLayer: Bool {
        guard direction == .decode, case .value(let text) = outcome else { return false }
        guard URLCodec.containsPercentEscape(text) else { return false }
        guard case .value(let decoded) = URLCodec.convert(text, mode: mode, direction: .decode) else { return false }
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
        if URLCodec.containsPercentEscape(text),
           case .value(let decoded) = URLCodec.convert(text, mode: mode, direction: .decode),
           decoded != text {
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
        guard canDecodeAnotherLayer, case .value(let output) = outcome else { return }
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
                toolbar
                Divider()
                VSplitView {
                    inputPane
                        .frame(minHeight: 160)
                    outputPane(draft.outcome)
                        .frame(minHeight: 160)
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

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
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

                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                swapButton
            }
            Text(modeDetail)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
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

    private var inputPane: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                paneTitle(
                    localization.string("url.input", defaultValue: "文本"),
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
                    text: localization.string("url.suggest", defaultValue: "这段文本含有百分号编码"),
                    actionTitle: localization.string("url.suggest.action", defaultValue: "改为解码"),
                    action: { draft.direction = .decode }
                )
            } else if draft.suggestsAddress {
                suggestion(
                    text: localization.string("url.suggest.address", defaultValue: "这段文本像是完整网址"),
                    actionTitle: localization.string("url.suggest.address.action", defaultValue: "按网址编码"),
                    action: { draft.chooseMode(.uri) }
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
            Image(systemName: "percent")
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

    private func outputPane(_ outcome: URLCodecOutcome) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                paneTitle(
                    localization.string("url.output", defaultValue: "结果"),
                    stats: outputStats(outcome)
                )
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                if draft.canDecodeAnotherLayer {
                    Button(action: draft.decodeAnotherLayer) {
                        Label(
                            localization.string("url.again", defaultValue: "再解一层"),
                            systemImage: "arrow.turn.down.right"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help(localization.string("url.again", defaultValue: "再解一层"))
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
    private func outputBody(_ outcome: URLCodecOutcome) -> some View {
        switch outcome {
        case .empty:
            editor(
                text: .constant(""),
                isEditable: false,
                placeholder: localization.string("url.output.placeholder", defaultValue: "结果会显示在这里"),
                accessibilityLabel: localization.string("url.output", defaultValue: "结果")
            )
        case .value(let text):
            editor(
                text: .constant(text),
                isEditable: false,
                placeholder: "",
                accessibilityLabel: localization.string("url.output", defaultValue: "结果")
            )
        case .invalid:
            status(
                symbol: "exclamationmark.triangle",
                tint: AnyShapeStyle(.red),
                title: localization.string("url.error.invalid", defaultValue: "有无法解码的百分号编码"),
                description: localization.string(
                    "url.error.invalid.hint",
                    defaultValue: "百分号后需要两位十六进制数，并且能组成有效的 UTF-8 文本。"
                )
            )
        case .tooLarge:
            status(
                symbol: "exclamationmark.triangle",
                tint: AnyShapeStyle(.red),
                title: localization.string("url.limit", defaultValue: "文本超过 1 MB"),
                description: localization.string("url.limit.description", defaultValue: "缩短文本后即可编解码。")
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
            URLTextEditor(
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
        let enabled = draft.outputText != nil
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

    private func copyButton(_ outcome: URLCodecOutcome) -> some View {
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
            return localization.string("url.input.placeholder.encode", defaultValue: "输入或粘贴要编码的文本")
        case .decode:
            return localization.string("url.input.placeholder.decode", defaultValue: "输入或粘贴要解码的文本")
        }
    }

    private func outputStats(_ outcome: URLCodecOutcome) -> String? {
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

private extension URLCodecDraft {
    var outputText: String? {
        guard case .value(let text) = outcome else { return nil }
        return text
    }
}

private struct URLTextEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = NSTextView()
        editor.isRichText = false
        editor.isEditable = isEditable
        editor.isSelectable = true
        editor.allowsUndo = isEditable
        if !isEditable {
            editor.insertionPointColor = .clear
        }
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.enabledTextCheckingTypes = 0
        editor.baseWritingDirection = .leftToRight
        editor.font = PluginTypography.code.nsFont
        editor.textColor = .textColor
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.lineBreakMode = .byCharWrapping
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        editor.string = text

        let scroll = URLEditorScrollView()
        scroll.focusesOnAppear = isEditable
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let editor = view.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        editor.isEditable = isEditable
        editor.setAccessibilityLabel(accessibilityLabel)
        let font = PluginTypography.code.nsFont
        if editor.font != font {
            editor.font = font
        }
        editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        guard !editor.hasMarkedText(), editor.string != text else { return }
        context.coordinator.isUpdating = true
        editor.string = text
        context.coordinator.isUpdating = false
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var isUpdating = false

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let editor = notification.object as? NSTextView, editor.isEditable else { return }
            let limited = URLCodec.limited(editor.string)
            if limited != editor.string {
                isUpdating = true
                editor.string = limited
                editor.setSelectedRange(NSRange(location: (limited as NSString).length, length: 0))
                isUpdating = false
            }
            text.wrappedValue = limited
        }
    }
}

private final class URLEditorScrollView: NSScrollView {
    var focusesOnAppear = false
    private var didFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesOnAppear, !didFocus, let window, let editor = documentView else { return }
        didFocus = true
        window.initialFirstResponder = editor
        DispatchQueue.main.async { [weak window, weak editor] in
            guard let window, let editor, editor.window === window else { return }
            window.makeFirstResponder(editor)
        }
    }
}
