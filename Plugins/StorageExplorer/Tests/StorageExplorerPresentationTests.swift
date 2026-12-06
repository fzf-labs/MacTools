import XCTest
@testable import StorageExplorerPlugin

final class StorageExplorerPresentationTests: XCTestCase {
    func testHierarchyRectangleLayoutKeepsTileBudgetAndEveryRoot() {
        func leaf(_ path: String, bytes: Int64) -> StorageExplorerHierarchyNode {
            let item = StorageItem(
                name: URL(fileURLWithPath: path).lastPathComponent,
                path: path,
                url: URL(fileURLWithPath: path),
                isDirectory: false,
                size: bytes,
                allocatedSize: bytes
            )
            return StorageExplorerHierarchyNode(item: item, bytes: bytes, children: [], colorKey: "size-rank:0")
        }
        let roots = (0..<2).map { rootIndex -> StorageExplorerHierarchyNode in
            let rootPath = "/root-\(rootIndex)"
            let children = (0..<2).map { childIndex -> StorageExplorerHierarchyNode in
                let childPath = rootPath + "/child-\(childIndex)"
                let grandchildren = (0..<2).map {
                    leaf(childPath + "/leaf-\($0)", bytes: 1)
                }
                let item = StorageItem(
                    name: "child-\(childIndex)", path: childPath,
                    url: URL(fileURLWithPath: childPath), isDirectory: true,
                    size: 2, allocatedSize: 2, parentPath: rootPath
                )
                return StorageExplorerHierarchyNode(
                    item: item, bytes: 2, children: grandchildren, colorKey: "size-rank:\(rootIndex)"
                )
            }
            let item = StorageItem(
                name: "root-\(rootIndex)", path: rootPath,
                url: URL(fileURLWithPath: rootPath), isDirectory: true,
                size: 4, allocatedSize: 4, parentPath: "/"
            )
            return StorageExplorerHierarchyNode(
                item: item, bytes: 4, children: children, colorKey: "size-rank:\(rootIndex)"
            )
        }

        let rectangles = StorageExplorerHierarchyRectLayout.make(
            nodes: roots,
            in: CGRect(x: 0, y: 0, width: 1_200, height: 800),
            maximumRectangles: 6
        )

        XCTAssertLessThanOrEqual(rectangles.count, 6)
        XCTAssertTrue(rectangles.contains { $0.depth > 0 })
        XCTAssertEqual(rectangles.filter { $0.depth == 0 }.count, roots.count)
        XCTAssertEqual(Set(rectangles.filter { $0.depth == 0 }.map(\.rootID)), Set(roots.map(\.id)))
    }

    func testHierarchyRectanglesPartitionTheAreaInProportionToWeight() {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 300)
        for count in 1...8 {
            let nodes = (1...count).map { number in
                let path = "/\(number)"
                let bytes = Int64((7 * number + count) % 11 + 1)
                let item = StorageItem(name: path, path: path, url: URL(fileURLWithPath: path),
                                       isDirectory: false, size: bytes)
                return StorageExplorerHierarchyNode(item: item, bytes: bytes, children: [], colorKey: path)
            }
            let tiles = StorageExplorerHierarchyRectLayout.make(nodes: nodes, in: bounds)
            let totalBytes = nodes.reduce(Int64(0)) { $0 + $1.bytes }

            XCTAssertEqual(tiles.count, nodes.count)
            for (index, tile) in tiles.enumerated() {
                XCTAssertEqual(
                    tile.rect.width * tile.rect.height / (bounds.width * bounds.height),
                    Double(tile.node.bytes) / Double(totalBytes),
                    accuracy: 0.000001
                )
                for other in tiles.dropFirst(index + 1) {
                    let intersection = tile.rect.intersection(other.rect)
                    XCTAssertTrue(intersection.isNull || intersection.width * intersection.height < 0.00001)
                }
            }
            XCTAssertTrue(StorageExplorerHierarchyRectLayout.make(nodes: nodes, in: .zero).isEmpty)
        }
    }

    func testLargestFilesSearchesAllDescendantsAndUsesAllocatedMetric() {
        let root = "/fixture"
        var snapshot = StorageExplorerSnapshot(rootPath: root)
        for i in 0..<3 {
            let path = root + "/nested/file-\(i).bin"
            snapshot.apply([StorageItem(name: "file-\(i).bin", path: path, url: URL(fileURLWithPath: path), isDirectory: false,
                                       size: Int64(i + 1), allocatedSize: Int64(100 - i), parentPath: root + "/nested")])
        }
        let result = StorageExplorerPresentation.make(snapshot: snapshot, directory: root, mode: .largestFiles,
            metric: .allocated, query: "nested", sort: .size, ascending: false)
        XCTAssertEqual(result.rows.count, 3)
        XCTAssertEqual(result.rows.first?.bytes, 100)
        XCTAssertEqual(result.total, 297)
        let types = StorageExplorerPresentation.make(snapshot: snapshot, directory: root, mode: .fileTypes,
            metric: .logical, query: "", sort: .size, ascending: false)
        XCTAssertEqual(types.rows.count, 1)
        XCTAssertEqual(types.rows.first?.bytes, 6)
        XCTAssertEqual(types.rows.first?.item.childCount, 3)
    }

    func testHierarchyGroupsOverflowWithoutLosingBytes() {
        let root = "/fixture"
        for count in [47, 50, 61] {
            let files = (0..<count).map { index in
                let name = "file-\(index)"
                let path = root + "/" + name
                return StorageItem(name: name, path: path, url: URL(fileURLWithPath: path),
                                   isDirectory: false, size: Int64(index * 37 % 13 + 1), parentPath: root)
            }
            let totalBytes = files.reduce(Int64(0)) { $0 + $1.size }
            var snapshot = StorageExplorerSnapshot(rootPath: root)
            snapshot.apply(files.reversed() + [
                StorageItem(name: "fixture", path: root, url: URL(fileURLWithPath: root),
                            isDirectory: true, size: totalBytes)
            ])
            let result = StorageExplorerPresentation.make(snapshot: snapshot, directory: root, mode: .folders,
                metric: .logical, query: "", sort: .size, ascending: false)
            let ranked = files.sorted { $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size }
            let visible = ranked.prefix(48)
            let excessBytes = ranked.dropFirst(visible.count).reduce(Int64(0)) { $0 + $1.size }

            XCTAssertEqual(result.hierarchy.filter { !$0.isAggregate }.map(\.id), visible.map(\.path))
            XCTAssertEqual(result.hierarchy.filter(\.isAggregate).map(\.bytes), excessBytes == 0 ? [] : [excessBytes])
            XCTAssertEqual(result.hierarchy.reduce(0) { $0 + $1.bytes }, totalBytes)
            XCTAssertEqual(result.rows.count, files.count)
        }
    }

    func testHierarchyExcludesSelectedFoldersAndPrecomputesNestedDeductions() throws {
        let root = "/fixture"
        func item(_ suffix: String, parent: String?, bytes: Int64, directory: Bool) -> StorageItem {
            let path = root + suffix
            return StorageItem(
                name: URL(fileURLWithPath: path).lastPathComponent,
                path: path,
                url: URL(fileURLWithPath: path),
                isDirectory: directory,
                size: bytes,
                allocatedSize: bytes * 2,
                parentPath: parent.map { root + $0 }
            )
        }
        var snapshot = StorageExplorerSnapshot(rootPath: root)
        snapshot.apply([
            item("", parent: nil, bytes: 320, directory: true),
            item("/a", parent: "", bytes: 180, directory: true),
            item("/a/large", parent: "/a", bytes: 100, directory: false),
            item("/a/small", parent: "/a", bytes: 30, directory: false),
            item("/a/tiny", parent: "/a", bytes: 10, directory: false),
            item("/b", parent: "", bytes: 90, directory: true),
            item("/b/selected", parent: "/b", bytes: 40, directory: false),
            item("/loose", parent: "", bytes: 30, directory: false)
        ])

        let nodes = StorageExplorerHierarchyLayout.make(
            snapshot: snapshot,
            directory: root,
            metric: .logical,
            excluding: [root + "/a/small", root + "/b"],
            otherName: "Other"
        )

        XCTAssertEqual(nodes.map(\.id), [root + "/a", root + "/loose", "group:other:" + root])
        let folder = try XCTUnwrap(nodes.first)
        XCTAssertEqual(folder.bytes, 150)
        XCTAssertEqual(folder.children.map(\.id), [root + "/a/large", root + "/a/tiny", "group:other:" + root + "/a"])
        XCTAssertEqual(folder.children.map(\.bytes), [100, 10, 40])
        XCTAssertEqual(nodes.last?.bytes, 20)
        XCTAssertEqual(nodes.reduce(0) { $0 + $1.bytes }, 200)
    }

    func testHierarchyAccountsForEverySubsetOfNestedSelections() {
        let root = "/fixture"
        let directories = [root, root + "/a", root + "/ab"]
        let leaves: [(path: String, logical: Int64, allocated: Int64, retained: Bool)] = [
            (root + "/a/first", 30, 0, true),
            (root + "/a/second", 10, 40, true),
            (root + "/a/omitted", 20, 60, false),
            (root + "/ab/first", 20, 50, true),
            (root + "/omitted", 20, 80, false)
        ]
        func covers(_ ancestor: String, _ path: String) -> Bool {
            path == ancestor || path.hasPrefix(ancestor + "/")
        }

        var snapshot = StorageExplorerSnapshot(rootPath: root)
        for directory in directories {
            let descendants = leaves.filter { covers(directory, $0.path) }
            snapshot.apply([StorageItem(
                name: directory, path: directory, url: URL(fileURLWithPath: directory), isDirectory: true,
                size: descendants.reduce(0) { $0 + $1.logical },
                allocatedSize: descendants.reduce(0) { $0 + $1.allocated },
                parentPath: directory == root ? nil : root
            )])
        }
        for leaf in leaves where leaf.retained {
            snapshot.apply([StorageItem(
                name: leaf.path, path: leaf.path, url: URL(fileURLWithPath: leaf.path), isDirectory: false,
                size: leaf.logical, allocatedSize: leaf.allocated,
                parentPath: (leaf.path as NSString).deletingLastPathComponent
            )])
        }

        let selectablePaths = Array(directories.dropFirst()) + leaves.filter(\.retained).map(\.path)
        for mask in 0..<(1 << selectablePaths.count) {
            let excluded = Set(selectablePaths.enumerated().compactMap { index, path in
                mask & (1 << index) == 0 ? nil : path
            })
            for metric in StorageExplorerMetric.allCases {
                for directory in directories {
                    let remaining = leaves.filter { leaf in
                        covers(directory, leaf.path) && !excluded.contains { covers($0, leaf.path) }
                    }
                    let expected = remaining.reduce(Int64(0)) {
                        $0 + (metric == .logical ? $1.logical : $1.allocated)
                    }
                    let nodes = StorageExplorerHierarchyLayout.make(
                        snapshot: snapshot, directory: directory, metric: metric, excluding: excluded,
                        otherName: "Other"
                    )
                    XCTAssertEqual(nodes.reduce(0) { $0 + $1.bytes }, expected,
                                   "\(metric), directory \(directory), selection mask \(mask)")
                    XCTAssertTrue(nodes.allSatisfy { node in
                        node.bytes > 0 && (node.isAggregate || !excluded.contains { covers($0, node.id) })
                    })
                }
            }
        }
    }
}
