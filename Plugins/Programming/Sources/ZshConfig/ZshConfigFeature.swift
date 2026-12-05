import AppKit
import Foundation
import SwiftUI
import MacToolsPluginKit

@MainActor
final class ZshConfigFeature {
    static let id = "zsh-config"

    var panelItems: [PluginPanelItem] {
        let state = rowState
        let descriptor = rowDescriptor
        return [
            .row(id: Self.id, title: metadata.title, description: metadata.defaultDescription,
                 systemImage: metadata.iconName, iconTint: metadata.iconTint, initialPlacement: .featurePanel,
                 descriptor: descriptor, state: state,
                 action: { [weak self] in self?.handleAction($0) }),
            .iconWidget(
                id: "zsh-config-quick-control",
                title: metadata.title,
                systemImage: metadata.iconName,
                control: .button,
                state: state,
                menuActionBehavior: descriptor.menuActionBehavior,
                action: { [weak self] in self?.handleAction($0) }
            ),
        ]
    }


    static let automationPermissionID = "automation"

    // MARK: Metadata

    var metadata: PluginMetadata {
        PluginMetadata(
            id: Self.id,
            title: localization.string("zsh.metadata.title", defaultValue: "zsh 配置"),
            iconName: "curlybraces",
            iconTint: Color(nsColor: .systemGreen),
            order: 72,
            defaultDescription: localization.string("zsh.metadata.description", defaultValue: "快速编辑 zsh 配置文件")
        )
    }

    let rowDescriptor: PluginPanelRowDescriptor

    // MARK: Callbacks

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?

    // MARK: Private

    private let store: ZshConfigStore
    private let localization: PluginLocalization

    // MARK: Init

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
        self.store = ZshConfigStore(localization: localization)
        self.rowDescriptor = PluginPanelRowDescriptor(
            controlStyle: .button,
            menuActionBehavior: .dismissBeforeHandling,
            buttonTitleProvider: { localization.string("panel.button.edit", defaultValue: "编辑") }
        )
    }

    func refresh() {
        store.refreshStatusMap()
        onStateChange?()
    }

    // MARK: - Panel row

    var rowState: PluginPanelRowState {
        PluginPanelRowState(
            subtitle: panelSubtitle,
            isOn: false,
            isEnabled: true,
            isAvailable: true,
            detail: nil,
            errorMessage: nil
        )
    }

    func handleAction(_ action: PluginPanelAction) {
        guard case .invokeAction(controlID: "execute") = action else { return }
        presentPluginWorkspaceWindow()
    }

    var permissionRequirements: [PluginPermissionRequirement] {
        [
            PluginPermissionRequirement(
                id: Self.automationPermissionID,
                kind: .automation,
                title: localization.string("permission.automation.title", defaultValue: "自动化"),
                description: localization.string(
                    "permission.automation.description",
                    defaultValue: "从终端载入配置时需要控制“终端”。"
                )
            ),
        ]
    }

    func permissionState(for permissionID: String) -> PluginPermissionState {
        PluginPermissionState(
            isGranted: false,
            footnote: permissionID == Self.automationPermissionID
                ? localization.string(
                    "permission.automation.footnote",
                    defaultValue: "macOS 会在首次从终端载入配置时请求自动化授权。"
                )
                : nil,
            statusText: permissionID == Self.automationPermissionID
                ? localization.string("permission.automation.status", defaultValue: "按需确认")
                : nil,
            statusSystemImage: permissionID == Self.automationPermissionID ? "cursorarrow.click.2" : nil,
            statusTone: permissionID == Self.automationPermissionID ? .neutral : nil
        )
    }

    func handlePermissionAction(id: String) {
        guard id == Self.automationPermissionID else { return }
        requestPermissionGuidance?(id)
    }

    // MARK: - Configuration

    private lazy var workspacePresenter = PluginWorkspaceWindowPresenter(
        title: metadata.title,
        content: { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                ZshConfigEditorView(store: self.store, localization: self.localization)
                .padding(PluginSettingsTheme.Spacing.pagePadding)
                .background(.background)
            )
        }
    )

    func presentPluginWorkspaceWindow() {
        workspacePresenter.present()
    }

    func closePluginWorkspaceWindow() {
        workspacePresenter.close()
    }

    // MARK: - Private Helpers

    private var panelSubtitle: String {
        let existing = ZshConfigFileType.allCases.filter {
            store.statusMap[$0]?.exists == true
        }
        if existing.isEmpty {
            return localization.string("panel.subtitle.noFiles", defaultValue: "未找到配置文件，点击设置创建")
        }
        return metadata.defaultDescription
    }
}
