import AppKit
import MacToolsPluginKit
import SwiftUI

@MainActor
final class TextHashDraft: ObservableObject {
    @Published var input = ""
    @Published var format = TextHashFormat.hexadecimal
    @Published var uppercase = false
    @Published var expected = ""

    var endsWithNewline: Bool {
        input.hasSuffix("\n") || input.hasSuffix("\r")
    }

    func removeTrailingNewlines() {
        while input.hasSuffix("\n") || input.hasSuffix("\r") {
            input.removeLast()
        }
    }

    func discard() {
        input = ""
        format = .hexadecimal
        uppercase = false
        expected = ""
    }
}

@MainActor
struct TextHashWorkspace: View {
    @ObservedObject var draft: TextHashDraft
    @State private var copiedID: String?
    @State private var hoveredID: String?
    @State private var largeOutcome: TextHashOutcome?
    @State private var hashTask: Task<Void, Never>?
    let localization: PluginLocalization

    private var display: Display {
        let text = draft.input
        guard !text.isEmpty else { return .empty }
        guard text.utf8.count <= TextHash.maximumBytes else { return .tooLarge }
        if text.utf8.count <= Self.synchronousByteLimit {
            guard case .value(let result) = TextHash.compute(text) else { return .empty }
            return .value(result)
        }
        if case .value(let result) = largeOutcome {
            return .value(result)
        }
        return .computing
    }

    var body: some View {
        VStack(spacing: 0) {
            editor
            switch display {
            case .empty:
                emptyState
            case .tooLarge:
                status(
                    symbol: "exclamationmark.triangle",
                    tint: AnyShapeStyle(.red),
                    title: localization.string("hash.limit", defaultValue: "文本超过 1 MB"),
                    description: localization.string("hash.limit.description", defaultValue: "缩短文本后即可计算。")
                )
            case .computing:
                ProgressView(localization.string("hash.computing", defaultValue: "正在计算…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .value(let result):
                resultList(result)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: draft.input) { _, _ in
            copiedID = nil
            scheduleLargeHash()
        }
        .onChange(of: draft.format) { _, _ in copiedID = nil }
        .onChange(of: draft.uppercase) { _, _ in copiedID = nil }
        .onDisappear { hashTask?.cancel() }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            ZStack(alignment: .topLeading) {
                if draft.input.isEmpty {
                    Text(localization.string("hash.input.placeholder", defaultValue: "输入或粘贴文本"))
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                PlainHashEditor(
                    text: $draft.input,
                    accessibilityLabel: localization.string("hash.input.placeholder", defaultValue: "输入或粘贴文本")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 132)
            .pluginSettingsCardBackground(.recessed)

            if !draft.input.isEmpty {
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    Text(stats)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                    if draft.endsWithNewline {
                        borderlessButton(
                            localization.string("hash.trimNewline", defaultValue: "去掉末尾换行"),
                            systemImage: "delete.left"
                        ) {
                            draft.removeTrailingNewlines()
                        }
                    }
                    borderlessButton(
                        localization.string("hash.clear", defaultValue: "清除"),
                        systemImage: "xmark"
                    ) {
                        draft.input = ""
                    }
                }
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.top, PluginSettingsTheme.Spacing.rowVertical)
        .padding(.bottom, draft.input.isEmpty ? 0 : PluginSettingsTheme.Spacing.sectionHeaderContent)
    }

    private var stats: String {
        localization.format(
            "hash.stats",
            defaultValue: "%lld 个字符 · UTF-8 %lld 字节",
            Int64(draft.input.count),
            Int64(draft.input.utf8.count)
        )
    }

    private var emptyState: some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Image(systemName: "number")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Circle())
            Text(localization.string("hash.empty.title", defaultValue: "计算文本哈希"))
                .font(PluginTypography.sectionTitle.font)
            Text(localization.string(
                "hash.empty.description",
                defaultValue: "输入后即时显示 MD5、SHA、SHA-3 和 RIPEMD-160。计算只在这台 Mac 上进行。"
            ))
            .font(PluginTypography.detail.font)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            Text(description)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func resultList(_ result: TextHashResult) -> some View {
        let verification = TextHash.verify(expected: draft.expected, result: result)
        return ScrollView {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                controls(result)
                verifyField(verification)
                VStack(spacing: 0) {
                    ForEach(Array(result.digests.enumerated()), id: \.element.id) { index, digest in
                        digestRow(digest, matched: verification.matchID == digest.algorithm)
                        if index < result.digests.count - 1 {
                            Divider().padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)
                        }
                    }
                }
                .pluginSettingsCardBackground(.standard)
                Label(
                    localization.string("hash.note", defaultValue: "MD5 和 SHA-1 适合校验，不适合保存密码。"),
                    systemImage: "info.circle"
                )
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func controls(_ result: TextHashResult) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Picker(localization.string("hash.format", defaultValue: "格式"), selection: $draft.format) {
                Text(localization.string("hash.format.hex", defaultValue: "十六进制")).tag(TextHashFormat.hexadecimal)
                Text(localization.string("hash.format.base64", defaultValue: "Base64")).tag(TextHashFormat.base64)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(localization.string("hash.format", defaultValue: "格式"))

            if draft.format == .hexadecimal {
                Picker(localization.string("hash.case", defaultValue: "大小写"), selection: $draft.uppercase) {
                    Text(localization.string("hash.case.lower", defaultValue: "小写")).tag(false)
                    Text(localization.string("hash.case.upper", defaultValue: "大写")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(localization.string("hash.case", defaultValue: "大小写"))
            }

            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            copyAllButton(result)
        }
    }

    private func copyAllButton(_ result: TextHashResult) -> some View {
        let copied = copiedID == "all"
        let title = localization.string("hash.copy.all", defaultValue: "复制全部")
        return Button {
            copy(result.report(format: draft.format, uppercase: draft.uppercase), id: "all")
        } label: {
            Label(
                copied ? localization.string("copied", defaultValue: "已复制") : title,
                systemImage: copied ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .keyboardShortcut(.return, modifiers: .command)
        .help(copied ? localization.string("copied", defaultValue: "已复制") : title)
        .accessibilityLabel(copied ? localization.string("copied", defaultValue: "已复制") : title)
    }

    private func verifyField(_ verification: TextHashVerification) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Image(systemName: verification.symbol)
                    .foregroundStyle(verification.tint)
                    .frame(width: 16)
                TextField(
                    "",
                    text: $draft.expected,
                    prompt: Text(localization.string("hash.verify.placeholder", defaultValue: "粘贴哈希进行校验"))
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                )
                .textFieldStyle(.plain)
                .font(PluginTypography.code.font)
                .autocorrectionDisabled()
                .accessibilityLabel(localization.string("hash.verify.placeholder", defaultValue: "粘贴哈希进行校验"))
                if !draft.expected.isEmpty {
                    Button {
                        draft.expected = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localization.string("hash.clear", defaultValue: "清除"))
                }
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
            .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
            .background(PluginSettingsTheme.Palette.fieldBackground, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(verification.border, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }

            if let message = verificationMessage(verification) {
                Text(message)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(verification.tint)
                    .padding(.leading, 4)
            }
        }
    }

    private func verificationMessage(_ verification: TextHashVerification) -> String? {
        switch verification {
        case .idle:
            nil
        case .invalid:
            localization.string("hash.verify.invalid", defaultValue: "这不像哈希值")
        case .mismatch:
            localization.string("hash.verify.mismatch", defaultValue: "和当前文本不一致")
        case .match(let algorithm):
            localization.format("hash.verify.match", defaultValue: "匹配 %@", algorithm.title)
        }
    }

    private func digestRow(_ digest: TextHashDigest, matched: Bool) -> some View {
        let value = digest.text(format: draft.format, uppercase: draft.uppercase)
        let copied = copiedID == digest.id
        return HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                HStack(spacing: 6) {
                    Text(digest.algorithm.title)
                        .font(PluginTypography.body.font)
                    Text(verbatim: "\(digest.algorithm.bitLength) bit")
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.tertiary)
                    if matched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(PluginTypography.caption.font)
                            .foregroundStyle(.green)
                            .accessibilityLabel(localization.format(
                                "hash.verify.match", defaultValue: "匹配 %@", digest.algorithm.title
                            ))
                    }
                }
                SelectableHashText(text: value)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            shortcutBadge(digest.algorithm.shortcut)
            Button {
                copy(value, id: digest.id)
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .keyboardShortcut(KeyEquivalent(digest.algorithm.shortcut), modifiers: .command)
            .help(copied
                ? localization.string("copied", defaultValue: "已复制")
                : localization.format("hash.copy.row", defaultValue: "复制 %@", digest.algorithm.title))
            .accessibilityLabel(copied
                ? localization.string("copied", defaultValue: "已复制")
                : localization.format("hash.copy.row", defaultValue: "复制 %@", digest.algorithm.title))
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.interactiveRowVertical)
        .background(rowBackground(id: digest.id, matched: matched))
        .onHover { hovering in
            if hovering {
                hoveredID = digest.id
            } else if hoveredID == digest.id {
                hoveredID = nil
            }
        }
    }

    private func rowBackground(id: String, matched: Bool) -> Color {
        if matched { return Color.green.opacity(0.12) }
        if hoveredID == id { return PluginSettingsTheme.Palette.sidebarHoverBackground }
        return .clear
    }

    private func shortcutBadge(_ shortcut: Character) -> some View {
        Text(verbatim: "⌘\(shortcut)")
            .font(PluginTypography.caption.font)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(PluginSettingsTheme.Palette.keycapBackground, in: RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }
            .accessibilityHidden(true)
    }

    private func borderlessButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(.secondary)
    }

    private func copy(_ value: String, id: String) {
        JWTClipboard.copy(value)
        copiedID = id
    }

    private func scheduleLargeHash() {
        hashTask?.cancel()
        let text = draft.input
        guard text.utf8.count > Self.synchronousByteLimit, text.utf8.count <= TextHash.maximumBytes else {
            largeOutcome = nil
            return
        }
        largeOutcome = nil
        hashTask = Task {
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            let computed = await Task.detached(priority: .userInitiated) {
                TextHash.compute(text)
            }.value
            guard !Task.isCancelled else { return }
            largeOutcome = computed
        }
    }

    private static let synchronousByteLimit = 32_768

    private enum Display: Equatable {
        case empty
        case tooLarge
        case computing
        case value(TextHashResult)
    }
}

private extension TextHashVerification {
    var matchID: TextHashAlgorithm? {
        guard case .match(let algorithm) = self else { return nil }
        return algorithm
    }

    var symbol: String {
        switch self {
        case .match: "checkmark.circle.fill"
        case .mismatch, .invalid: "exclamationmark.circle"
        case .idle: "text.magnifyingglass"
        }
    }

    var tint: AnyShapeStyle {
        switch self {
        case .match: AnyShapeStyle(.green)
        case .mismatch, .invalid: AnyShapeStyle(.orange)
        case .idle: AnyShapeStyle(.secondary)
        }
    }

    var border: Color {
        switch self {
        case .match: Color.green.opacity(0.45)
        case .mismatch, .invalid: Color.orange.opacity(0.45)
        case .idle: PluginSettingsTheme.Palette.cardBorder
        }
    }
}

private struct SelectableHashText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> HashTextField {
        let field = HashTextField()
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: HashTextField, context: Context) {
        if field.stringValue != text {
            field.stringValue = text
        }
        field.font = PluginTypography.code.nsFont
        field.textColor = .labelColor
    }
}

private final class HashTextField: NSTextField {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        isSelectable = true
        isBezeled = false
        drawsBackground = false
        lineBreakMode = .byCharWrapping
        maximumNumberOfLines = 0
        cell?.wraps = true
        cell?.isScrollable = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        if preferredMaxLayoutWidth != bounds.width {
            preferredMaxLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
        super.layout()
    }

    override var intrinsicContentSize: NSSize {
        let width = preferredMaxLayoutWidth > 1 ? preferredMaxLayoutWidth : 480
        guard let cell else { return super.intrinsicContentSize }
        let height = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height
        return NSSize(width: NSView.noIntrinsicMetric, height: max(height, font?.boundingRectForFont.height ?? 18))
    }
}

private struct PlainHashEditor: NSViewRepresentable {
    @Binding var text: String
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = NSTextView()
        editor.isRichText = false
        editor.isEditable = true
        editor.isSelectable = true
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.baseWritingDirection = .leftToRight
        editor.font = PluginTypography.code.nsFont
        editor.textColor = .textColor
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = context.coordinator
        editor.string = text

        let scroll = HashFocusScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let editor = view.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        editor.setAccessibilityLabel(accessibilityLabel)
        let font = PluginTypography.code.nsFont
        if editor.font != font {
            editor.font = font
        }
        editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        guard !editor.hasMarkedText(), editor.string != text else { return }
        context.coordinator.isUpdating = true
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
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
            guard !isUpdating, let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
        }
    }
}

private final class HashFocusScrollView: NSScrollView {
    private var didFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !didFocus, let window, let editor = documentView else { return }
        didFocus = true
        window.initialFirstResponder = editor
        DispatchQueue.main.async { [weak window, weak editor] in
            guard let window, let editor, editor.window === window else { return }
            window.makeFirstResponder(editor)
        }
    }
}
