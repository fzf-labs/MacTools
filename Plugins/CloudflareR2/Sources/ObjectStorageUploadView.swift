import MacToolsPluginKit
import SwiftUI

struct ObjectStorageUploadView: View {
    @ObservedObject var plugin: CloudflareR2Plugin
    let localization: PluginLocalization
    let openSettings: () -> Void

    var body: some View {
        let targets = plugin.availableTargets
        Group {
            if targets.isEmpty && plugin.status == .idle {
                ContentUnavailableView {
                    Label(localization.string("targets.empty", defaultValue: "尚未配置上传目标"),
                          systemImage: "externaldrive")
                } actions: {
                    settingsAction
                }
            } else {
                VStack(spacing: 0) {
                    Form {
                        if !targets.isEmpty {
                            Section {
                                targetPicker(targets)
                            }
                        }
                        if plugin.status != .idle {
                            Section {
                                uploadStatus
                            }
                        }
                    }
                    .formStyle(.grouped)
                    Divider()
                    actions(hasTargets: !targets.isEmpty)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var settingsAction: some View {
        Button(localization.string("settings.preferences", defaultValue: "设置"), action: openSettings)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
    }

    private func targetPicker(_ targets: [ObjectStorageTarget]) -> some View {
        Picker(selection: Binding(
            get: { plugin.selectedTargetID },
            set: { plugin.selectTarget(id: $0) }
        )) {
            if plugin.selectedTargetID == nil {
                Text(localization.string("targets.choose", defaultValue: "选择上传目标"))
                    .tag(nil as String?)
            }
            ForEach(targets) { target in
                Text(target.title).tag(Optional(target.id))
            }
        } label: {
            Label(localization.string("targets.section", defaultValue: "上传目标"), systemImage: "externaldrive")
        }
        .pickerStyle(.menu)
        .disabled(plugin.status.isUploading)
    }

    @ViewBuilder
    private var uploadStatus: some View {
        switch plugin.status {
        case .idle:
            EmptyView()
        case let .preparing(name):
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                fileLabel(localization.format("status.preparing", defaultValue: "准备上传 %@…", name))
            }
        case let .uploading(name, progress):
            ProgressView(value: progress) {
                fileLabel(name)
            } currentValueLabel: {
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(PluginTypography.value.font)
                    .monospacedDigit()
            }
        case let .succeeded(result):
            statusLabel(localization.string("completion.title", defaultValue: "上传完成"),
                        detail: result.objectKey, systemImage: "checkmark.circle", tint: .green)
        case let .failed(message):
            statusLabel(localization.string("status.failed", defaultValue: "上传失败"),
                        detail: message, systemImage: "exclamationmark.triangle", tint: .orange)
        }
    }

    private func fileLabel(_ value: String) -> some View {
        Text(value)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(value)
    }

    private func statusLabel(_ title: String, detail: String, systemImage: String, tint: Color) -> some View {
        Label {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(title)
                Text(detail)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
    }

    private func actions(hasTargets: Bool) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            if hasTargets || plugin.status.isUploading {
                Button(action: openSettings) {
                    Label(localization.string("settings.preferences", defaultValue: "设置"), systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                }
                .help(localization.string("settings.preferences", defaultValue: "设置"))
            }
            Spacer()
            if plugin.status.isUploading {
                Button(localization.string("common.cancelUpload", defaultValue: "取消上传")) {
                    plugin.cancelUpload()
                }
                .keyboardShortcut(.cancelAction)
            } else if hasTargets {
                Button(localization.string("shortcut.upload.title", defaultValue: "选择文件并上传")) {
                    plugin.chooseAndUpload()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(plugin.selectedTargetID == nil)
            } else {
                settingsAction
            }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, PluginSettingsTheme.Spacing.pagePadding)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }
}
