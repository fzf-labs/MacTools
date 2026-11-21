import Darwin
import Foundation

struct HostScheme: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var content: String
    var isEnabled: Bool
}

struct HostsRecord: Equatable, Sendable {
    var isEnabled: Bool
    var address: String
    var names: String
    var comment: String
}

struct HostsLine: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case blank
        case comment(String)
        case raw(String)
        case record(HostsRecord)
    }

    var id: UUID
    var kind: Kind
}

struct HostsRegion: Equatable, Sendable {
    var prefix: String
    var suffix: String
}

struct HostsNameHit: Equatable, Sendable {
    enum Place: Equatable, Sendable {
        case beforeMarkers
        case scheme(UUID)
        case afterMarkers
    }

    var address: String
    var place: Place
    var schemeName: String?
    var isActive = true
}

struct HostsNameIssue: Equatable, Sendable, Identifiable {
    var key: String
    var name: String
    var effective: HostsNameHit
    var later: [HostsNameHit]
    var addressesDiffer: Bool

    var id: String { key }
}

struct HostsLineEdit: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case added
        case removed
    }

    var kind: Kind
    var text: String
}

struct HostsApplyPreview: Equatable, Sendable {
    var issues: [HostsNameIssue]
    var edits: [HostsLineEdit]
    var omittedEditCount: Int
}

enum HostsFileError: Error, Equatable, Sendable {
    case unreadable
    case brokenMarkers
    case markerInScheme
    case invalidLines(schemeID: UUID, lineNumbers: [Int])
    case tooLarge
    case backupFailed
    case notRegularFile
    case writeFailed
    case verificationFailed
    case cancelled
    case unsupportedDestination
    case emptyResult
}

enum HostsDocument {
    static let beginMarker = "# === MacTools Hosts Begin ==="
    static let endMarker = "# === MacTools Hosts End ==="
    static let baseline = """
    ##
    # Host Database
    #
    # localhost is used to configure the loopback interface
    # when the system is booting.  Do not change this entry.
    ##
    127.0.0.1	localhost
    255.255.255.255	broadcasthost
    ::1             localhost
    """
    static let maxSchemeBytes = 256 * 1024
    static let maxFileBytes = 1024 * 1024
    static let maxNameLength = 80

    static func normalize(_ text: String) -> String {
        var text = text
        if text.hasPrefix("\u{feff}") {
            text.removeFirst()
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if !text.isEmpty, !text.hasSuffix("\n") {
            text += "\n"
        }
        return text
    }

    static func split(_ text: String) throws -> HostsRegion {
        let normalized = normalize(text)
        let lines = logicalLines(normalized)
        let begins = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces) == beginMarker }
        let ends = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces) == endMarker }
        if begins.isEmpty, ends.isEmpty {
            return HostsRegion(prefix: normalized, suffix: "")
        }
        guard begins.count == 1, ends.count == 1, let begin = begins.first, let end = ends.first, begin < end else {
            throw HostsFileError.brokenMarkers
        }
        return HostsRegion(
            prefix: joined(Array(lines[..<begin])),
            suffix: joined(Array(lines[(end + 1)...]))
        )
    }

    static func compose(region: HostsRegion, schemes: [HostScheme]) throws -> String {
        let enabled = schemes.filter(\.isEnabled)
        if enabled.isEmpty {
            let outside = normalize(region.prefix + region.suffix)
            if outside.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return normalize(baseline)
            }
            return outside
        }
        for scheme in enabled {
            try validate(scheme)
        }
        var lines = logicalLines(region.prefix)
        lines.append(beginMarker)
        for scheme in enabled {
            lines.append(schemeHeader(scheme))
            lines.append(contentsOf: logicalLines(scheme.content))
        }
        lines.append(endMarker)
        lines.append(contentsOf: logicalLines(region.suffix))
        let text = joined(lines)
        if text.utf8.count > maxFileBytes {
            throw HostsFileError.tooLarge
        }
        return text
    }

    static func validate(_ scheme: HostScheme) throws {
        if scheme.content.utf8.count > maxSchemeBytes || scheme.content.contains("\0") {
            throw HostsFileError.tooLarge
        }
        if scheme.content.contains(beginMarker) || scheme.content.contains(endMarker) {
            throw HostsFileError.markerInScheme
        }
        let issues = issueLines(in: scheme.content)
        if !issues.isEmpty {
            throw HostsFileError.invalidLines(schemeID: scheme.id, lineNumbers: issues)
        }
    }

    static func issueLines(in content: String) -> [Int] {
        logicalLines(content).enumerated().compactMap { offset, line in
            isAcceptable(line) ? nil : offset + 1
        }
    }

    static func lines(from content: String) -> [HostsLine] {
        logicalLines(content).map { line in
            HostsLine(id: UUID(), kind: kind(of: line))
        }
    }

    static func render(_ lines: [HostsLine]) -> String {
        lines.map(renderLine).joined(separator: "\n")
    }

    static func contentLineCount(_ content: String) -> Int {
        logicalLines(content).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    static func isIPAddress(_ value: String) -> Bool {
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        return value.withCString { inet_pton(AF_INET, $0, &ipv4) == 1 }
            || value.withCString { inet_pton(AF_INET6, $0, &ipv6) == 1 }
    }

    static func namesAreValid(_ value: String) -> Bool {
        let parts = value.split(whereSeparator: { $0 == " " || $0 == "\t" })
        return !parts.isEmpty && parts.allSatisfy { isHostname(String($0)) }
    }

    static func formatted(_ content: String) -> String {
        tidyLines(content).joined(separator: "\n")
    }

    static func tidyLines(_ content: String) -> [String] {
        logicalLines(content).map(tidyLine)
    }

    static func nameIssues(
        region: HostsRegion,
        schemes: [HostScheme],
        includeDisabledSchemes: Bool = false
    ) -> [HostsNameIssue] {
        var grouped: [String: [HostsNameHit]] = [:]
        var displayName: [String: String] = [:]
        var order: [String] = []

        func record(_ lines: [String], place: HostsNameHit.Place, schemeName: String?, isActive: Bool) {
            for line in lines {
                guard let entry = parseRecord(line), entry.isEnabled else { continue }
                let names = entry.names.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                for name in names {
                    let key = canonicalName(name)
                    if grouped[key] == nil {
                        displayName[key] = name
                        order.append(key)
                    }
                    grouped[key, default: []].append(
                        HostsNameHit(
                            address: entry.address,
                            place: place,
                            schemeName: schemeName,
                            isActive: isActive
                        )
                    )
                }
            }
        }

        record(logicalLines(region.prefix), place: .beforeMarkers, schemeName: nil, isActive: true)
        for scheme in schemes where scheme.isEnabled || includeDisabledSchemes {
            record(
                logicalLines(scheme.content),
                place: .scheme(scheme.id),
                schemeName: scheme.name,
                isActive: scheme.isEnabled
            )
        }
        record(logicalLines(region.suffix), place: .afterMarkers, schemeName: nil, isActive: true)

        return order.compactMap { key in
            guard var group = grouped[key], group.count > 1 else { return nil }
            let index = group.firstIndex(where: \.isActive) ?? 0
            let effective = group.remove(at: index)
            return HostsNameIssue(
                key: key,
                name: displayName[key] ?? key,
                effective: effective,
                later: group,
                addressesDiffer: group.contains { !sameAddress($0.address, effective.address) }
            )
        }
    }

    static func lineEdits(from current: String, to next: String) -> (edits: [HostsLineEdit], omitted: Int) {
        let before = logicalLines(current)
        let after = logicalLines(next)
        let edits = before.count * after.count > 250_000
            ? multisetEdits(before: before, after: after)
            : alignedEdits(before: before, after: after)
        let limit = 200
        guard edits.count > limit else { return (edits, 0) }
        return (Array(edits.prefix(limit)), edits.count - limit)
    }

    static func logicalLines(_ text: String) -> [String] {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return [] }
        var parts = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if parts.last == "" {
            parts.removeLast()
        }
        return parts
    }

    private static func isAcceptable(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") {
            return true
        }
        guard let record = parseRecord(line) else { return false }
        return namesAreValid(record.names)
    }

    private static func kind(of line: String) -> HostsLine.Kind {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return .blank
        }
        if let record = parseRecord(line) {
            return .record(record)
        }
        if trimmed.hasPrefix("#") {
            return .comment(line)
        }
        return .raw(line)
    }

    static func parseRecord(_ line: String) -> HostsRecord? {
        var working = line.trimmingCharacters(in: .whitespaces)
        guard !working.isEmpty else { return nil }
        var isEnabled = true
        if working.hasPrefix("#") {
            isEnabled = false
            working = String(working.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        var comment = ""
        if let hash = working.firstIndex(of: "#") {
            comment = String(working[working.index(after: hash)...]).trimmingCharacters(in: .whitespaces)
            working = String(working[..<hash]).trimmingCharacters(in: .whitespaces)
        }
        let parts = working.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let address = parts.first, isIPAddress(address) else { return nil }
        let names = parts.dropFirst()
        guard names.allSatisfy(isHostname) else { return nil }
        return HostsRecord(
            isEnabled: isEnabled,
            address: address,
            names: names.joined(separator: " "),
            comment: comment
        )
    }

    private static func renderLine(_ line: HostsLine) -> String {
        switch line.kind {
        case .blank:
            return ""
        case .comment(let text), .raw(let text):
            return text
        case .record(let record):
            return render(record)
        }
    }

    private static func render(_ record: HostsRecord) -> String {
        let address = record.address.trimmingCharacters(in: .whitespaces)
        let names = record.names.trimmingCharacters(in: .whitespaces)
        let comment = record.comment.trimmingCharacters(in: .whitespaces)
        var core = [address, names].filter { !$0.isEmpty }.joined(separator: " ")
        if !comment.isEmpty {
            core = core.isEmpty ? "# \(comment)" : "\(core) # \(comment)"
        }
        if !record.isEnabled, !core.isEmpty, !core.hasPrefix("#") {
            core = "# \(core)"
        }
        return core
    }

    private static func schemeHeader(_ scheme: HostScheme) -> String {
        var name = scheme.name
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: beginMarker, with: "")
            .replacingOccurrences(of: endMarker, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count > maxNameLength {
            name = String(name.prefix(maxNameLength))
        }
        if name.isEmpty {
            name = "Hosts"
        }
        return "# @scheme \(scheme.id.uuidString.lowercased()) \(name)"
    }

    private static func joined(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func tidyLine(_ line: String) -> String {
        if let record = parseRecord(line) {
            return render(record)
        }
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func canonicalName(_ value: String) -> String {
        var name = value.lowercased()
        if name.hasSuffix("."), name.count > 1 {
            name.removeLast()
        }
        return name
    }

    private static func sameAddress(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        if let left = ipv4Address(lhs), let right = ipv4Address(rhs) {
            return left == right
        }
        if let left = ipv6Address(lhs), let right = ipv6Address(rhs) {
            return left == right
        }
        return false
    }

    private static func ipv4Address(_ value: String) -> UInt32? {
        var address = in_addr()
        guard value.withCString({ inet_pton(AF_INET, $0, &address) == 1 }) else { return nil }
        return address.s_addr
    }

    private static func ipv6Address(_ value: String) -> [UInt8]? {
        var address = in6_addr()
        guard value.withCString({ inet_pton(AF_INET6, $0, &address) == 1 }) else { return nil }
        return withUnsafeBytes(of: address, Array.init)
    }

    private static func alignedEdits(before: [String], after: [String]) -> [HostsLineEdit] {
        let rowCount = before.count
        let columnCount = after.count
        var lengths = Array(repeating: Array(repeating: 0, count: columnCount + 1), count: rowCount + 1)
        if rowCount > 0, columnCount > 0 {
            for row in 1...rowCount {
                for column in 1...columnCount where before[row - 1] == after[column - 1] {
                    lengths[row][column] = lengths[row - 1][column - 1] + 1
                }
                for column in 1...columnCount where before[row - 1] != after[column - 1] {
                    lengths[row][column] = max(lengths[row - 1][column], lengths[row][column - 1])
                }
            }
        }

        var edits: [HostsLineEdit] = []
        var row = rowCount
        var column = columnCount
        while row > 0 || column > 0 {
            if row > 0, column > 0, before[row - 1] == after[column - 1] {
                row -= 1
                column -= 1
            } else if column > 0, row == 0 || lengths[row][column - 1] >= lengths[row - 1][column] {
                edits.append(HostsLineEdit(kind: .added, text: after[column - 1]))
                column -= 1
            } else if row > 0 {
                edits.append(HostsLineEdit(kind: .removed, text: before[row - 1]))
                row -= 1
            }
        }
        return edits.reversed()
    }

    private static func multisetEdits(before: [String], after: [String]) -> [HostsLineEdit] {
        var available: [String: Int] = [:]
        for line in after {
            available[line, default: 0] += 1
        }
        var edits: [HostsLineEdit] = []
        for line in before {
            if let count = available[line], count > 0 {
                available[line] = count - 1
            } else {
                edits.append(HostsLineEdit(kind: .removed, text: line))
            }
        }
        var seen: [String: Int] = [:]
        for line in before {
            seen[line, default: 0] += 1
        }
        for line in after {
            if let count = seen[line], count > 0 {
                seen[line] = count - 1
            } else {
                edits.append(HostsLineEdit(kind: .added, text: line))
            }
        }
        return edits
    }

    private static func isHostname(_ value: String) -> Bool {
        var name = value
        if name.hasSuffix("."), name.count > 1 {
            name.removeLast()
        }
        guard (1...253).contains(name.count) else { return false }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for label in labels {
            guard (1...63).contains(label.count), let first = label.first, let last = label.last else { return false }
            guard first != "-", last != "-" else { return false }
            guard label.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        }
        return true
    }
}
