import Foundation
import XCTest
@testable import StorageExplorerPlugin

final class StorageExplorerSnapshotTests: XCTestCase {
    func testTrashRetainsTheScanForEverySubsetOfSuccessfulMoves() {
        let root = "/scan"
        let entries: [(path: String, parent: String?, bytes: Int64?)] = [
            (root, nil, nil),
            (root + "/a", root, nil),
            (root + "/b", root, nil),
            (root + "/a/nested", root + "/a", nil),
            (root + "/a/one", root + "/a", 100),
            (root + "/a/nested/two", root + "/a/nested", 200),
            (root + "/b/one", root + "/b", 50),
            (root + "/file", root, 25)
        ]
        var original = StorageExplorerSnapshot(rootPath: root)
        for entry in entries {
            let descendants = entries.filter { $0.path.hasPrefix(entry.path + "/") }
            let bytes = entry.bytes ?? descendants.compactMap(\.bytes).reduce(0, +)
            var item = StorageItem(
                name: entry.path, path: entry.path, url: URL(fileURLWithPath: entry.path),
                isDirectory: entry.bytes == nil, size: bytes, allocatedSize: bytes * 2,
                childCount: entries.filter { $0.parent == entry.path }.count, parentPath: entry.parent
            )
            item.scannedCount = 1 + descendants.count + descendants.filter { $0.bytes == nil }.count
            original.apply([item])
        }
        original.progress.filesScanned = entries.count - 1
        original.progress.bytesScanned = entries.compactMap(\.bytes).reduce(0, +)
        original.progress.allocatedBytesScanned = original.progress.bytesScanned * 2

        let movable = entries.dropFirst().map(\.path)
        for mask in 0..<(1 << movable.count) {
            let moved = Set(movable.enumerated().compactMap { index, path in
                mask & (1 << index) == 0 ? nil : path
            })
            let remaining = entries.filter { entry in
                !moved.contains { entry.path == $0 || entry.path.hasPrefix($0 + "/") }
            }
            var result = original
            result.removeSubtrees(at: moved)

            let totalBytes = remaining.compactMap(\.bytes).reduce(0, +)
            XCTAssertEqual(Set(result.items.keys), Set(remaining.map(\.path)), "Selection mask \(mask)")
            XCTAssertEqual(result.progress.filesScanned, remaining.count - 1, "Selection mask \(mask)")
            XCTAssertEqual(result.progress.bytesScanned, totalBytes, "Selection mask \(mask)")
            XCTAssertEqual(result.progress.allocatedBytesScanned, totalBytes * 2, "Selection mask \(mask)")
            for directory in remaining where directory.bytes == nil {
                let descendants = remaining.filter { $0.path.hasPrefix(directory.path + "/") }
                let children = remaining.filter { $0.parent == directory.path }
                let bytes = descendants.compactMap(\.bytes).reduce(0, +)
                let item = result.items[directory.path]
                XCTAssertEqual(result.children(of: directory.path).map(\.path), children.map(\.path))
                XCTAssertEqual(item?.childCount, children.count)
                XCTAssertEqual(item?.scannedCount, 1 + descendants.count + descendants.filter { $0.bytes == nil }.count)
                XCTAssertEqual(item?.size, bytes)
                XCTAssertEqual(item?.allocatedSize, bytes * 2)
            }
        }
    }
}
