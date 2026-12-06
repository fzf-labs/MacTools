import Foundation
import IOKit
import OSLog

/// Read-only access to AppleSMC. The caller serializes reads on its sampling actor.
final class AppleSMCReader {
    enum Policy {
        case sensor
        case fan
    }

    enum Command: UInt8 {
        case readBytes = 5
        case readKeyByIndex = 8
        case readKeyInfo = 9
    }

    struct KeyData {
        typealias Bytes = (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        )

        struct Version {
            var major: UInt8 = 0
            var minor: UInt8 = 0
            var build: UInt8 = 0
            var reserved: UInt8 = 0
            var release: UInt16 = 0
        }

        struct LimitData {
            var version: UInt16 = 0
            var length: UInt16 = 0
            var cpuLimit: UInt32 = 0
            var gpuLimit: UInt32 = 0
            var memoryLimit: UInt32 = 0
        }

        struct KeyInfo {
            var dataSize: UInt32 = 0
            var dataType: UInt32 = 0
            var dataAttributes: UInt8 = 0
        }

        var key: UInt32 = 0
        var version = Version()
        var limitData = LimitData()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: Bytes = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    private enum DataType: UInt32 {
        case unsigned8 = 0x7569_3820  // ui8
        case unsigned16 = 0x7569_3136 // ui16
        case unsigned32 = 0x7569_3332 // ui32
        case signedFixed = 0x7370_3738 // sp78
        case float = 0x666c_7420 // flt
        case fanFixed = 0x6670_6532 // fpe2
    }

    private let policy: Policy
    private let call: (KeyData) -> KeyData?
    private let close: () -> Void
    private let now: () -> ContinuousClock.Instant
    private var metadata: [UInt32: KeyData.KeyInfo] = [:]
    private var metadataExpiresAt: ContinuousClock.Instant?
    private static let kernelMethod: UInt32 = 2

    convenience init?(policy: Policy = .sensor, logger: Logger? = nil) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            logger?.error("AppleSMC service not found")
            return nil
        }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == kIOReturnSuccess, connection != 0 else {
            logger?.error("IOServiceOpen failed: \(result)")
            return nil
        }
        logger?.debug("SMC connection opened")

        self.init(policy: policy, call: { [connection] request in
            var request = request
            var output = KeyData()
            let requestSize = MemoryLayout<KeyData>.stride
            var outputSize = MemoryLayout<KeyData>.stride
            let result = IOConnectCallStructMethod(connection, Self.kernelMethod, &request, requestSize, &output, &outputSize)
            return result == kIOReturnSuccess ? output : nil
        }, close: { [connection] in
            IOServiceClose(connection)
        })
    }

    init(
        policy: Policy = .sensor,
        call: @escaping (KeyData) -> KeyData?,
        close: @escaping () -> Void = {},
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.policy = policy
        self.call = call
        self.close = close
        self.now = now
    }

    deinit { close() }

    func temperatureKeys() -> [String] {
        guard let count = value(for: "#KEY"), count > 0, count <= 10_000 else { return [] }

        var keys: [String] = []
        keys.reserveCapacity(Int(count))
        for index in 0..<UInt32(count) {
            var request = KeyData()
            request.data8 = Command.readKeyByIndex.rawValue
            request.data32 = index
            guard let reply = call(request), reply.key != 0 else { continue }
            let bytes = (0...3).reversed().map { UInt8(truncatingIfNeeded: reply.key >> ($0 * 8)) }
            if let key = String(bytes: bytes, encoding: .ascii), key.count == 4, key.hasPrefix("T") {
                keys.append(key)
            }
        }
        return keys
    }

    func value(for key: String) -> Double? {
        guard key.utf8.count == 4 else { return nil }
        var request = KeyData()
        request.key = Self.fourCharCode(key)

        // Fan keys already reused metadata before the readers were combined.
        // Sensor values keep looking up their format on each read because a
        // successful payload reply does not identify the format that produced it.
        if policy == .fan {
            let timestamp = now()
            if metadataExpiresAt.map({ timestamp >= $0 }) ?? true {
                metadata.removeAll(keepingCapacity: true)
                metadataExpiresAt = timestamp.advanced(by: .seconds(60))
            }
            if let cached = metadata[request.key] {
                if let reply = readBytes(request, info: cached), reply.result == 0 {
                    return decode(reply.bytes, info: cached)
                }
                // Re-read metadata after a failed cached request.
                metadata.removeValue(forKey: request.key)
            }
        }

        request.data8 = Command.readKeyInfo.rawValue
        guard let details = call(request), policy == .sensor || details.result == 0,
              (1...32).contains(details.keyInfo.dataSize),
              let reply = readBytes(request, info: details.keyInfo),
              policy == .sensor || reply.result == 0 else {
            return nil
        }

        if policy == .fan {
            metadata[request.key] = details.keyInfo
        }
        return decode(reply.bytes, info: details.keyInfo)
    }

    private func readBytes(_ request: KeyData, info: KeyData.KeyInfo) -> KeyData? {
        var request = request
        request.data8 = Command.readBytes.rawValue
        request.keyInfo.dataSize = info.dataSize
        return call(request)
    }

    private func decode(_ bytes: KeyData.Bytes, info: KeyData.KeyInfo) -> Double? {
        withUnsafeBytes(of: bytes) { raw in
            let available = raw.prefix(Int(info.dataSize))
            if policy == .sensor, !available.contains(where: { $0 != 0 }) { return nil }
            func byte(_ index: Int) -> UInt32 {
                available.indices.contains(index) ? UInt32(available[index]) : 0
            }

            let high = byte(0)
            let low = byte(1)
            let word = UInt16(high << 8 | low)
            switch DataType(rawValue: info.dataType) {
            case .unsigned8 where policy == .sensor || available.count == 1:
                return Double(high)
            case .unsigned16 where policy == .sensor || available.count == 2:
                return Double(word)
            case .unsigned32 where policy == .sensor || available.count == 4:
                return Double(UInt32(word) << 16 | byte(2) << 8 | byte(3))
            case .signedFixed where policy == .sensor || available.count == 2:
                return Double(Int16(bitPattern: word)) / 256
            case .float where policy == .sensor || available.count == 4:
                let bits = high | low << 8 | byte(2) << 16 | byte(3) << 24
                return Double(Float(bitPattern: bits))
            case .fanFixed where policy == .sensor || available.count == 2:
                return Double(word >> 2)
            case nil where policy == .fan && available.count == 2:
                return Double(word)
            default:
                return nil
            }
        }
    }

    static func fourCharCode(_ value: String) -> UInt32 {
        value.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
