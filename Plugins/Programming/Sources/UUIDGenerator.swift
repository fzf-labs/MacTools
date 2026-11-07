import CryptoKit
import Foundation

/// Local UUID generation and inspection for RFC 4122 and RFC 9562.
enum UUIDGenerator {
    static let nilText = "00000000-0000-0000-0000-000000000000"
    static let maxText = "ffffffff-ffff-ffff-ffff-ffffffffffff"
    static let dnsNamespace = "6ba7b810-9dad-11d1-80b4-00c04fd430c8"
    static let urlNamespace = "6ba7b811-9dad-11d1-80b4-00c04fd430c8"
    static let oidNamespace = "6ba7b812-9dad-11d1-80b4-00c04fd430c8"
    static let x500Namespace = "6ba7b814-9dad-11d1-80b4-00c04fd430c8"
    /// 100-nanosecond intervals between 1582-10-15 and the Unix epoch.
    static let gregorianOffset: UInt64 = 0x01B21DD213814000
    static let maximumCount = 100

    static func generate(
        version: UUIDGenerationVersion,
        count: Int,
        namespace: [UInt8] = [],
        name: String = "",
        now: Date = .now
    ) -> [UUIDValue] {
        var entropy = SystemUUIDEntropy()
        return generate(
            version: version,
            count: count,
            namespace: namespace,
            name: name,
            now: now,
            entropy: &entropy
        )
    }

    static func generate(
        version: UUIDGenerationVersion,
        count: Int,
        namespace: [UInt8] = [],
        name: String = "",
        now: Date = .now,
        entropy: inout some UUIDEntropy
    ) -> [UUIDValue] {
        let count = min(max(count, 0), maximumCount)
        guard count > 0 else { return [] }
        switch version {
        case .nilUUID:
            return Array(repeating: UUIDValue(bytes: [UInt8](repeating: 0, count: 16)), count: count)
        case .maxUUID:
            return Array(repeating: UUIDValue(bytes: [UInt8](repeating: 0xFF, count: 16)), count: count)
        case .v1:
            return timeBased(version: 1, count: count, now: now, entropy: &entropy)
        case .v6:
            return timeBased(version: 6, count: count, now: now, entropy: &entropy)
        case .v3, .v5:
            guard namespace.count == 16 else { return [] }
            let versionByte: UInt8 = version == .v3 ? 3 : 5
            let bytes = nameBased(version: versionByte, namespace: namespace, name: name)
            return Array(repeating: UUIDValue(bytes: bytes), count: count)
        case .v4:
            return (0..<count).map { _ in
                var bytes = randomBytes(16, entropy: &entropy)
                applyVersionAndVariant(&bytes, version: 4)
                return UUIDValue(bytes: bytes)
            }
        case .v7:
            let milliseconds = millisecondsSince1970(now) & 0x0000_FFFF_FFFF_FFFF
            return (0..<count).map { index in
                var bytes = randomBytes(16, entropy: &entropy)
                write(milliseconds, into: &bytes, count: 6)
                let randA = UInt16(index & 0x0FFF)
                bytes[6] = UInt8((randA >> 8) & 0x0F)
                bytes[7] = UInt8(truncatingIfNeeded: randA)
                applyVersionAndVariant(&bytes, version: 7)
                return UUIDValue(bytes: bytes)
            }
        }
    }

    static func parse(_ raw: String) -> UUIDValue? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = parseExact(trimmed) { return exact }
        return firstHyphenatedUUID(in: String(trimmed.prefix(8_192)))
    }

    static func inspect(_ raw: String, timeZone: TimeZone = .current) -> UUIDInspectOutcome {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard let value = parse(trimmed) else { return .invalid }
        return .value(inspect(value, timeZone: timeZone))
    }

    static func inspect(_ value: UUIDValue, timeZone: TimeZone = .current) -> UUIDInspection {
        let bytes = value.bytes
        let identity = identity(of: bytes)
        var inspection = UUIDInspection(
            value: value,
            identity: identity,
            variant: nil,
            localTime: nil,
            utcTime: nil,
            unixMilliseconds: nil,
            clockSequence: nil,
            node: nil,
            nodeIsRandom: nil
        )
        switch identity {
        case .nilUUID, .maxUUID:
            return inspection
        case .version(let version):
            inspection.variant = variant(of: bytes)
            switch version {
            case 1, 6:
                let timestamp = version == 1
                    ? gregorianTimestampV1(bytes)
                    : gregorianTimestampV6(bytes)
                let unix100ns = Int64(timestamp) - Int64(gregorianOffset)
                let unixMilliseconds = unix100ns / 10_000
                inspection.unixMilliseconds = String(unixMilliseconds)
                inspection.localTime = localTime(unixMilliseconds: unixMilliseconds, timeZone: timeZone)
                inspection.utcTime = format(unixMilliseconds: unixMilliseconds, timeZone: TimeZone(secondsFromGMT: 0) ?? .gmt)
                inspection.clockSequence = String((UInt16(bytes[8] & 0x3F) << 8) | UInt16(bytes[9]))
                inspection.node = bytes[10...15].map { String(format: "%02X", $0) }.joined(separator: ":")
                inspection.nodeIsRandom = bytes[10] & 0x01 == 0x01
            case 7:
                let unixMilliseconds = Int64(read(bytes, 0, 6))
                inspection.unixMilliseconds = String(unixMilliseconds)
                inspection.localTime = localTime(unixMilliseconds: unixMilliseconds, timeZone: timeZone)
                inspection.utcTime = format(unixMilliseconds: unixMilliseconds, timeZone: TimeZone(secondsFromGMT: 0) ?? .gmt)
            default:
                break
            }
            return inspection
        }
    }

    private static func timeBased(
        version: UInt8,
        count: Int,
        now: Date,
        entropy: inout some UUIDEntropy
    ) -> [UUIDValue] {
        let clockBytes = randomBytes(2, entropy: &entropy)
        let clock = (UInt16(clockBytes[0]) << 8 | UInt16(clockBytes[1])) & 0x3FFF
        var node = randomBytes(6, entropy: &entropy)
        // A random node must not look like a hardware MAC address.
        node[0] |= 0x03
        return (0..<count).map { index in
            let timestamp = gregorianTimestamp(for: now, extra100ns: UInt64(index))
            var bytes = [UInt8](repeating: 0, count: 16)
            if version == 1 {
                write(timestamp & 0xFFFF_FFFF, into: &bytes, at: 0, count: 4)
                write((timestamp >> 32) & 0xFFFF, into: &bytes, at: 4, count: 2)
                write((timestamp >> 48) & 0x0FFF, into: &bytes, at: 6, count: 2)
            } else {
                write((timestamp >> 28) & 0xFFFF_FFFF, into: &bytes, at: 0, count: 4)
                write((timestamp >> 12) & 0xFFFF, into: &bytes, at: 4, count: 2)
                write(timestamp & 0x0FFF, into: &bytes, at: 6, count: 2)
            }
            bytes[8] = UInt8((clock >> 8) & 0x3F)
            bytes[9] = UInt8(truncatingIfNeeded: clock)
            for offset in 0..<6 {
                bytes[10 + offset] = node[offset]
            }
            applyVersionAndVariant(&bytes, version: version)
            return UUIDValue(bytes: bytes)
        }
    }

    private static func nameBased(version: UInt8, namespace: [UInt8], name: String) -> [UInt8] {
        var data = Data(namespace)
        data.append(contentsOf: Data(name.utf8))
        let digest = version == 3
            ? Data(Insecure.MD5.hash(data: data))
            : Data(Insecure.SHA1.hash(data: data).prefix(16))
        var bytes = [UInt8](digest)
        applyVersionAndVariant(&bytes, version: version)
        return bytes
    }

    private static func parseExact(_ raw: String) -> UUIDValue? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("urn:uuid:") {
            text.removeFirst("urn:uuid:".count)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("{"), text.hasSuffix("}"), text.count >= 2 {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let hex: String
        if text.contains("-") {
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            let lengths = [8, 4, 4, 4, 12]
            guard parts.count == lengths.count else { return nil }
            for (part, length) in zip(parts, lengths) {
                guard part.count == length, part.allSatisfy(\.isHexDigit) else { return nil }
            }
            hex = parts.joined()
        } else {
            guard text.count == 32, text.allSatisfy(\.isHexDigit) else { return nil }
            hex = text
        }
        return bytes(fromHex: hex).map(UUIDValue.init(bytes:))
    }

    private static func firstHyphenatedUUID(in text: String) -> UUIDValue? {
        let chars = Array(text.lowercased())
        let groups = [8, 4, 4, 4, 12]
        guard chars.count >= 36 else { return nil }
        var index = 0
        while index <= chars.count - 36 {
            var cursor = index
            var matched = true
            for (groupIndex, length) in groups.enumerated() {
                if groupIndex > 0 {
                    guard chars[cursor] == "-" else {
                        matched = false
                        break
                    }
                    cursor += 1
                }
                for _ in 0..<length {
                    guard chars[cursor].isHexDigit else {
                        matched = false
                        break
                    }
                    cursor += 1
                }
                if !matched { break }
            }
            if matched {
                return parseExact(String(chars[index..<cursor]))
            }
            index += 1
        }
        return nil
    }

    private static func bytes(fromHex hex: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = hex.startIndex
        for _ in 0..<16 {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    private static func identity(of bytes: [UInt8]) -> UUIDIdentity {
        if bytes.allSatisfy({ $0 == 0 }) { return .nilUUID }
        if bytes.allSatisfy({ $0 == 0xFF }) { return .maxUUID }
        return .version(Int(bytes[6] >> 4))
    }

    private static func variant(of bytes: [UInt8]) -> UUIDVariant {
        switch bytes[8] >> 5 {
        case 0b111:
            return .reserved
        case 0b110:
            return .microsoft
        case 0b100, 0b101:
            return .rfc4122
        default:
            return .ncs
        }
    }

    private static func gregorianTimestamp(for date: Date, extra100ns: UInt64) -> UInt64 {
        let unix100ns = (date.timeIntervalSince1970 * 10_000_000).rounded()
        let base: UInt64
        if unix100ns <= 0 {
            base = 0
        } else {
            base = UInt64(min(unix100ns, Double(UInt64.max)))
        }
        return (base &+ gregorianOffset &+ extra100ns) & 0x0FFF_FFFF_FFFF_FFFF
    }

    private static func gregorianTimestampV1(_ bytes: [UInt8]) -> UInt64 {
        let timeLow = read(bytes, 0, 4)
        let timeMid = read(bytes, 4, 2)
        let timeHi = read(bytes, 6, 2) & 0x0FFF
        return (timeHi << 48) | (timeMid << 32) | timeLow
    }

    private static func gregorianTimestampV6(_ bytes: [UInt8]) -> UInt64 {
        let timeHigh = read(bytes, 0, 4)
        let timeMid = read(bytes, 4, 2)
        let timeLow = read(bytes, 6, 2) & 0x0FFF
        return (timeHigh << 28) | (timeMid << 12) | timeLow
    }

    private static func millisecondsSince1970(_ date: Date) -> UInt64 {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        if milliseconds <= 0 { return 0 }
        return UInt64(min(milliseconds, Double(UInt64.max)))
    }

    private static func localTime(unixMilliseconds: Int64, timeZone: TimeZone) -> String {
        let parts = clockParts(unixMilliseconds)
        let date = Date(timeIntervalSince1970: Double(parts.seconds))
        let clock = format(seconds: parts.seconds, millis: parts.millis, timeZone: timeZone)
        return "\(clock) · \(TimeConverter.offsetLabel(timeZone: timeZone, date: date))"
    }

    private static func format(unixMilliseconds: Int64, timeZone: TimeZone) -> String {
        let parts = clockParts(unixMilliseconds)
        return format(seconds: parts.seconds, millis: parts.millis, timeZone: timeZone)
    }

    private static func format(seconds: Int64, millis: Int64, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let date = Date(timeIntervalSince1970: Double(seconds))
        return "\(formatter.string(from: date)).\(String(format: "%03d", millis))"
    }

    /// Splits a Unix millisecond instant into whole seconds and a 0...999 millisecond remainder.
    private static func clockParts(_ unixMilliseconds: Int64) -> (seconds: Int64, millis: Int64) {
        if unixMilliseconds >= 0 {
            return (unixMilliseconds / 1000, unixMilliseconds % 1000)
        }
        let remainder = unixMilliseconds % 1000
        if remainder == 0 {
            return (unixMilliseconds / 1000, 0)
        }
        return (unixMilliseconds / 1000 - 1, remainder + 1000)
    }

    private static func randomBytes(_ count: Int, entropy: inout some UUIDEntropy) -> [UInt8] {
        var bytes = entropy.bytes(count)
        if bytes.count > count {
            bytes = Array(bytes.prefix(count))
        } else if bytes.count < count {
            bytes.append(contentsOf: repeatElement(0, count: count - bytes.count))
        }
        return bytes
    }

    private static func applyVersionAndVariant(_ bytes: inout [UInt8], version: UInt8) {
        bytes[6] = (bytes[6] & 0x0F) | (version << 4)
        bytes[8] = (bytes[8] & 0x3F) | 0x80
    }

    private static func write(_ value: UInt64, into bytes: inout [UInt8], at start: Int = 0, count: Int) {
        for offset in 0..<count {
            let shift = (count - offset - 1) * 8
            bytes[start + offset] = UInt8((value >> shift) & 0xFF)
        }
    }

    private static func read(_ bytes: [UInt8], _ start: Int, _ count: Int) -> UInt64 {
        var value: UInt64 = 0
        for offset in 0..<count {
            value = (value << 8) | UInt64(bytes[start + offset])
        }
        return value
    }
}

enum UUIDGenerationVersion: String, CaseIterable, Identifiable, Equatable, Sendable {
    case nilUUID
    case maxUUID
    case v1
    case v3
    case v4
    case v5
    case v6
    case v7

    var id: String { rawValue }

    var chip: String {
        switch self {
        case .nilUUID: "NIL"
        case .maxUUID: "MAX"
        case .v1: "V1"
        case .v3: "V3"
        case .v4: "V4"
        case .v5: "V5"
        case .v6: "V6"
        case .v7: "V7"
        }
    }

    var usesName: Bool { self == .v3 || self == .v5 }

    /// NIL, MAX, V3, and V5 each have one result for a given input.
    var allowsCount: Bool {
        switch self {
        case .v1, .v4, .v6, .v7: true
        case .nilUUID, .maxUUID, .v3, .v5: false
        }
    }
}

enum UUIDTextStyle: String, CaseIterable, Identifiable, Equatable, Sendable {
    case lowercase
    case uppercase
    case compact
    case braces
    case urn

    var id: String { rawValue }
}

enum UUIDIdentity: Equatable, Sendable {
    case nilUUID
    case maxUUID
    case version(Int)
}

enum UUIDVariant: Equatable, Sendable {
    case ncs
    case rfc4122
    case microsoft
    case reserved
}

struct UUIDValue: Equatable, Sendable {
    let bytes: [UInt8]

    init(bytes: [UInt8]) {
        precondition(bytes.count == 16)
        self.bytes = bytes
    }

    func formatted(_ style: UUIDTextStyle) -> String {
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let chars = Array(hex)
        func part(_ start: Int, _ length: Int) -> String {
            String(chars[start..<(start + length)])
        }
        let canonical = "\(part(0, 8))-\(part(8, 4))-\(part(12, 4))-\(part(16, 4))-\(part(20, 12))"
        switch style {
        case .lowercase:
            return canonical
        case .uppercase:
            return canonical.uppercased()
        case .compact:
            return hex
        case .braces:
            return "{\(canonical)}"
        case .urn:
            return "urn:uuid:\(canonical)"
        }
    }
}

struct UUIDInspection: Equatable, Sendable {
    var value: UUIDValue
    var identity: UUIDIdentity
    var variant: UUIDVariant?
    var localTime: String?
    var utcTime: String?
    var unixMilliseconds: String?
    var clockSequence: String?
    var node: String?
    var nodeIsRandom: Bool?
}

enum UUIDInspectOutcome: Equatable, Sendable {
    case empty
    case invalid
    case value(UUIDInspection)
}

protocol UUIDEntropy {
    mutating func bytes(_ count: Int) -> [UInt8]
}

struct SystemUUIDEntropy: UUIDEntropy {
    var generator = SystemRandomNumberGenerator()

    mutating func bytes(_ count: Int) -> [UInt8] {
        guard count > 0 else { return [] }
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }
}
