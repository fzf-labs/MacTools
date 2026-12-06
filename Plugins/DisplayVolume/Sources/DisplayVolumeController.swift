import AppKit
import CoreGraphics
import Foundation
import MacToolsPluginKit
import OSLog

@MainActor
final class DisplayVolumeController: DisplayVolumeControlling {
    private struct ManagedDisplay {
        var display: DisplayInfo
        var backend: any DisplayVolumeBackend
        var currentVolume: Double
        var lastCommittedVolume: Double
        var pendingWrite: DisplayLevelWrite?
        var inFlightWriteID: UInt64?
        var scheduledFlush: DispatchWorkItem?
        var writeInFlight: Bool { inFlightWriteID != nil }
        var lastWriteError: String?
    }

    var onStateChange: (() -> Void)?

    private let displayProvider: DisplayProviding
    private let backendBuilder: DisplayVolumeBackendBuilding
    private let localization: PluginLocalization
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools", category: "DisplayVolumeController")
    private let shortWriteDelay: TimeInterval
    private let minimumWriteInterval: TimeInterval
    private let writeTimeout: Duration
    private let writeWorker = DisplayWriteWorker()
    private let writes = DisplayWriteLifecycle<any DisplayVolumeBackend>()

    private var managedDisplays: [CGDirectDisplayID: ManagedDisplay] = [:]
    private var displayOrder: [CGDirectDisplayID] = []
    private var readTasks: [CGDirectDisplayID: (id: UUID, task: Task<Void, Never>)] = [:]
    private var lastErrorMessage: String?
    private var terminateObserver: NSObjectProtocol?

    var pendingWriteTimeoutCount: Int { writes.timeoutCount }
    var pendingReadCount: Int { readTasks.count }

    init(
        displayProvider: DisplayProviding = SystemDisplayService(),
        backendBuilder: DisplayVolumeBackendBuilding? = nil,
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        shortWriteDelay: TimeInterval = 0.08,
        minimumWriteInterval: TimeInterval = 0.08,
        writeTimeout: Duration = .seconds(10)
    ) {
        self.displayProvider = displayProvider
        self.localization = localization
        self.backendBuilder = backendBuilder ?? SystemDisplayVolumeBackendBuilder(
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
        let nextDisplayIDs = Set(nextBackends.keys)

        cleanupDisconnectedDisplays(keeping: nextDisplayIDs)

        var nextManagedDisplays: [CGDirectDisplayID: ManagedDisplay] = [:]
        var nextDisplayOrder: [CGDirectDisplayID] = []

        for display in displays {
            guard let backend = nextBackends[display.id] else {
                continue
            }

            let previous = managedDisplays[display.id]
            let hasOutstandingWrite = previous?.pendingWrite != nil || previous?.writeInFlight == true
            let cachedVolume = Self.clamp(backend.cachedVolume)
            let volume = hasOutstandingWrite ? (previous?.lastCommittedVolume ?? cachedVolume) : cachedVolume

            nextManagedDisplays[display.id] = ManagedDisplay(
                display: display,
                backend: backend,
                currentVolume: hasOutstandingWrite ? (previous?.currentVolume ?? volume) : volume,
                lastCommittedVolume: volume,
                pendingWrite: previous?.pendingWrite,
                inFlightWriteID: previous?.inFlightWriteID,
                scheduledFlush: previous?.scheduledFlush,
                lastWriteError: previous?.lastWriteError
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
    }

    func snapshot() -> DisplayVolumeSnapshot {
        let displays = displayOrder.compactMap { displayID -> DisplayVolumeDisplay? in
            guard let managedDisplay = managedDisplays[displayID] else {
                return nil
            }


            return DisplayVolumeDisplay(
                display: managedDisplay.display,
                volume: managedDisplay.currentVolume,
                isPendingWrite: managedDisplay.pendingWrite != nil || managedDisplay.writeInFlight
            )
        }

        return DisplayVolumeSnapshot(
            displays: displays,
            errorMessage: lastErrorMessage
        )
    }

    func shortcutLevel(for displayID: CGDirectDisplayID) -> Double? {
        managedDisplays[displayID]?.currentVolume
    }

    func setVolume(
        _ value: Double,
        for displayID: CGDirectDisplayID,
        phase: PluginPanelAction.SliderPhase
    ) {
        enqueueVolume(
            value,
            for: displayID,
            phase: phase,
            writeID: writes.nextID()
        )
    }

    func setVolumeAndWait(
        _ value: Double,
        for displayID: CGDirectDisplayID
    ) async -> DisplayVolumeWriteResult {
        await writes.wait(
            for: displayID,
            timeout: writeTimeout,
            start: { id in enqueueVolume(value, for: displayID, phase: .ended, writeID: id) },
            onInterruption: { [weak self] id, interruption in
                guard let self else { return }
                let cancelled = interruption == .cancelled
                let message = cancelled ? PluginKitLocalization.actionUnavailable : localization.string(
                    "error.adjustTimedOut",
                    defaultValue: "音量调节超时。"
                )
                failWriteUnlessInFlight(id, message: message, invalidateAfterDispatch: cancelled)
            }
        )
    }

    func cancelOutstandingWrites() {
        cancelAllReads()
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

    private func enqueueVolume(
        _ value: Double,
        for displayID: CGDirectDisplayID,
        phase: PluginPanelAction.SliderPhase,
        writeID: UInt64
    ) {
        if managedDisplays[displayID] == nil {
            refresh()
        }

        guard var managedDisplay = managedDisplays[displayID] else {
            let message = DisplayVolumeControllerError.displayUnavailable(
                displayID: displayID
            ).localizedDescription(localization: localization)
            lastErrorMessage = message
            writes.resolve(writeID, with: .failed(message: message))
            onStateChange?()
            return
        }

        cancelRead(for: displayID)
        if let supersededWriteID = managedDisplay.pendingWrite?.id {
            writes.resolve(
                supersededWriteID,
                with: .failed(message: PluginKitLocalization.actionUnavailable)
            )
        }
        let clampedValue = Self.clamp(value)
        managedDisplay.currentVolume = clampedValue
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
        guard readTasks[displayID] == nil,
              let managedDisplay = managedDisplays[displayID],
              managedDisplay.pendingWrite == nil,
              !managedDisplay.writeInFlight else { return }

        let readID = UUID()
        let backend = managedDisplay.backend
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let volume = try? backend.readVolume()
            guard !Task.isCancelled else { return }
            await self?.finishRead(volume, for: displayID, readID: readID, backend: backend)
        }
        readTasks[displayID] = (readID, task)
    }

    private func finishRead(
        _ volume: Double?,
        for displayID: CGDirectDisplayID,
        readID: UUID,
        backend: any DisplayVolumeBackend
    ) {
        guard readTasks[displayID]?.id == readID else { return }
        readTasks.removeValue(forKey: displayID)
        guard var managedDisplay = managedDisplays[displayID],
              managedDisplay.backend === backend,
              managedDisplay.pendingWrite == nil,
              !managedDisplay.writeInFlight,
              let volume else { return }

        let clamped = Self.clamp(volume)
        let changed = managedDisplay.currentVolume != clamped
        managedDisplay.currentVolume = clamped
        managedDisplay.lastCommittedVolume = clamped
        managedDisplays[displayID] = managedDisplay
        if changed { onStateChange?() }
    }

    private func cancelRead(for displayID: CGDirectDisplayID) {
        readTasks.removeValue(forKey: displayID)?.task.cancel()
    }

    private func cancelAllReads() {
        for read in readTasks.values { read.task.cancel() }
        readTasks.removeAll()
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
            try backend.writeVolume(request.value)
            return request.needsReadback ? try? backend.readVolume() : nil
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
                with: .failed(message: DisplayVolumeControllerError.displayUnavailable(
                    displayID: displayID
                ).localizedDescription(localization: localization))
            )
            return
        }

        managedDisplay.inFlightWriteID = nil

        if writes.takeInvalidation(writeID) {
            if managedDisplay.pendingWrite == nil {
                managedDisplay.currentVolume = managedDisplay.lastCommittedVolume
            }
            managedDisplays[displayID] = managedDisplay
            writes.resolve(
                writeID,
                with: .failed(message: PluginKitLocalization.actionUnavailable)
            )
            onStateChange?()
            if managedDisplay.pendingWrite != nil {
                scheduleWrite(for: displayID, delay: 0)
            }
            return
        }

        switch result {
        case .success(let readbackValue):
            let committedVolume = readbackValue.map(Self.clamp) ?? targetValue
            managedDisplay.lastCommittedVolume = committedVolume
            if managedDisplay.pendingWrite == nil {
                managedDisplay.currentVolume = committedVolume
            }
            lastErrorMessage = nil
            managedDisplay.lastWriteError = nil
            writes.resolve(writeID, with: .succeeded)
        case .failure(let error):
            let localizedDescription = localizedDescription(for: error)
            logger.error(
                "write failed for \(displayName, privacy: .public): \(localizedDescription, privacy: .public)"
            )

            if managedDisplay.pendingWrite == nil {
                managedDisplay.currentVolume = managedDisplay.lastCommittedVolume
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

        managedDisplays[displayID] = managedDisplay
        onStateChange?()

        if managedDisplay.pendingWrite != nil {
            scheduleWrite(for: displayID, delay: 0)
        }
    }

    private func localizedDescription(for error: Error) -> String {
        guard let volumeError = error as? DisplayVolumeControllerError else {
            return error.localizedDescription
        }

        return volumeError.localizedDescription(localization: localization)
    }

    private func cleanupDisconnectedDisplays(keeping displayIDs: Set<CGDirectDisplayID>) {
        for (displayID, managedDisplay) in managedDisplays where !displayIDs.contains(displayID) {
            cancelRead(for: displayID)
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
        cancelAllReads()
        for (_, managedDisplay) in managedDisplays {
            managedDisplay.scheduledFlush?.cancel()
            managedDisplay.backend.cleanup()
        }
        writes.finishAll { $0.cleanup() }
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
            managedDisplay.currentVolume = managedDisplay.lastCommittedVolume
            managedDisplays[displayID] = managedDisplay
            onStateChange?()
        }
        writes.resolve(writeID, with: .failed(message: message))
    }

    private func failOutstandingWrites(
        for displayID: CGDirectDisplayID,
        managedDisplay: ManagedDisplay
    ) {
        let message = DisplayVolumeControllerError.displayUnavailable(
            displayID: displayID
        ).localizedDescription(localization: localization)
        if let writeID = managedDisplay.pendingWrite?.id {
            writes.resolve(writeID, with: .failed(message: message))
        }
    }

    private func writeResult(from result: Result<Double?, Error>) -> DisplayVolumeWriteResult {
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
}
