import AppKit

struct CaptureWindowFrame: Sendable {
    let frame: CGRect
    let id: CGWindowID?
    let processID: pid_t?

    func localFrame(on display: CaptureDisplay) -> CGRect? {
        let local = frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            .intersection(CGRect(origin: .zero, size: display.frame.size))
        return local.isEmpty ? nil : local
    }
}

enum CaptureWindowList {
    enum Scope: Sendable {
        case selection
        case recording(excluding: pid_t)
    }

    private static let standardPanelLevels: Set<Int> = [
        Int(CGWindowLevelForKey(.normalWindow)),
        Int(CGWindowLevelForKey(.floatingWindow)),
        Int(CGWindowLevelForKey(.modalPanelWindow)),
        Int(CGWindowLevelForKey(.utilityWindow)),
    ]
    // Menu bar popovers can use levels between the public menu and pop-up menu levels.
    private static let menuPanelLevels = Int(CGWindowLevelForKey(.mainMenuWindow))
        ... Int(CGWindowLevelForKey(.popUpMenuWindow))

    static func onScreen(scope: Scope) -> [CaptureWindowFrame] {
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return frames(from: windows, primaryHeight: primaryHeight, scope: scope)
    }

    static func frames(from windows: [[String: Any]], primaryHeight: CGFloat, scope: Scope) -> [CaptureWindowFrame] {
        windows.compactMap { window in
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0 else { return nil }
            let id = window[kCGWindowNumber as String] as? CGWindowID
            let pid = window[kCGWindowOwnerPID as String] as? pid_t
            switch scope {
            case .selection:
                guard standardPanelLevels.contains(layer) || menuPanelLevels.contains(layer) else { return nil }
            case let .recording(excluding):
                guard layer == 0, id != nil, let pid, pid != excluding else { return nil }
            }
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 1, frame.height > 1, frame.minX.isFinite, frame.minY.isFinite,
                  frame.maxX.isFinite, frame.maxY.isFinite else { return nil }
            let y = primaryHeight - frame.maxY
            guard y.isFinite else { return nil }
            let cocoaFrame = CGRect(x: frame.minX, y: y, width: frame.width, height: frame.height)
            return CaptureWindowFrame(frame: cocoaFrame, id: id, processID: pid)
        }
    }
}
