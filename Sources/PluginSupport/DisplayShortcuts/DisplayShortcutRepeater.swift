import Foundation
import CoreGraphics
import MacToolsPluginKit

struct DisplayShortcutAcceleration {
    private var presses: [String: (time: ContinuousClock.Instant, count: Int)] = [:]

    mutating func stepForPress(actionID: String, at time: ContinuousClock.Instant) -> Int {
        let count: Int
        if let previous = presses[actionID], time >= previous.time, time - previous.time <= .milliseconds(480) {
            count = min(previous.count + 1, 9)
        } else {
            count = 0
        }
        presses[actionID] = (time, count)
        return count + 1
    }

    static func stepForHold(elapsed: Duration, baseline: Int) -> Int {
        let step: Int
        switch elapsed {
        case ..<Duration.milliseconds(450): step = 1
        case ..<Duration.milliseconds(900): step = 2
        case ..<Duration.milliseconds(1_350): step = 3
        case ..<Duration.milliseconds(1_800): step = 4
        case ..<Duration.milliseconds(2_400): step = 6
        case ..<Duration.milliseconds(3_200): step = 8
        default: step = 10
        }
        return min(10, max(baseline, step))
    }
}

/// Applies accelerated steps while a key is held and commits the last value on release.
@MainActor
final class DisplayShortcutRepeater {
    typealias Apply = (Int, PluginPanelAction.SliderPhase) -> Void

    private struct Session {
        let id: UUID
        let apply: Apply
        let task: Task<Void, Never>
    }

    private var acceleration = DisplayShortcutAcceleration()
    private var sessions: [String: Session] = [:]

    func isActive(_ actionID: String) -> Bool { sessions[actionID] != nil }

    func start(
        _ actionID: String,
        targets: [CGDirectDisplayID],
        multiplier: Double,
        level: @escaping (CGDirectDisplayID) -> Double?,
        write: @escaping (Double, CGDirectDisplayID, PluginPanelAction.SliderPhase) -> Void
    ) {
        start(actionID) { step, phase in
            let delta = Double(step) / 100 * multiplier
            let levels = targets.compactMap { id in level(id).map { (id, $0) } }
            for (id, value) in levels { write(phase == .ended ? value : value + delta, id, phase) }
        }
    }

    func start(_ actionID: String, apply: @escaping Apply) {
        guard !isActive(actionID) else { return }
        let clock = ContinuousClock()
        let started = clock.now
        let baseline = acceleration.stepForPress(actionID: actionID, at: started)
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.keyboardDelay("InitialKeyRepeat", fallback: 25, range: 0.22...0.55))
            for _ in 0..<100 {
                guard !Task.isCancelled, self?.sessions[actionID]?.id == id else { return }
                apply(DisplayShortcutAcceleration.stepForHold(elapsed: clock.now - started, baseline: baseline), .changed)
                try? await Task.sleep(for: Self.keyboardDelay("KeyRepeat", fallback: 6, range: 0.075...0.16))
            }
            guard !Task.isCancelled, self?.sessions[actionID]?.id == id else { return }
            self?.finish(actionID)
        }
        sessions[actionID] = Session(id: id, apply: apply, task: task)
        apply(baseline, .changed)
    }

    func finish(_ actionID: String) {
        guard let session = sessions.removeValue(forKey: actionID) else { return }
        session.task.cancel()
        session.apply(0, .ended)
    }

    func cancelAll() {
        for session in sessions.values { session.task.cancel() }
        sessions.removeAll()
    }

    private static func keyboardDelay(_ key: String, fallback: Double, range: ClosedRange<Double>) -> Duration {
        let value = UserDefaults.standard.object(forKey: key) as? Double ?? fallback
        let seconds = (value.isFinite ? value : fallback) * 0.014
        return .seconds(min(max(seconds, range.lowerBound), range.upperBound))
    }
}
