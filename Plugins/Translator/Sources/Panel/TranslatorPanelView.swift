import SwiftUI
import MacToolsPluginKit

@MainActor
final class TranslatorPanelModel: ObservableObject {
    @Published var snapshot: TranslatorPanelSnapshot = .idle
    @Published var isPinned = false
}

/// Keeps the SwiftUI view tree alive and lets SwiftUI diff updates when `model.snapshot` changes.
/// This avoids rebuilding the NSHostingView for every snapshot and losing scroll position or text selection.
struct TranslatorPanelHostView: View {
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    @ObservedObject var model: TranslatorPanelModel
    let localization: PluginLocalization
    let onHeightChange: (CGFloat) -> Void
    let onAction: (TranslatorPanelAction) -> Void

    init(
        model: TranslatorPanelModel, localization: PluginLocalization,
        onHeightChange: @escaping (CGFloat) -> Void, onAction: @escaping (TranslatorPanelAction) -> Void
    ) {
        self.model = model
        self.localization = localization
        self.onHeightChange = onHeightChange
        self.onAction = onAction
    }

    var body: some View {
        let _ = runtimeLocale.revision
        let locale = runtimeLocale.locale
        TranslatorPanelView(snapshot: model.snapshot, isPinned: model.isPinned, localization: localization,
                            onHeightChange: onHeightChange, onAction: onAction)
            .environment(\.locale, locale)
            .environment(\.layoutDirection, locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
    }
}

struct TranslatorPanelView: View {
    @Environment(\.locale) private var locale
    @State private var draft = ""
    @State private var showsEditor = true
    @State private var editorFocusID: UUID?
    @State private var sourceLanguage: TranslatorLanguage?
    @State private var targetLanguage: TranslatorLanguage?
    @State private var expandedProviders: [String: Bool] = [:]
    @State private var lookupTerm: String?
    @State private var lookupDefinition: String?
    @State private var isLookingUp = false
    let snapshot: TranslatorPanelSnapshot
    let isPinned: Bool
    let localization: PluginLocalization
    let onHeightChange: (CGFloat) -> Void
    let onAction: (TranslatorPanelAction) -> Void

    init(
        snapshot: TranslatorPanelSnapshot,
        isPinned: Bool = false,
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        onHeightChange: @escaping (CGFloat) -> Void = { _ in },
        onAction: @escaping (TranslatorPanelAction) -> Void
    ) {
        self.snapshot = snapshot
        self.isPinned = isPinned
        self.localization = localization
        self.onHeightChange = onHeightChange
        self.onAction = onAction
    }

    var body: some View {
        let _ = locale
        let presentation = presentation
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                windowToolbar
                if showsEditor { sourceEditor }
                languageRow
            }
            .fixedSize(horizontal: false, vertical: true)
            .reportsTranslatorHeight()

            if presentation.tip != nil || lookupTerm != nil || !presentation.providerRows.isEmpty {
                results(presentation)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(TranslatorHeightKey.self) { height in
            onHeightChange(height + 20)
        }
        .onChange(of: snapshot.sourceText) { previous, text in
            if snapshot.querySource != .input, previous == nil, draft.isEmpty { draft = text ?? "" }
        }
        .onChange(of: snapshot.queryID, initial: true) { _, _ in
            draft = snapshot.sourceText ?? ""
            sourceLanguage = nil
            targetLanguage = nil
            expandedProviders.removeAll()
            lookupTerm = nil
            showsEditor = true
            editorFocusID = snapshot.querySource == .input ? snapshot.queryID : nil
        }
        .onChange(of: draft) { _, text in
            if TranslatorDictionary.term(from: text) != lookupTerm { lookupTerm = nil }
        }
        .onChange(of: snapshot.phase) { _, phase in
            if phase == .translating { expandedProviders.removeAll() }
        }
        .task(id: lookupTerm) {
            guard let lookupTerm else { return }
            let definition = await TranslatorDictionary.definition(for: lookupTerm)
            guard !Task.isCancelled, self.lookupTerm == lookupTerm else { return }
            lookupDefinition = definition
            isLookingUp = false
        }
    }

    private var presentation: TranslatorPanelPresentation {
        TranslatorPanelPresentation(snapshot: snapshot, localization: localization)
    }

    private var windowToolbar: some View {
        HStack(spacing: 4) {
            toolbarButton(
                isPinned ? "pin.fill" : "pin",
                title: isPinned
                    ? localization.string("panel.window.unpin", defaultValue: "取消固定窗口")
                    : localization.string("panel.window.pin", defaultValue: "固定窗口"),
                shortcut: "⌘P", alignment: .leading
            ) { onAction(.togglePin) }
                .keyboardShortcut("p", modifiers: .command)
            Spacer(minLength: 0)
            if !showsEditor {
                toolbarButton(
                    "arrow.turn.down.left", title: localization.string("panel.translate", defaultValue: "翻译"),
                    shortcut: "⌘R", isDisabled: !canSubmit, action: submit
                )
                .keyboardShortcut("r", modifiers: .command)
            }
            toolbarButton(
                "viewfinder",
                title: localization.string("shortcut.screenshotTranslation.title", defaultValue: "截图翻译"),
                isDisabled: snapshot.phase == .capturing
            ) { onAction(.captureScreenshot) }
            toolbarButton(
                "clipboard", title: localization.string("panel.clipboard", defaultValue: "剪贴板翻译"),
                isDisabled: snapshot.phase == .capturing, action: translateClipboard
            )
            toolbarButton(
                showsEditor ? "rectangle.tophalf.inset.filled" : "rectangle",
                title: showsEditor
                    ? localization.string("panel.editor.hide", defaultValue: "隐藏输入框")
                    : localization.string("panel.editor.show", defaultValue: "显示输入框")
            ) {
                showsEditor.toggle()
                if showsEditor { editorFocusID = UUID() }
            }
            toolbarButton("gearshape", title: localization.string("panel.settingsHelp", defaultValue: "设置")) {
                onAction(.openSettings)
            }
            toolbarButton(
                "xmark", title: localization.string("panel.closeHelp", defaultValue: "关闭"),
                shortcut: "⌘W"
            ) { onAction(.close) }
                .keyboardShortcut("w", modifiers: .command)
        }
        .foregroundStyle(.secondary)
        .frame(height: 26)
        .zIndex(1)
    }

    private func toolbarButton(
        _ systemName: String, title: String, shortcut: String? = nil,
        alignment: HorizontalAlignment = .trailing, isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        symbolButton(systemName, title: title, action: action)
            .disabled(isDisabled)
            .modifier(TranslatorToolbarHelp(title: title, shortcut: shortcut, alignment: alignment))
    }

    private func translateClipboard() {
        guard !isComposingText else { return }
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            NSSound.beep()
            return
        }
        showsEditor = true
        draft = text
        submit()
    }

    private var sourceEditor: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                TranslatorSourceEditor(
                    text: $draft,
                    label: localization.string("panel.editor.label", defaultValue: "原文"),
                    isEditable: snapshot.phase != .capturing,
                    focusID: snapshot.phase == .capturing ? nil : editorFocusID,
                    onSubmit: submit,
                    onClose: { onAction(.close) }
                )
                if draft.isEmpty {
                    Text(sourcePlaceholder)
                        .font(PluginTypography.body.font)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 13)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 8) {
                sourceIconButton(
                    "speaker.wave.2",
                    help: localization.string("panel.source.speakHelp", defaultValue: "朗读原文"),
                    action: .speakSource(draft, language: sourceLanguage),
                    isDisabled: !canSubmit
                )
                sourceIconButton(
                    "doc.on.doc",
                    help: localization.string("panel.source.copyHelp", defaultValue: "复制原文"),
                    action: .copySource(draft),
                    isDisabled: !canSubmit
                )
                iconButton("book", help: dictionaryTitle, action: lookUp)
                    .disabled(!canSubmit || TranslatorDictionary.term(from: draft) == nil)
                if sourceLanguage == nil, let language = snapshot.languageSelection?.source,
                   snapshot.sourceText == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
                    detectedLanguage(language)
                }
                Spacer(minLength: 0)
                Button(action: submit) {
                    Text(localization.string("panel.translate", defaultValue: "翻译"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!canSubmit)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .frame(height: 36)
        }
        .frame(height: 98)
        .background(panelCardColor, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func detectedLanguage(_ language: TranslatorLanguage) -> some View {
        let title = localization.format(
            "panel.language.detected", defaultValue: "识别为 %@", language.displayName(localization: localization)
        )
        return Menu {
            languageOptions(automaticTitle: automaticSourceTitle, selection: $sourceLanguage)
        } label: {
            Text(title)
                .font(PluginTypography.detail.font)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(title)
    }

    private var automaticSourceTitle: String {
        localization.string("language.automatic", defaultValue: "自动检测")
    }

    private var languageRow: some View {
        HStack(spacing: 8) {
            languagePicker(
                title: localization.string("panel.editor.label", defaultValue: "原文"),
                automaticTitle: automaticSourceTitle,
                selection: $sourceLanguage
            )
            iconButton("arrow.left.arrow.right", help: swapTitle, action: swapLanguages)
                .disabled(resolvedSource == nil || resolvedTarget == nil || resolvedSource == resolvedTarget)
            languagePicker(
                title: localization.string("panel.target.label", defaultValue: "译文"),
                automaticTitle: localization.string("language.automaticTarget", defaultValue: "自动选择"),
                selection: $targetLanguage
            )
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(panelCardColor, in: RoundedRectangle(cornerRadius: 8))
    }

    private func languagePicker(
        title: String, automaticTitle: String, selection: Binding<TranslatorLanguage?>
    ) -> some View {
        let displayedLanguage = selection.wrappedValue?.displayName(localization: localization) ?? automaticTitle
        return Menu {
            languageOptions(automaticTitle: automaticTitle, selection: selection)
        } label: {
            Text(displayedLanguage)
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(displayedLanguage))
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func languageOptions(automaticTitle: String, selection: Binding<TranslatorLanguage?>) -> some View {
        languageOption(automaticTitle, language: nil, selection: selection)
        Divider()
        ForEach(TranslatorLanguage.allCases) { language in
            languageOption(language.displayName(localization: localization), language: language, selection: selection)
        }
    }

    private func languageOption(
        _ title: String, language: TranslatorLanguage?, selection: Binding<TranslatorLanguage?>
    ) -> some View {
        Button {
            selection.wrappedValue = language
        } label: {
            if language == selection.wrappedValue {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var sourcePlaceholder: String {
        switch snapshot.captureStage {
        case .selectedText: localization.string("panel.sourcePlaceholder.capturing", defaultValue: "正在获取选中文本…")
        case .screenshotRegion: localization.string("panel.sourcePlaceholder.screenshotRegion", defaultValue: "请框选截图区域")
        case .ocr: localization.string("panel.sourcePlaceholder.ocr", defaultValue: "正在识别文字…")
        case nil: localization.string("panel.editor.placeholder", defaultValue: "输入或粘贴要翻译的文字")
        }
    }

    private var swapTitle: String {
        localization.string("panel.language.swap", defaultValue: "交换语言")
    }

    private var resolvedSource: TranslatorLanguage? { sourceLanguage ?? snapshot.languageSelection?.source }
    private var resolvedTarget: TranslatorLanguage? { targetLanguage ?? snapshot.languageSelection?.target }

    private var canSubmit: Bool {
        snapshot.phase != .capturing && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isComposingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    private func submit() {
        guard canSubmit, !isComposingText else { return }
        onAction(.submit(draft, source: sourceLanguage, target: targetLanguage))
    }

    private func swapLanguages() {
        guard let source = resolvedSource, let target = resolvedTarget, source != target else { return }
        sourceLanguage = target
        targetLanguage = source
    }

    private func tipCard(_ tip: TranslatorPanelPresentation.Tip) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: PluginSystemImage.resolvedName(tip.systemImage))
                    .font(.system(size: 15, weight: .semibold))
                    .symbolRenderingMode(.multicolor)
                Text(tip.title)
                    .font(PluginTypography.sectionTitle.font)
            }
            Text(tip.message)
                .font(PluginTypography.body.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onAction(.openSettings)
            } label: {
                Label(tip.actionTitle, systemImage: "questionmark.bubble")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.accentColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(panelCardColor, in: RoundedRectangle(cornerRadius: 8))
    }

    private func results(_ presentation: TranslatorPanelPresentation) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                if let tip = presentation.tip { tipCard(tip) }
                if lookupTerm != nil { dictionaryResult }
                ForEach(presentation.providerRows) { row in
                    providerRow(row)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .reportsTranslatorHeight(extra: 8)
        }
        .scrollIndicators(.automatic)
        .frame(minHeight: 1)
    }

    private var dictionaryTitle: String {
        localization.string("panel.dictionary.title", defaultValue: "词典")
    }

    private func lookUp() {
        guard canSubmit, let term = TranslatorDictionary.term(from: draft), term != lookupTerm,
              !isComposingText else { return }
        isLookingUp = true
        lookupDefinition = nil
        lookupTerm = term
    }

    private var dictionaryResult: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(dictionaryTitle, systemImage: "book")
                .font(PluginTypography.sectionTitle.font)
                .accessibilityAddTraits(.isHeader)
            if isLookingUp {
                ProgressView().controlSize(.small)
            } else if let lookupDefinition {
                Text(lookupDefinition).textSelection(.enabled)
            } else {
                Text(localization.string("panel.dictionary.noDefinition", defaultValue: "未找到释义。可在 macOS「词典」中启用更多词典。"))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelCardColor, in: RoundedRectangle(cornerRadius: 8))
    }

    private func providerRow(_ row: TranslatorPanelPresentation.ProviderRow) -> some View {
        let isExpanded = expandedProviders[row.id] ?? row.isExpanded
        return VStack(spacing: 0) {
            Button {
                expandedProviders[row.id] = !isExpanded
            } label: {
                HStack(spacing: 10) {
                    providerSymbol(row)
                    Text(row.title)
                        .font(PluginTypography.body.font.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    if row.isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(row.bodyText)
                        .font(.body)
                        .foregroundStyle(row.isError ? .red : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    HStack(spacing: 8) {
                        sourceIconButton(
                            "speaker.wave.2",
                            help: localization.string("panel.result.speakHelp", defaultValue: "朗读译文"),
                            action: row.id == "placeholder" ? .speakTranslation : .speakProviderTranslation(row.id),
                            isDisabled: row.bodyText.isEmpty || row.isError
                        )
                        sourceIconButton(
                            "doc.on.doc",
                            help: localization.format(
                                "panel.result.copyProviderHelpFormat",
                                defaultValue: "复制%@译文",
                                row.title
                            ),
                            action: row.id == "placeholder" ? .copyTranslation : .copyProviderTranslation(row.id),
                            isDisabled: !row.canCopy
                        )
                        if row.isError {
                            sourceIconButton(
                                "arrow.clockwise",
                                help: localization.string("panel.retryHelp", defaultValue: "重试"),
                                action: .retry,
                                isDisabled: false
                            )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(panelCardColor, in: RoundedRectangle(cornerRadius: 8))
    }

    private func providerSymbol(_ row: TranslatorPanelPresentation.ProviderRow) -> some View {
        Image(systemName: row.symbolName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(providerTint(for: row.title))
            .frame(width: 18, height: 18)
            .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
    }

    private func sourceIconButton(
        _ systemName: String,
        help: String,
        action: TranslatorPanelAction,
        isDisabled: Bool
    ) -> some View {
        iconButton(systemName, help: help) { onAction(action) }
            .disabled(isDisabled)
    }

    private func iconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        symbolButton(systemName, title: help, action: action)
            .help(help)
    }

    private func symbolButton(_ systemName: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(PluginTypography.body.font.weight(.medium))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
    }

    private func providerTint(for title: String) -> Color {
        let normalized = title.lowercased()
        if normalized.contains("deepseek") {
            return Color(red: 0.32, green: 0.42, blue: 1.0)
        }
        if normalized.contains("fireworks") {
            return Color(red: 0.39, green: 0.16, blue: 0.95)
        }
        return .primary
    }

    private var panelCardColor: Color {
        Color.primary.opacity(0.06)
    }
}


private struct TranslatorHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value += nextValue()
    }
}

private extension View {
    func reportsTranslatorHeight(extra: CGFloat = 0) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: TranslatorHeightKey.self, value: geometry.size.height + extra)
            }
        }
    }
}


private struct TranslatorToolbarHelp: ViewModifier {
    let title: String
    let shortcut: String?
    let alignment: HorizontalAlignment
    @State private var isHovered = false
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .onHover { isHovered = $0 }
            .task(id: isHovered) {
                isVisible = false
                guard isHovered else { return }
                do {
                    try await Task.sleep(for: .milliseconds(350))
                    isVisible = true
                } catch {}
            }
            .overlay(alignment: Alignment(horizontal: alignment, vertical: .top)) {
                if isVisible && isHovered {
                    HStack(spacing: 8) {
                        Text(title)
                        if let shortcut {
                            Text(verbatim: shortcut).foregroundStyle(.secondary)
                        }
                    }
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
                    .offset(y: 30)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}
