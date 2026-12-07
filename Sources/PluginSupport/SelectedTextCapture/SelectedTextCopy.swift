import AppKit
import ApplicationServices
import Carbon

@MainActor
enum SelectedTextCopy {
    static func waitForModifiersToClear(timeout: Duration) async -> Bool {
        let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let clock = ContinuousClock()
        let deadline = clock.now + timeout

        while !Task.isCancelled {
            if CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty {
                return true
            }
            guard clock.now < deadline else { return false }
            try? await clock.sleep(until: min(deadline, clock.now + .milliseconds(15)))
        }
        return false
    }

    /// Returns the first observed change, which may have come from any application.
    static func firstChange(
        after baseline: Int,
        on pasteboard: NSPasteboard,
        timeout: Duration,
        settle: Duration
    ) async -> Int? {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout

        while !Task.isCancelled {
            let version = pasteboard.changeCount
            if version != baseline {
                try? await clock.sleep(for: settle)
                return Task.isCancelled ? nil : version
            }
            guard clock.now < deadline else { return nil }
            try? await clock.sleep(until: min(deadline, clock.now + .milliseconds(20)))
        }
        return nil
    }

    static func text(on pasteboard: NSPasteboard, at version: Int) -> String? {
        guard pasteboard.changeCount == version else { return nil }
        let text = pasteboard.string(forType: .string)
        return pasteboard.changeCount == version ? text : nil
    }

    @discardableResult
    nonisolated static func postCommandC(to pid: pid_t) -> Bool {
        guard pid > 0,
              let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else { return false }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.postToPid(pid)
        keyUp.postToPid(pid)
        return true
    }
}
