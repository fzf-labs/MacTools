import XCTest
import MacToolsPluginKit
@testable import ColorPickerPlugin

@MainActor
final class ColorPickerPluginTests: XCTestCase {
    func testPickOpensTheColorWindowAndCancelLeavesItClosed() async throws {
        let sampler = ScriptedColorSampler()
        let plugin = ColorPickerPlugin(
            context: PluginRuntimeContext(pluginID: "color-picker", storage: MemoryPluginStorage()),
            sampler: sampler,
            copier: ColorCopyRecorder()
        )
        var presented = false
        plugin.onPresentWindow = { presented = true }

        sampler.result = nil
        let cancelled = try plugin.beginAction(ActionInvocation(
            reference: ActionReference(key: ActionKey(providerID: "color-picker", actionID: "pick")),
            source: .test,
            mode: .foreground
        ))
        guard case .cancelled = await cancelled.result() else {
            return XCTFail("Expected a cancelled pick to leave the window closed")
        }
        XCTAssertFalse(presented)

        sampler.result = try XCTUnwrap(ColorSample(red: 1, green: 0, blue: 0))
        let pick = try plugin.beginAction(ActionInvocation(
            reference: ActionReference(key: ActionKey(providerID: "color-picker", actionID: "pick")),
            source: .test,
            mode: .foreground
        ))
        guard case .succeeded = await pick.result() else {
            return XCTFail("Expected the pick to succeed")
        }
        XCTAssertTrue(presented)
        XCTAssertTrue(plugin.panelItems[0].subtitleContains("#FF0000"))
        XCTAssertEqual(plugin.launcherRole(for: ActionReference(key: ActionKey(providerID: "color-picker", actionID: "pick"))), .pluginFeature)
        XCTAssertNil(plugin.launcherRole(for: ActionReference(key: ActionKey(providerID: "color-picker", actionID: "missing"))))
        plugin.handleSettingsAction(.setBoolean(controlID: "copy-on-pick", value: false))
        XCTAssertFalse(plugin.session.store.copyOnPick)
        plugin.deactivate(reason: .disabled)
    }
}

private extension PluginPanelItem {
    @MainActor func subtitleContains(_ text: String) -> Bool {
        guard case let .row(row) = content else { return false }
        return row.state.subtitle.contains(text)
    }
}
