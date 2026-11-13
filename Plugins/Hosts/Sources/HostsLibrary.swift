import Foundation

struct HostsLibrary: Codable, Equatable, Sendable {
    var version: Int
    var schemes: [HostScheme]

    static let fileName = "library.json"
    static let maxSchemes = 100

    static var initial: HostsLibrary {
        HostsLibrary(version: 1, schemes: [
            HostScheme(id: UUID(), name: "Hosts", content: "", isEnabled: false),
        ])
    }
}

enum HostsLibraryStatus: Equatable, Sendable {
    case existing
    case created
    case recovered
}

struct HostsLibrarySnapshot: Equatable, Sendable {
    var library: HostsLibrary
    var status: HostsLibraryStatus
}

enum HostsLibraryError: Error, Equatable {
    case unreadable
}

enum HostsLibraryStore {
    static func load(from directory: URL) throws -> HostsLibrarySnapshot {
        let url = directory.appendingPathComponent(HostsLibrary.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return HostsLibrarySnapshot(library: .initial, status: .created)
        }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(HostsLibrary.self, from: data)
            guard decoded.version == 1 else { throw HostsLibraryError.unreadable }
            return HostsLibrarySnapshot(library: sanitize(decoded), status: .existing)
        } catch {
            try quarantine(url)
            return HostsLibrarySnapshot(library: .initial, status: .recovered)
        }
    }

    static func save(_ library: HostsLibrary, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var stored = sanitize(library)
        stored.version = 1
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(stored)
        try data.write(to: directory.appendingPathComponent(HostsLibrary.fileName), options: .atomic)
    }

    private static func sanitize(_ library: HostsLibrary) -> HostsLibrary {
        var seen = Set<UUID>()
        var schemes: [HostScheme] = []
        for var scheme in library.schemes.prefix(HostsLibrary.maxSchemes) {
            if !seen.insert(scheme.id).inserted {
                scheme.id = UUID()
                seen.insert(scheme.id)
            }
            scheme.name = sanitizedName(scheme.name)
            schemes.append(scheme)
        }
        return HostsLibrary(version: 1, schemes: schemes)
    }

    static func sanitizedName(_ name: String) -> String {
        var name = name
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count > HostsDocument.maxNameLength {
            name = String(name.prefix(HostsDocument.maxNameLength))
        }
        return name
    }

    private static func quarantine(_ url: URL) throws {
        let base = url.deletingLastPathComponent().appendingPathComponent("library.json.unreadable")
        var destination = base
        var attempt = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            attempt += 1
            destination = url.deletingLastPathComponent().appendingPathComponent("library.json.unreadable-\(attempt)")
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            throw HostsLibraryError.unreadable
        }
    }
}
