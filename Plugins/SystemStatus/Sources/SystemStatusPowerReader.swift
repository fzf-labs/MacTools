import Darwin
import Foundation

struct SystemStatusPowerEnergySample: Equatable, Sendable {
    struct Channel: Equatable, Sendable {
        let joules: Double
        let sourceUptime: TimeInterval?
    }

    let uptime: TimeInterval
    let channels: [String: Channel]

    var joules: Double { channels.values.reduce(0) { $0 + $1.joules } }
    var channelNames: Set<String> { Set(channels.keys) }
}

final class SystemStatusCPUPowerReader {
    private let functions: IOReportFunctions?
    private let channels: CFMutableDictionary?
    private let subscription: OpaquePointer?

    init() {
        guard
            let functions = IOReportFunctions(),
            let channels = functions.energyChannels(matching: { $0.hasSuffix("CPU Energy") })
        else {
            self.functions = nil
            self.channels = nil
            self.subscription = nil
            return
        }

        var subscriptionChannels: Unmanaged<CFMutableDictionary>?
        self.functions = functions
        self.channels = channels
        self.subscription = functions.createSubscription(nil, channels, &subscriptionChannels, 0, nil)
        subscriptionChannels?.release()
    }

    deinit {
        // IOReport subscriptions are retained CF objects and own a Mach port.
        // Release the subscription while its dynamically loaded code is alive.
        if let subscription {
            Unmanaged<CFTypeRef>.fromOpaque(UnsafeRawPointer(subscription)).release()
        }
    }

    func readCPUEnergySample() -> SystemStatusPowerEnergySample? {
        guard
            let functions,
            let channels,
            let subscription,
            let sample = functions.createSamples(subscription, channels, nil)?.takeRetainedValue()
        else {
            return nil
        }

        var energyByChannel: [String: Double] = [:]
        var sourceUptimes: [String: TimeInterval] = [:]
        IOReportFunctions.visitChannels(in: sample) { item in
            guard
                let group = functions.channelGetGroup(item)?.takeUnretainedValue() as String?,
                group == "Energy Model",
                let channelName = functions.channelGetChannelName(item)?.takeUnretainedValue() as String?,
                channelName.hasSuffix("CPU Energy"),
                let unit = functions.channelGetUnitLabel(item)?.takeUnretainedValue() as String?,
                let joules = SystemStatusPowerNormalizer.energyJoules(
                    from: Double(functions.simpleGetIntegerValue(item, 0)),
                    unit: unit
                )
            else {
                return
            }

            energyByChannel[channelName] = joules
            sourceUptimes[channelName] = Self.channelUptime(rawElements: (item as NSDictionary)["RawElements"] as? Data)
        }

        return Self.cpuEnergySample(
            channels: energyByChannel, uptime: ProcessInfo.processInfo.systemUptime, sourceUptimes: sourceUptimes
        )
    }

    static func cpuEnergySample(
        channels: [String: Double], uptime: TimeInterval, sourceUptimes: [String: TimeInterval] = [:]
    ) -> SystemStatusPowerEnergySample? {
        // Ultra chips expose one CPU Energy channel per die. Prefer a package
        // total if present; otherwise sum the die channels without double counting.
        let selected = channels["CPU Energy"].map { ["CPU Energy": $0] }
            ?? channels.filter { $0.key.hasSuffix("CPU Energy") }
        guard !selected.isEmpty, selected.values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        return SystemStatusPowerEnergySample(
            uptime: uptime,
            channels: Dictionary(uniqueKeysWithValues: selected.map { name, joules in
                (name, .init(joules: joules, sourceUptime: sourceUptimes[name]))
            })
        )
    }

    static func channelUptime(rawElements: Data?) -> TimeInterval? {
        // Apple's packed IOReportElement is 64 bytes: the simple format is at
        // offset 16 and its mach_absolute_time timestamp is at offset 24.
        // Unknown layouts keep the collection-time fallback; zero energy alone
        // is not evidence of a stalled driver.
        guard let rawElements, rawElements.count == 64, let secondsPerTick else { return nil }
        return rawElements.withUnsafeBytes { bytes in
            guard bytes[16] == 1,
                  bytes.loadUnaligned(fromByteOffset: 20, as: UInt16.self) == 1,
                  bytes.loadUnaligned(fromByteOffset: 22, as: Int16.self) == 0 else { return nil }
            let timestamp = bytes.loadUnaligned(fromByteOffset: 24, as: UInt64.self)
            return timestamp > 0 ? Double(timestamp) * secondsPerTick : nil
        }
    }

    private static let secondsPerTick: Double? = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { return nil }
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()
}
