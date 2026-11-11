import Foundation

struct KillProcessIdentity: Hashable, Sendable {
    let pid: Int32
    let startMicroseconds: UInt64

    static func startMicroseconds(seconds: UInt64, microseconds: UInt64) -> UInt64 {
        seconds &* 1_000_000 &+ microseconds
    }
}

struct KillProcessRecord: Identifiable, Hashable, Sendable {
    let pid: Int32
    let parentPID: Int32
    let userID: UInt32
    let name: String
    let path: String
    let cpuPercent: Double?
    let memoryBytes: UInt64?
    let startMicroseconds: UInt64

    var id: Int32 { pid }

    var identity: KillProcessIdentity {
        KillProcessIdentity(pid: pid, startMicroseconds: startMicroseconds)
    }

    var executableName: String {
        guard !path.isEmpty else { return name }
        return URL(fileURLWithPath: path).lastPathComponent
    }
}

struct KillProcessCandidate: Equatable, Sendable {
    let record: KillProcessRecord
    let displayName: String
    let bundleIdentifier: String?
}

enum KillProcessScope: String, CaseIterable, Sendable {
    case currentUser
    case all
}

enum KillProcessSort: String, CaseIterable, Sendable {
    case cpu
    case memory
    case name
    case pid

    /// CPU and memory open with the largest value first, matching Activity Monitor.
    var preferredDirection: KillProcessSortDirection {
        switch self {
        case .cpu, .memory: .descending
        case .name, .pid: .ascending
        }
    }
}

enum KillProcessSortDirection: String, Sendable {
    case ascending
    case descending

    var reversed: KillProcessSortDirection {
        self == .ascending ? .descending : .ascending
    }
}

enum KillProcessCPU {
    struct Sample: Equatable, Sendable {
        let startMicroseconds: UInt64
        let cpuNanoseconds: UInt64
        let wallNanoseconds: UInt64
    }

    /// `ps` percent: 100 is one busy core, so the value may exceed 100.
    /// `previous` and `current` CPU times are nanoseconds.
    static func percent(previous: Sample?, current: Sample) -> Double? {
        guard let previous, previous.startMicroseconds == current.startMicroseconds else { return nil }
        guard current.wallNanoseconds > previous.wallNanoseconds else { return nil }
        guard current.cpuNanoseconds >= previous.cpuNanoseconds else { return nil }
        let wall = current.wallNanoseconds - previous.wallNanoseconds
        guard wall > 0 else { return nil }
        let value = Double(current.cpuNanoseconds - previous.cpuNanoseconds) / Double(wall) * 100
        guard value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// `proc_taskinfo` reports CPU time in mach absolute time, not nanoseconds.
    static func nanoseconds(fromMachAbsolute ticks: UInt64, numer: UInt32, denom: UInt32) -> UInt64 {
        guard numer > 0, denom > 0 else { return ticks }
        let numer = UInt64(numer)
        let denom = UInt64(denom)
        let whole = ticks / denom
        let remainder = ticks % denom
        return whole * numer + (remainder * numer) / denom
    }
}

enum KillProcessFormatting {
    static func cpu(_ percent: Double) -> String {
        String(format: "%.1f%%", percent)
    }

    static func memory(_ bytes: UInt64) -> String {
        let units: [(Double, String)] = [
            (1_099_511_627_776, "TB"),
            (1_073_741_824, "GB"),
            (1_048_576, "MB"),
            (1024, "KB"),
        ]
        let value = Double(bytes)
        for (size, unit) in units where value >= size {
            let number = value / size
            let rendered = number >= 10
                ? String(format: "%.0f", number)
                : String(format: "%.1f", number)
            return "\(rendered) \(unit)"
        }
        return "\(bytes) B"
    }
}

enum KillProcessCatalog {
    private static let protectedNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow",
    ]

    static func applicationBundlePath(for command: String) -> String? {
        guard command.hasPrefix("/") else { return nil }
        let components = command.split(separator: "/")
        guard let end = components.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
        return "/" + components[...end].joined(separator: "/")
    }

    static func isProtected(_ candidate: KillProcessCandidate, currentPID: Int32) -> Bool {
        let record = candidate.record
        if record.pid <= 1 || record.pid == currentPID || record.startMicroseconds == 0 {
            return true
        }
        let names = [candidate.displayName, record.name, record.executableName]
        return names.contains { protectedNames.contains($0) }
    }

    static func arrange(
        _ candidates: [KillProcessCandidate],
        query: String,
        scope: KillProcessScope,
        sort: KillProcessSort,
        direction: KillProcessSortDirection? = nil,
        currentUserID: UInt32
    ) -> [KillProcessCandidate] {
        let direction = direction ?? sort.preferredDirection
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped = candidates.filter { scope == .all || $0.record.userID == currentUserID }
        let matched: [(KillProcessCandidate, Int)]
        if trimmed.isEmpty {
            matched = scoped.map { ($0, 0) }
        } else {
            matched = scoped.compactMap { candidate in
                guard let rank = rank(candidate, query: trimmed) else { return nil }
                return (candidate, rank)
            }
        }
        return matched.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return isOrdered(lhs.0, rhs.0, sort: sort, direction: direction)
        }.map(\.0)
    }

    private static func rank(_ candidate: KillProcessCandidate, query: String) -> Int? {
        var best: Int?
        func consider(_ value: Int) {
            best = min(best ?? value, value)
        }

        let pid = String(candidate.record.pid)
        if pid == query {
            consider(0)
        } else if query.allSatisfy(\.isNumber), pid.contains(query) {
            consider(3)
        }

        let needle = query.lowercased()
        let name = candidate.displayName.lowercased()
        if name == needle {
            consider(1)
        } else if name.hasPrefix(needle) {
            consider(2)
        } else if name.contains(needle) {
            consider(4)
        }

        let executable = candidate.record.executableName.lowercased()
        if executable == needle {
            consider(1)
        } else if executable.contains(needle) {
            consider(4)
        }
        if candidate.record.path.lowercased().contains(needle) { consider(5) }
        if candidate.bundleIdentifier?.lowercased().contains(needle) == true { consider(4) }
        return best
    }

    static func isOrdered(
        _ lhs: KillProcessCandidate,
        _ rhs: KillProcessCandidate,
        sort: KillProcessSort,
        direction: KillProcessSortDirection
    ) -> Bool {
        switch sort {
        case .cpu:
            if let decided = ordered(lhs.record.cpuPercent, rhs.record.cpuPercent, direction: direction) {
                return decided
            }
        case .memory:
            if let decided = ordered(lhs.record.memoryBytes, rhs.record.memoryBytes, direction: direction) {
                return decided
            }
        case .name:
            let order = lhs.displayName.localizedStandardCompare(rhs.displayName)
            if order != .orderedSame {
                let ascending = order == .orderedAscending
                return direction == .ascending ? ascending : !ascending
            }
        case .pid:
            if lhs.record.pid != rhs.record.pid {
                let ascending = lhs.record.pid < rhs.record.pid
                return direction == .ascending ? ascending : !ascending
            }
        }
        let order = lhs.displayName.localizedStandardCompare(rhs.displayName)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.record.pid < rhs.record.pid
    }

    /// Missing measurements stay after measured ones in either direction.
    private static func ordered<T: Comparable>(
        _ lhs: T?,
        _ rhs: T?,
        direction: KillProcessSortDirection
    ) -> Bool? {
        switch (lhs, rhs) {
        case let (left?, right?) where left != right:
            return direction == .descending ? left > right : left < right
        case (nil, .some):
            return false
        case (.some, nil):
            return true
        default:
            return nil
        }
    }
}
