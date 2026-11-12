import Foundation
import zlib

struct InvoiceArchiveEntry: Equatable, Sendable {
    var name: String
    var data: Data
}

enum InvoiceArchiveError: Error, Equatable {
    case invalid
    case tooLarge
}

enum InvoiceArchive {
    static let maximumArchiveBytes = 32 * 1024 * 1024
    static let maximumEntryBytes = 8 * 1024 * 1024

    static func extractDocuments(from data: Data) throws -> [InvoiceArchiveEntry] {
        guard data.count <= maximumArchiveBytes, let eocd = endOfCentralDirectory(in: data) else {
            throw InvoiceArchiveError.invalid
        }
        let entryCount = Int(readUInt16(data, eocd + 10))
        let centralSize = Int(readUInt32(data, eocd + 12))
        let centralOffset = Int(readUInt32(data, eocd + 16))
        guard entryCount < 10_000, centralOffset >= 0, centralSize >= 0,
              centralOffset + centralSize <= data.count else {
            throw InvoiceArchiveError.invalid
        }

        var entries: [InvoiceArchiveEntry] = []
        var total = 0
        var cursor = centralOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count, readUInt32(data, cursor) == 0x0201_4b50 else {
                throw InvoiceArchiveError.invalid
            }
            let method = readUInt16(data, cursor + 10)
            let compressedSize = Int(readUInt32(data, cursor + 20))
            let uncompressedSize = Int(readUInt32(data, cursor + 24))
            let nameLength = Int(readUInt16(data, cursor + 28))
            let extraLength = Int(readUInt16(data, cursor + 30))
            let commentLength = Int(readUInt16(data, cursor + 32))
            let localOffset = Int(readUInt32(data, cursor + 42))
            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= data.count else { throw InvoiceArchiveError.invalid }
            let name = String(data: data.subdata(in: nameStart..<nameEnd), encoding: .utf8) ?? ""
            cursor = nameEnd + extraLength + commentLength

            guard isSafePath(name), wants(name), compressedSize != Int(UInt32.max), uncompressedSize != Int(UInt32.max) else {
                continue
            }
            guard uncompressedSize <= maximumEntryBytes, total + uncompressedSize <= maximumArchiveBytes else {
                throw InvoiceArchiveError.tooLarge
            }
            let payload = try entryData(
                in: data,
                localOffset: localOffset,
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize
            )
            total += payload.count
            entries.append(InvoiceArchiveEntry(name: name, data: payload))
        }
        return entries
    }

    private static func wants(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".xml") || lower.hasSuffix(".pdf")
    }

    private static func isSafePath(_ name: String) -> Bool {
        guard !name.isEmpty, !name.contains("\\"), !name.contains("\0"), !name.hasPrefix("/") else { return false }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func entryData(
        in data: Data,
        localOffset: Int,
        method: UInt16,
        compressedSize: Int,
        uncompressedSize: Int
    ) throws -> Data {
        guard localOffset >= 0, localOffset + 30 <= data.count, readUInt32(data, localOffset) == 0x0403_4b50 else {
            throw InvoiceArchiveError.invalid
        }
        let nameLength = Int(readUInt16(data, localOffset + 26))
        let extraLength = Int(readUInt16(data, localOffset + 28))
        let start = localOffset + 30 + nameLength + extraLength
        let end = start + compressedSize
        guard start >= 0, end <= data.count else { throw InvoiceArchiveError.invalid }
        let compressed = data.subdata(in: start..<end)
        switch method {
        case 0:
            return compressed
        case 8:
            return try inflateRaw(compressed, expectedSize: uncompressedSize)
        default:
            throw InvoiceArchiveError.invalid
        }
    }

    private static func inflateRaw(_ data: Data, expectedSize: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw InvoiceArchiveError.invalid
        }
        defer { inflateEnd(&stream) }
        let capacity = max(expectedSize, 1)
        var output = Data(count: capacity)
        let status: Int32 = data.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(data.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(capacity)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw InvoiceArchiveError.invalid }
        output.count = Int(stream.total_out)
        return output
    }

    private static func endOfCentralDirectory(in data: Data) -> Int? {
        let minimum = 22
        guard data.count >= minimum else { return nil }
        let start = max(0, data.count - minimum - 65_535)
        var offset = data.count - minimum
        while offset >= start {
            if readUInt32(data, offset) == 0x0605_4b50 { return offset }
            offset -= 1
        }
        return nil
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 1 < data.count else { return 0 }
        return UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 3 < data.count else { return 0 }
        return UInt32(data[offset])
            | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16
            | UInt32(data[offset + 3]) << 24
    }
}
