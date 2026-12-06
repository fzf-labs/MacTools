import Foundation

@testable import SystemStatusPlugin

@main
struct IOReportCPUSamplingBenchmark {
    static func main() {
        let reader = SystemStatusCPUPowerReader()
        guard let channels = reader.readCPUEnergySample()?.channelNames, !channels.isEmpty else {
            FileHandle.standardError.write(Data("IOReport exposed no CPU energy channels\n".utf8))
            exit(1)
        }
        let samples = (0..<9).map { _ in
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<20 {
                precondition(reader.readCPUEnergySample()?.channelNames == channels)
            }
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 20_000_000
        }.sorted()
        print("\(channels.sorted().joined(separator: ", ")): \(String(format: "%.4f", samples[samples.count / 2])) ms per read")
    }
}
