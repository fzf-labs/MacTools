import Foundation

@testable import DiskCleanPlugin

@main
struct DiskCleanPathReviewBenchmark {
    static func main() throws {
        for count in [500, 5_000] {
            try run(count: count)
        }
    }

    private static func run(count: Int) throws {
        let planned = (0..<count).map { "/fixture/Library/Caches/reviewed-\($0)" }
        let excluded = (0..<count).map { "/fixture/Library/Caches/protected-\($0)/state" }
        let target = DiskCleanRuleTarget(id: "fixture", legacyRuleID: "fixture", category: .userEssentials,
                                         risk: .low, kind: .path(globs: []), reservedRootPaths: [])
        let hits = planned.map { path in
            DiskCleanTargetHit(target: target, item: .init(path: path, isDirectory: true,
                                                           isSymlink: false, resolvedSymlinkTarget: nil), specificity: 1)
        }
        let assembler = DiskCleanCandidateAssembler(fileSystem: UnusedFileSystem())
        let whitelist = DiskCleanWhitelistStore(homeDirectory: "/fixture",
                                                customRules: ["/fixture/Library/Caches/Retain"])
        let singlePlan = Array(planned.prefix(1))

        let checks = try (0..<3).map { _ in
            try measure {
                try DiskCleanPlanner.assertNoAncestorViolation(plannedPaths: planned, exclusionPaths: excluded,
                                                               reservedPrefixes: ["/fixture/private"])
            }
        }
        let candidates = (0..<3).map { _ in
            measure { precondition(assembler.assemble(hits: hits).count == count) }
        }
        let singleChecks = try (0..<9).map { _ in
            try measure {
                try DiskCleanPlanner.assertNoAncestorViolation(plannedPaths: singlePlan, exclusionPaths: excluded,
                                                               reservedPrefixes: ["/fixture/private"])
            }
        }
        let whitelistChecks = (0..<3).map { _ in
            measure {
                for path in planned {
                    precondition(whitelist.matchingRule(for: path) == nil)
                }
            }
        }
        report(count, "protected-path validation", checks)
        report(count, "candidate assembly", candidates)
        report(count, "single-item validation", singleChecks)
        report(count, "whitelist review", whitelistChecks)
    }

    private static func measure(_ work: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private static func report(_ count: Int, _ name: String, _ samples: [Double]) {
        print(String(format: "%d entries, %@: %.3f ms", count, name, samples.sorted()[samples.count / 2]))
    }
}

private struct UnusedFileSystem: DiskCleanFileSystemProviding {
    func expandPathPattern(_ pattern: String) throws -> [DiskCleanFileItem] { fatalError("Unexpected glob expansion") }
    func itemInfo(at path: String) throws -> DiskCleanFileItem? { fatalError("Unexpected metadata request") }
    func directChildren(of path: String) throws -> [DiskCleanFileItem] { fatalError("Fixture paths are siblings") }
    func removeItem(at path: String) throws { fatalError("Unexpected deletion") }
    func deduplicatedParentChildPaths(_ paths: [String]) -> [String] { fatalError("Unexpected glob deduplication") }
}
