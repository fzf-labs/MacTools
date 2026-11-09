import XCTest
@testable import MacTools

final class MenuBarPanelChromeTests: XCTestCase {
    func testStoredVariantDefaultsToPolishedAndRejectsUnknownValues() {
        let suiteName = "MenuBarPanelChromeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(MenuBarPanelPresentationVariant.stored(in: defaults), .polished)

        defaults.set("unknown", forKey: MenuBarPanelPresentationVariant.userDefaultsKey)
        XCTAssertEqual(MenuBarPanelPresentationVariant.stored(in: defaults), .polished)

        MenuBarPanelPresentationVariant.current.store(in: defaults)
        XCTAssertEqual(MenuBarPanelPresentationVariant.stored(in: defaults), .current)

        MenuBarPanelPresentationVariant.glass.store(in: defaults)
        XCTAssertEqual(MenuBarPanelPresentationVariant.stored(in: defaults), .glass)
    }

    func testGlassShellStaysSolidForCustomThemesAndReduceTransparency() {
        XCTAssertEqual(
            MenuBarPanelChromeResolver.shell(
                variant: .current,
                usesCustomTheme: false,
                reducesTransparency: false,
                supportsNativeGlass: true
            ),
            .themeFill
        )
        XCTAssertEqual(
            MenuBarPanelChromeResolver.shell(
                variant: .polished,
                usesCustomTheme: false,
                reducesTransparency: false,
                supportsNativeGlass: true
            ),
            .themeFill
        )
        XCTAssertEqual(
            MenuBarPanelChromeResolver.shell(
                variant: .glass,
                usesCustomTheme: true,
                reducesTransparency: false,
                supportsNativeGlass: true
            ),
            .themeFill
        )
        XCTAssertEqual(
            MenuBarPanelChromeResolver.shell(
                variant: .glass,
                usesCustomTheme: false,
                reducesTransparency: true,
                supportsNativeGlass: true
            ),
            .themeFill
        )
    }

    func testGlassShellFollowsSystemMaterialWithoutUsingIncreaseContrast() {
        XCTAssertEqual(
            MenuBarPanelChromeResolver.shell(
                variant: .glass,
                usesCustomTheme: false,
                reducesTransparency: false,
                supportsNativeGlass: true
            ),
            .nativeGlass
        )
        XCTAssertEqual(
            MenuBarPanelChromeResolver.shell(
                variant: .glass,
                usesCustomTheme: false,
                reducesTransparency: false,
                supportsNativeGlass: false
            ),
            .popoverMaterial
        )
        XCTAssertFalse(
            MenuBarPanelChromeResolver.strengthensContentBoundary(
                shell: .themeFill,
                increasesContrast: true
            )
        )
        XCTAssertTrue(
            MenuBarPanelChromeResolver.strengthensContentBoundary(
                shell: .nativeGlass,
                increasesContrast: true
            )
        )
        XCTAssertTrue(
            MenuBarPanelChromeResolver.strengthensContentBoundary(
                shell: .popoverMaterial,
                increasesContrast: true
            )
        )
        XCTAssertFalse(
            MenuBarPanelChromeResolver.strengthensContentBoundary(
                shell: .nativeGlass,
                increasesContrast: false
            )
        )
    }
}
