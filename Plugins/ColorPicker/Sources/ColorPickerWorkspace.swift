import AppKit
import SwiftUI
import MacToolsPluginKit

struct ColorPickerWorkspace: View {
    @ObservedObject var session: ColorPickerSession
    let localization: PluginLocalization
    let onPick: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                hero
                if session.current != nil {
                    formatSection
                    contrastSection
                }
                historySection
            }
            .padding(PluginSettingsTheme.Spacing.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            colorSwatch
            colorSummary
        }
    }

    private var colorSwatch: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.card, style: .continuous)
                .fill(heroColor)
                .frame(height: 96)
                .overlay {
                    if session.current == nil {
                        Image(systemName: "eyedropper")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.card, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: PluginSettingsTheme.Stroke.standard)
                }
                .accessibilityLabel(heroAccessibilityLabel)
            pickButton
                .padding(PluginSettingsTheme.Spacing.controlCluster)
        }
    }

    private var pickButton: some View {
        Button(actionTitle, action: onPick)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(session.isSampling)
    }

    private var colorSummary: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Text(heroTitle)
                .font(PluginSettingsTheme.Typography.emphasizedRowTitle)
                .lineLimit(2)
            if let current = session.current {
                Text(ColorTextCodec.hex(current, uppercase: session.store.uppercaseHex))
                    .font(PluginSettingsTheme.Typography.monospacedValue)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var formatSection: some View {
        section(titleKey: "window.format.section", titleDefault: "色值", systemImage: "number") {
            VStack(spacing: 0) {
                ForEach(Array(ColorFormat.allCases.enumerated()), id: \.element.rawValue) { index, format in
                    formatRow(format)
                    if index < ColorFormat.allCases.count - 1 {
                        Divider().padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)
                    }
                }
            }
            .pluginSettingsCardBackground(.standard)
        }
    }

    private var contrastSection: some View {
        section(titleKey: "window.contrast.section", titleDefault: "对比度", systemImage: "circle.lefthalf.filled") {
            VStack(spacing: 0) {
                if let current = session.current {
                    contrastRow(
                        titleKey: "window.contrast.white",
                        titleDefault: "相对白色",
                        reading: current.contrast(against: .white)
                    )
                    Divider().padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)
                    contrastRow(
                        titleKey: "window.contrast.black",
                        titleDefault: "相对黑色",
                        reading: current.contrast(against: .black)
                    )
                }
            }
            .pluginSettingsCardBackground(.standard)
        }
    }

    private var historySection: some View {
        section(titleKey: "settings.history.section", titleDefault: "最近颜色", systemImage: "clock") {
            Group {
                if session.history.isEmpty {
                    Text(text("window.history.empty", "还没有取色记录"))
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
                        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 28, maximum: 36), spacing: 8)],
                        alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(session.history, id: \.identity) { sample in
                            historySwatch(sample)
                        }
                    }
                    .padding(PluginSettingsTheme.Spacing.cardContent)
                }
            }
            .pluginSettingsCardBackground(.standard)
        }
    }

    private func formatRow(_ format: ColorFormat) -> some View {
        let value = session.current.map {
            ColorTextCodec.string(for: $0, format: format, uppercaseHex: session.store.uppercaseHex)
        } ?? ""
        return HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Text(format.title)
                .font(PluginSettingsTheme.Typography.rowTitle)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .textSelection(.enabled)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if session.copiedFormat == format {
                Text(text("window.copied", "已复制"))
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
            }
            Button(text("window.copy", "复制")) { session.copy(format) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .accessibilityElement(children: .combine)
    }

    private func contrastRow(titleKey: String, titleDefault: String, reading: ContrastReading) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Text(text(titleKey, titleDefault))
                .font(PluginSettingsTheme.Typography.rowTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ColorTextCodec.contrastText(reading.ratio, locale: PluginRuntimeLocalization.locale))
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .frame(width: 72, alignment: .trailing)
            Text(contrastLevelTitle(reading.level))
                .font(PluginSettingsTheme.Typography.statusBadge)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .accessibilityElement(children: .combine)
    }

    private func historySwatch(_ sample: ColorSample) -> some View {
        let selected = session.current?.identity == sample.identity
        let label = ColorTextCodec.hex(sample, uppercase: true)
        return Button { session.select(sample) } label: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(sample))
                .frame(width: 28, height: 28)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            selected ? Color.accentColor : Color(nsColor: .separatorColor),
                            lineWidth: selected ? 2 : 1
                        )
                }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func section<Content: View>(
        titleKey: String,
        titleDefault: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Label(text(titleKey, titleDefault), systemImage: systemImage)
                .font(PluginSettingsTheme.Typography.sectionTitle)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private var heroColor: Color {
        session.current.map(Color.init) ?? Color(nsColor: .quaternarySystemFill)
    }

    private var heroTitle: String {
        guard let current = session.current else {
            return text("panel.subtitle.empty", "尚未取色")
        }
        let match = ColorNameCatalog.match(current, locale: PluginRuntimeLocalization.locale)
        if match.isExact { return match.localizedName }
        return localization.format("panel.name.approximate", defaultValue: "接近 %@", match.localizedName)
    }

    private var heroAccessibilityLabel: String {
        guard let current = session.current else {
            return text("panel.subtitle.empty", "尚未取色")
        }
        return localization.format(
            "accessibility.color",
            defaultValue: "%1$@, %2$@",
            heroTitle,
            ColorTextCodec.hex(current, uppercase: session.store.uppercaseHex)
        )
    }

    private var actionTitle: String {
        text("action.pick.title", "取色")
    }

    private func contrastLevelTitle(_ level: ContrastLevel) -> String {
        switch level {
        case .aaa: text("window.contrast.aaa", "AAA")
        case .aa: text("window.contrast.aa", "AA")
        case .largeText: text("window.contrast.large", "大字")
        case .insufficient: text("window.contrast.insufficient", "不足")
        }
    }

    private func text(_ key: String, _ defaultValue: String) -> String {
        localization.string(key, defaultValue: defaultValue)
    }
}

struct ColorPickerWidget: View {
    @ObservedObject var session: ColorPickerSession
    let localization: PluginLocalization
    let isPreview: Bool
    let onPick: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(swatch)
                .frame(width: 36, height: 36)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(valueText)
                    .font(PluginTypography.code.font)
                    .lineLimit(1)
                Text(nameText)
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(localization.string("action.pick.title", defaultValue: "取色"), action: onPick)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isPreview || session.isSampling)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private var swatch: Color {
        session.current.map(Color.init) ?? Color(nsColor: .quaternarySystemFill)
    }

    private var valueText: String {
        guard let current = session.current else {
            return localization.string("panel.subtitle.empty", defaultValue: "尚未取色")
        }
        return ColorTextCodec.hex(current, uppercase: session.store.uppercaseHex)
    }

    private var nameText: String {
        guard let current = session.current else {
            return localization.string("metadata.description", defaultValue: "从屏幕取色，并识别颜色名称和色值")
        }
        let match = ColorNameCatalog.match(current, locale: PluginRuntimeLocalization.locale)
        if match.isExact { return match.localizedName }
        return localization.format("panel.name.approximate", defaultValue: "接近 %@", match.localizedName)
    }
}

private extension Color {
    init(_ sample: ColorSample) {
        self.init(.sRGB, red: sample.red, green: sample.green, blue: sample.blue, opacity: sample.alpha)
    }
}
