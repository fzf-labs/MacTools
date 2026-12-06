import XCTest
@testable import FanControlPlugin

@MainActor
final class FanControlSMCReaderTests: XCTestCase {
    func testSnapshotBoundsFanCountToAddressableKeys() {
        for reported: Float in [.nan, -.infinity, .infinity, -1, 0, 0.5, 10.5, 11, 1_000_000] {
            XCTAssertEqual(makeReader(fanCount: reported).readSnapshot(), .empty)
        }
        for valid: Float in [1, 2, 10] {
            let snapshot = makeReader(fanCount: valid).readSnapshot()
            XCTAssertEqual(snapshot.fanCount, Int(valid))
            XCTAssertEqual(snapshot.fanSpeeds, Array(repeating: 0, count: Int(valid)))
            XCTAssertEqual(snapshot.fanMaxSpeeds, Array(repeating: FanRPMLimits.fallbackMax, count: Int(valid)))
        }
    }

    private func makeReader(fanCount: Float) -> FanControlSMCReader {
        let smc = AppleSMCReader(policy: .fan, call: { request in
            guard request.key == AppleSMCReader.fourCharCode("FNum") else { return nil }
            var response = AppleSMCReader.KeyData()
            if request.data8 == AppleSMCReader.Command.readKeyInfo.rawValue {
                response.keyInfo.dataType = AppleSMCReader.fourCharCode("flt ")
                response.keyInfo.dataSize = 4
            } else {
                var bytes = fanCount.bitPattern.littleEndian
                withUnsafeBytes(of: &bytes) { source in
                    withUnsafeMutableBytes(of: &response.bytes) { $0.copyBytes(from: source) }
                }
            }
            return response
        })
        return FanControlSMCReader(smc: smc)
    }
}
