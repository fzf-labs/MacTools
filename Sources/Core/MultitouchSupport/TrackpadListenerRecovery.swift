import AppKit
import CoreGraphics
import Foundation
import IOKit
import MacToolsPluginKit
import OSLog

@MainActor
final class TrackpadListenerRecovery {
    enum Event: String, CaseIterable, Sendable {
        case systemWake
        case multitouchDeviceArrived
        case multitouchDeviceRemoved
        case displayReconfigured
    }

    typealias Handler = @MainActor @Sendable (Event) -> Void
    typealias StopObservation = @MainActor () -> Void
    typealias Observe = @MainActor (@escaping Handler) -> StopObservation
    typealias Schedule = @MainActor (TimeInterval, DispatchWorkItem) -> Void

    private final class ObservationToken: Sendable {}

    private let observe: Observe
    private let schedule: Schedule
    private let onRestart: () -> Void
    private let deviceChangeDelay: TimeInterval
    private let logger: Logger
    private var observationToken: ObservationToken?
    private var stopObservation: StopObservation?
    private var pendingRestart: DispatchWorkItem?

    convenience init(
        deviceChangeDelay: TimeInterval,
        observesDeviceRemoval: Bool,
        logger: Logger,
        onRestart: @escaping () -> Void
    ) {
        self.init(
            deviceChangeDelay: deviceChangeDelay,
            logger: logger,
            observe: { handler in
                let observation = TrackpadSystemObservation(
                    observesDeviceRemoval: observesDeviceRemoval, logger: logger, handler: handler
                )
                observation.start()
                return observation.stop
            },
            schedule: { delay, work in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            },
            onRestart: onRestart
        )
    }

    init(
        deviceChangeDelay: TimeInterval,
        logger: Logger,
        observe: @escaping Observe,
        schedule: @escaping Schedule,
        onRestart: @escaping () -> Void
    ) {
        self.deviceChangeDelay = deviceChangeDelay
        self.logger = logger
        self.observe = observe
        self.schedule = schedule
        self.onRestart = onRestart
    }

    isolated deinit { stop() }

    func start() {
        guard observationToken == nil else { return }
        let token = ObservationToken()
        observationToken = token
        stopObservation = observe { [weak self] event in
            // A system callback can already be queued when its observation is removed.
            guard let self, self.observationToken === token else { return }
            self.scheduleRestart(for: event)
        }
    }

    func stop() {
        observationToken = nil
        pendingRestart?.cancel()
        pendingRestart = nil
        stopObservation?()
        stopObservation = nil
    }

    private func scheduleRestart(for event: Event) {
        let delay: TimeInterval = switch event {
        // Driver re-enumeration after a long sleep can outlast the shorter device delay.
        case .systemWake: 10
        case .multitouchDeviceArrived, .multitouchDeviceRemoved: deviceChangeDelay
        case .displayReconfigured: 2
        }
        logger.info("scheduled listener restart reason=\(event.rawValue, privacy: .public) delay=\(delay, privacy: .public)")
        pendingRestart?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingRestart = nil
            self?.onRestart()
        }
        pendingRestart = work
        schedule(delay, work)
    }
}

@MainActor
private final class TrackpadSystemObservation {
    private typealias Context = PluginCallbackContext<TrackpadSystemObservation>

    private let observesDeviceRemoval: Bool
    private let logger: Logger
    private let handler: TrackpadListenerRecovery.Handler
    private var wakeObserver: NSObjectProtocol?
    private var displayCallbackRegistered = false
    private var callbackPointer: UnsafeMutableRawPointer?
    private var devicePort: IONotificationPortRef?
    private var arrivalIterator: io_iterator_t = 0
    private var removalIterator: io_iterator_t = 0

    init(observesDeviceRemoval: Bool, logger: Logger, handler: @escaping TrackpadListenerRecovery.Handler) {
        self.observesDeviceRemoval = observesDeviceRemoval
        self.logger = logger
        self.handler = handler
    }

    func start() {
        let pointer = Unmanaged.passRetained(Context(owner: self)).toOpaque()
        callbackPointer = pointer

        let handler = handler
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in handler(.systemWake) }
        }

        observeDevices(pointer: pointer)
        let result = CGDisplayRegisterReconfigurationCallback(Self.displayCallback, pointer)
        displayCallbackRegistered = result == .success
        if !displayCallbackRegistered {
            logger.error("CGDisplayRegisterReconfigurationCallback failed result=\(result.rawValue, privacy: .public)")
        }
    }

    func stop() {
        guard let pointer = callbackPointer else { return }
        let context = Unmanaged<Context>.fromOpaque(pointer)
        context.takeUnretainedValue().invalidate()
        if displayCallbackRegistered {
            CGDisplayRemoveReconfigurationCallback(Self.displayCallback, pointer)
        }
        removeDeviceObserver()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        context.release()
        callbackPointer = nil
    }

    private func observeDevices(pointer: UnsafeMutableRawPointer) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            logger.error("failed to create IONotificationPort; skipping device observer")
            return
        }
        devicePort = port
        if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        let arrival = IOServiceAddMatchingNotification(
            port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"),
            { pointer, iterator in
                TrackpadSystemObservation.drain(iterator)
                TrackpadSystemObservation.deliver(.multitouchDeviceArrived, pointer: pointer)
            }, pointer, &arrivalIterator
        )
        guard arrival == KERN_SUCCESS else {
            logger.error("IOServiceAddMatchingNotification failed result=\(arrival, privacy: .public)")
            removeDeviceObserver()
            return
        }
        if observesDeviceRemoval {
            let removal = IOServiceAddMatchingNotification(
                port, kIOTerminatedNotification, IOServiceMatching("AppleMultitouchDevice"),
                { pointer, iterator in
                    TrackpadSystemObservation.drain(iterator)
                    TrackpadSystemObservation.deliver(.multitouchDeviceRemoved, pointer: pointer)
                }, pointer, &removalIterator
            )
            guard removal == KERN_SUCCESS else {
                logger.error("IOServiceAddMatchingNotification termination failed result=\(removal, privacy: .public)")
                removeDeviceObserver()
                return
            }
            Self.drain(removalIterator)
        }
        Self.drain(arrivalIterator)
    }

    private func removeDeviceObserver() {
        if arrivalIterator != 0 { IOObjectRelease(arrivalIterator) }
        if removalIterator != 0 { IOObjectRelease(removalIterator) }
        if let devicePort { IONotificationPortDestroy(devicePort) }
        arrivalIterator = 0
        removalIterator = 0
        devicePort = nil
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while true {
            let next = IOIteratorNext(iterator)
            guard next != 0 else { return }
            IOObjectRelease(next)
        }
    }

    private nonisolated static let displayCallback: CGDisplayReconfigurationCallBack = { _, flags, pointer in
        let interesting: CGDisplayChangeSummaryFlags = [.setModeFlag, .addFlag, .removeFlag, .disabledFlag]
        guard !flags.intersection(interesting).isEmpty else { return }
        deliver(.displayReconfigured, pointer: pointer)
    }

    private nonisolated static func deliver(_ event: TrackpadListenerRecovery.Event, pointer: UnsafeMutableRawPointer?) {
        guard let pointer else { return }
        let context = Unmanaged<Context>.fromOpaque(pointer).takeUnretainedValue()
        context.withOwner { observation in
            let handler = observation.handler
            DispatchQueue.main.async { handler(event) }
        }
    }
}
