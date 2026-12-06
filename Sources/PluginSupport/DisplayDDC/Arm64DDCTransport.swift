import Foundation
import IOKit
import MacToolsPluginKit
import OSLog

enum DDCFeature: UInt8 {
    case brightness = 0x10
    case volume = 0x62
}

struct DDCValue {
    let current: UInt16
    let maximum: UInt16
}

enum DDCWire {
    static let hostAddress: UInt8 = 0x51
    static let displayAddress: UInt8 = 0x6E
    static let displayReplyAddress: UInt8 = 0x6F
    static let arm64DisplayAddress7Bit: UInt8 = 0x37
    static let writeCycleCount = 2
    static let retryCount = 3
    static let writeDelay: useconds_t = 40_000
    static let readDelay: useconds_t = 50_000
    static let retryDelay: useconds_t = 20_000

    static func parseReply(_ reply: [UInt8], expectedFeature: DDCFeature?) -> DDCValue? {
        guard reply.count >= 10, reply[2] == 0x02, reply[3] == 0x00,
              reply.dropLast().reduce(UInt8(0x50), ^) == reply.last else {
            return nil
        }
        if let expectedFeature {
            guard reply.count == 11, reply[0] == displayAddress,
                  reply[1] == 0x88, reply[4] == expectedFeature.rawValue else {
                return nil
            }
        }
        return DDCValue(
            current: UInt16(reply[8]) << 8 | UInt16(reply[9]),
            maximum: UInt16(reply[6]) << 8 | UInt16(reply[7])
        )
    }
}

final class Arm64DDCTransport: @unchecked Sendable {
    enum Failure {
        case writeFailed
        case unavailable
        case unsupportedReply
    }

    private let displayName: String
    private let service: CFTypeRef
    private let queue: DispatchQueue
    private let makeError: @Sendable (Failure, String) -> any Error

    init?(
        display: DisplayInfo,
        service matchedService: CFTypeRef?,
        queue: DispatchQueue,
        makeError: @escaping @Sendable (Failure, String) -> any Error
    ) {
        guard let service = matchedService ?? PrivateDDCBridge.createService(for: display.id) else {
            DDCLog.backend.info("DDC ARM64 transport unavailable for \(display.name, privacy: .public): no IOAV service")
            return nil
        }
        self.displayName = display.name
        self.service = service
        self.queue = queue
        self.makeError = makeError
        DDCLog.backend.debug("DDC ARM64 transport ready for \(display.name, privacy: .public)")
    }

    func read(_ feature: DDCFeature, validatesFeature: Bool) throws -> DDCValue {
        try queue.sync {
            var reply = Array(repeating: UInt8.zero, count: 11)
            try performCommunication(send: [feature.rawValue], reply: &reply)
            guard let value = DDCWire.parseReply(reply, expectedFeature: validatesFeature ? feature : nil) else {
                throw makeError(.unsupportedReply, displayName)
            }
            return value
        }
    }

    func write(_ value: UInt16, to feature: DDCFeature) throws {
        try queue.sync {
            var reply: [UInt8] = []
            try performCommunication(
                send: [feature.rawValue, UInt8(value >> 8), UInt8(value & 0xFF)],
                reply: &reply
            )
        }
    }

    private func performCommunication(send: [UInt8], reply: inout [UInt8]) throws {
        var packet = [UInt8(0x80 | UInt8(send.count + 1)), UInt8(send.count)] + send + [0]
        let seed = send.count == 1
            ? DDCWire.arm64DisplayAddress7Bit << 1
            : (DDCWire.arm64DisplayAddress7Bit << 1) ^ DDCWire.hostAddress
        packet[packet.count - 1] = packet.dropLast().reduce(seed, ^)

        var didWrite = false
        for _ in 0..<DDCWire.writeCycleCount {
            usleep(DDCWire.writeDelay)
            if PrivateDDCBridge.writeI2C(
                service: service,
                address: UInt32(DDCWire.arm64DisplayAddress7Bit),
                dataAddress: UInt32(DDCWire.hostAddress),
                bytes: &packet
            ) == KERN_SUCCESS {
                didWrite = true
            }
        }
        guard didWrite else {
            throw makeError(.writeFailed, displayName)
        }
        guard !reply.isEmpty else { return }

        for _ in 0..<DDCWire.retryCount {
            usleep(DDCWire.readDelay)
            if PrivateDDCBridge.readI2C(
                service: service,
                address: UInt32(DDCWire.arm64DisplayAddress7Bit),
                dataAddress: 0,
                bytes: &reply
            ) == KERN_SUCCESS {
                return
            }
            usleep(DDCWire.retryDelay)
        }
        throw makeError(.unavailable, displayName)
    }
}
