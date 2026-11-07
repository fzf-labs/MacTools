import MacToolsPluginKit
import SwiftUI

/// One programming function and the window it owns.
///
/// Add a tool by appending another instance to the plugin's tool list, then declare
/// the same action ID in `plugin.json`.
@MainActor
final class ProgrammingToolWindow {
    let id: String
    let systemImage: String
    let keywords: [String]
    private let localization: PluginLocalization
    private let titleKey: String
    private let titleDefault: String
    private let summaryKey: String
    private let summaryDefault: String
    private let contentSize: CGSize
    private let minimumSize: CGSize
    private let makeContent: () -> AnyView
    private let onPrepare: () -> Void
    private let onPresent: () -> Void
    private let onClose: () -> Void
    private var window: PluginWorkspaceWindowPresenter?

    init(
        id: String,
        localization: PluginLocalization,
        titleKey: String,
        titleDefault: String,
        summaryKey: String,
        summaryDefault: String,
        systemImage: String,
        keywords: [String],
        contentSize: CGSize,
        minimumSize: CGSize,
        onPrepare: @escaping () -> Void = {},
        onPresent: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {},
        content: @escaping () -> AnyView
    ) {
        self.id = id
        self.localization = localization
        self.titleKey = titleKey
        self.titleDefault = titleDefault
        self.summaryKey = summaryKey
        self.summaryDefault = summaryDefault
        self.systemImage = systemImage
        self.keywords = keywords
        self.contentSize = contentSize
        self.minimumSize = minimumSize
        self.onPresent = onPresent
        self.onClose = onClose
        self.onPrepare = onPrepare
        self.makeContent = content
    }

    var title: String {
        localization.string(titleKey, defaultValue: titleDefault)
    }

    var summary: String {
        localization.string(summaryKey, defaultValue: summaryDefault)
    }

    func actionDefinition(providerID: String) -> ActionDefinition {
        ActionDefinition(
            key: ActionKey(providerID: providerID, actionID: id),
            title: title,
            description: summary,
            keywords: keywords,
            systemImage: systemImage,
            externalInvocationPolicy: .unavailable,
            capabilities: [.foregroundInteractive]
        )
    }

    func present() {
        if window == nil {
            onPrepare()
            window = PluginWorkspaceWindowPresenter(
                title: title,
                contentSize: contentSize,
                minimumSize: minimumSize,
                onPresent: onPresent,
                onClose: { [weak self] in
                    self?.onClose()
                    self?.window = nil
                },
                content: makeContent
            )
        }
        window?.present()
    }

    func close() {
        window?.close()
    }
}
