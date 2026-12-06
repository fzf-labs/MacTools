import CoreGraphics
import Foundation
import MacToolsPluginKit

@testable import DisplayVolumePlugin

@main
struct DisplayDDCMatchingBenchmark {
    static func main() {
        let displayID = CGMainDisplayID()
        precondition(displayID != 0, "A readable main display is required")
        let display = DisplayInfo(
            id: displayID, name: "Benchmark display", isBuiltin: false, isMain: true,
            vendorNumber: nil, modelNumber: nil, serialNumber: .max
        )

        for count in [1, 4, 16, 64] {
            let candidates = (0..<count).map { index in
                Arm64DDCServiceMatcher.CandidateService(
                    service: NSNumber(value: index), serialNumber: index == 0 ? .max : nil,
                    location: "External", edidUUID: "BENCHMARK-\(index)", serviceLocation: index
                )
            }
            func resolve() {
                let matches = Arm64DDCServiceMatcher.resolveServices(for: [display], candidates: candidates)
                precondition(matches.count == 1 && (matches[displayID] as? NSNumber)?.intValue == 0)
            }

            resolve()
            let measurements = (0..<9).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                resolve()
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            }.sorted()
            print("\(count) candidates: \(String(format: "%.4f", measurements[measurements.count / 2])) ms")
        }
    }
}
