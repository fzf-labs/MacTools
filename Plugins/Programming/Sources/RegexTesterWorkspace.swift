import MacToolsPluginKit
import SwiftUI

@MainActor
final class RegexTesterDraft: ObservableObject {
    @Published var pattern = ""
    @Published var subject = ""
    @Published var replacement = ""
    @Published var previewsReplacement = false
    @Published var caseInsensitive = false
    @Published var dotMatchesLineSeparators = false

    var request: RegexRequest {
        RegexRequest(
            pattern: pattern,
            subject: subject,
            replacement: previewsReplacement ? replacement : nil,
            caseInsensitive: caseInsensitive,
            dotMatchesLineSeparators: dotMatchesLineSeparators
        )
    }

    func discard() {
        pattern = ""
        subject = ""
        replacement = ""
        previewsReplacement = false
        caseInsensitive = false
        dotMatchesLineSeparators = false
    }
}

@MainActor
struct RegexTesterWorkspace: View {
    @ObservedObject var draft: RegexTesterDraft
    @FocusState private var patternFocused: Bool
    @State private var completedRequest: RegexRequest?
    @State private var completedOutcome: RegexOutcome?
    let localization: PluginLocalization

    var body: some View {
        let request = draft.request
        let outcome = completedRequest == request ? completedOutcome : nil
        VStack(spacing: 0) {
            patternBar
            Divider()
            subjectEditor(outcome)
            Divider()
            replacementControls
            result(outcome)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { patternFocused = true }
        .task(id: request) {
            do {
                try await Task.sleep(for: .milliseconds(180))
                let outcome = try await ProgrammingWorker.run { RegexTester.evaluate(request) }
                guard !Task.isCancelled else { return }
                completedOutcome = outcome
                completedRequest = request
            } catch {
                return
            }
        }
    }

    private var patternBar: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Image(systemName: "text.magnifyingglass")
                    .pluginSettingsRowIconStyle()
                TextField(
                    "",
                    text: $draft.pattern,
                    prompt: Text(localization.string("regex.pattern.placeholder", defaultValue: "正则表达式"))
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                )
                .textFieldStyle(.plain)
                .font(PluginTypography.code.font)
                .focused($patternFocused)
                .autocorrectionDisabled()
                .accessibilityLabel(localization.string("regex.pattern.placeholder", defaultValue: "正则表达式"))
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
            .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
            .background(PluginSettingsTheme.Palette.fieldBackground, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }

            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Toggle(localization.string("regex.option.case", defaultValue: "忽略大小写"), isOn: $draft.caseInsensitive)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Toggle(localization.string("regex.option.dot", defaultValue: "点号匹配换行"), isOn: $draft.dotMatchesLineSeparators)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Spacer()
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func subjectEditor(_ outcome: RegexOutcome?) -> some View {
        let ranges: [NSRange]
        if case .value(let evaluation) = outcome {
            ranges = evaluation.hits.map(\.range).filter { $0.length > 0 }
        } else {
            ranges = []
        }
        return VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Text(localization.string("regex.subject", defaultValue: "样例"))
                .font(PluginTypography.sectionTitle.font)
            ZStack(alignment: .topLeading) {
                if draft.subject.isEmpty {
                    Text(localization.string("regex.subject.placeholder", defaultValue: "输入要匹配的文本"))
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                }
                ProgrammingPlainEditor(
                    text: $draft.subject,
                    accessibilityLabel: localization.string("regex.subject.placeholder", defaultValue: "输入要匹配的文本"),
                    highlightedRanges: ranges
                )
            }
            .frame(minHeight: 120, maxHeight: .infinity)
            .pluginSettingsCardBackground(.recessed)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func result(_ outcome: RegexOutcome?) -> some View {
        switch outcome {
        case nil:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .emptyPattern:
            note(localization.string("regex.empty.pattern", defaultValue: "先输入正则表达式"))
        case .emptySubject:
            note(localization.string("regex.empty.subject", defaultValue: "再输入要匹配的文本"))
        case .tooLarge:
            note(localization.string("regex.limit", defaultValue: "样例超过 64 KB"))
        case .invalidPattern:
            note(localization.string("regex.invalid", defaultValue: "这个正则表达式无法使用"))
        case .value(let evaluation):
            evaluationView(evaluation)
        }
    }

    private func evaluationView(_ evaluation: RegexEvaluation) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                Text(localization.format(
                    "regex.matches",
                    defaultValue: "%lld 处匹配",
                    Int64(evaluation.hits.count)
                ))
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                if let preview = evaluation.replacement {
                    if preview.isEmpty {
                        Text(localization.string("regex.replacement.empty", defaultValue: "替换结果为空"))
                            .font(PluginTypography.body.font)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(preview)
                            .font(PluginTypography.code.font)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(PluginSettingsTheme.Spacing.rowVertical)
                            .pluginSettingsCardBackground(.recessed)
                    }
                }

                if evaluation.hits.isEmpty {
                    Text(localization.string("regex.noMatch", defaultValue: "没有匹配"))
                        .font(PluginTypography.body.font)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                        ForEach(evaluation.hits) { hit in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(matchLabel(hit))
                                    .font(PluginTypography.code.font)
                                    .textSelection(.enabled)
                                    .lineLimit(3)
                                ForEach(hit.captures, id: \.index) { capture in
                                    Text(captureLabel(capture))
                                        .font(PluginTypography.caption.font)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(PluginSettingsTheme.Spacing.rowVertical)
                            .pluginSettingsCardBackground(.standard)
                        }
                    }
                }

                if evaluation.truncated {
                    Text(localization.string(
                        "regex.truncated",
                        defaultValue: "匹配较多，只显示前 100 处，因此不预览替换。"
                    ))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private func matchLabel(_ hit: RegexHit) -> String {
        if hit.range.length == 0 {
            return localization.string("regex.match.zeroWidth", defaultValue: "零宽匹配")
        }
        return hit.text
    }

    private var replacementControls: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Toggle(localization.string("regex.replacement.title", defaultValue: "替换"), isOn: $draft.previewsReplacement)
                .toggleStyle(.switch)
                .controlSize(.small)
            TextField(
                "",
                text: $draft.replacement,
                prompt: Text(localization.string("regex.replacement.placeholder", defaultValue: "用 $1 引用捕获组"))
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.tertiary)
            )
            .textFieldStyle(.plain)
            .font(PluginTypography.code.font)
            .autocorrectionDisabled()
            .disabled(!draft.previewsReplacement)
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
            .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
            .background(PluginSettingsTheme.Palette.fieldBackground, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }
            .accessibilityLabel(localization.string("regex.replacement.placeholder", defaultValue: "用 $1 引用捕获组"))
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func captureLabel(_ capture: RegexCapture) -> String {
        let title = localization.format("regex.group", defaultValue: "组 %lld", Int64(capture.index))
        if let text = capture.text {
            return "\(title): \(text)"
        }
        return "\(title): \(localization.string("regex.group.unmatched", defaultValue: "未匹配"))"
    }

    private func note(_ title: String) -> some View {
        Text(title)
            .font(PluginTypography.body.font)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(PluginSettingsTheme.Spacing.pagePadding)
    }
}
