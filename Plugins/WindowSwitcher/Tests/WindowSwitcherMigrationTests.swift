import AppKit
import Carbon.HIToolbox
import XCTest
@testable import WindowSwitcherPlugin

@MainActor
final class WindowSwitcherMigrationTests: XCTestCase {
    func testStableProfileKeepsDirectKeyModeAcrossRelaunch() {
        let storage = WindowSwitcherMemoryStorage()
        storage.set(Data(#"{"mode":"keyWindow","sortMode":"recentUse"}"#.utf8), forKey: "configuration")
        storage.set(Data(#"{"version":1,"manual":{"fixture":"cmd+w"},"automatic":{"other":"j"}}"#.utf8), forKey: "shortcut-bindings")
        let store = WindowSwitcherStore(storage: storage)
        XCTAssertEqual(store.configuration.mode, .keyWindow)
        XCTAssertTrue(store.configuration.protectsLegacyCommands)
        let reopened = WindowSwitcherStore(storage: storage)
        XCTAssertEqual(reopened.configuration.mode, .keyWindow)
        store.setMode(.searchSelect)
        XCTAssertEqual(WindowSwitcherStore(storage: storage).configuration.mode, .searchSelect)
        XCTAssertTrue(store.configuration.protectsLegacyCommands)
        store.setMode(.keyWindow)
        XCTAssertEqual(WindowSwitcherStore(storage: storage).configuration.mode, .keyWindow)
    }

    func testNewInstallStartsInSearchAndExperimentalSearchDoesNotRevert() {
        let fresh = WindowSwitcherStore(storage: WindowSwitcherMemoryStorage())
        XCTAssertEqual(fresh.configuration.mode, .searchSelect)
        XCTAssertTrue(fresh.configuration.usesCompanionDefaults)
        XCTAssertTrue(fresh.configuration.showsPreview)
        let storage = WindowSwitcherMemoryStorage()
        storage.set(Data(#"{"mode":"keyWindow","usesCompanionDefaults":false,"showsPreview":true}"#.utf8), forKey: "configuration")
        let upgraded = WindowSwitcherStore(storage: storage)
        XCTAssertEqual(upgraded.configuration.mode, .searchSelect)
        XCTAssertTrue(upgraded.configuration.showsPreview)
        XCTAssertFalse(upgraded.configuration.usesCompanionDefaults)
        upgraded.setMode(.keyWindow)
        XCTAssertEqual(WindowSwitcherStore(storage: storage).configuration.mode, .keyWindow)
    }

    func testBindingsWithoutConfigurationIdentifyAnExistingInstallation() {
        let storage = WindowSwitcherMemoryStorage()
        storage.set(Data(#"{"version":1,"manual":{"fixture":"f"},"automatic":{}}"#.utf8), forKey: "shortcut-bindings")
        XCTAssertEqual(WindowSwitcherStore(storage: storage).configuration.mode, .keyWindow)
    }

}
