import XCTest
@testable import FanControlPlugin

@MainActor
final class FanControlSMCWriterTests: XCTestCase {
    func testNightlyUsesSeparateHelperInstallPathWithoutChangingStable() {
        let stablePath = "/Library/PrivilegedHelperTools/cc.ggbond.mactools.fan-control.smc-helper"
        for channel in [nil, "stable", "development", "unknown"] {
            XCTAssertEqual(FanControlSMCWriter(releaseChannel: channel).helperInstallPath, stablePath)
        }
        XCTAssertEqual(
            FanControlSMCWriter(releaseChannel: "nightly").helperInstallPath,
            stablePath + ".nightly"
        )
    }

    func testHelperPrivilegesRejectEverySingleBitChangeAndMissingAttribute() {
        let valid: [FileAttributeKey: Any] = [
            .ownerAccountID: NSNumber(value: 0),
            .groupOwnerAccountID: NSNumber(value: 0),
            .posixPermissions: NSNumber(value: 0o4755)
        ]

        XCTAssertTrue(FanControlSMCWriter.helperHasExpectedPrivileges(attributes: valid))

        for key: FileAttributeKey in [.ownerAccountID, .groupOwnerAccountID] {
            for invalidID in [1, 20, 501, 65_534] {
                XCTAssertFalse(FanControlSMCWriter.helperHasExpectedPrivileges(
                    attributes: attributes(from: valid, replacing: key, with: invalidID)
                ))
            }
        }
        for bit in 0..<12 {
            let invalidMode = 0o4755 ^ (1 << bit)
            let invalidAttributes = attributes(from: valid, replacing: .posixPermissions, with: invalidMode)
            XCTAssertFalse(FanControlSMCWriter.helperHasExpectedPrivileges(attributes: invalidAttributes))
        }
        for key in valid.keys {
            var missing = valid
            missing.removeValue(forKey: key)
            XCTAssertFalse(FanControlSMCWriter.helperHasExpectedPrivileges(attributes: missing))
        }
    }

    private func attributes(
        from source: [FileAttributeKey: Any],
        replacing key: FileAttributeKey,
        with value: Int
    ) -> [FileAttributeKey: Any] {
        var result = source
        result[key] = NSNumber(value: value)
        return result
    }
}
