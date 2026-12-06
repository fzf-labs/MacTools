import Darwin
import Foundation
import XCTest

@testable import MacTools

@MainActor
final class CaptureSessionGateTests: XCTestCase {
    func testPreloadCleanupDiscardsAnyPriorFlagAndPreservesOtherFiles() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: directory) }

        let priorFlag = directory.appendingPathComponent("mactools-capture-\(getpid()).lock")
        let otherFlag = directory.appendingPathComponent("mactools-capture-\(Int64(getpid()) + 1).lock")
        let held = withUnsafeBytes(of: Int32(1)) { Data($0) }
        try held.write(to: otherFlag)

        let priorContents: [Data?] = [nil, Data(), withUnsafeBytes(of: Int32(0)) { Data($0) }, held]
        for contents in priorContents {
            if let contents { try contents.write(to: priorFlag) }
            try CaptureSessionGate.discardStaleState(in: directory)
            XCTAssertFalse(fileManager.fileExists(atPath: priorFlag.path))
            XCTAssertEqual(try Data(contentsOf: otherFlag), held)
        }
    }
}
