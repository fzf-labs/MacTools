import XCTest
@testable import DisplayVolumePlugin

final class DDCWireTests: XCTestCase {
    private func reply(current: UInt16, maximum: UInt16) -> [UInt8] {
        let payload: [UInt8] = [0x6e, 0x88, 0x02, 0, 0x62, 0,
                                UInt8(maximum >> 8), UInt8(truncatingIfNeeded: maximum),
                                UInt8(current >> 8), UInt8(truncatingIfNeeded: current)]
        return payload + [payload.reduce(UInt8(0x50), ^)]
    }

    func testVolumeRepliesDecodeBothBytesOfEveryValue() throws {
        let boundaries: [UInt16] = [0, 1, 40, 100, 255, 256, 32_768, .max]
        for maximum in boundaries {
            for current in boundaries {
                let value = try XCTUnwrap(DDCWire.parseReply(reply(current: current, maximum: maximum), expectedFeature: .volume))
                XCTAssertEqual(value.current, current)
                XCTAssertEqual(value.maximum, maximum)
            }
        }
    }

    func testVolumeRejectsAnyWrongHeaderFieldEvenWithAValidChecksum() {
        let valid = reply(current: 40, maximum: 100)
        for field in 0...4 {
            for replacement in UInt8.min...UInt8.max where replacement != valid[field] {
                var payload = Array(valid.dropLast())
                payload[field] = replacement
                let mutated = payload + [payload.reduce(UInt8(0x50), ^)]
                XCTAssertNil(DDCWire.parseReply(mutated, expectedFeature: .volume))
            }
        }
    }

    func testVolumeRejectsTruncationExtensionAndAnySingleBitFlip() {
        let valid = reply(current: 40, maximum: 100)
        for count in 0..<valid.count {
            XCTAssertNil(DDCWire.parseReply(Array(valid.prefix(count)), expectedFeature: .volume))
        }
        XCTAssertNil(DDCWire.parseReply(valid + [0], expectedFeature: .volume))
        for index in valid.indices {
            for bit in 0..<8 {
                var corrupted = valid
                corrupted[index] ^= 1 << bit
                XCTAssertNil(DDCWire.parseReply(corrupted, expectedFeature: .volume))
            }
        }
    }

    func testBrightnessStillAcceptsItsLegacyReplyHeaders() throws {
        let payload: [UInt8] = [0x91, 0x08, 0x02, 0, 0x10, 0, 1, 0, 0, 40, 0]
        let frame = payload + [payload.reduce(UInt8(0x50), ^)]
        let value = try XCTUnwrap(DDCWire.parseReply(frame, expectedFeature: nil))
        XCTAssertEqual(value.current, 40)
        XCTAssertEqual(value.maximum, 256)
    }
}
