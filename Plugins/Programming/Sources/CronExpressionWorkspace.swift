import AppKit
import MacToolsPluginKit
import SwiftUI

@MainActor
final class CronExpressionDraft: ObservableObject {
    @Published var input = ""

    func discard() {
        input = ""
    }
}

@MainActor
struct CronExpressionWorkspace: View {
    @ObservedObject var draft: CronExpressionDraft
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    @FocusState private var fieldFocused: Bool
    @State private var copiedID: String?
    @State private var hoveredID: String?
    @State private var timeZoneRevision = 0
    @State private var clockTick = Date.now
    let localization: PluginLocalization

    var body: some View {
        let outcome = CronExpression.parse(
            draft.input,
            now: clockTick,
            locale: runtimeLocale.locale
        )
        let _ = timeZoneRevision
        VStack(spacing: 0) {
            inputBar
            Divider()
            switch outcome {
            case .empty:
                emptyState
            case .invalid(let failure):
                statusPlaceholder(failure: failure)
            case .value(let explanation):
                ScrollView {
                    results(explanation)
                        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
                        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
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
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            timeZoneRevision &+= 1
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
        .task {
            // Refresh upcoming runs once a minute so the list stays current while open.
            while !Task.isCancelled {
                clockTick = .now
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: "calendar.badge.clock")
                .pluginSettingsRowIconStyle()
            TextField(
                "",
                text: $draft.input,
                prompt: Text(localization.string("cron.input.placeholder", defaultValue: "粘贴 Cron 表达式，例如 0 9 * * 1-5"))
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.tertiary)
            )
            .textFieldStyle(.plain)
            .font(PluginTypography.code.font)
            .focused($fieldFocused)
            .autocorrectionDisabled()
            .accessibilityLabel(localization.string("cron.input.placeholder", defaultValue: "粘贴 Cron 表达式，例如 0 9 * * 1-5"))
            if !draft.input.isEmpty {
                Button {
                    draft.input = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.string("cron.clear", defaultValue: "清除"))
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
        .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
        .background(
            PluginSettingsTheme.Palette.fieldBackground,
            in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                .strokeBorder(
                    PluginSettingsTheme.Palette.cardBorder,
                    lineWidth: PluginSettingsTheme.Stroke.hairline
                )
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
            VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, height: 56)
                    .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Circle())
                Text(localization.string("cron.empty.title", defaultValue: "粘贴 Cron 表达式"))
                    .font(PluginTypography.sectionTitle.font)
                    .multilineTextAlignment(.center)
                Text(localization.string(
                    "cron.empty.description",
                    defaultValue: "支持 5 位标准格式，或带秒的 6 位格式。立刻看到中文说明和接下来的执行时间。"
                ))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, PluginSettingsTheme.Spacing.pagePadding)

            presetsSection
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.bottom, PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func statusPlaceholder(failure: CronParseFailure) -> some View {
        let title: String
        let description: String
        switch failure {
        case .unsupported:
            title = localization.string("cron.error.unsupported", defaultValue: "暂不支持这种写法")
            description = localization.string(
                "cron.error.unsupported.description",
                defaultValue: "可用标准 5 位或带秒的 6 位表达式。暂不支持 L、W、# 或年份字段。"
            )
        case .malformed:
            title = localization.string("cron.error", defaultValue: "无法识别这个表达式")
            description = localization.string(
                "cron.error.description",
                defaultValue: "试试 0 9 * * 1-5，或从下方常用示例开始。"
            )
        }
        return VStack(spacing: PluginSettingsTheme.Spacing.section) {
            VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 22))
                    .foregroundStyle(.red)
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
            .padding(.top, PluginSettingsTheme.Spacing.pagePadding)
            presetsSection
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.bottom, PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Text(localization.string("cron.presets", defaultValue: "常用示例"))
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
            FlowPresetWrap(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                ForEach(Array(CronExpression.presets.enumerated()), id: \.offset) { _, preset in
                    Button {
                        draft.input = preset.expression
                        fieldFocused = true
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(localization.string(preset.summaryKey, defaultValue: preset.summaryDefault))
                                .font(PluginTypography.body.font)
                            Text(preset.expression)
                                .font(PluginTypography.code.font)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            PluginSettingsTheme.Palette.fieldBackground,
                            in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                                .strokeBorder(
                                    PluginSettingsTheme.Palette.cardBorder,
                                    lineWidth: PluginSettingsTheme.Stroke.hairline
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 150, idealWidth: 170, maxWidth: 200)
                    .accessibilityLabel(localization.string(preset.summaryKey, defaultValue: preset.summaryDefault))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func results(_ explanation: CronExplanation) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
            summaryCard(explanation)
            fieldsRow(explanation.fields)
            nextRunsCard(explanation)
            presetsSection
        }
    }

    private func summaryCard(_ explanation: CronExplanation) -> some View {
        HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: "text.alignleft")
                .pluginSettingsRowIconStyle()
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(localization.string("cron.summary", defaultValue: "含义"))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                Text(explanation.summary)
                    .font(PluginTypography.sectionTitle.font)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(explanation.expression)
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            copyControl(
                id: "summary",
                value: explanation.summary,
                label: localization.string("cron.copy.summary", defaultValue: "复制含义"),
                keyEquivalent: .return,
                badge: "⌘↩"
            )
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.interactiveRowVertical)
        .pluginSettingsCardBackground(.standard)
    }

    private func fieldsRow(_ fields: [CronFieldDisplay]) -> some View {
        FlowPresetWrap(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fieldTitle(field.kind))
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                    Text(field.raw)
                        .font(PluginTypography.code.font)
                    Text(field.detail)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minWidth: 88, alignment: .leading)
                .background(
                    PluginSettingsTheme.Palette.recessedControlBackground,
                    in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                )
            }
        }
    }

    private func nextRunsCard(_ explanation: CronExplanation) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(
                    localization.string("cron.next.title", defaultValue: "接下来执行"),
                    systemImage: "clock.arrow.2.circlepath"
                )
                .font(PluginTypography.sectionTitle.font)
                .foregroundStyle(.secondary)
                Spacer()
                Text(timeZoneCaption(explanation.timeZone))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            .padding(.top, PluginSettingsTheme.Spacing.interactiveRowVertical)
            .padding(.bottom, PluginSettingsTheme.Spacing.rowVertical)

            if explanation.nextRuns.isEmpty {
                Text(localization.string("cron.next.empty", defaultValue: "未来 4 年内不会触发"))
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
                    .padding(.bottom, PluginSettingsTheme.Spacing.interactiveRowVertical)
            } else {
                ForEach(Array(explanation.nextRuns.enumerated()), id: \.offset) { index, date in
                    nextRunRow(date: date, index: index, timeZone: explanation.timeZone)
                    if index < explanation.nextRuns.count - 1 {
                        Divider().padding(.leading, 46)
                    }
                }
            }
        }
        .pluginSettingsCardBackground(.standard)
    }

    private func nextRunRow(date: Date, index: Int, timeZone: TimeZone) -> some View {
        let id = "run-\(index)"
        let value = formatRun(date, timeZone: timeZone)
        let weekday = formatWeekday(date, timeZone: timeZone)
        let shortcut = Character(String(index + 1))
        return HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: "clock")
                .pluginSettingsRowIconStyle()
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(value)
                    .font(PluginTypography.code.font)
                    .textSelection(.enabled)
                    .lineLimit(1)
                Text(weekday)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            shortcutBadge(shortcut)
            copyControl(
                id: id,
                value: value,
                label: localization.format("cron.copy.run", defaultValue: "复制第 %d 次", index + 1),
                keyEquivalent: KeyEquivalent(shortcut)
            )
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.interactiveRowVertical)
        .background(hoveredID == id ? PluginSettingsTheme.Palette.sidebarHoverBackground : Color.clear)
        .onHover { hovering in
            if hovering {
                hoveredID = id
            } else if hoveredID == id {
                hoveredID = nil
            }
        }
    }

    private func copyControl(
        id: String,
        value: String,
        label: String,
        keyEquivalent: KeyEquivalent? = nil,
        badge: String? = nil
    ) -> some View {
        let copied = copiedID == id
        return HStack(spacing: 6) {
            if let badge {
                shortcutBadgeLabel(badge)
            }
            Button {
                JWTClipboard.copy(value)
                copiedID = id
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .help(copied ? localization.string("copied", defaultValue: "已复制") : label)
            .accessibilityLabel(copied ? localization.string("copied", defaultValue: "已复制") : label)
            .modifier(OptionalKeyboardShortcut(key: keyEquivalent))
        }
    }

    private func shortcutBadge(_ shortcut: Character) -> some View {
        shortcutBadgeLabel("⌘\(shortcut)")
    }

    private func shortcutBadgeLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .font(PluginTypography.caption.font)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                PluginSettingsTheme.Palette.keycapBackground,
                in: RoundedRectangle(cornerRadius: 4)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }
            .accessibilityHidden(true)
    }

    private func fieldTitle(_ kind: CronFieldKind) -> String {
        switch kind {
        case .second:
            return localization.string("cron.field.second", defaultValue: "秒")
        case .minute:
            return localization.string("cron.field.minute", defaultValue: "分")
        case .hour:
            return localization.string("cron.field.hour", defaultValue: "时")
        case .dayOfMonth:
            return localization.string("cron.field.day", defaultValue: "日")
        case .month:
            return localization.string("cron.field.month", defaultValue: "月")
        case .dayOfWeek:
            return localization.string("cron.field.weekday", defaultValue: "周")
        }
    }

    private func formatRun(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private func formatWeekday(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = runtimeLocale.locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }

    private func timeZoneCaption(_ timeZone: TimeZone) -> String {
        let name = timeZone.localizedName(for: .generic, locale: runtimeLocale.locale)
            ?? timeZone.identifier
        return "\(name) · \(TimeConverter.offsetLabel(timeZone: timeZone, date: clockTick))"
    }
}

private struct OptionalKeyboardShortcut: ViewModifier {
    let key: KeyEquivalent?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(key, modifiers: .command)
        } else {
            content
        }
    }
}

/// Simple wrapping layout for preset chips without pulling in extra dependencies.
private struct FlowPresetWrap: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var height: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            height = max(height, y + rowHeight)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
