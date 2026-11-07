import SwiftUI
import MacToolsPluginKit

struct SystemIntegrationSettingsCard: View {
    @ObservedObject var pluginHost: PluginHost

    var body: some View {
        HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: "square.stack.3d.up.fill")
                .pluginSettingsRowIconStyle()
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(AppL10n.settings(
                    "appIntents.title",
                    defaultValue: "Apple 快捷指令、Siri 与聚焦"
                ))
                .font(PluginSettingsTheme.Typography.emphasizedRowTitle)

                Text(AppL10n.settingsFormat(
                    "appIntents.description",
                    defaultValue: "已有 %d 个安全且可后台运行的操作可供系统选择；列表会随插件变化自动更新。",
                    pluginHost.appIntentEligibleActionCount
                ))
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: PluginSettingsTheme.Spacing.controlCluster)

            Button {
                guard let url = URL(string: "shortcuts://") else { return }
                NSWorkspace.shared.open(url)
            } label: {
                Label(
                    AppL10n.settings("appIntents.openShortcuts", defaultValue: "打开快捷指令"),
                    systemImage: "arrow.up.right"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }
}
