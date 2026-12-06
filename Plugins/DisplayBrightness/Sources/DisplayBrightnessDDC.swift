import CoreGraphics
import Foundation
import IOKit
import IOKit.graphics
import IOKit.i2c
import MacToolsPluginKit

enum DDCLog {
    static let backend = DisplayBrightnessLog.backend
}

typealias DDCBrightnessValue = DDCValue

protocol DDCBrightnessTransport {
    func readBrightness() throws -> DDCBrightnessValue
    func writeBrightness(_ value: UInt16) throws
}

private enum DDCCommunicationQueue {
    static let shared = DispatchQueue(label: "MacTools.DisplayBrightness.DDC")
}

extension Arm64DDCTransport: DDCBrightnessTransport {
    convenience init?(display: DisplayInfo, service: CFTypeRef?) {
        self.init(
            display: display,
            service: service,
            queue: DDCCommunicationQueue.shared
        ) { failure, name in
            switch failure {
            case .writeFailed: DisplayBrightnessControllerError.ddcWriteFailed(displayName: name)
            case .unavailable: DisplayBrightnessControllerError.i2cUnavailable(displayName: name)
            case .unsupportedReply: DisplayBrightnessControllerError.unsupportedReply(displayName: name)
            }
        }
    }

    func readBrightness() throws -> DDCBrightnessValue {
        try read(.brightness, validatesFeature: false)
    }

    func writeBrightness(_ value: UInt16) throws {
        try write(value, to: .brightness)
    }
}

final class IntelDDCTransport: DDCBrightnessTransport, @unchecked Sendable {
    private let display: DisplayInfo
    private let framebuffer: io_service_t
    private let replyTransactionType: IOOptionBits

    init?(display: DisplayInfo) {
        guard let framebuffer = Self.framebufferPort(for: display.id) else {
            DisplayBrightnessLog.backend.info(
                "DDC Intel transport unavailable for \(display.name, privacy: .public): no framebuffer service"
            )
            return nil
        }

        guard let replyTransactionType = Self.supportedReplyTransactionType() else {
            IOObjectRelease(framebuffer)
            DisplayBrightnessLog.backend.info(
                "DDC Intel transport unavailable for \(display.name, privacy: .public): no supported I2C reply transaction type"
            )
            return nil
        }

        self.display = display
        self.framebuffer = framebuffer
        self.replyTransactionType = replyTransactionType
        DisplayBrightnessLog.backend.debug(
            "DDC Intel transport ready for \(display.name, privacy: .public)"
        )
    }

    deinit {
        IOObjectRelease(framebuffer)
    }

    func readBrightness() throws -> DDCBrightnessValue {
        try DDCCommunicationQueue.shared.sync {
            var lastError: Error?

            for _ in 0..<DDCWire.retryCount {
                do {
                    return try performRead()
                } catch {
                    lastError = error
                    usleep(DDCWire.retryDelay)
                }
            }

            throw lastError ?? DisplayBrightnessControllerError.i2cUnavailable(displayName: display.name)
        }
    }

    func writeBrightness(_ value: UInt16) throws {
        try DDCCommunicationQueue.shared.sync {
            var didWrite = false

            for _ in 0..<DDCWire.writeCycleCount {
                usleep(DDCWire.writeDelay)
                didWrite = performWrite(value) || didWrite
            }

            guard didWrite else {
                throw DisplayBrightnessControllerError.ddcWriteFailed(displayName: display.name)
            }
        }
    }

    private func performRead() throws -> DDCBrightnessValue {
        var command = [
            DDCWire.hostAddress,
            0x82,
            0x01,
            DDCFeature.brightness.rawValue
        ]
        command.append(Self.checksum(seed: DDCWire.displayAddress, bytes: command))
        var reply = Array(repeating: UInt8.zero, count: 11)

        var request = IOI2CRequest()
        request.commFlags = 0
        request.sendAddress = UInt32(DDCWire.displayAddress)
        request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
        request.sendBytes = UInt32(command.count)
        request.sendBuffer = command.withUnsafeBufferPointer {
            vm_address_t(bitPattern: $0.baseAddress)
        }
        request.minReplyDelay = 10
        request.replyAddress = UInt32(DDCWire.displayReplyAddress)
        request.replySubAddress = DDCWire.hostAddress
        request.replyTransactionType = replyTransactionType
        request.replyBytes = UInt32(reply.count)
        request.replyBuffer = reply.withUnsafeMutableBufferPointer {
            vm_address_t(bitPattern: $0.baseAddress)
        }

        guard Self.send(request: &request, to: framebuffer) else {
            throw DisplayBrightnessControllerError.i2cUnavailable(displayName: display.name)
        }

        guard let value = DDCWire.parseReply(reply, expectedFeature: nil) else {
            throw DisplayBrightnessControllerError.unsupportedReply(displayName: display.name)
        }
        return value
    }

    private func performWrite(_ value: UInt16) -> Bool {
        var command = [
            DDCWire.hostAddress,
            0x84,
            0x03,
            DDCFeature.brightness.rawValue,
            UInt8(value >> 8),
            UInt8(value & 0xFF)
        ]
        command.append(Self.checksum(seed: DDCWire.displayAddress, bytes: command))

        var request = IOI2CRequest()
        request.commFlags = 0
        request.sendAddress = UInt32(DDCWire.displayAddress)
        request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
        request.sendBytes = UInt32(command.count)
        request.sendBuffer = command.withUnsafeBufferPointer {
            vm_address_t(bitPattern: $0.baseAddress)
        }
        request.replyTransactionType = IOOptionBits(kIOI2CNoTransactionType)
        request.replyBytes = 0

        return Self.send(request: &request, to: framebuffer)
    }

    private static func checksum(seed: UInt8, bytes: [UInt8]) -> UInt8 {
        bytes.reduce(seed, ^)
    }

    private static func send(request: inout IOI2CRequest, to framebuffer: io_service_t) -> Bool {
        var busCount: IOItemCount = 0
        guard IOFBGetI2CInterfaceCount(framebuffer, &busCount) == KERN_SUCCESS else {
            return false
        }

        for bus in 0..<busCount {
            var interface = io_service_t()
            guard IOFBCopyI2CInterfaceForBus(framebuffer, bus, &interface) == KERN_SUCCESS else {
                continue
            }

            defer {
                IOObjectRelease(interface)
            }

            var connect: IOI2CConnectRef?
            guard IOI2CInterfaceOpen(interface, 0, &connect) == KERN_SUCCESS, let connect else {
                continue
            }

            defer {
                IOI2CInterfaceClose(connect, 0)
            }

            if IOI2CSendRequest(connect, 0, &request) == KERN_SUCCESS, request.result == KERN_SUCCESS {
                return true
            }
        }

        return false
    }

    private static func supportedReplyTransactionType() -> IOOptionBits? {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceNameMatching("IOFramebufferI2CInterface"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }

        defer {
            IOObjectRelease(iterator)
        }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer {
                IOObjectRelease(service)
            }

            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(
                service,
                &properties,
                kCFAllocatorDefault,
                0
            ) == KERN_SUCCESS,
            let dictionary = properties?.takeRetainedValue() as? [String: Any],
            let types = dictionary[kIOI2CTransactionTypesKey] as? UInt64
            else {
                continue
            }

            if (1 << kIOI2CDDCciReplyTransactionType) & types != 0 {
                return IOOptionBits(kIOI2CDDCciReplyTransactionType)
            }

            if (1 << kIOI2CSimpleTransactionType) & types != 0 {
                return IOOptionBits(kIOI2CSimpleTransactionType)
            }
        }

        return nil
    }

    private static func framebufferPort(for displayID: CGDirectDisplayID) -> io_service_t? {
        if let cgsService = PrivateDDCBridge.framebufferService(for: displayID) {
            return cgsService
        }

        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching(IOFRAMEBUFFER_CONFORMSTO),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }

        defer {
            IOObjectRelease(iterator)
        }

        while case let service = IOIteratorNext(iterator), service != 0 {
            let vendorID = CGDisplayVendorNumber(displayID)
            let modelID = CGDisplayModelNumber(displayID)
            let serialNumber = CGDisplaySerialNumber(displayID)

            let infoDictionary = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayOnlyPreferredName)).takeRetainedValue() as NSDictionary

            let matchesVendor = (infoDictionary[kDisplayVendorID] as? UInt32) == vendorID
            let matchesModel = (infoDictionary[kDisplayProductID] as? UInt32) == modelID
            let displaySerial = infoDictionary[kDisplaySerialNumber] as? UInt32
            let matchesSerial = serialNumber == 0 || displaySerial == serialNumber

            if matchesVendor && matchesModel && matchesSerial {
                return service
            }

            IOObjectRelease(service)
        }

        return nil
    }
}
