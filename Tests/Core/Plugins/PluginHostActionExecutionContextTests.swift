import XCTest
import MacToolsPluginKit
@testable import MacTools

@MainActor
final class PluginHostActionExecutionContextTests: XCTestCase {
    func testProviderNavigationUsesHostSettingsAndMarketplaceFallback() throws {
        let provider = HostContextActionProviderPlugin()
        let consumer = HostContextConsumerPlugin()
        let host = makePluginHostForTests(plugins: [provider, consumer])
        var requests: [AppPresentationRequest] = []
        host.appPresentationHandler = { requests.append($0) }
        let context = try XCTUnwrap(consumer.actionExecutionHostContext)
        context.openProviderSettings(providerID: provider.metadata.id)
        context.openProviderSettings(providerID: "not-installed")
        XCTAssertEqual(requests, [
            .settings(.pluginConfiguration(provider.metadata.id)), .settings(.pluginMarketplace),
        ])
    }

    func testConsumerReceivesLiveCatalogAndExecutionUsesProvider() async throws {
        let provider = HostContextActionProviderPlugin()
        let consumer = HostContextConsumerPlugin()
        let host = makePluginHostForTests(plugins: [provider, consumer])
        let context = try XCTUnwrap(consumer.actionExecutionHostContext)
        let reference = ActionReference(
            key: ActionKey(providerID: provider.metadata.id, actionID: "run")
        )

        let item = try XCTUnwrap(context.item(for: reference))
        XCTAssertEqual(item.reference, reference)
        XCTAssertEqual(item.presentationState, .inactive)
        XCTAssertGreaterThan(consumer.catalogChangeCount, 0)
        let result = await context.execute(reference, source: .test)
        XCTAssertEqual(result, .succeeded(message: "done"))
        XCTAssertEqual(provider.executionCount, 1)
        XCTAssertEqual(context.item(for: reference)?.presentationState, .active)
        _ = host
    }
}

@MainActor
private final class HostContextConsumerPlugin:
    MacToolsPlugin,
    PluginActionExecutionHostContextConsuming
{
    let metadata = PluginMetadata(
        id: "host-context-consumer",
        title: "Consumer",
        iconName: "arrow.triangle.branch",
        iconTint: .blue,
        order: 1,
        defaultDescription: "Consumes actions"
    )
    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var actionExecutionHostContext: PluginActionExecutionHostContext?
    private(set) var catalogChangeCount = 0

    func actionExecutionCatalogDidChange() {
        catalogChangeCount += 1
    }

    func refresh() {}
}

@MainActor
private final class HostContextActionProviderPlugin: MacToolsPlugin, PluginActionProviding {
    let metadata = PluginMetadata(
        id: "host-context-provider",
        title: "Provider",
        iconName: "play.circle",
        iconTint: .green,
        order: 2,
        defaultDescription: "Provides an action"
    )
    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    private(set) var executionCount = 0
    var settingsPage: PluginSettingsPage? { .form(description: "Provider settings", sections: []) }

    var actionDefinitions: [ActionDefinition] {
        [
            ActionDefinition(
                key: ActionKey(providerID: metadata.id, actionID: "run"),
                title: "Run",
                description: "Run provider action",
                systemImage: "play.circle",
                externalInvocationPolicy: .allowed,
                capabilities: [.foregroundInteractive]
            ),
        ]
    }

    var actionCatalogEntries: [ActionCatalogEntry] {
        [
            ActionCatalogEntry(
                reference: ActionReference(key: ActionKey(providerID: metadata.id, actionID: "run")),
                title: "Run",
                presentationState: executionCount > 0 ? .active : .inactive
            ),
        ]
    }

    func actionAvailability(for reference: ActionReference) -> ActionAvailability { .available }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        ActionExecutionHandle { [weak self] in
            self?.executionCount += 1
            self?.onStateChange?()
            return .succeeded(message: "done")
        }
    }

    func refresh() {}
}
