import Foundation
import MacToolsPluginKit
import SwiftUI

/// Supplies the existing Launcher and settings entry until the workspace is requested.
@MainActor
final class DeferredPluginWorkspace: MacToolsPlugin, PluginWorkspaceWindowPresenting {
    let record: PluginPackageRecord
    private let present: () -> Void

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    init(record: PluginPackageRecord, present: @escaping () -> Void) {
        self.record = record
        self.present = present
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: record.id,
            title: record.manifest.displayName,
            iconName: record.manifest.deferredWorkspace?.systemImage ?? "macwindow",
            iconTint: .blue,
            order: record.manifest.deferredWorkspace?.order ?? 0,
            defaultDescription: record.manifest.localizedSummary ?? ""
        )
    }

    var settingsPage: PluginSettingsPage? {
        PluginWorkspaceWindowControl.settingsPage(
            localization: PluginLocalization(bundle: .main),
            description: ""
        )
    }

    func presentPluginWorkspaceWindow() { present() }
    func closePluginWorkspaceWindow() {}

    func handleSettingsAction(_ action: PluginSettingsAction) {
        if case .invoke(PluginWorkspaceWindowControl.openID) = action { present() }
    }
}
