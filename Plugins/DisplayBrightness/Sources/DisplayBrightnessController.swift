import AppKit
import CoreGraphics
import Foundation
import MacToolsPluginKit

private final class WeakBrightnessControllerRef: @unchecked Sendable {
    weak var value: DisplayBrightnessController?

    init(_ value: DisplayBrightnessController?) {
        self.value = value
    }
}

@MainActor
final class DisplayBrightnessController: DisplayBrightnessControlling {
    private struct ManagedDisplay {
        var display: DisplayInfo
        var backend: any DisplayBrightnessBackend
        var currentBrightness: Double
        var lastCommittedBrightness: Double
        var pendingWrite: DisplayLevelWrite?
        var inFlightWriteID: UInt64?
        var scheduledFlush: DispatchWorkItem?
        var writeInFlight: Bool { inFlightWriteID != nil }
        var lastWriteError: String?
        var hasBrightnessValue = false
        var readID: UInt64?
    }

    var onStateChange: (() -> Void)?

    private let displayProvider: DisplayProviding
    private let backendBuilder: DisplayBrightnessBackendBuilding
    private let localization: PluginLocalization
    private let logger = DisplayBrightnessLog.controller
    private let shortWriteDelay: TimeInterval
    private let minimumWriteInterval: TimeInterval
    private let writeTimeout: Duration
    private let writeWorker = DisplayWriteWorker()
    private let writes = DisplayWriteLifecycle<any DisplayBrightnessBackend>()
    private let readQueue = DispatchQueue(label: "cc.ggbond.mactools.brightness.read", qos: .userInitiated)
    private var readWorkItems: [CGDirectDisplayID: DispatchWorkItem] = [:]
    private var nextReadID: UInt64 = 0

    private var managedDisplays: [CGDirectDisplayID: ManagedDisplay] = [:]
    private var displayOrder: [CGDirectDisplayID] = []
    private var lastErrorMessage: String?
    private var replacedBackendsAwaitingWrites: [UInt64: [any DisplayBrightnessBackend]] = [:]
    private var terminateObserver: NSObjectProtocol?

    var pendingWriteTimeoutCount: Int { writes.timeoutCount }

    #if DEBUG
    func waitForScheduledReadsForTests() async {
        await withCheckedContinuation { continuation in
            readQueue.async {
                Task { @MainActor in continuation.resume() }
            }
        }
    }
    #endif

    init(
        displayProvider: DisplayProviding = SystemDisplayService(),
        backendBuilder: DisplayBrightnessBackendBuilding? = nil,
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        shortWriteDelay: TimeInterval = 0.08,
        minimumWriteInterval: TimeInterval = 0.08,
        writeTimeout: Duration = .seconds(10)
    ) {
        self.displayProvider = displayProvider
        self.localization = localization
        self.backendBuilder = backendBuilder ?? SystemDisplayBrightnessBackendBuilder(
            resolveArm64Services: Arm64DDCServiceMatcher.resolveServices
        )
        self.shortWriteDelay = shortWriteDelay
        self.minimumWriteInterval = minimumWriteInterval
        self.writeTimeout = writeTimeout

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cleanupAll()
            }
        }
    }

    func refresh() {
        let displays = displayProvider.listConnectedDisplays()
        let previousBackends = Dictionary(
            uniqueKeysWithValues: managedDisplays.map { ($0.key, $0.value.backend) }
        )
        let nextBackends = backendBuilder.backends(for: displays, previous: previousBackends)
        let nextDisplayIDs = Set(displays.map(\.id)).intersection(nextBackends.keys)

        cleanupDisconnectedDisplays(keeping: nextDisplayIDs)

        var nextManagedDisplays: [CGDirectDisplayID: ManagedDisplay] = [:]
        var nextDisplayOrder: [CGDirectDisplayID] = []

        for display in displays {
            guard let backend = nextBackends[display.id] else {
                continue
            }

            let previous = managedDisplays[display.id]
            let canReuseReading = previous.map {
                ObjectIdentifier($0.backend) == ObjectIdentifier(backend)
            } ?? false
            if !canReuseReading {
                readWorkItems.removeValue(forKey: display.id)?.cancel()
                if let previous {
                    if let writeID = previous.inFlightWriteID {
                        replacedBackendsAwaitingWrites[writeID, default: []].append(previous.backend)
                    } else {
                        previous.backend.cleanup()
                    }
                }
            }
            let brightness = previous?.currentBrightness ?? 1

            nextManagedDisplays[display.id] = ManagedDisplay(
                display: display,
                backend: backend,
                currentBrightness: previous?.pendingWrite?.value ?? brightness,
                lastCommittedBrightness: previous?.lastCommittedBrightness ?? brightness,
                pendingWrite: previous?.pendingWrite,
                inFlightWriteID: previous?.inFlightWriteID,
                scheduledFlush: previous?.scheduledFlush,
                lastWriteError: previous?.lastWriteError,
                hasBrightnessValue: canReuseReading && previous?.hasBrightnessValue == true,
                readID: canReuseReading ? previous?.readID : nil
            )
            nextDisplayOrder.append(display.id)
        }

        managedDisplays = nextManagedDisplays
        displayOrder = nextDisplayOrder

        if !nextManagedDisplays.isEmpty {
            lastErrorMessage = nil
        }
        for displayID in displayOrder {
            scheduleRead(for: displayID)
        }
        onStateChange?()
    }

    func snapshot() -> DisplayBrightnessSnapshot {
        let displays = displayOrder.compactMap { displayID -> DisplayBrightnessDisplay? in
            guard let managedDisplay = managedDisplays[displayID] else {
                return nil
            }

            return DisplayBrightnessDisplay(
                display: managedDisplay.display,
                brightness: managedDisplay.currentBrightness,
                isPendingWrite: managedDisplay.pendingWrite != nil || managedDisplay.writeInFlight,
                isReady: managedDisplay.hasBrightnessValue
            )
        }

        return DisplayBrightnessSnapshot(
            displays: displays,
            errorMessage: lastErrorMessage
        )
    }

    func isDisplayConnected(_ display: DisplayInfo) -> Bool {
        displayProvider.listConnectedDisplays().contains(display)
    }

    /// Reads the active backend without presenting a cached or requested value as an observation.
    /// The backend may change or disappear while the read is running.
    func observeBrightness(for displayID: CGDirectDisplayID) async -> DisplayBrightnessObservation? {
        guard let managed = managedDisplays[displayID] else { return nil }
        let backend = managed.backend
        let writeRevision = writes.latestID
        let pendingAtStart = managed.pendingWrite != nil || managed.writeInFlight
        let read: @Sendable () -> Double? = {
            guard let value = try? backend.readBrightness(), value.isFinite,
                  (0...1).contains(value) else { return nil }
            return value
        }
        let observed: Double?
        if backend.kind == .shade {
            // Shade refreshes AppKit overlays while reading. Keep the same ordering
            // and pending-write exclusion as scheduleRead instead of detaching it.
            observed = pendingAtStart ? nil : read()
        } else {
            observed = await Task.detached(priority: .userInitiated, operation: read).value
        }
        guard writes.latestID == writeRevision,
              let current = managedDisplays[displayID], current.backend === backend,
              current.display == managed.display, isDisplayConnected(managed.display) else { return nil }
        return DisplayBrightnessObservation(
            value: observed,
            backend: backend.kind,
            isPendingWrite: pendingAtStart || current.pendingWrite != nil || current.writeInFlight
        )
    }

    func shortcutLevel(for displayID: CGDirectDisplayID) -> Double? {
        managedDisplays[displayID]?.currentBrightness
    }

    func setBrightness(
        _ value: Double,
        for displayID: CGDirectDisplayID,
        phase: PluginPanelAction.SliderPhase
    ) {
        enqueueBrightness(
            value,
            for: displayID,
            phase: phase,
            writeID: writes.nextID()
        )
    }

    func setBrightnessAndWait(
        _ value: Double,
        for displayID: CGDirectDisplayID
    ) async -> DisplayBrightnessWriteResult {
        await writes.wait(
            for: displayID,
            timeout: writeTimeout,
            start: { id in enqueueBrightness(value, for: displayID, phase: .ended, writeID: id) },
            onInterruption: { [weak self] id, interruption in
                guard let self else { return }
                let cancelled = interruption == .cancelled
                let message = cancelled ? PluginKitLocalization.actionUnavailable : localization.string(
                    "error.adjustTimedOut",
                    defaultValue: "亮度调节超时。"
                )
                failWriteUnlessInFlight(id, message: message, invalidateAfterDispatch: cancelled)
            }
        )
    }

    func cancelOutstandingWrites() {
        cancelReads()
        for (_, managedDisplay) in Array(managedDisplays) {
            managedDisplay.scheduledFlush?.cancel()
            if let writeID = managedDisplay.pendingWrite?.id {
                writes.resolve(
                    writeID,
                    with: .failed(message: PluginKitLocalization.actionUnavailable)
                )
            }
            if let writeID = managedDisplay.inFlightWriteID {
                writes.retire(writeID, backend: managedDisplay.backend)
            } else {
                managedDisplay.backend.cleanup()
            }
        }
        managedDisplays.removeAll()
        displayOrder.removeAll()
        lastErrorMessage = nil
        onStateChange?()
    }

    private func enqueueBrightness(
        _ value: Double,
        for displayID: CGDirectDisplayID,
        phase: PluginPanelAction.SliderPhase,
        writeID: UInt64
    ) {
        if managedDisplays[displayID] == nil {
            refresh()
        }

        guard var managedDisplay = managedDisplays[displayID] else {
            let message = DisplayBrightnessControllerError.displayUnavailable(
                displayID: displayID
            ).localizedDescription(localization: localization)
            lastErrorMessage = message
            writes.resolve(writeID, with: .failed(message: message))
            onStateChange?()
            return
        }

        guard managedDisplay.hasBrightnessValue else {
            writes.resolve(writeID, with: .failed(message: PluginKitLocalization.actionUnavailable))
            return
        }
        readWorkItems.removeValue(forKey: displayID)?.cancel()
        managedDisplay.readID = nil

        if let supersededWriteID = managedDisplay.pendingWrite?.id {
            writes.resolve(
                supersededWriteID,
                with: .failed(message: PluginKitLocalization.actionUnavailable)
            )
        }
        let clampedValue = Self.clamp(value)
        managedDisplay.currentBrightness = clampedValue
        managedDisplay.pendingWrite = DisplayLevelWrite(id: writeID, value: clampedValue, needsReadback: phase == .ended)
        managedDisplay.scheduledFlush?.cancel()
        managedDisplay.scheduledFlush = nil
        managedDisplay.lastWriteError = nil
        lastErrorMessage = nil
        managedDisplays[displayID] = managedDisplay

        let delay = phase == .ended ? 0 : shortWriteDelay
        scheduleWrite(for: displayID, delay: delay)

        onStateChange?()
    }

    private func scheduleRead(for displayID: CGDirectDisplayID) {
        guard var managedDisplay = managedDisplays[displayID],
              managedDisplay.readID == nil,
              managedDisplay.pendingWrite == nil,
              !managedDisplay.writeInFlight else { return }

        nextReadID &+= 1
        let readID = nextReadID
        managedDisplay.readID = readID
        managedDisplays[displayID] = managedDisplay
        let backend = managedDisplay.backend

        // Shade reads only cached state and may touch AppKit overlay geometry.
        if backend.kind == .shade {
            finishRead(for: displayID, readID: readID, result: Result { try backend.readBrightness() })
            return
        }
        let workItem = Self.makeReadWorkItem(
            controllerRef: WeakBrightnessControllerRef(self),
            backend: backend,
            displayID: displayID,
            readID: readID
        )
        readWorkItems[displayID] = workItem
        readQueue.async(execute: workItem)
    }

    private func finishRead(for displayID: CGDirectDisplayID, readID: UInt64, result: Result<Double, Error>) {
        guard var managedDisplay = managedDisplays[displayID],
              managedDisplay.readID == readID else { return }
        readWorkItems.removeValue(forKey: displayID)
        managedDisplay.readID = nil
        switch result {
        case .success(let value):
            let brightness = Self.clamp(value)
            managedDisplay.currentBrightness = brightness
            managedDisplay.lastCommittedBrightness = brightness
            managedDisplay.hasBrightnessValue = true
        case .failure(let error):
            if !managedDisplay.hasBrightnessValue {
                if managedDisplay.backend.kind == .ddc {
                    // Some monitors accept Set VCP without replying to Get VCP.
                    // Keep cached/default brightness usable until a write proves unavailable.
                    managedDisplay.hasBrightnessValue = true
                } else if let fallback = fallbackBackend(for: displayID, failedBackend: managedDisplay.backend) {
                    managedDisplay.backend.cleanup()
                    managedDisplay.backend = fallback
                    managedDisplays[displayID] = managedDisplay
                    scheduleRead(for: displayID)
                    return
                }
            }
            logger.error("failed to read brightness for \(managedDisplay.display.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            lastErrorMessage = localizedDescription(for: error)
        }
        managedDisplays[displayID] = managedDisplay
        onStateChange?()
    }

    private func cancelReads() {
        for workItem in readWorkItems.values { workItem.cancel() }
        readWorkItems.removeAll()
        for displayID in Array(managedDisplays.keys) {
            managedDisplays[displayID]?.readID = nil
        }
    }

    private func scheduleWrite(for displayID: CGDirectDisplayID, delay: TimeInterval) {
        guard var managedDisplay = managedDisplays[displayID],
              !managedDisplay.writeInFlight,
              let expectedID = managedDisplay.pendingWrite?.id else { return }

        managedDisplay.scheduledFlush?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.beginWriteIfNeeded(for: displayID, expectedID: expectedID)
        }
        managedDisplay.scheduledFlush = workItem
        managedDisplays[displayID] = managedDisplay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func beginWriteIfNeeded(for displayID: CGDirectDisplayID, expectedID: UInt64) {
        guard var managedDisplay = managedDisplays[displayID],
              !managedDisplay.writeInFlight,
              let request = managedDisplay.pendingWrite, request.id == expectedID else { return }

        managedDisplay.inFlightWriteID = request.id
        managedDisplay.pendingWrite = nil
        managedDisplay.scheduledFlush = nil
        let backend = managedDisplay.backend
        let displayName = managedDisplay.display.name
        managedDisplays[displayID] = managedDisplay

        writeWorker.submit(for: displayID, minimumInterval: minimumWriteInterval) {
            try backend.writeBrightness(request.value)
            return request.needsReadback ? try? backend.readBrightness() : nil
        } completion: { [weak self] result in
            self?.finishWrite(
                for: displayID, writeID: request.id, targetValue: request.value, displayName: displayName, result: result
            )
        }
    }

    private func finishWrite(
        for displayID: CGDirectDisplayID,
        writeID: UInt64,
        targetValue: Double,
        displayName: String,
        result: Result<Double?, Error>
    ) {
        let replacedBackends = replacedBackendsAwaitingWrites.removeValue(forKey: writeID) ?? []
        for backend in replacedBackends {
            backend.cleanup()
        }
        if let retired = writes.takeRetired(writeID) {
            retired.backend.cleanup()
            switch retired.resolution {
            case .actualOutcome:
                writes.resolve(writeID, with: writeResult(from: result))
            case .invalidated:
                writes.resolve(
                    writeID,
                    with: .failed(message: PluginKitLocalization.actionUnavailable)
                )
            }
            onStateChange?()
            return
        }

        guard var managedDisplay = managedDisplays[displayID],
              managedDisplay.inFlightWriteID == writeID else {
            writes.resolve(
                writeID,
                with: .failed(message: DisplayBrightnessControllerError.displayUnavailable(
                    displayID: displayID
                ).localizedDescription(localization: localization))
            )
            return
        }

        managedDisplay.inFlightWriteID = nil

        if writes.takeInvalidation(writeID) {
            if managedDisplay.pendingWrite == nil {
                managedDisplay.currentBrightness = managedDisplay.lastCommittedBrightness
            }
            managedDisplays[displayID] = managedDisplay
            writes.resolve(
                writeID,
                with: .failed(message: PluginKitLocalization.actionUnavailable)
            )
            onStateChange?()
            if managedDisplay.pendingWrite != nil {
                scheduleWrite(for: displayID, delay: 0)
            } else if !managedDisplay.hasBrightnessValue {
                scheduleRead(for: displayID)
            }
            return
        }

        if !replacedBackends.isEmpty {
            // Finish the old target's outcome without retrying it through a replacement backend.
            if managedDisplay.pendingWrite == nil {
                managedDisplay.currentBrightness = managedDisplay.lastCommittedBrightness
            }
            managedDisplays[displayID] = managedDisplay
            writes.resolve(writeID, with: writeResult(from: result))
            onStateChange?()
            if managedDisplay.pendingWrite != nil {
                scheduleWrite(for: displayID, delay: 0)
            } else {
                scheduleRead(for: displayID)
            }
            return
        }

        switch result {
        case .success(let readbackValue):
            let committedBrightness = readbackValue.map(Self.clamp) ?? targetValue
            managedDisplay.lastCommittedBrightness = committedBrightness
            if managedDisplay.pendingWrite == nil {
                managedDisplay.currentBrightness = committedBrightness
            }
            lastErrorMessage = nil
            managedDisplay.lastWriteError = nil
            writes.resolve(writeID, with: .succeeded)
        case .failure(let error):
            let localizedDescription = localizedDescription(for: error)
            logger.error(
                "write failed for \(displayName, privacy: .public): \(localizedDescription, privacy: .public)"
            )

            if let fallbackBackend = fallbackBackend(for: displayID, failedBackend: managedDisplay.backend) {
                logger.info(
                    "retrying brightness write for \(displayName, privacy: .public) with \(String(describing: fallbackBackend.kind), privacy: .public) fallback"
                )
                managedDisplay.backend.cleanup()
                managedDisplay.backend = fallbackBackend
                if managedDisplay.pendingWrite?.id == nil {
                    managedDisplay.pendingWrite = DisplayLevelWrite(id: writeID, value: targetValue, needsReadback: true)
                    managedDisplay.currentBrightness = targetValue
                    lastErrorMessage = nil
                    managedDisplay.lastWriteError = nil
                } else {
                    let message = localization.format(
                        "error.adjustFailedFormat",
                        defaultValue: "调节失败：%@",
                        localizedDescription
                    )
                    writes.resolve(writeID, with: .failed(message: message))
                }
            } else {
                if managedDisplay.pendingWrite == nil {
                    managedDisplay.currentBrightness = managedDisplay.lastCommittedBrightness
                }

                lastErrorMessage = localization.format(
                    "error.adjustFailedFormat",
                    defaultValue: "调节失败：%@",
                    localizedDescription
                )
                managedDisplay.lastWriteError = lastErrorMessage
                writes.resolve(
                    writeID,
                    with: .failed(message: lastErrorMessage ?? localizedDescription)
                )
            }
        }

        managedDisplays[displayID] = managedDisplay
        onStateChange?()

        if managedDisplay.pendingWrite != nil {
            scheduleWrite(for: displayID, delay: 0)
        } else if !managedDisplay.hasBrightnessValue {
            scheduleRead(for: displayID)
        }
    }

    private func localizedDescription(for error: Error) -> String {
        guard let brightnessError = error as? DisplayBrightnessControllerError else {
            return error.localizedDescription
        }

        return brightnessError.localizedDescription(localization: localization)
    }

    private func fallbackBackend(
        for displayID: CGDirectDisplayID,
        failedBackend: any DisplayBrightnessBackend
    ) -> (any DisplayBrightnessBackend)? {
        guard let managedDisplay = managedDisplays[displayID] else {
            return nil
        }

        let previousBackends = Dictionary(
            uniqueKeysWithValues: managedDisplays.map { ($0.key, $0.value.backend) }
        )
        return backendBuilder.fallbackBackend(
            after: failedBackend,
            for: managedDisplay.display,
            previous: previousBackends
        )
    }

    private func cleanupDisconnectedDisplays(keeping displayIDs: Set<CGDirectDisplayID>) {
        for (displayID, managedDisplay) in managedDisplays where !displayIDs.contains(displayID) {
            readWorkItems.removeValue(forKey: displayID)?.cancel()
            managedDisplay.scheduledFlush?.cancel()
            failOutstandingWrites(for: displayID, managedDisplay: managedDisplay)
            if let writeID = managedDisplay.inFlightWriteID {
                writes.retire(writeID, backend: managedDisplay.backend)
            } else {
                managedDisplay.backend.cleanup()
            }
        }
    }

    private func cleanupAll() {
        cancelReads()
        for (_, managedDisplay) in managedDisplays {
            managedDisplay.scheduledFlush?.cancel()
            managedDisplay.backend.cleanup()
        }
        writes.finishAll { $0.cleanup() }
        for backends in replacedBackendsAwaitingWrites.values {
            for backend in backends { backend.cleanup() }
        }
        replacedBackendsAwaitingWrites.removeAll()
    }

    private func failWriteUnlessInFlight(
        _ writeID: UInt64,
        message: String,
        invalidateAfterDispatch: Bool
    ) {
        if writes.deferInterruptionIfRetired(writeID, invalidating: invalidateAfterDispatch) { return }
        guard let displayID = writes.displayID(for: writeID),
              var managedDisplay = managedDisplays[displayID] else {
            writes.resolve(writeID, with: .failed(message: message))
            return
        }

        if managedDisplay.inFlightWriteID == writeID {
            writes.deferInterruptionForDispatchedWrite(writeID, invalidating: invalidateAfterDispatch)
            logger.info(
                "write for \(managedDisplay.display.name, privacy: .public) exceeded its waiter deadline after dispatch; awaiting the backend outcome"
            )
            return
        }

        if managedDisplay.pendingWrite?.id == writeID {
            managedDisplay.scheduledFlush?.cancel()
            managedDisplay.scheduledFlush = nil
            managedDisplay.pendingWrite = nil
            managedDisplay.currentBrightness = managedDisplay.lastCommittedBrightness
            managedDisplays[displayID] = managedDisplay
            onStateChange?()
        }
        writes.resolve(writeID, with: .failed(message: message))
    }

    private func failOutstandingWrites(
        for displayID: CGDirectDisplayID,
        managedDisplay: ManagedDisplay
    ) {
        let message = DisplayBrightnessControllerError.displayUnavailable(
            displayID: displayID
        ).localizedDescription(localization: localization)
        if let writeID = managedDisplay.pendingWrite?.id {
            writes.resolve(writeID, with: .failed(message: message))
        }
    }

    private func writeResult(from result: Result<Double?, Error>) -> DisplayBrightnessWriteResult {
        switch result {
        case .success:
            return .succeeded
        case .failure(let error):
            let description = localizedDescription(for: error)
            return .failed(message: localization.format(
                "error.adjustFailedFormat",
                defaultValue: "调节失败：%@",
                description
            ))
        }
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    nonisolated private static func makeReadWorkItem(
        controllerRef: WeakBrightnessControllerRef,
        backend: any DisplayBrightnessBackend,
        displayID: CGDirectDisplayID,
        readID: UInt64
    ) -> DispatchWorkItem {
        DispatchWorkItem {
            let result = Result { try backend.readBrightness() }
            Task { @MainActor in
                controllerRef.value?.finishRead(for: displayID, readID: readID, result: result)
            }
        }
    }
}
