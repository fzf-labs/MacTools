import Foundation

@main enum Benchmark {
    static func main() {
        let count = 50_000
        for depth in [0, 24] {
            let root = "/Users/fixture"
            var snapshot = StorageExplorerSnapshot(rootPath: root)
            var directory = root
            for index in 0...depth {
                let path = index == 0 ? root : directory + "/folder-\(index)"
                snapshot.apply([StorageItem(
                    name: "folder", path: path, url: URL(fileURLWithPath: path), isDirectory: true,
                    size: Int64(count), allocatedSize: Int64(count), parentPath: index == 0 ? nil : directory
                )])
                directory = path
            }
            snapshot.apply((0..<count).map { index in
                let name = String(format: "file-%05d", index)
                let path = directory + "/" + name
                return StorageItem(
                    name: name, path: path, url: URL(fileURLWithPath: path), isDirectory: false,
                    size: 1, allocatedSize: 1, parentPath: directory
                )
            })
            for selectedCount in [0, 1] {
                let excluded = selectedCount == 0 ? Set<String>() : [directory + "/file-00000"]
                for measureProjection in [false, true] {
                    var times: [Double] = []
                    for iteration in 0..<10 {
                        let start = ContinuousClock.now
                        let nodes: [StorageExplorerHierarchyNode]
                        if measureProjection {
                            let result = StorageExplorerPresentation.make(
                                snapshot: snapshot, directory: directory, mode: .folders, metric: .allocated,
                                query: "", sort: .size, ascending: false, excluding: excluded,
                                locale: Locale(identifier: "en_US")
                            )
                            nodes = result.hierarchy
                            precondition(result.rows.count == 5_000 && result.matchingCount == count)
                        } else {
                            nodes = StorageExplorerHierarchyLayout.make(
                                snapshot: snapshot, directory: directory, metric: .allocated,
                                excluding: excluded, otherName: "Other"
                            )
                        }
                        let elapsed = start.duration(to: .now).components
                        precondition(nodes.count == 49 && nodes.reduce(0) { $0 + $1.bytes } == Int64(count - selectedCount))
                        precondition(nodes.first?.item.name == (selectedCount == 0 ? "file-00000" : "file-00001"))
                        if iteration > 0 { times.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15) }
                    }
                    print("depth=\(depth) selected=\(selectedCount) \(measureProjection ? "projection" : "hierarchy") median_ms=\(times.sorted()[4])")
                }
            }
        }
    }
}
