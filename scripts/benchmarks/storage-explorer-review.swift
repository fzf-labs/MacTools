import Foundation

private struct FixtureScanner: StorageExplorerScanning {
    let snapshot: StorageExplorerSnapshot
    func scanSnapshot(
        rootURL: URL,
        update: @escaping @Sendable (StorageExplorerScanUpdate) -> Void
    ) async throws -> StorageExplorerSnapshot { snapshot }
    func invalidate(paths: [String]) {}
    func clearCache() {}
}

@main
struct ReviewBenchmark {
    @MainActor
    static func main() async {
        let root = "/Users/fixture/Review"
        for count in [100, 1_000, 5_000] {
            var snapshot = StorageExplorerSnapshot(rootPath: root)
            snapshot.apply([StorageItem(name: "Review", path: root, url: URL(fileURLWithPath: root),
                                        isDirectory: true, size: Int64(count), allocatedSize: Int64(count))])
            let paths = (0..<count).map { index in
                root + "/file-\(index)"
            }
            snapshot.apply(paths.map { path in
                StorageItem(name: path, path: path, url: URL(fileURLWithPath: path), isDirectory: false,
                            size: 1, allocatedSize: 1, parentPath: root)
            })
            var samples: [Double] = []
            for trial in 0..<6 {
                let controller = StorageExplorerController(scanner: FixtureScanner(snapshot: snapshot))
                controller.startScan(at: URL(fileURLWithPath: root))
                while controller.isScanning { await Task.yield() }
                let start = ContinuousClock.now
                #if BASELINE
                let eligibleItems = paths.compactMap { path -> StorageItem? in
                    guard let item = controller.snapshot.items[path],
                          controller.reviewEligibility(for: item).canAdd else { return nil }
                    return item
                }
                var accepted = false
                for item in eligibleItems {
                    if !controller.basket.contains(item.path) {
                        controller.toggleSelection(path: item.path)
                        accepted = accepted || controller.basket.contains(item.path)
                    }
                }
                #else
                let accepted = controller.addPathsToReview(paths)
                #endif
                let elapsed = start.duration(to: .now).components
                precondition(accepted && controller.basket == Set(paths))
                if trial > 0 {
                    samples.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
                }
            }
            print("drop paths=\(count) ms=\(samples.sorted()[2])")
            var reviewSnapshot = StorageExplorerSnapshot(rootPath: root)
            reviewSnapshot.apply([StorageItem(name: "Review", path: root, url: URL(fileURLWithPath: root),
                                              isDirectory: true, size: Int64(count), allocatedSize: Int64(count))])
            let directories = paths.map { path in
                StorageItem(name: path, path: path, url: URL(fileURLWithPath: path), isDirectory: true,
                            size: 1, allocatedSize: 1, parentPath: root)
            }
            let files = directories.map { directory in
                let path = directory.path + "/child"
                return StorageItem(name: path, path: path, url: URL(fileURLWithPath: path), isDirectory: false,
                                   size: 1, allocatedSize: 1, parentPath: directory.path)
            }
            reviewSnapshot.apply(directories)
            reviewSnapshot.apply(files)
            samples.removeAll()
            for trial in 0..<6 {
                let controller = StorageExplorerController(scanner: FixtureScanner(snapshot: reviewSnapshot))
                controller.startScan(at: URL(fileURLWithPath: root), restoringBasket: Set(paths))
                while controller.isScanning { await Task.yield() }
                let start = ContinuousClock.now
                for (file, directory) in zip(files, directories) {
                    precondition(controller.reviewEligibility(for: file) == .includedBySelectedParent(name: directory.name))
                }
                let elapsed = start.duration(to: .now).components
                if trial > 0 {
                    samples.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
                }
            }
            print("eligibility paths=\(count) ms=\(samples.sorted()[2])")
        }
    }
}
