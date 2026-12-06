import Foundation
import XCTest
@testable import DiskCleanPlugin

final class DiskCleanPurgeRootPolicyTests: XCTestCase {
    func testRejectsBroadRootsWhileAllowingProjectSubfolders() {
        for path in ["/", "/Applications", "/System", "/Users", "/Library", "/Volumes", "/home", NSHomeDirectory()] {
            XCTAssertTrue(DiskCleanPurgeRootPolicy.isTooBroad(path), path)
        }
        let otherHomes = ["/Users", "/home"].flatMap { parent in
            ["Another", "Shared Account", "\u{0301}Name"].map { parent + "/" + $0 }
        }
        for home in [NSHomeDirectory()] + otherHomes {
            XCTAssertTrue(DiskCleanPurgeRootPolicy.isTooBroad(home), home)
            for name in ["Desktop", "Documents", "Downloads"] {
                let personalFolder = home + "/" + name
                XCTAssertTrue(DiskCleanPurgeRootPolicy.isTooBroad(personalFolder), personalFolder)
                for project in ["MyApp", "🚀 Project", "\u{0308}Build"] {
                    let projectFolder = personalFolder + "/" + project
                    XCTAssertFalse(DiskCleanPurgeRootPolicy.isTooBroad(projectFolder), projectFolder)
                }
            }
        }
    }
}
