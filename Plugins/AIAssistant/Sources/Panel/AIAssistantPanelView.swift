import AppKit
import SwiftUI
import MacToolsPluginKit

@MainActor
final class AIAssistantPanelModel: ObservableObject {
    @Published var snapshot: AIAssistantPanelSnapshot = .idle
    @Published var templates: [AIAssistantPanelTemplate] = []
    @Published var selectedTemplateID: String?
}

struct AIAssistantPanelHeight: Equatable {
    var fixed: CGFloat = 0
    var scrollable: CGFloat = 0

    static let initial = Self(fixed: 136)

    var minimum: CGFloat { (fixed + min(scrollable, 56)).rounded(.up) }
    var preferred: CGFloat { (fixed + min(scrollable, 224)).rounded(.up) }
}

struct AIAssistantPanelHostView: View {
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    @ObservedObject var model: AIAssistantPanelModel
    let localization: PluginLocalization
    let onHeightChange: (AIAssistantPanelHeight) -> Void
    let onAction: (AIAssistantPanelAction) -> Void

    var body: some View {
        let locale = runtimeLocale.locale
        AIAssistantPanelView(
            snapshot: model.snapshot,
            templates: model.templates,
            selectedTemplateID: $model.selectedTemplateID,
            localization: localization,
            onAction: onAction
        )
        .onPreferenceChange(AIAssistantPanelHeightKey.self, perform: onHeightChange)
        .environment(\.locale, locale)
        .environment(\.layoutDirection, locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct AIAssistantPanelView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var isSourceFocused: Bool
    @State private var draft = ""
    @State private var showReasoning = false
    @State private var copyFeedbackID: UUID?

    let snapshot: AIAssistantPanelSnapshot
    let templates: [AIAssistantPanelTemplate]
    @Binding var selectedTemplateID: String?
    let localization: PluginLocalization
    let onAction: (AIAssistantPanelAction) -> Void

    var body: some View {
        let _ = locale
        let result = snapshot.displayedResult
        VStack(alignment: .leading, spacing: 0) {
            sourceControls
                .fixedSize(horizontal: false, vertical: true)
                .reportsPanelHeight()

            if let result {
                VStack(spacing: 0) {
                    Divider()
                    resultHeader(result)
                }
                .fixedSize(horizontal: false, vertical: true)
                .reportsPanelHeight()

                resultBody(result)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: snapshot.sourceText, initial: true) {
            draft = snapshot.sourceText ?? ""
        }
        .onChange(of: snapshot.phase, initial: true) {
            if isRunning {
                isSourceFocused = false
            } else if snapshot.sourceText == nil {
                isSourceFocused = true
            }
        }
        .onChange(of: result) {
            showReasoning = false
            copyFeedbackID = nil
        }
        .task(id: copyFeedbackID) {
            guard copyFeedbackID != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copyFeedbackID = nil }
        }
    }

    private var sourceControls: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            editor
            notice
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                if isRunning {
                    progress
                } else {
                    templateControl
                }
                Spacer(minLength: 8)
                buttons
            }
            .controlSize(.small)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var editor: some View {
        let shape = RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
        return ZStack(alignment: .topLeading) {
            TextEditor(text: $draft)
                .font(PluginTypography.body.font)
                .scrollContentBackground(.hidden)
                .focused($isSourceFocused)
                .disabled(isRunning)
                .accessibilityLabel(localization.string("panel.source.title", defaultValue: "原文"))
                .padding(6)

            if draft.isEmpty, snapshot.phase != .capturing {
                Text(localization.string("panel.source.placeholder", defaultValue: "粘贴或输入文本"))
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 11)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 80)
        .background(PluginSettingsTheme.Palette.fieldBackground, in: shape)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                isSourceFocused ? Color.accentColor : PluginSettingsTheme.Palette.separator,
                lineWidth: isSourceFocused || contrast == .increased
                    ? PluginSettingsTheme.Stroke.standard : PluginSettingsTheme.Stroke.hairline
            )
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var templateControl: some View {
        if let selected = templates.first(where: { $0.id == selectedTemplateID }) {
            if templates.count > 1 {
                Menu {
                    ForEach(templates) { template in
                        Button {
                            selectedTemplateID = template.id
                        } label: {
                            if template.id == selected.id {
                                Label(template.title, systemImage: "checkmark")
                            } else {
                                Text(template.title)
                            }
                        }
                    }
                } label: {
                    Text(selected.title)
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel(localization.string("settings.prompts.title", defaultValue: "处理模板"))
                .accessibilityValue(selected.title)
                .help(selected.title)
            } else {
                Text(selected.title)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var notice: some View {
        switch snapshot.phase {
        case .awaitingConfirmation:
            feedback(
                localization.string(
                    "panel.confirm.description",
                    defaultValue: "未能直接读取选中文本，以上内容来自剪贴板。请确认是否将其发送给 AI 处理。"
                ),
                symbol: "exclamationmark.triangle",
                tint: .orange
            )
            .fixedSize(horizontal: false, vertical: true)
        case let .error(error):
            let message = snapshot.errorMessage ?? error.message(localization: localization)
            let isEmptyCapture = error == .missingSelection || error == .missingClipboardText
            feedback(
                message,
                symbol: isEmptyCapture ? "info.circle" : "exclamationmark.circle",
                tint: isEmptyCapture ? .secondary : (error == .permissionRequired ? .orange : .red)
            )
            .lineLimit(2)
            .help(message)
        default:
            EmptyView()
        }
    }

    private var progress: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text(snapshot.phase == .capturing
                 ? localization.string("panel.status.capturing", defaultValue: "正在读取选中文本…")
                 : localization.string("panel.status.processing", defaultValue: "正在处理…"))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            switch snapshot.phase {
            case .capturing, .processing:
                Button(localization.string("panel.action.stop", defaultValue: "停止当前处理")) {
                    onAction(.stop)
                }
                .buttonStyle(.bordered)
            case .awaitingConfirmation:
                Button(localization.string("panel.confirm.discard", defaultValue: "放弃")) {
                    onAction(.discard)
                }
                .buttonStyle(.bordered)
                submitButton(localization.string("panel.confirm.useText", defaultValue: "使用此文本"))
            case .error where !canSubmit:
                Button(localization.string("panel.retryHelp", defaultValue: "重试")) {
                    onAction(.retry)
                }
                .buttonStyle(.bordered)
            case .idle, .success, .error:
                submitButton(processTitle)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func submitButton(_ title: String) -> some View {
        Button(action: submit) {
            actionLabel(title)
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: .command)
        .help(Text(verbatim: "\(title) (⌘↩)"))
        .disabled(!canSubmit)
    }

    private var processTitle: String {
        localization.string("panel.source.process", defaultValue: "处理")
    }

    private var copyTitle: String {
        localization.string("panel.result.copy", defaultValue: "复制")
    }

    private var copiedTitle: String {
        localization.string("panel.result.copied", defaultValue: "已复制")
    }

    private func actionLabel(_ title: String) -> some View {
        ZStack {
            // Use the widest localized title to prevent the buttons from shifting after a copy.
            Text(processTitle).hidden()
            Text(copyTitle).hidden()
            Text(copiedTitle).hidden()
            Text(title)
        }
        .fixedSize()
    }

    private func feedback(_ message: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(message)
                .foregroundStyle(.secondary)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .font(PluginTypography.detail.font)
        .labelStyle(.titleAndIcon)
    }

    private func resultBody(_ result: AIProcessResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                Text(result.text)
                    .font(PluginTypography.body.font)
                    .lineSpacing(3)
                    .textSelection(.enabled)

                if let reasoning = result.reasoningText, !reasoning.isEmpty {
                    Divider()
                    DisclosureGroup(isExpanded: $showReasoning) {
                        Text(reasoning)
                            .textSelection(.enabled)
                            .padding(.top, 6)
                    } label: {
                        Text(localization.string("panel.reasoning.title", defaultValue: "思考过程"))
                    }
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            .padding(.bottom, PluginSettingsTheme.Spacing.rowVertical)
            .fixedSize(horizontal: false, vertical: true)
            .reportsPanelHeight(scrollable: true)
        }
        .id(result.text)
        .frame(minHeight: 1)
    }

    private func resultHeader(_ result: AIProcessResult) -> some View {
        let annotation = snapshot.result != nil && changedTemplateID == nil
            ? result.providerTitle
            : [result.promptName, result.providerTitle].filter { !$0.isEmpty }.joined(separator: " · ")

        return HStack(spacing: 8) {
            Text(snapshot.result != nil
                 ? localization.string("panel.result.title", defaultValue: "结果")
                 : localization.string("panel.result.previous", defaultValue: "上次结果"))
                .font(PluginTypography.sectionTitle.font)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)

            if !annotation.isEmpty {
                Text(annotation)
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(annotation)
            }

            Spacer(minLength: 0)
            Button {
                onAction(.copyResult)
                copyFeedbackID = UUID()
            } label: {
                actionLabel(copyFeedbackID == nil ? copyTitle : copiedTitle)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(result.text.isEmpty)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, 8)
    }

    private var isRunning: Bool {
        snapshot.phase == .capturing || snapshot.phase == .processing
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var changedTemplateID: String? {
        guard selectedTemplateID != snapshot.templateID else { return nil }
        return selectedTemplateID
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedDraft.isEmpty
            && (snapshot.phase == .awaitingConfirmation || trimmedDraft != snapshot.sourceText || changedTemplateID != nil)
    }

    private func submit() {
        let isComposing = (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
        guard canSubmit, !isComposing else { return }
        if snapshot.phase == .awaitingConfirmation, trimmedDraft == snapshot.sourceText, changedTemplateID == nil {
            onAction(.confirmSource)
        } else {
            onAction(.reprocess(sourceText: trimmedDraft, templateID: changedTemplateID))
        }
    }
}

private struct AIAssistantPanelHeightKey: PreferenceKey {
    static let defaultValue = AIAssistantPanelHeight()

    static func reduce(value: inout AIAssistantPanelHeight, nextValue: () -> AIAssistantPanelHeight) {
        let height = nextValue()
        value.fixed += height.fixed
        value.scrollable += height.scrollable
    }
}

private extension View {
    func reportsPanelHeight(scrollable: Bool = false) -> some View {
        background {
            GeometryReader { geometry in
                let height = geometry.size.height
                Color.clear.preference(
                    key: AIAssistantPanelHeightKey.self,
                    value: scrollable ? .init(scrollable: height) : .init(fixed: height)
                )
            }
        }
    }
}
