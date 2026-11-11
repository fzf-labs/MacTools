import Darwin
import Foundation

/// Reads the live process table through libproc.
///
/// CPU percent needs two samples of task time. The kernel reports that time in
/// mach absolute units, which are converted to nanoseconds before the ratio is
/// taken. The first snapshot still returns names, paths, and memory immediately;
/// a later snapshot fills CPU.
actor KillProcessReader {
    private var previous: [Int32: KillProcessCPU.Sample] = [:]
    private let timebase: mach_timebase_info_data_t

    init() {
        var info = mach_timebase_info_data_t()
        if mach_timebase_info(&info) != KERN_SUCCESS || info.numer == 0 || info.denom == 0 {
            info.numer = 1
            info.denom = 1
        }
        timebase = info
    }

    func snapshot() -> [KillProcessRecord] {
        let wall = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        var next: [Int32: KillProcessCPU.Sample] = [:]
        var records: [KillProcessRecord] = []
        records.reserveCapacity(256)
        for pid in Self.processIDs() {
            guard let read = Self.read(
                pid: pid,
                wallNanoseconds: wall,
                previous: previous[pid],
                timebase: timebase
            ) else { continue }
            records.append(read.record)
            if let sample = read.sample {
                next[pid] = sample
            }
        }
        previous = next
        return records
    }

    private struct Read {
        let record: KillProcessRecord
        let sample: KillProcessCPU.Sample?
    }

    private static func processIDs() -> [pid_t] {
        var capacity = 512
        var last: [pid_t] = []
        for _ in 0..<8 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let written = pids.withUnsafeMutableBufferPointer { buffer -> Int32 in
                guard let base = buffer.baseAddress else { return 0 }
                return proc_listallpids(base, Int32(buffer.count * MemoryLayout<pid_t>.size))
            }
            guard written > 0 else { return [] }
            let count = min(Int(written) / MemoryLayout<pid_t>.size, capacity)
            last = pids.prefix(count).filter { $0 > 0 }
            if count < capacity { return last }
            capacity *= 2
        }
        return last
    }

    private static func read(
        pid: pid_t,
        wallNanoseconds: UInt64,
        previous: KillProcessCPU.Sample?,
        timebase: mach_timebase_info_data_t
    ) -> Read? {
        var info = proc_taskallinfo()
        let size = Int32(MemoryLayout<proc_taskallinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size else { return nil }
        guard info.pbsd.pbi_pid == UInt32(bitPattern: pid) else { return nil }

        let path = executablePath(pid: pid)
        let registered = text(info.pbsd.pbi_name)
        let command = text(info.pbsd.pbi_comm)
        let executable = path.isEmpty ? "" : URL(fileURLWithPath: path).lastPathComponent
        let name = [registered, command, executable].first { !$0.isEmpty } ?? String(pid)
        let start = KillProcessIdentity.startMicroseconds(
            seconds: info.pbsd.pbi_start_tvsec,
            microseconds: info.pbsd.pbi_start_tvusec
        )
        let user = KillProcessCPU.nanoseconds(
            fromMachAbsolute: info.ptinfo.pti_total_user,
            numer: timebase.numer,
            denom: timebase.denom
        )
        let system = KillProcessCPU.nanoseconds(
            fromMachAbsolute: info.ptinfo.pti_total_system,
            numer: timebase.numer,
            denom: timebase.denom
        )
        let sum = user.addingReportingOverflow(system)
        let cpuNanoseconds = sum.overflow ? UInt64.max : sum.partialValue
        let sample = KillProcessCPU.Sample(
            startMicroseconds: start,
            cpuNanoseconds: cpuNanoseconds,
            wallNanoseconds: wallNanoseconds
        )
        let parent = info.pbsd.pbi_ppid <= UInt32(Int32.max) ? Int32(info.pbsd.pbi_ppid) : 0
        return Read(
            record: KillProcessRecord(
                pid: pid,
                parentPID: parent,
                userID: UInt32(info.pbsd.pbi_uid),
                name: name,
                path: path,
                cpuPercent: KillProcessCPU.percent(previous: previous, current: sample),
                memoryBytes: footprint(pid: pid),
                startMicroseconds: start
            ),
            sample: sample
        )
    }

    private static func executablePath(pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func footprint(pid: pid_t) -> UInt64? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? usage.ri_phys_footprint : nil
    }

    private static func text<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { raw in
            let bytes = raw.bindMemory(to: UInt8.self).prefix { $0 != 0 }
            guard !bytes.isEmpty else { return "" }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
