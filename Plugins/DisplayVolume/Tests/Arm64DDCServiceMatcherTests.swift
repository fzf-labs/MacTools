import CoreGraphics
import IOKit.graphics
import MacToolsPluginKit
import XCTest
@testable import DisplayVolumePlugin

final class Arm64DDCServiceMatcherTests: XCTestCase {
    func testMetadataReadsAndIdentityMatchesAreIndependentOfInputOrder() {
        let displays = [display(1), display(2), display(3, builtin: true)]
        let candidates = (1...3).map { id in
            Arm64DDCServiceMatcher.CandidateService(
                service: NSNumber(value: id),
                location: "External",
                ioDisplayLocation: "port-\(id)"
            )
        }

        for displayOrder in [displays, Array(displays.reversed())] {
            for candidateOrder in [candidates, Array(candidates.reversed())] {
                var metadataReads: [CGDirectDisplayID: Int] = [:]
                let result = Arm64DDCServiceMatcher.resolveServices(
                    for: displayOrder,
                    candidates: candidateOrder,
                    readDisplayInfo: { id in
                        metadataReads[id, default: 0] += 1
                        return [kIODisplayLocationKey: "port-\(id)"]
                    },
                    readFramebufferLocation: { _ in
                        XCTFail("The display dictionary already supplies a port")
                        return nil
                    }
                )
                XCTAssertEqual(metadataReads, [1: 1, 2: 1])
                XCTAssertEqual(result[1] as? NSNumber, 1)
                XCTAssertEqual(result[2] as? NSNumber, 2)
                XCTAssertEqual(result.count, 2)
            }
        }
    }

    func testFallbackUsesStableOrderOnlyWithACompleteSetOfExternalCandidates() {
        let displays = [display(1), display(2)]
        let candidates = [
            Arm64DDCServiceMatcher.CandidateService(service: NSNumber(value: 3), location: "Internal"),
            Arm64DDCServiceMatcher.CandidateService(service: NSNumber(value: 1), location: "External", serviceLocation: 2),
            Arm64DDCServiceMatcher.CandidateService(service: NSNumber(value: 2), location: "External", serviceLocation: 1),
        ]
        let matched = Arm64DDCServiceMatcher.resolveServices(
            for: displays, candidates: candidates, readDisplayInfo: { _ in nil },
            readFramebufferLocation: { id in id == 1 ? "port-b" : "port-a" }
        )
        XCTAssertEqual(matched[1] as? NSNumber, 1)
        XCTAssertEqual(matched[2] as? NSNumber, 2)

        let incomplete = Arm64DDCServiceMatcher.resolveServices(
            for: displays, candidates: Array(candidates.dropLast()), readDisplayInfo: { _ in nil },
            readFramebufferLocation: { _ in nil }
        )
        XCTAssertTrue(incomplete.isEmpty)
    }

    func testEDIDMatchesPreserveCaseInsensitivityAndProductByteOrder() {
        for identifier in ["1234-CDAB", "1234-cdab"] {
            let candidates = [
                Arm64DDCServiceMatcher.CandidateService(service: NSNumber(value: 1), edidUUID: "1234-ABCD"),
                Arm64DDCServiceMatcher.CandidateService(service: NSNumber(value: 2), edidUUID: identifier),
            ]
            let result = Arm64DDCServiceMatcher.resolveServices(
                for: [display(1)], candidates: candidates,
                readDisplayInfo: { _ in [kDisplayVendorID: 0x1234, kDisplayProductID: 0xabcd] },
                readFramebufferLocation: { _ in nil }
            )
            XCTAssertEqual(result[1] as? NSNumber, 2)
        }
    }

    private func display(_ id: CGDirectDisplayID, builtin: Bool = false) -> DisplayInfo {
        DisplayInfo(id: id, name: "Display", isBuiltin: builtin, isMain: false,
                    vendorNumber: nil, modelNumber: nil, serialNumber: nil)
    }
}
