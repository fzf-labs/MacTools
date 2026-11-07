import AppKit
import MacToolsPluginKit
import SwiftUI

@MainActor
final class TimeConverterDraft: ObservableObject {
    @Published var input = ""

    /// A new visit starts at the current time. Typed text stays until the window closes.
    func showCurrentTimeIfEmpty() {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            input = TimeConverter.currentUnixSeconds()
        }
    }

    func discard() {
        input = ""
    }
}

@MainActor
struct TimeConverterWorkspace: View {
    @ObservedObject var draft: TimeConverterDraft
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    @FocusState private var fieldFocused: Bool
    @State private var copiedID: String?
    @State private var hoveredID: String?
    @State private var timeZoneRevision = 0
    let localization: PluginLocalization

    var body: some View {
        let outcome = TimeConverter.parse(draft.input, locale: runtimeLocale.locale)
        let _ = timeZoneRevision
        VStack(spacing: 0) {
            inputBar
            Divider()
            switch outcome {
            case .empty:
                statusPlaceholder(isError: false)
            case .invalid:
                statusPlaceholder(isError: true)
            case .value(let conversion):
                ScrollView {
                    results(conversion)
                        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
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
    }

    private var inputBar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Image(systemName: "clock")
                    .pluginSettingsRowIconStyle()
                TextField(
                    "",
                    text: $draft.input,
                    prompt: Text(localization.string("time.input.placeholder", defaultValue: "时间戳或日期"))
                        .font(PluginTypography.code.font)
                        .foregroundStyle(.tertiary)
                )
                .textFieldStyle(.plain)
                .font(PluginTypography.code.font)
                .focused($fieldFocused)
                .autocorrectionDisabled()
                .accessibilityLabel(localization.string("time.input.placeholder", defaultValue: "时间戳或日期"))
                if !draft.input.isEmpty {
                    Button {
                        draft.input = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localization.string("time.clear", defaultValue: "清除"))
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

    private func statusPlaceholder(isError: Bool) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Image(systemName: isError ? "exclamationmark.triangle" : "clock")
                .font(.system(size: 22))
                .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .frame(width: 56, height: 56)
                .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Circle())
            Text(localization.string(
                isError ? "time.error" : "time.empty.title",
                defaultValue: isError ? "无法识别这个时间" : "粘贴时间戳或日期"
            ))
            .font(PluginTypography.sectionTitle.font)
            .multilineTextAlignment(.center)
            Text(localization.string(
                isError ? "time.error.description" : "time.empty.description",
                defaultValue: isError
                    ? "试试 Unix 时间戳或 ISO 8601 日期。"
                    : "支持 Unix 秒、毫秒、ISO 8601，或 2026-11-07 12:03:45。"
            ))
            .font(PluginTypography.detail.font)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func results(_ conversion: TimeConversion) -> some View {
        let rows = resultRows(conversion)
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                resultRow(row)
                if index < rows.count - 1 {
                    Divider().padding(.leading, 46)
                }
            }
        }
        .pluginSettingsCardBackground(.standard)
    }

    private func resultRow(_ row: TimeResultRow) -> some View {
        HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: row.symbol)
                .pluginSettingsRowIconStyle()
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(row.title)
                    .font(PluginTypography.body.font)
                    .lineLimit(2)
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            Text(row.value)
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .lineLimit(1)
                .layoutPriority(1)
            shortcutBadge(row.shortcut)
            copyButton(row)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, row.subtitle == nil
            ? PluginSettingsTheme.Spacing.rowVertical
            : PluginSettingsTheme.Spacing.interactiveRowVertical)
        .background(hoveredID == row.id ? PluginSettingsTheme.Palette.sidebarHoverBackground : Color.clear)
        .onHover { hovering in
            if hovering {
                hoveredID = row.id
            } else if hoveredID == row.id {
                hoveredID = nil
            }
        }
    }

    private func shortcutBadge(_ shortcut: Character) -> some View {
        Text(verbatim: "⌘\(shortcut)")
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

    private func copyButton(_ row: TimeResultRow) -> some View {
        let copied = copiedID == row.id
        let title = localization.format("time.copy.row", defaultValue: "复制%@", row.title)
        return Button {
            JWTClipboard.copy(row.value)
            copiedID = row.id
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .frame(width: 16, height: 16)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
        .keyboardShortcut(KeyEquivalent(row.shortcut), modifiers: .command)
        .help(copied ? localization.string("copied", defaultValue: "已复制") : title)
        .accessibilityLabel(copied ? localization.string("copied", defaultValue: "已复制") : title)
    }

    private func resultRows(_ conversion: TimeConversion) -> [TimeResultRow] {
        [
            TimeResultRow(
                id: "local",
                title: localization.string("time.row.local", defaultValue: "本地时间"),
                subtitle: "\(conversion.timeZoneName) · \(conversion.offsetLabel)",
                value: conversion.localDateTime,
                symbol: "clock",
                shortcut: "1"
            ),
            TimeResultRow(
                id: "date",
                title: localization.string("time.row.date", defaultValue: "本地日期"),
                subtitle: nil,
                value: conversion.localDate,
                symbol: "calendar",
                shortcut: "2"
            ),
            TimeResultRow(
                id: "seconds",
                title: localization.string("time.row.seconds", defaultValue: "时间戳（秒）"),
                subtitle: nil,
                value: conversion.unixSeconds,
                symbol: "number",
                shortcut: "3"
            ),
            TimeResultRow(
                id: "milliseconds",
                title: localization.string("time.row.milliseconds", defaultValue: "时间戳（毫秒）"),
                subtitle: nil,
                value: conversion.unixMilliseconds,
                symbol: "number.square",
                shortcut: "4"
            ),
            TimeResultRow(
                id: "utc",
                title: localization.string("time.row.utc", defaultValue: "标准时间（UTC）"),
                subtitle: nil,
                value: conversion.utcDateTime,
                symbol: "globe",
                shortcut: "5"
            ),
            TimeResultRow(
                id: "iso8601",
                title: localization.string("time.row.iso8601", defaultValue: "ISO 8601"),
                subtitle: nil,
                value: conversion.iso8601,
                symbol: "chevron.left.forwardslash.chevron.right",
                shortcut: "6"
            ),
        ]
    }
}

private struct TimeResultRow: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let value: String
    let symbol: String
    let shortcut: Character
}
