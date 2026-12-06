import Foundation

@main
struct AppleSMCReadBenchmark {
    static func main() {
        #if BASELINE
        let reader = PowerStatusSMCReader()
        #else
        let reader = AppleSMCReader()
        #endif
        guard let reader else {
            FileHandle.standardError.write(Data("AppleSMC is unavailable for this process\n".utf8))
            exit(1)
        }
        let availableKeys = reader.temperatureKeys().filter { reader.value(for: $0) != nil }
        guard !availableKeys.isEmpty else {
            FileHandle.standardError.write(Data("AppleSMC exposed no readable temperature keys\n".utf8))
            exit(1)
        }
        let keys = Array(availableKeys.prefix(64))
        let samples = (0..<9).map { _ in
            let start = DispatchTime.now().uptimeNanoseconds
            var observed = 0
            for _ in 0..<10 {
                for key in keys where reader.value(for: key) != nil {
                    observed += 1
                }
            }
            precondition(observed > 0)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            return Double(elapsed) / 1_000_000 / 10
        }.sorted()
        print("\(keys.count) sensors, median warm sample: \(String(format: "%.4f", samples[samples.count / 2])) ms")
    }
}
