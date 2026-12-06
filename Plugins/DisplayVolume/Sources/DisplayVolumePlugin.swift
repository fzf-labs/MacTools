import AppKit
import CoreGraphics
import Foundation
import OSLog
import SwiftUI
import MacToolsPluginKit

private enum DisplayVolumeSettingsSearchEntryID {
    static let shortcutTarget = "shortcut-target"
}

public final class DisplayVolumePluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        DisplayVolumePluginProvider(context: context)
    }
}

@MainActor
private struct DisplayVolumePluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [
            DisplayVolumePlugin(
                localization: PluginLocalization(bundle: context.resourceBundle),
                shortcutPreferences: DisplayShortcutPreferences(storage: context.storage)
            )
        ]
    }
}

@MainActor
final class DisplayVolumePlugin:
    MacToolsPlugin,
    PluginShortcutEventHandling,
    DisplayTopologyRefreshing,
    PluginSettingsSearchProviding,
    PluginActionProviding
{
    private enum Constants {
        static let shortcutControl = DisplayShortcutControl.volume
        static let panelItemID = "control"
        static let displayControlPrefix = "display."
        static let volumeControlSuffix = ".volume"
        static let shortcutGroupID = "display-volume.shortcuts"
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "display-volume",
            title: localization.string("metadata.title", defaultValue: "显示器音量"),
            iconName: "speaker.wave.2",
            iconTint: Color(nsColor: .systemBlue),
            order: 30,
            defaultDescription: localization.string(
                "metadata.description",
                defaultValue: "快速调节每个显示器的音量"
            )
        )
    }

    let rowDescriptor = PluginPanelRowDescriptor(
        controlStyle: .disclosure,
        menuActionBehavior: .keepPresented
    )

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    private let controller: DisplayVolumeControlling
    private let shortcutPreferences: DisplayShortcutPreferences
    private let mouseDisplayIDProvider: @MainActor () -> CGDirectDisplayID?
    private let localization: PluginLocalization
    private var isDetailRequested = false
    private var displayTopologyTask: Task<Void, Never>?
    private let shortcutRepeater = DisplayShortcutRepeater()

    init(
        controller: DisplayVolumeControlling? = nil,
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        shortcutPreferences: DisplayShortcutPreferences? = nil,
        mouseDisplayIDProvider: @escaping @MainActor () -> CGDirectDisplayID? = DisplayShortcutTargets.currentMouseDisplayID
    ) {
        self.localization = localization
        self.controller = controller ?? DisplayVolumeController(localization: localization)
        self.shortcutPreferences = shortcutPreferences ?? DisplayShortcutPreferences(
            storage: UserDefaultsPluginStorage(pluginID: "display-volume")
        )
        self.mouseDisplayIDProvider = mouseDisplayIDProvider
        self.controller.onStateChange = { [weak self] in
            self?.onStateChange?()
        }
    }

    var panelItems: [PluginPanelItem] {
        [
            .row(
                id: Constants.panelItemID,
                initialPlacement: .featurePanel,
                descriptor: rowDescriptor,
                state: rowState,
                action: { [weak self] in self?.handleAction($0) }
            )
        ]
    }

    var rowState: PluginPanelRowState {
        let snapshot = controller.snapshot()

        guard !snapshot.displays.isEmpty else {
            return PluginPanelRowState(
                subtitle: localization.string(
                    "panel.subtitle.noDisplays",
                    defaultValue: "未检测到可调节音量的显示器"
                ),
                isOn: false,
                isEnabled: false,
                isAvailable: true,
                detail: nil,
                errorMessage: snapshot.errorMessage
            )
        }

        return PluginPanelRowState(
            subtitle: subtitle(for: snapshot.displays),
            isOn: false,
            isEnabled: true,
            isAvailable: true,
            detail: isDetailRequested ? buildDetail(for: snapshot.displays) : nil,
            errorMessage: snapshot.errorMessage
        )
    }

    var permissionRequirements: [PluginPermissionRequirement] { [] }
    var settingsPage: PluginSettingsPage? {
        .form(
            description: metadata.defaultDescription,
            sections: [
                PluginSettingsSection(
                    id: "shortcut-target",
                    title: localization.string("settings.shortcutTarget.sectionTitle", defaultValue: "作用范围"),
                    systemImage: "display.2",
                    rows: [
                        PluginSettingsRow(
                            id: DisplayVolumeSettingsSearchEntryID.shortcutTarget,
                            title: localization.string("settings.shortcutTarget.title", defaultValue: "快捷键目标"),
                            description: shortcutPreferences.targetMode.description(localization: localization),
                            systemImage: "cursorarrow.motionlines",
                            control: .picker(
                                selectionID: shortcutPreferences.targetMode.rawValue,
                                options: DisplayShortcutPreferences.TargetMode.allCases.map {
                                    PluginSettingsOption(
                                        id: $0.rawValue,
                                        title: $0.title(localization: localization)
                                    )
                                },
                                style: .segmented
                            )
                        )
                    ]
                )
            ]
        )
    }

    var shortcutDefinitions: [PluginShortcutDefinition] {
        [
            shortcutDefinition(direction: .decrease),
            shortcutDefinition(direction: .increase)
        ]
    }

    var actionDefinitions: [ActionDefinition] {
        DisplayShortcutDirection.allCases.map { direction in
            let title = localization.format(
                "shortcut.titleFormat",
                defaultValue: "%@音量",
                direction.title(localization: localization)
            )
            return ActionDefinition(
                key: ActionKey(providerID: metadata.id, actionID: Constants.shortcutControl.actionID(for: direction)),
                title: title,
                description: localization.format(
                    "shortcut.descriptionFormat",
                    defaultValue: "%@显示器音量。",
                    direction.title(localization: localization)
                ),
                keywords: [
                    localization.string("metadata.title", defaultValue: "显示器音量"),
                    direction.title(localization: localization),
                ],
                systemImage: Constants.shortcutControl.icon(for: direction),
                externalInvocationPolicy: .allowed,
                capabilities: [.automatic, .background, .foregroundInteractive, .cancellable]
            )
        }
    }

    func actionAvailability(for reference: ActionReference) -> ActionAvailability {
        guard Constants.shortcutControl.direction(for: reference.key.actionID) != nil else {
            return .unavailable(PluginKitLocalization.actionUnavailable)
        }
        return controller.snapshot().displays.isEmpty
            ? .unavailable(
                localization.string(
                    "action.unavailable.noDisplays",
                    defaultValue: "未检测到可调节音量的显示器。"
                )
            )
            : .available
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        guard let direction = Constants.shortcutControl.direction(for: invocation.reference.key.actionID) else {
            return ActionExecutionHandle { .failed(message: PluginKitLocalization.actionUnavailable) }
        }
        let snapshot = controller.snapshot()
        let targets = shortcutTargets(in: snapshot)
        guard !targets.isEmpty else {
            let failureMessage = localization.string(
                "action.unavailable.noDisplays",
                defaultValue: "未检测到可调节音量的显示器。"
            )
            return ActionExecutionHandle {
                .failed(message: failureMessage)
            }
        }
        return DisplayShortcutTargets.action(for: targets, delta: direction.multiplier / 100) { [controller] value, id in
            await controller.setVolumeAndWait(value, for: id)
        }
    }

    var settingsSearchEntries: [PluginSettingsSearchEntry] {
        [
            PluginSettingsSearchEntry(
                id: DisplayVolumeSettingsSearchEntryID.shortcutTarget,
                title: localization.string(
                    "settings.shortcutTarget.title",
                    defaultValue: "快捷键目标"
                ),
                description: localization.string(
                    "settings.shortcutTarget.searchDescription",
                    defaultValue: "选择音量快捷键控制的显示器范围。"
                ),
                keywords: [
                    localization.string(
                        "settings.shortcutTarget.sectionTitle",
                        defaultValue: "作用范围"
                    ),
                    localization.string(
                        "settings.shortcutTarget.searchKeyword",
                        defaultValue: "屏幕"
                    )
                ],
                systemImage: "display.2"
            )
        ]
    }

    func refresh() {
        controller.refresh()
    }

    func refreshDisplayTopology() {
        controller.refresh()
        displayTopologyTask?.cancel()
        displayTopologyTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            self?.controller.refresh()
            self?.onStateChange?()
        }
    }

    func handleAction(_ action: PluginPanelAction) {
        switch action {
        case let .setDisclosureExpanded(value):
            isDetailRequested = value
            onStateChange?()
        case let .setSlider(controlID, value, phase):
            guard let displayID = Self.parseDisplayID(from: controlID) else {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools", category: "DisplayVolumePlugin").error(
                    "invalid slider control id \(controlID, privacy: .public)"
                )
                return
            }

            controller.setVolume(value, for: displayID, phase: phase)
            onStateChange?()
        case .invokeAction:
            return
        case .setSwitch,
             .setSelection,
             .setNavigationSelection,
             .clearNavigationSelection,
             .setDate:
            return
        }
    }

    func permissionState(for permissionID: String) -> PluginPermissionState {
        PluginPermissionState(isGranted: true, footnote: nil)
    }

    func handlePermissionAction(id: String) {}
    func handleSettingsAction(_ action: PluginSettingsAction) {
        guard case let .setSelection(controlID, optionID) = action,
              controlID == DisplayVolumeSettingsSearchEntryID.shortcutTarget,
              let mode = DisplayShortcutPreferences.TargetMode(rawValue: optionID)
        else { return }
        shortcutPreferences.targetMode = mode
        onStateChange?()
    }
    func handleShortcutAction(id: String) {
        handleShortcutEvent(id: id, phase: .pressed)
    }

    func handleShortcutEvent(id: String, phase: PluginShortcutEventPhase) {
        switch phase {
        case .pressed:
            startShortcutAction(id: id)
        case .released:
            shortcutRepeater.finish(id)
        }
    }

    func deactivate(reason: PluginDeactivationReason) {
        displayTopologyTask?.cancel()
        shortcutRepeater.cancelAll()
        controller.cancelOutstandingWrites()
    }

    static func parseDisplayID(from controlID: String) -> CGDirectDisplayID? {
        guard
            controlID.hasPrefix(Constants.displayControlPrefix),
            controlID.hasSuffix(Constants.volumeControlSuffix)
        else {
            return nil
        }

        let startIndex = controlID.index(
            controlID.startIndex,
            offsetBy: Constants.displayControlPrefix.count
        )
        let endIndex = controlID.index(
            controlID.endIndex,
            offsetBy: -Constants.volumeControlSuffix.count
        )
        return CGDirectDisplayID(controlID[startIndex..<endIndex])
    }

    private func subtitle(for displays: [DisplayVolumeDisplay]) -> String {
        if displays.count == 1, let display = displays.first {
            return "\(display.display.name) \(Self.percentText(for: display.volume))"
        }

        return localization.format("panel.subtitle.displayCountFormat", defaultValue: "%d 个显示器", displays.count)
    }

    private func buildDetail(for displays: [DisplayVolumeDisplay]) -> PluginPanelDetail {
        let volumeControls = displays.map { display in
            PluginPanelControl(
                id: "\(Constants.displayControlPrefix)\(display.display.id)\(Constants.volumeControlSuffix)",
                kind: .slider,
                options: [],
                selectedOptionID: nil,
                dateValue: nil,
                minimumDate: nil,
                displayedComponents: nil,
                datePickerStyle: nil,
                sectionTitle: display.display.name,
                sliderValue: display.volume,
                sliderBounds: 0...1,
                sliderStep: 0.01,
                valueLabel: Self.percentText(for: display.volume),
                isEnabled: true
            )
        }

        return PluginPanelDetail(
            primaryControls: volumeControls,
            secondaryPanel: nil
        )
    }

    private static func percentText(for volume: Double) -> String {
        "\(Int((volume * 100).rounded()))%"
    }

    private func shortcutDefinition(direction: DisplayShortcutDirection) -> PluginShortcutDefinition {
        let actionID = Constants.shortcutControl.actionID(for: direction)
        let directionTitle = direction.title(localization: localization)

        return PluginShortcutDefinition(
            id: actionID,
            title: localization.format("shortcut.titleFormat", defaultValue: "%@音量", directionTitle),
            description: localization.format("shortcut.descriptionFormat", defaultValue: "%@显示器音量。", directionTitle),
            actionID: actionID,
            scope: .global,
            defaultBinding: nil,
            isRequired: false,
            settingsGroupID: Constants.shortcutGroupID,
            settingsGroupTitle: localization.string(
                "shortcut.settingsGroupTitle",
                defaultValue: "音量快捷键"
            ),
            settingsGroupDescription: localization.string(
                "shortcut.settingsGroupDescription",
                defaultValue: "按所选作用范围调整显示器音量。"
            ),
            settingsControlSystemImage: Constants.shortcutControl.icon(for: direction)
        )
    }

    private func startShortcutAction(id: String) {
        guard !shortcutRepeater.isActive(id), let direction = Constants.shortcutControl.direction(for: id) else { return }
        var snapshot = controller.snapshot()
        if snapshot.displays.isEmpty {
            controller.refresh()
            snapshot = controller.snapshot()
        }
        let targets = shortcutTargets(in: snapshot).map(\.id)
        guard !targets.isEmpty else { return }

        shortcutRepeater.start(
            id, targets: targets, multiplier: direction.multiplier,
            level: { [weak controller] in controller?.shortcutLevel(for: $0) },
            write: { [weak controller] value, id, phase in controller?.setVolume(value, for: id, phase: phase) }
        )
    }

    private func shortcutTargets(in snapshot: DisplayVolumeSnapshot) -> [DisplayVolumeDisplay] {
        DisplayShortcutTargets.select(
            from: snapshot.displays, mode: shortcutPreferences.targetMode, mouseDisplayID: mouseDisplayIDProvider
        )
    }
}


extension DisplayVolumePlugin: PluginPortablePreferencesProviding,
    PluginPortablePreferencesRestorationReporting, PluginPersistentPreferencesChangeSignaling {
    var onPersistentPreferencesChange: (() -> Void)? {
        get { shortcutPreferences.onPersistentPreferencesChange }
        set { shortcutPreferences.onPersistentPreferencesChange = newValue }
    }

    func makePortablePreferencesBackup() -> Data? { shortcutPreferences.portableBackup() }
    func restorePortablePreferences(from data: Data) { _ = restorePortablePreferencesReportingResult(from: data) }
    func restorePortablePreferencesReportingResult(from data: Data) -> Bool {
        guard shortcutPreferences.restorePortableBackup(data) else { return false }
        onStateChange?()
        return true
    }
}
