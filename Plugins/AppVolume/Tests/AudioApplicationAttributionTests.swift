import XCTest
@testable import AppVolumePlugin

final class AudioApplicationAttributionTests: XCTestCase {
    func testApplicationLocationsIncludeStandardFoldersAndExcludeHelpersAndOtherFolders() {
        let installedPaths = [
            "/Applications/Vendor/Player.app",
            NSHomeDirectory() + "/Applications/Player.app",
            "/System/Applications/Music.app",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
        ]
        let excludedPaths = [
            "/Applications/Player.app/Contents/Helpers/Audio Helper.app",
            "/Applications/Utilities/afplay",
            "/ApplicationsBackup/Player.app",
            "/Users/Shared/Player.app",
        ]
        XCTAssertTrue(installedPaths.allSatisfy { AppVolumeApplicationLocation.contains(URL(fileURLWithPath: $0)) })
        XCTAssertFalse(excludedPaths.contains { AppVolumeApplicationLocation.contains(URL(fileURLWithPath: $0)) })
    }

    func testRegularApplicationKeepsItsOwnName() {
        let cursor = pid_t(10)
        let music = pid_t(20)
        let resolved = AudioApplicationAttribution.responsibleProcessID(
            processID: music,
            audioBundleIdentifier: "com.apple.Music",
            isRegularApplication: { $0 == music || $0 == cursor },
            isHelperProcess: { _, _ in false },
            parentProcessID: { $0 == music ? cursor : nil },
            regularApplicationID: { _ in nil }
        )

        XCTAssertEqual(resolved, music)
    }

    func testHelperUsesTheOwningApplication() {
        let cursor = pid_t(10)
        let helper = pid_t(11)
        let resolved = AudioApplicationAttribution.responsibleProcessID(
            processID: helper,
            audioBundleIdentifier: "com.todesktop.cursor.helper",
            isRegularApplication: { $0 == cursor },
            isHelperProcess: { _, bundle in bundle?.contains(".helper") == true },
            parentProcessID: { $0 == helper ? cursor : nil },
            regularApplicationID: { _ in nil }
        )

        XCTAssertEqual(resolved, cursor)
    }

    func testUnrelatedChildDoesNotUseTheLaunchingApplication() {
        let cursor = pid_t(10)
        let player = pid_t(30)
        let resolved = AudioApplicationAttribution.responsibleProcessID(
            processID: player,
            audioBundleIdentifier: nil,
            isRegularApplication: { $0 == cursor },
            isHelperProcess: { _, _ in false },
            parentProcessID: { $0 == player ? cursor : nil },
            regularApplicationID: { _ in cursor }
        )

        XCTAssertNil(resolved)
    }

    func testHelperBundleMatchesOwningApplicationWhenTheParentChainDoesNot() {
        let chrome = pid_t(40)
        let resolved = AudioApplicationAttribution.responsibleProcessID(
            processID: pid_t(41),
            audioBundleIdentifier: "com.google.Chrome.helper",
            isRegularApplication: { _ in false },
            isHelperProcess: { _, bundle in bundle?.contains(".helper") == true },
            parentProcessID: { _ in nil },
            regularApplicationID: { bundle in
                bundle.hasPrefix("com.google.Chrome.") ? chrome : nil
            }
        )

        XCTAssertEqual(resolved, chrome)
    }
}
