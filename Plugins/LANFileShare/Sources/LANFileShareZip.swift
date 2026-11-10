import Darwin
import Foundation
import zlib

struct CRC32: Equatable, Sendable {
    private(set) var value: UInt32 = 0

    mutating func update(_ data: Data) {
        guard !data.isEmpty else { return }
        data.withUnsafeBytes { buffer in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return }
            value = UInt32(crc32(uLong(value), base, uInt(data.count)))
        }
    }

    static func hashFile(at url: URL, expectedSize: UInt64, chunkSize: Int = 64 * 1024) throws -> UInt32 {
        let handle = try LANFileHandle.open(url)
        defer { try? handle.close() }
        var hasher = CRC32()
        var remaining = expectedSize
        while remaining > 0 {
            let count = Int(min(UInt64(chunkSize), remaining))
            guard let data = try handle.read(upToCount: count), !data.isEmpty else {
                throw LANZipError.unreadable
            }
            hasher.update(data)
            remaining -= UInt64(data.count)
        }
        return hasher.value
    }
}

enum LANZipError: Error {
    case unreadable
    case tooLarge
}

enum LANZipNames {
    static func sanitize(_ relativePath: String) -> String? {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy(isSafeComponent) else { return nil }
        let name = parts.joined(separator: "/")
        guard Data(name.utf8).count <= 65_535 else { return nil }
        return name
    }

    static func uniqued(_ files: [LANShareFile]) -> [LANZipMember]? {
        var used = Set<String>()
        var members: [LANZipMember] = []
        for file in files {
            guard var name = sanitize(file.relativePath), file.byteCount >= 0 else { return nil }
            if used.contains(name) {
                guard let unique = uniqueName(name, used: used) else { return nil }
                name = unique
            }
            used.insert(name)
            members.append(LANZipMember(name: name, fileURL: file.fileURL, byteCount: UInt64(file.byteCount)))
        }
        return members
    }

    private static func uniqueName(_ name: String, used: Set<String>) -> String? {
        let path = name as NSString
        let ext = path.pathExtension
        let base = path.deletingPathExtension
        for index in 2...9_999 {
            let candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            if !used.contains(candidate), sanitize(candidate) != nil { return candidate }
        }
        return nil
    }

    private static func isSafeComponent(_ component: String) -> Bool {
        !component.isEmpty && component != "." && component != ".." && !component.contains("\0") && !component.contains("\\")
    }
}

struct LANZipMember: Equatable, Sendable {
    let name: String
    let fileURL: URL
    let byteCount: UInt64
}

enum LANZipArchive {
    static let maximumArchiveBytes = UInt64(UInt32.max)

    static func contentLength(members: [LANZipMember]) -> UInt64? {
        guard members.count <= Int(UInt16.max) else { return nil }
        var offset: UInt64 = 0
        var central: UInt64 = 0
        for member in members {
            let nameLength = UInt64(Data(member.name.utf8).count)
            guard nameLength <= 65_535, member.byteCount <= maximumArchiveBytes else { return nil }
            let local = 30 + nameLength + member.byteCount
            guard offset <= maximumArchiveBytes, local <= maximumArchiveBytes - offset else { return nil }
            offset += local
            central += 46 + nameLength
        }
        guard offset <= maximumArchiveBytes, central <= maximumArchiveBytes, offset + central <= maximumArchiveBytes - 22 else {
            return nil
        }
        return offset + central + 22
    }
}

/// Store-method ZIP writer. Files are not compressed, so a download is limited by the network rather than by CPU.
final class LANZipStream: @unchecked Sendable {
    private struct Record {
        let member: LANZipMember
        let crc32: UInt32
        let offset: UInt64
        let time: UInt16
        let date: UInt16
    }

    private let members: [LANZipMember]
    private let chunkSize: Int
    private let dosTime: UInt16
    private let dosDate: UInt16
    private var index = 0
    private var phase: Phase = .header
    private var handle: FileHandle?
    private var remaining: UInt64 = 0
    private var offset: UInt64 = 0
    private var records: [Record] = []
    private var central = Data()
    private var centralOffset = 0

    private enum Phase { case header, data, central, done }

    init(members: [LANZipMember], chunkSize: Int = 64 * 1024, now: Date = .now) {
        self.members = members
        self.chunkSize = max(1, chunkSize)
        let stamp = Self.dosTimestamp(now)
        dosTime = stamp.time
        dosDate = stamp.date
    }

    func nextChunk() throws -> Data? {
        while true {
            switch phase {
            case .header:
                guard index < members.count else {
                    central = centralDirectory()
                    centralOffset = 0
                    phase = .central
                    continue
                }
                let member = members[index]
                let crc = try CRC32.hashFile(at: member.fileURL, expectedSize: member.byteCount, chunkSize: chunkSize)
                records.append(Record(member: member, crc32: crc, offset: offset, time: dosTime, date: dosDate))
                let header = Self.localHeader(member, crc32: crc, time: dosTime, date: dosDate)
                offset += UInt64(header.count) + member.byteCount
                if member.byteCount == 0 {
                    index += 1
                    return header
                }
                handle = try LANFileHandle.open(member.fileURL)
                remaining = member.byteCount
                phase = .data
                return header
            case .data:
                let count = Int(min(UInt64(chunkSize), remaining))
                guard let handle, let data = try handle.read(upToCount: count), !data.isEmpty else {
                    throw LANZipError.unreadable
                }
                remaining -= UInt64(data.count)
                if remaining == 0 {
                    try handle.close()
                    self.handle = nil
                    index += 1
                    phase = .header
                }
                return data
            case .central:
                guard centralOffset < central.count else {
                    phase = .done
                    return nil
                }
                let end = min(centralOffset + chunkSize, central.count)
                let slice = central.subdata(in: centralOffset..<end)
                centralOffset = end
                return slice
            case .done:
                return nil
            }
        }
    }

    func readAll() throws -> Data {
        var data = Data()
        while let chunk = try nextChunk() { data.append(chunk) }
        return data
    }

    private func centralDirectory() -> Data {
        var data = Data()
        for record in records {
            Self.appendCentralHeader(record, to: &data)
        }
        let centralSize = UInt32(data.count)
        let centralStart = UInt32(records.last.map { _ in offset } ?? 0)
        data.appendUInt32(0x06054b50)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(UInt16(records.count))
        data.appendUInt16(UInt16(records.count))
        data.appendUInt32(centralSize)
        data.appendUInt32(centralStart)
        data.appendUInt16(0)
        return data
    }

    private static func localHeader(_ member: LANZipMember, crc32: UInt32, time: UInt16, date: UInt16) -> Data {
        let name = Data(member.name.utf8)
        var data = Data()
        data.appendUInt32(0x04034b50)
        data.appendUInt16(20)
        data.appendUInt16(1 << 11)
        data.appendUInt16(0)
        data.appendUInt16(time)
        data.appendUInt16(date)
        data.appendUInt32(crc32)
        data.appendUInt32(UInt32(member.byteCount))
        data.appendUInt32(UInt32(member.byteCount))
        data.appendUInt16(UInt16(name.count))
        data.appendUInt16(0)
        data.append(name)
        return data
    }

    private static func appendCentralHeader(_ record: Record, to data: inout Data) {
        let name = Data(record.member.name.utf8)
        data.appendUInt32(0x02014b50)
        data.appendUInt16(20)
        data.appendUInt16(20)
        data.appendUInt16(1 << 11)
        data.appendUInt16(0)
        data.appendUInt16(record.time)
        data.appendUInt16(record.date)
        data.appendUInt32(record.crc32)
        data.appendUInt32(UInt32(record.member.byteCount))
        data.appendUInt32(UInt32(record.member.byteCount))
        data.appendUInt16(UInt16(name.count))
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt32(0)
        data.appendUInt32(UInt32(record.offset))
        data.append(name)
    }

    private static func dosTimestamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = UInt16(max(1980, min(2107, parts.year ?? 1980)) - 1980)
        let dosDate = (year << 9) | (UInt16(parts.month ?? 1) << 5) | UInt16(parts.day ?? 1)
        let dosTime = (UInt16(parts.hour ?? 0) << 11) | (UInt16(parts.minute ?? 0) << 5) | (UInt16((parts.second ?? 0) / 2))
        return (dosTime, dosDate)
    }
}

enum LANFileHandle {
    static func open(_ url: URL) throws -> FileHandle {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw LANZipError.unreadable }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}

extension Data {
    fileprivate mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
    }

    fileprivate mutating func appendUInt32(_ value: UInt32) {
        appendUInt16(UInt16(value & 0xffff))
        appendUInt16(UInt16((value >> 16) & 0xffff))
    }
}
