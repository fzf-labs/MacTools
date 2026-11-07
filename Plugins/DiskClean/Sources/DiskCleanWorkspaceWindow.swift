import AppKit
import SwiftUI
import MacToolsPluginKit

/// Presents the cleanup review outside the host Settings window.
@MainActor
protocol DiskCleanWorkspacePresenting: AnyObject {
    func present()
    func close()
}

/// Used when the plugin is constructed with a test double that cannot host the SwiftUI workspace.
@MainActor
final class DiskCleanInactiveWorkspacePresenter: DiskCleanWorkspacePresenting {
    func present() {}
    func close() {}
}

extension PluginWorkspaceWindowPresenter: DiskCleanWorkspacePresenting {}

@MainActor
enum DiskCleanWorkspacePresenter {
    static func make(
        controller: any DiskCleanControlling,
        developerController: DiskCleanController,
        installersController: DiskCleanController,
        applications: DiskCleanApplicationReviewModel,
        leftovers: DiskCleanApplicationReviewModel,
        localization: PluginLocalization,
        history: any DiskCleanCleanupHistoryProviding
    ) -> any DiskCleanWorkspacePresenting {
        guard let controller = controller as? DiskCleanController else {
            return DiskCleanInactiveWorkspacePresenter()
        }
        let title = localization.string("metadata.title", defaultValue: "磁盘清理")
        return PluginWorkspaceWindowPresenter(title: title) {
            AnyView(
                DiskCleanWorkspaceView(
                    controller: controller,
                    developerController: developerController,
                    installersController: installersController,
                    applications: applications,
                    leftovers: leftovers,
                    localization: localization,
                    history: history
                )
                .background(.background)
            )
        }
    }
}
