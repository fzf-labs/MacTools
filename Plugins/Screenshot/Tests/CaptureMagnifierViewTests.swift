import AppKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureMagnifierViewTests: XCTestCase {
    func testPixelBoundaryUsesTheSameCellAsTheMagnifierAtEachScale() throws {
        let magnifier = CaptureMagnifierView(showsColorControls: true) { .init(position: "", rgb: "") }
        let image = try makeImage()
        for size in [NSSize(width: 4, height: 3), NSSize(width: 2, height: 1.5), NSSize(width: 2, height: 3)] {
            magnifier.prepare(image: image, size: size)
            let cellWidth = size.width / CGFloat(image.width)
            let cellHeight = size.height / CGFloat(image.height)
            for row in 0..<image.height {
                for column in 0..<image.width {
                    for offset in [0.0, 0.5] {
                        let point = NSPoint(x: (CGFloat(column) + offset) * cellWidth,
                                            y: (CGFloat(image.height - row - 1) + offset) * cellHeight)
                        let sampled = try XCTUnwrap(magnifier.color(at: point))
                        XCTAssertEqual(sampled, MagnifierColorValue(red: row * 16 + column, green: 64, blue: 128))
                    }
                }
            }
        }
    }

    func testReusingTheMagnifierSamplesOnlyTheCurrentImage() throws {
        let magnifier = CaptureMagnifierView { .init(position: "", rgb: "") }
        let point = NSPoint(x: 1.25, y: 1.5)
        for base in [0, 40, 80] {
            magnifier.prepare(image: try makeImage(redBase: base), size: NSSize(width: 4, height: 3))
            XCTAssertEqual(magnifier.color(at: point)?.red, base + 17)
            XCTAssertEqual(magnifier.color(at: point)?.red, base + 17)
            XCTAssertEqual(magnifier.color(at: NSPoint(x: -100, y: -100))?.red, base + 32)
            XCTAssertEqual(magnifier.color(at: NSPoint(x: 100, y: 100))?.red, base + 3)
            XCTAssertNil(magnifier.color(at: NSPoint(x: CGFloat.infinity, y: 0)))
        }
        magnifier.clear()
        XCTAssertNil(magnifier.color(at: point))
    }

    private func makeImage(redBase: Int = 0) throws -> CGImage {
        let width = 4
        let height = 3
        let bytes = (0..<(width * height)).flatMap { pixel -> [UInt8] in
            [UInt8(redBase + (pixel / width) * 16 + pixel % width), 64, 128, 255]
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: width * 4, space: space,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }
}
