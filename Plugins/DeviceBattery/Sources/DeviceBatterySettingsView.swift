import SwiftUI
import MacToolsPluginKit

struct DeviceBatterySettingsView: View {
    enum SectionKind {
        case layout
        case sources
        case notifications
    }

    @ObservedObject var store: DeviceBatteryStore
    let localization: PluginLocalization
    let onChange: () -> Void
    let onNotificationSettingsChange: () -> Void
    let section: SectionKind
    @State private var thresholdText: String

    init(
        store: DeviceBatteryStore,
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        onChange: @escaping () -> Void,
        onNotificationSettingsChange: @escaping () -> Void = {},
        section: SectionKind
    ) {
        self.store = store
        self.localization = localization
        self.onChange = onChange
        self.onNotificationSettingsChange = onNotificationSettingsChange
        self.section = section
        _thresholdText = State(initialValue: "\(store.lowBatteryNotificationThreshold)")
    }

    var body: some View {
        Group {
            switch section {
            case .layout:
                layoutSection
            case .sources:
                sourceSection
            case .notifications:
                notificationSection
            }
        }
        .onChange(of: store.lowBatteryNotificationThreshold) { _, newValue in
            thresholdText = "\(newValue)"
        }
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Picker(localization.string("settings.layout.title", defaultValue: "组件布局"), selection: Binding(
                get: { store.layoutMode },
                set: { mode in
                    store.setLayoutMode(mode)
                    onChange()
                }
            )) {
                ForEach(DeviceBatteryLayoutMode.allCases, id: \.self) { mode in
                    Text(mode.title(localization: localization)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(store.layoutMode.subtitle(localization: localization))
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
        }
        .pluginSettingsListRowPadding()
    }

    private var sourceSection: some View {
        VStack(spacing: 0) {
            sourceToggle(
                title: localization.string("settings.source.internal.title", defaultValue: "Mac 内置电池"),
                description: localization.string(
                    "settings.source.internal.description",
                    defaultValue: "显示本机电量、充电状态和剩余时间。"
                ),
                isOn: store.showInternalBattery,
                isFirst: true,
                action: store.setShowInternalBattery
            )
            sourceToggle(
                title: localization.string(
                    "settings.source.appleMobile.title",
                    defaultValue: "iPhone、iPad 与 Apple Watch"
                ),
                description: localization.string(
                    "settings.source.appleMobile.description",
                    defaultValue: "读取已信任并通过 USB 或 Wi-Fi 连接的 Apple 移动设备。"
                ),
                isOn: store.showAppleMobileDevices,
                action: store.setShowAppleMobileDevices
            )
            sourceToggle(
                title: localization.string("settings.source.bluetooth.title", defaultValue: "蓝牙与 Apple 外设"),
                description: localization.string(
                    "settings.source.bluetooth.description",
                    defaultValue: "读取系统可见的蓝牙设备、AirPods 分体电量和 Magic 外设。"
                ),
                isOn: store.showBluetoothDevices,
                action: store.setShowBluetoothDevices
            )
            sourceToggle(
                title: localization.string("settings.source.vendorHID.title", defaultValue: "厂商 HID 鼠标"),
                description: localization.string(
                    "settings.source.vendorHID.description",
                    defaultValue: "读取已适配鼠标的电量、充电状态、设备型号和名称。"
                ),
                isOn: store.showVendorHIDDevices,
                action: store.setShowVendorHIDDevices
            )
        }
    }

    private var notificationSection: some View {
        VStack(spacing: 0) {
            SettingsSwitchRow(
                title: localization.string("settings.notification.lowBattery.title", defaultValue: "发送低电量通知"),
                description: localization.string("settings.notification.lowBattery.description", defaultValue: "设备电量低于阈值时发送系统通知。"),
                isOn: Binding(get: { store.lowBatteryNotificationEnabled }, set: { enabled in
                    store.setLowBatteryNotificationEnabled(enabled)
                    onNotificationSettingsChange()
                })
            )
            .pluginSettingsListRowPadding()

            if store.lowBatteryNotificationEnabled {
                Divider()
                    .padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)

                thresholdRow
            }
        }
    }

    private var thresholdRow: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(localization.string("settings.notification.threshold.title", defaultValue: "通知阈值"))
                    .font(PluginSettingsTheme.Typography.rowTitle)
                Text(localization.string(
                    "settings.notification.threshold.description",
                    defaultValue: "低于此百分比时提醒。"
                ))
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }

            Spacer(minLength: 12)

            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                TextField(
                    "",
                    text: Binding(
                        get: { thresholdText },
                        set: { newValue in
                            thresholdText = newValue.filter(\.isNumber)
                            guard let threshold = Int(thresholdText) else {
                                return
                            }

                            store.setLowBatteryNotificationThreshold(threshold)
                            onNotificationSettingsChange()
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .multilineTextAlignment(.trailing)
                .frame(width: 58)
                .onSubmit(commitThresholdText)

                Text("%")
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)

                Stepper("", value: Binding(
                    get: { store.lowBatteryNotificationThreshold },
                    set: { newValue in
                        store.setLowBatteryNotificationThreshold(newValue)
                        onNotificationSettingsChange()
                    }
                ), in: DeviceBatteryLowBatteryThresholds.minimum...DeviceBatteryLowBatteryThresholds.maximum)
                .labelsHidden()
                .controlSize(.small)
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.interactiveRowVertical)
    }

    private func sourceToggle(
        title: String,
        description: String,
        isOn: Bool,
        isFirst: Bool = false,
        action: @escaping (Bool) -> Void
    ) -> some View {
        VStack(spacing: 0) {
            if !isFirst {
                Divider()
                    .padding(.leading, PluginSettingsTheme.Spacing.rowHorizontal)
            }

            SettingsSwitchRow(title: title, description: description, isOn: Binding(get: { isOn }, set: { value in
                action(value)
                onChange()
            }))
            .pluginSettingsListRowPadding()
        }
    }

    private func commitThresholdText() {
        let threshold = Int(thresholdText) ?? store.lowBatteryNotificationThreshold
        store.setLowBatteryNotificationThreshold(threshold)
        thresholdText = "\(store.lowBatteryNotificationThreshold)"
        onNotificationSettingsChange()
    }
}
