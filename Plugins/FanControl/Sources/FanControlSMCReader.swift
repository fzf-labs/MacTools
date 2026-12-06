import Foundation

@MainActor
final class FanControlSMCReader: FanControlSMCReading {
    private let smc: AppleSMCReader?

    // Temperature keys by priority (Intel + Apple Silicon)
    private static let cpuTempKeys = [
        "TC0P", "TCXC", "TC0E", "TC0F", "TC0D",
        "Tp09", "Tp0T", "Tp01", "Tp05"
    ]

    init(smc: AppleSMCReader? = AppleSMCReader(policy: .fan, logger: FanControlLog.smc)) {
        self.smc = smc
    }

    func readSnapshot() -> FanSnapshot {
        let count = readFanCount()
        guard count > 0 else { return .empty }

        var speeds: [Int] = []
        var minSpeeds: [Int] = []
        var maxSpeeds: [Int] = []

        for i in 0..<count {
            speeds.append(readFanRPM(key: String(format: "F%dAc", i)) ?? 0)
            minSpeeds.append(readFanRPM(key: String(format: "F%dMn", i)) ?? FanRPMLimits.fallbackMin)
            maxSpeeds.append(readFanRPM(key: String(format: "F%dMx", i)) ?? -1)
        }

        // Fill in missing max speeds using the highest successfully read max
        let bestMax = maxSpeeds.filter { $0 > 0 }.max()
        for i in maxSpeeds.indices where maxSpeeds[i] <= 0 {
            maxSpeeds[i] = bestMax ?? FanRPMLimits.fallbackMax
        }

        var cpuTemp: Double?
        for key in Self.cpuTempKeys {
            if let t = smc?.value(for: key), t > 0 && t < 150 {
                cpuTemp = t
                break
            }
        }

        return FanSnapshot(
            fanCount: count,
            fanSpeeds: speeds,
            fanMinSpeeds: minSpeeds,
            fanMaxSpeeds: maxSpeeds,
            cpuTemperature: cpuTemp
        )
    }

    // MARK: - Helpers

    private func readFanCount() -> Int {
        // Four-byte fan keys have one digit, from F0 through F9.
        guard let raw = smc?.value(for: "FNum"), let count = Int(exactly: raw),
              (1...10).contains(count) else { return 0 }
        return count
    }

    private func readFanRPM(key: String) -> Int? {
        guard let val = smc?.value(for: key), val >= 0 else { return nil }
        return Int(exactly: val.rounded(.towardZero))
    }
}
