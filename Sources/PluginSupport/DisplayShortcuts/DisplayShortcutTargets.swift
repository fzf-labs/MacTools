import AppKit
import CoreGraphics
import MacToolsPluginKit

protocol DisplayShortcutTarget {
    var display: DisplayInfo { get }
    var shortcutLevel: Double { get }
    var isReady: Bool { get }
}

extension DisplayShortcutTarget {
    var isReady: Bool { true }
}

enum DisplayShortcutTargets {
    @MainActor
    static func select<Target: DisplayShortcutTarget>(
        from displays: [Target],
        mode: DisplayShortcutPreferences.TargetMode,
        mouseDisplayID: () -> CGDirectDisplayID?
    ) -> [Target] {
        switch mode {
        case .followsMouse:
            let mouse = mouseDisplayID().flatMap { id in displays.first { $0.display.id == id } }
            guard let selected = mouse ?? displays.first(where: { $0.display.isMain }) ?? displays.first,
                  selected.isReady else { return [] }
            return [selected]
        case .allDisplays:
            return displays.allSatisfy(\.isReady) ? displays : []
        }
    }

    @MainActor
    static func currentMouseDisplayID() -> CGDirectDisplayID? {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(location) }
        return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    @MainActor
    static func action<Target: DisplayShortcutTarget>(
        for targets: [Target], delta: Double, write: @escaping @MainActor (Double, CGDirectDisplayID) async -> DisplayWriteResult
    ) -> ActionExecutionHandle {
        let changes = targets.map { ($0.display.id, min(1, max(0, $0.shortcutLevel + delta))) }
        return ActionExecutionHandle {
            var failures: [String] = []
            for (id, value) in changes {
                guard !Task.isCancelled else { return .cancelled }
                if case .failed(let message) = await write(value, id) { failures.append(message) }
            }
            return failures.isEmpty ? .succeeded() : .failed(message: failures.joined(separator: "；"))
        }
    }
}
