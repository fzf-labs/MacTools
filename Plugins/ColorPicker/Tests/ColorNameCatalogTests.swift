import XCTest
@testable import ColorPickerPlugin

final class ColorNameCatalogTests: XCTestCase {
    func testExactCSSNameUsesTheRequestedLanguage() throws {
        let red = try XCTUnwrap(ColorTextCodec.parse("#FF0000"))
        let english = ColorNameCatalog.match(red, locale: Locale(identifier: "en"))
        XCTAssertEqual(english.id, "red")
        XCTAssertEqual(english.localizedName, "Red")
        XCTAssertTrue(english.isExact)

        let chinese = ColorNameCatalog.match(red, locale: Locale(identifier: "zh-Hans"))
        XCTAssertEqual(chinese.localizedName, "红")
        let traditional = ColorNameCatalog.match(red, locale: Locale(identifier: "zh-Hant"))
        XCTAssertEqual(traditional.localizedName, "紅")
    }

    func testNearestNameIsMarkedApproximate() throws {
        let shifted = try XCTUnwrap(ColorTextCodec.parse("#EE0000"))
        let match = ColorNameCatalog.match(shifted, locale: Locale(identifier: "en"))
        XCTAssertEqual(match.id, "red")
        XCTAssertFalse(match.isExact)
        XCTAssertEqual(ColorNameCatalog.match(try XCTUnwrap(ColorTextCodec.parse("#1E90FF")), locale: Locale(identifier: "en")).id, "dodgerblue")
    }
}
