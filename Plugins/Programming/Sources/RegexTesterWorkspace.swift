import MacToolsPluginKit
import SwiftUI

@MainActor
final class RegexTesterDraft: ObservableObject {
    @Published var pattern = ""
    @Published var subject = ""
    @Published var replacement = ""
    @Published var caseInsensitive = false
    @Published var dotMatchesLineSeparators = false
    @Published private(set) var outcome: RegexOutcome = .emptyPattern
    private var generation = 0

    func discard() {
        pattern = ""
        subject = ""
        replacement = ""
        caseInsensitive = false
        dotMatchesLineSeparators = false
        outcome = .emptyPattern
        generation &+= 1
    }

    func schedule() {
        generation &+= 1
        let request = RegexRequest(
            pattern: pattern,
            subject: subject,
            replacement: replacement.isEmpty ? nil : replacement,
            caseInsensitive: caseInsensitive,
            dotMatchesLineSeparators: dotMatchesLineSeparators
        )
        let token = generation
        Task {
            let evaluated = await Task.detached(priority: .userInitiated) {
                RegexTester.evaluate(request)
            }.value
            guard token == generation else { return }
            outcome = evaluated
        }
    }
}

@MainActor
struct RegexTesterWorkspace: View {
    @ObservedObject var draft: RegexTesterDraft
    @FocusState private var patternFocused: Bool
    let localization: PluginLocalization

    var body: some View {
        VStack(spacing: 0) {
            patternBar
            Divider()
            subjectEditor
            Divider()
            result
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            patternFocused = true
            draft.schedule()
        }
        .onChange(of: draft.pattern) { _, _ in draft.schedule() }
        .onChange(of: draft.subject) { _, _ in draft.schedule() }
        .onChange(of: draft.replacement) { _, _ in draft.schedule() }
        .onChange(of: draft.caseInsensitive) { _, _ in draft.schedule() }
        .onChange(of: draft.dotMatchesLineSeparators) { _, _ in draft.schedule() }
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

    private var subjectEditor: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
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
                    accessibilityLabel: localization.string("regex.subject.placeholder", defaultValue: "输入要匹配的文本")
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
    private var result: some View {
        switch draft.outcome {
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

                if evaluation.hits.isEmpty {
                    Text(localization.string("regex.noMatch", defaultValue: "没有匹配"))
                        .font(PluginTypography.body.font)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                        ForEach(evaluation.hits) { hit in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.text)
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

                replacementField(evaluation.replacement)
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private func replacementField(_ preview: String?) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Text(localization.string("regex.replacement.title", defaultValue: "替换"))
                .font(PluginTypography.sectionTitle.font)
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
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
            .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
            .background(PluginSettingsTheme.Palette.fieldBackground, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }
            .accessibilityLabel(localization.string("regex.replacement.placeholder", defaultValue: "用 $1 引用捕获组"))
            if let preview {
                Text(preview)
                    .font(PluginTypography.code.font)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PluginSettingsTheme.Spacing.rowVertical)
                    .pluginSettingsCardBackground(.recessed)
            }
        }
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
