import AppKit
import MacToolsPluginKit
import SwiftUI

enum JWTJSONPresentation {
    case fields, json
}

struct JWTJSONSection: View {
    let title: String
    let systemImage: String
    let document: JWTJSONDocument
    let presentation: JWTJSONPresentation
    let isPayload: Bool
    let localization: PluginLocalization

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(PluginTypography.sectionTitle.font)
                Spacer()
                Text(localization.format("json.fieldCount", defaultValue: "%d 个字段", document.fields.count))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                JWTCopyButton(
                    text: document.formatted, title: localization.string("json.copy", defaultValue: "复制 JSON"),
                    localization: localization, iconOnly: true
                )
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            Divider()
            if presentation == .json {
                JWTCodeEditor(
                    text: .constant(document.formatted), syntax: .json,
                    accessibilityLabel: title, isEditable: false
                )
            } else if document.fields.isEmpty {
                Text(localization.string("json.empty", defaultValue: "空对象"))
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(document.fields) { field in
                            JWTClaimRow(field: field, isPayload: isPayload, localization: localization)
                            if field.id != document.fields.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pluginSettingsCardBackground(.standard)
    }
}

private struct JWTClaimRow: View {
    let field: JWTJSONDocument.Field
    let isPayload: Bool
    let localization: PluginLocalization
    @State private var isExpanded = false

    var body: some View {
        HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            valueContent
                .frame(maxWidth: .infinity, alignment: .leading)
            JWTCopyButton(
                text: field.value, title: localization.string("field.copy", defaultValue: "复制值"),
                localization: localization, iconOnly: true
            )
        }
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var valueContent: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            if field.isContainer {
                DisclosureGroup(isExpanded: $isExpanded) {
                    if isExpanded {
                        JWTCodeEditor(
                            text: .constant(field.formattedValue), syntax: .json,
                            accessibilityLabel: field.key, isEditable: false
                        )
                        .frame(height: 200)
                        .pluginSettingsCardBackground(.recessed)
                        .padding(.top, PluginSettingsTheme.Spacing.rowTitleDescription)
                    }
                } label: {
                    HStack {
                        fieldLabel
                        Spacer()
                        Text(field.rawValue.hasPrefix("[") ? "[…]" : "{…}")
                            .font(PluginTypography.code.font)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel(field.key)
            } else {
                fieldLabel
                Text(field.value)
                    .font(PluginTypography.code.font)
                    .foregroundStyle(valueColor)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, .leftToRight)
                if isPayload, ["exp", "iat", "nbf"].contains(field.key), let date = field.date {
                    Text(date, format: .dateTime.year().month().day().hour().minute().second().timeZone())
                        .font(PluginTypography.detail.font)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var fieldLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(field.key)
                .font(PluginTypography.code.font.weight(.semibold))
                .textSelection(.enabled)
            if let description {
                Text(description)
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var valueColor: Color {
        switch field.kind {
        case .string: .primary
        case .number: .purple
        case .literal: .purple
        default: .primary
        }
    }

    private var description: String? {
        if isPayload {
            switch field.key {
            case "iss": return localization.string("claim.iss", defaultValue: "签发者")
            case "sub": return localization.string("claim.sub", defaultValue: "主体")
            case "aud": return localization.string("claim.aud", defaultValue: "接收方")
            case "exp": return localization.string("claim.exp", defaultValue: "过期时间")
            case "nbf": return localization.string("claim.nbf", defaultValue: "生效时间")
            case "iat": return localization.string("claim.iat", defaultValue: "签发时间")
            case "jti": return localization.string("claim.jti", defaultValue: "令牌标识")
            default: return nil
            }
        }
        switch field.key {
        case "alg": return localization.string("claim.alg", defaultValue: "签名算法")
        case "typ": return localization.string("claim.typ", defaultValue: "类型")
        case "kid": return localization.string("claim.kid", defaultValue: "密钥标识")
        default: return nil
        }
    }
}

@MainActor
enum JWTClipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct JWTCopyButton: View {
    let text: String
    let title: String
    let localization: PluginLocalization
    var iconOnly = false
    @State private var copied = false

    var body: some View {
        Button {
            JWTClipboard.copy(text)
            copied = true
        } label: {
            let label = copied ? localization.string("copied", defaultValue: "已复制") : title
            let symbol = copied ? "checkmark" : "doc.on.doc"
            if iconOnly {
                Image(systemName: symbol).accessibilityLabel(label)
            } else {
                Label(label, systemImage: symbol)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(copied ? localization.string("copied", defaultValue: "已复制") : title)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
        .onChange(of: text) { _, _ in copied = false }
    }
}
