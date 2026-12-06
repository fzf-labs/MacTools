import XCTest
@testable import PowerStatusPlugin

final class AppleSMCReaderTests: XCTestCase {
    func testKernelRequestMatchesTheAppleSMCWireLayout() {
        typealias Request = AppleSMCReader.KeyData
        XCTAssertEqual(MemoryLayout<Request>.stride, 80)
        XCTAssertEqual(MemoryLayout<Request>.offset(of: \.keyInfo), 28)
        XCTAssertEqual(MemoryLayout<Request>.offset(of: \.result), 40)
        XCTAssertEqual(MemoryLayout<Request>.offset(of: \.data8), 42)
        XCTAssertEqual(MemoryLayout<Request>.offset(of: \.bytes), 48)
        XCTAssertEqual(MemoryLayout<Request.Bytes>.size, 32)
    }

    func testMetadataIsCachedWhileEverySampleReadsFreshBytes() {
        let device = Device()
        let reader = AppleSMCReader(policy: .fan, call: device.call)
        for value in UInt8(1)...10 {
            device.bytes = [value]
            XCTAssertEqual(reader.value(for: "TC0P"), Double(value))
        }
        XCTAssertEqual(device.metadataReads, 1)
        XCTAssertEqual(device.payloadReads, 10)
    }

    func testStaleMetadataRefreshesAfterEitherKindOfTransportFailure() {
        for failsAtKernel in [false, true] {
            let device = Device()
            let reader = AppleSMCReader(policy: .fan, call: device.call)
            XCTAssertEqual(reader.value(for: "TC0P"), 42)
            device.type = "ui16"
            device.bytes = [1, 2]
            device.staleReadFailsAtKernel = failsAtKernel
            XCTAssertEqual(reader.value(for: "TC0P"), 258)
            XCTAssertEqual(reader.value(for: "TC0P"), 258)
            XCTAssertEqual(device.metadataReads, 2)
            XCTAssertEqual(device.payloadReads, 4)
        }
    }

    func testMetadataExpiryRechecksSameWidthFormatChanges() {
        let device = Device(type: "ui16", bytes: [1, 0])
        var now = ContinuousClock.Instant.now
        let reader = AppleSMCReader(policy: .fan, call: device.call, now: { now })
        XCTAssertEqual(reader.value(for: "TC0P"), 256)
        device.type = "sp78"
        now = now.advanced(by: .seconds(60))
        XCTAssertEqual(reader.value(for: "TC0P"), 1)
        XCTAssertEqual(device.metadataReads, 2)
    }

    func testSensorReadsDetectSameWidthFormatChangesImmediately() {
        let device = Device(type: "ui16", bytes: [1, 0])
        let reader = AppleSMCReader(call: device.call)
        XCTAssertEqual(reader.value(for: "TC0P"), 256)
        device.type = "sp78"
        XCTAssertEqual(reader.value(for: "TC0P"), 1)
        XCTAssertEqual(device.metadataReads, 2)
    }

    func testReadPoliciesPreserveSensorAndFanValueSemantics() {
        let formats: [(type: String, bytes: [UInt8], value: Double)] = [
            ("ui8 ", [42], 42), ("ui16", [0xab, 0xcd], 43_981),
            ("ui32", [0x89, 0xab, 0xcd, 0xef], 2_309_737_967),
            ("sp78", [0xff, 0x80], -0.5), ("flt ", [0, 0, 32, 65], 10),
            ("fpe2", [0x12, 0x37], 1_165),
        ]
        for (type, bytes, expected) in formats {
            let device = Device(type: type, bytes: bytes)
            let sensor = AppleSMCReader(call: device.call)
            let fan = AppleSMCReader(policy: .fan, call: device.call)
            XCTAssertEqual(sensor.value(for: "TC0P"), expected, type)
            XCTAssertEqual(fan.value(for: "F0Ac"), expected, type)
            device.bytes = Array(repeating: 0, count: bytes.count)
            XCTAssertNil(sensor.value(for: "TC0P"), type)
            XCTAssertEqual(fan.value(for: "F0Ac"), 0, type)
        }
    }

    func testInvalidMetadataCannotIssueAnOutOfBoundsPayloadRead() {
        for size: UInt32 in [0, 33, .max] {
            let device = Device()
            device.size = size
            let reader = AppleSMCReader(call: device.call)
            XCTAssertNil(reader.value(for: "TC0P"))
            XCTAssertEqual(device.payloadReads, 0)
        }
    }

    private final class Device {
        var type: String
        var bytes: [UInt8]
        var size: UInt32?
        var staleReadFailsAtKernel = false
        var metadataReads = 0
        var payloadReads = 0

        init(type: String = "ui8 ", bytes: [UInt8] = [42]) {
            self.type = type
            self.bytes = bytes
        }

        func call(_ request: AppleSMCReader.KeyData) -> AppleSMCReader.KeyData? {
            var output = AppleSMCReader.KeyData()
            switch AppleSMCReader.Command(rawValue: request.data8) {
            case .readKeyInfo:
                metadataReads += 1
                output.keyInfo.dataSize = size ?? UInt32(bytes.count)
                output.keyInfo.dataType = AppleSMCReader.fourCharCode(type)
            case .readBytes:
                payloadReads += 1
                if request.keyInfo.dataSize != bytes.count {
                    guard !staleReadFailsAtKernel else { return nil }
                    output.result = 0x84
                    return output
                }
                withUnsafeMutableBytes(of: &output.bytes) { $0.copyBytes(from: bytes) }
            default:
                XCTFail("Unexpected SMC request")
            }
            return output
        }
    }
}
