import XCTest
@testable import ColorPickerPlugin

final class ColorCodecTests: XCTestCase {
    func testHexRGBAndPrimaryConversionsRoundTrip() throws {
        let red = try XCTUnwrap(ColorTextCodec.parse("#f00"))
        XCTAssertEqual(ColorTextCodec.hex(red, uppercase: true), "#FF0000")
        XCTAssertEqual(ColorTextCodec.hex(red, uppercase: false), "#ff0000")
        XCTAssertEqual(ColorTextCodec.string(for: red, format: .rgb, uppercaseHex: true), "rgb(255, 0, 0)")
        XCTAssertEqual(ColorTextCodec.string(for: red, format: .hsl, uppercaseHex: true), "hsl(0, 100%, 50%)")
        XCTAssertEqual(ColorTextCodec.string(for: red, format: .hsb, uppercaseHex: true), "hsb(0, 100%, 100%)")

        let green = try XCTUnwrap(ColorTextCodec.parse("hsl(120, 100%, 50%)"))
        XCTAssertEqual(ColorTextCodec.hex(green, uppercase: true), "#00FF00")
        let blue = try XCTUnwrap(ColorTextCodec.parse("hsb(240, 100%, 100%)"))
        XCTAssertEqual(ColorTextCodec.hex(blue, uppercase: true), "#0000FF")
        let dodger = try XCTUnwrap(ColorTextCodec.parse("rgb(30, 144, 255)"))
        XCTAssertEqual(ColorTextCodec.hex(dodger, uppercase: true), "#1E90FF")
        XCTAssertEqual(ColorTextCodec.parse("dodger blue")?.identity, dodger.identity)
        XCTAssertEqual(ColorTextCodec.parse("grey")?.identity, ColorTextCodec.parse("#808080")?.identity)
        XCTAssertEqual(ColorTextCodec.parse("红色")?.identity, red.identity)
    }

    func testAlphaHexRoundTripsAndRejectedTextStaysNil() throws {
        let translucent = try XCTUnwrap(ColorTextCodec.parse("#FF000080"))
        XCTAssertEqual(ColorTextCodec.hex(translucent, uppercase: true), "#FF000080")
        XCTAssertEqual(
            ColorTextCodec.string(for: translucent, format: .rgb, uppercaseHex: true),
            "rgba(255, 0, 0, 0.502)"
        )
        XCTAssertEqual(ColorTextCodec.parse("rgba(255, 0, 0, 0.502)")?.identity, translucent.identity)
        XCTAssertNil(ColorTextCodec.parse("not-a-color"))
        XCTAssertNil(ColorTextCodec.parse("rgb(999, 0, 0)"))
        XCTAssertNil(ColorTextCodec.parse(""))
    }

    func testContrastBoundaries() throws {
        let blackOnWhite = ColorSample.black.contrast(against: .white)
        XCTAssertEqual(blackOnWhite.ratio, 21, accuracy: 0.01)
        XCTAssertEqual(blackOnWhite.level, .aaa)

        let whiteOnWhite = ColorSample.white.contrast(against: .white)
        XCTAssertEqual(whiteOnWhite.ratio, 1, accuracy: 0.01)
        XCTAssertEqual(whiteOnWhite.level, .insufficient)

        let veil = try XCTUnwrap(ColorSample(red: 0, green: 0, blue: 0, alpha: 0.5))
        let reading = veil.contrast(against: .white)
        XCTAssertEqual(reading.ratio, 3.98, accuracy: 0.05)
        XCTAssertEqual(reading.level, .largeText)
    }
}
