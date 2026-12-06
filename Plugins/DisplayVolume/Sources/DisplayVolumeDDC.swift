import Foundation
import MacToolsPluginKit
import OSLog

enum DDCLog {
    static let backend = Logger(subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools", category: "DisplayVolumeBackend")
}

typealias DDCVolumeValue = DDCValue

protocol DDCVolumeTransport: Sendable {
    func readVolume() throws -> DDCVolumeValue
    func writeVolume(_ value: UInt16) throws
}

private enum DDCCommunicationQueue {
    static let shared = DispatchQueue(label: "MacTools.DisplayVolume.DDC")
}

extension Arm64DDCTransport: DDCVolumeTransport {
    convenience init?(display: DisplayInfo, service: CFTypeRef?) {
        self.init(
            display: display,
            service: service,
            queue: DDCCommunicationQueue.shared
        ) { failure, name in
            switch failure {
            case .writeFailed: DisplayVolumeControllerError.ddcWriteFailed(displayName: name)
            case .unavailable: DisplayVolumeControllerError.i2cUnavailable(displayName: name)
            case .unsupportedReply: DisplayVolumeControllerError.unsupportedReply(displayName: name)
            }
        }
    }

    func readVolume() throws -> DDCVolumeValue {
        try read(.volume, validatesFeature: true)
    }

    func writeVolume(_ value: UInt16) throws {
        try write(value, to: .volume)
    }
}
