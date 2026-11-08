import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ProgrammingPlugin

final class QRCodeTests: XCTestCase {
    func testWiFiPayloadEscapesAndParses() throws {
        let payload = try XCTUnwrap(
            QRWiFiPayload.make(ssid: "foo;bar", password: "a:b\\c", security: .wpa, hidden: true)
        )
        XCTAssertEqual(payload, "WIFI:T:WPA;S:foo\\;bar;P:a\\:b\\\\c;H:true;;")
        let network = try XCTUnwrap(QRWiFiPayload.parse(payload))
        XCTAssertEqual(network.ssid, "foo;bar")
        XCTAssertEqual(network.password, "a:b\\c")
        XCTAssertEqual(network.security, "WPA")
        XCTAssertTrue(network.hidden)
        XCTAssertEqual(QRCodeMeaning.interpret(payload), .wifi(network))
    }

    func testWiFiOmitsPasswordWithoutSecurityAndRequiresName() {
        var request = QRCodeRequest(kind: .wifi, ssid: "  cafe  ", password: "secret", security: .none, hidden: false)
        XCTAssertEqual(request.payload, "WIFI:T:nopass;S:cafe;P:;H:false;;")
        request.ssid = "   "
        XCTAssertNil(request.payload)
        XCTAssertNil(QRWiFiPayload.parse("WIFI:T:WPA;P:secret;;"))
        XCTAssertNil(QRWiFiPayload.parse("hello"))
    }

    func testTextPayloadTrimsEdgesAndLinksStayWebURLs() {
        XCTAssertEqual(QRCodeRequest(text: "  hello\n").payload, "hello")
        XCTAssertNil(QRCodeRequest(text: " \n ").payload)
        XCTAssertEqual(QRCodeLink.url(in: "https://example.com/a?q=1")?.host, "example.com")
        XCTAssertNil(QRCodeLink.url(in: "javascript:alert(1)"))
        XCTAssertNil(QRCodeLink.url(in: "file:///tmp/secret"))
        XCTAssertNil(QRCodeLink.url(in: "https://example.com\nmore"))
        XCTAssertEqual(QRCodeMeaning.interpret("plain text"), .text("plain text"))
    }

    func testFilenameUsesHostSSIDOrFallback() {
        XCTAssertEqual(
            QRCodeFilename.make(for: QRCodeRequest(text: "https://example.com/docs"), fallback: "二维码"),
            "example.com.png"
        )
        XCTAssertEqual(
            QRCodeFilename.make(for: QRCodeRequest(text: "  Hello\nWorld"), fallback: "二维码"),
            "Hello.png"
        )
        XCTAssertEqual(
            QRCodeFilename.make(for: QRCodeRequest(kind: .wifi, ssid: "My / Net"), fallback: "二维码"),
            "My Net.png"
        )
        XCTAssertEqual(
            QRCodeFilename.make(for: QRCodeRequest(text: "   "), fallback: "二维码"),
            "二维码.png"
        )
    }

    func testGeneratedCodeRoundTripsTextChineseAndWiFi() throws {
        for payload in ["https://example.com/docs", "编程工具", "你好 👋"] {
            let image = try QRCodeCodec.generate(payload, correction: .medium).get()
            XCTAssertGreaterThanOrEqual(image.pixelSize, 1_024)
            XCTAssertEqual(image.pixelSize % (image.moduleCount + QRCodeCodec.quietZoneModules * 2), 0)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(image.png as CFData, nil))
            let rendered = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(rendered.width, image.pixelSize)
            XCTAssertEqual(rendered.height, image.pixelSize)
            let scan = try QRCodeCodec.scan(image.png).get()
            XCTAssertEqual(scan.values, [payload])
        }

        let wifi = try XCTUnwrap(QRWiFiPayload.make(ssid: "Office", password: "correct horse", security: .wpa, hidden: false))
        let image = try QRCodeCodec.generate(wifi, correction: .high).get()
        XCTAssertEqual(try QRCodeCodec.scan(image.png).get().values, [wifi])
        for level in QRCorrectionLevel.allCases {
            let encoded = try QRCodeCodec.generate("https://example.com", correction: level).get()
            XCTAssertEqual(try QRCodeCodec.scan(encoded.png).get().values, ["https://example.com"])
        }
    }

    func testCapacityAndUnreadableInput() throws {
        XCTAssertEqual(QRCodeCodec.generate("", correction: .medium), .failure(.empty))
        let over = String(repeating: "a", count: QRCorrectionLevel.high.maximumBytes + 1)
        XCTAssertEqual(QRCodeCodec.generate(over, correction: .high), .failure(.tooLong))
        let exact = String(repeating: "b", count: QRCorrectionLevel.high.maximumBytes)
        _ = try QRCodeCodec.generate(exact, correction: .high).get()
        XCTAssertEqual(QRCodeCodec.scan(Data("not an image".utf8)), .failure(.unreadable))
        let blank = try XCTUnwrap(solidPNG())
        XCTAssertEqual(try QRCodeCodec.scan(blank).get().values, [])
    }

    @MainActor
    func testClipboardImageRoundTrips() throws {
        let image = try QRCodeCodec.generate("clipboard", correction: .medium).get()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(QRCodeClipboard.writePNG(image.png, to: pasteboard))
        let data = try XCTUnwrap(QRCodeClipboard.imageData(from: pasteboard))
        XCTAssertEqual(try QRCodeCodec.scan(data).get().values, ["clipboard"])
        XCTAssertNil(QRCodeClipboard.imageData(from: NSPasteboard(name: .init(UUID().uuidString))))
    }

    private func solidPNG() -> Data? {
        guard let context = CGContext(
            data: nil,
            width: 64,
            height: 64,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
