/// Lexical path relations use the POSIX separator, even when it is part of a
/// Swift Character with the first combining mark of the next component.
enum DiskCleanPathHierarchy {
    static let separator = UInt8(ascii: "/")

    static func containsTraversal(_ path: String) -> Bool {
        path.utf8.split(separator: separator).contains { $0.elementsEqual("..".utf8) }
    }

    static func descendantPrefix(for path: String) -> String {
        path.utf8.last == separator ? path : path + "/"
    }

    static func isEqualOrDescendant(_ path: String, of root: String) -> Bool {
        path == root || isDescendant(path, of: root)
    }

    static func isDescendant(_ path: String, of root: String) -> Bool {
        path != root && boundary(in: path, after: root) != nil
    }

    static func relativeSuffix(of path: String, under root: String) -> String? {
        if path == root { return "" }
        guard let slash = boundary(in: path, after: root) else { return nil }
        return String(decoding: path.utf8[slash...], as: UTF8.self)
    }

    static func firstCoveredPath(by root: String, in paths: [String]) -> String? {
        // Between an ASCII component name and the separator there is always a
        // grapheme boundary. The separator itself can join the next component.
        let hasASCIIBoundary = root.utf8.last != separator && root.utf8.allSatisfy { $0 < 0x80 }
        return paths.first {
            (!hasASCIIBoundary || $0.hasPrefix(root)) && isEqualOrDescendant($0, of: root)
        }
    }

    private static func boundary(in path: String, after root: String) -> String.Index? {
        let prefix = descendantPrefix(for: root)
        let bytes = path.utf8
        if bytes.starts(with: prefix.utf8) {
            return bytes.index(bytes.startIndex, offsetBy: prefix.utf8.count - 1)
        }

        // Canonically equivalent names can have different byte lengths. The
        // position of the separator among all separators remains the same.
        guard bytes.contains(where: { $0 >= 0x80 }) || prefix.utf8.contains(where: { $0 >= 0x80 }) else {
            return nil
        }
        var remaining = prefix.utf8.count(where: { $0 == separator })
        for slash in bytes.indices where bytes[slash] == separator {
            remaining -= 1
            guard remaining == 0 else { continue }
            let end = bytes.index(after: slash)
            return String(decoding: bytes[..<end], as: UTF8.self) == prefix ? slash : nil
        }
        return nil
    }
}

/// Indexes exact paths and prefixes ending at directory boundaries. First
/// positions preserve the original evidence order when several paths conflict.
struct DiskCleanPathIndex {
    private let paths: [String]
    private var exact: [String: Int] = [:]
    private var descendants: [String: Int] = [:]

    init(paths: [String]) {
        self.paths = paths
        exact.reserveCapacity(paths.count)
        for (position, path) in paths.enumerated() {
            if exact[path] == nil { exact[path] = position }
            let bytes = path.utf8
            for slash in bytes.indices where bytes[slash] == DiskCleanPathHierarchy.separator {
                let end = bytes.index(after: slash)
                guard end != bytes.endIndex else { continue }
                let prefix = String(decoding: bytes[..<end], as: UTF8.self)
                if descendants[prefix] == nil { descendants[prefix] = position }
            }
        }
    }

    func contains(_ path: String) -> Bool { exact[path] != nil }

    func hasDescendant(of path: String) -> Bool {
        let prefix = DiskCleanPathHierarchy.descendantPrefix(for: path)
        return descendants[prefix] != nil || (prefix != path && exact[prefix] != nil)
    }

    func firstCoveredPath(by path: String) -> String? {
        let prefix = DiskCleanPathHierarchy.descendantPrefix(for: path)
        let position = min(exact[path] ?? .max, exact[prefix] ?? .max, descendants[prefix] ?? .max)
        return paths.indices.contains(position) ? paths[position] : nil
    }
}
