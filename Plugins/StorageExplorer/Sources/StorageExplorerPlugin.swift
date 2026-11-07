import Foundation
import MacToolsPluginKit
import SwiftUI

public final class StorageExplorerPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        StorageExplorerPluginProvider(context: context)
    }
}

@MainActor
private struct StorageExplorerPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        let localization = PluginLocalization(bundle: context.resourceBundle)
        let controller = StorageExplorerController(
            scanner: StorageExplorerScanner(
                publishesItems: false,
                collectsFileTypeTotals: false
            ),
            copy: StorageExplorerControllerCopy.localized(using: localization),
            snapshotCache: StorageExplorerSnapshotCache()
        )
        return [
            StorageExplorerPlugin(
                controller: controller,
                localization: localization
            )
        ]
    }
}

@MainActor
public final class StorageExplorerPlugin: MacToolsPlugin, PluginRuntimeLocalizationRefreshing, PluginWorkspaceWindowPresenting {
    public let controller: StorageExplorerController
    public let localization: PluginLocalization

    public var onStateChange: (() -> Void)?
    public var requestPermissionGuidance: ((String) -> Void)?
    public var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    public init(
        controller: StorageExplorerController,
        localization: PluginLocalization
    ) {
        self.controller = controller
        self.localization = localization
    }

    public var metadata: PluginMetadata {
        PluginMetadata(
            id: "com.mactools.plugin.storage-explorer",
            title: localization.string("metadata.title", defaultValue: "存储空间分析"),
            iconName: "internaldrive",
            iconTint: .blue,
            order: 55,
            defaultDescription: localization.string("metadata.description", defaultValue: "以层级视图直观分析磁盘占用，找出大文件，在审阅确认后移至废纸篓")
        )
    }

    public func refreshLocalization() {
        controller.refreshLocalization(copy: .localized(using: localization))
        onStateChange?()
    }

    private lazy var workspacePresenter = PluginWorkspaceWindowPresenter(
        title: metadata.title,
        content: { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                StorageExplorerWorkspaceView(
                    controller: self.controller,
                    localization: self.localization
                )
                .background(.background)
            )
        }
    )

    public var settingsPage: PluginSettingsPage? {
        PluginWorkspaceWindowControl.settingsPage(
            localization: localization,
            description: ""
        )
    }

    public func handleSettingsAction(_ action: PluginSettingsAction) {
        guard case .invoke(PluginWorkspaceWindowControl.openID) = action else { return }
        workspacePresenter.present()
    }

    public func presentPluginWorkspaceWindow() {
        workspacePresenter.present()
    }

    public func closePluginWorkspaceWindow() {
        workspacePresenter.close()
    }
}

extension StorageExplorerControllerCopy {
    static func localized(using localization: PluginLocalization) -> Self {
        Self(
            movedToTrash: localization.string("storageExplorer.movedToTrash", defaultValue: "已移至废纸篓"),
            trashOperationFailed: localization.string(
                "storageExplorer.trashOperationFailed",
                defaultValue: "无法将所选项目移至废纸篓。请刷新后重试。"
            ),
            trashPartialFailure: localization.string(
                "storageExplorer.trashPartialFailure",
                defaultValue: "%d 个项目未能移至废纸篓：%@"
            ),
            otherName: localization.string("storageExplorer.other", defaultValue: "其他")
        )
    }
}
