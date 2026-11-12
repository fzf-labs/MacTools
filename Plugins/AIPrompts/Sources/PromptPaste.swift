import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox

@MainActor
protocol PromptPasteAccess {
    associatedtype Focus: Equatable

    var hostPID: pid_t { get }
    var frontmostPID: pid_t? { get }
    var isTrusted: Bool { get }
    var clipboardVersion: Int { get }
    var modifiersHeld: Bool { get }
    func focusedInput(in pid: pid_t) -> Focus?
    func activate(_ pid: pid_t) -> Bool
    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite
    func sendPaste(to pid: pid_t) -> Bool
}

enum PromptClipboardWrite {
    case written(version: Int)
    case changed
    case failed
}

enum PromptOutput: Equatable {
    case pasted
    case copied
    case clipboardChanged
    case writeFailed
    case cancelled
}

@MainActor
struct PromptPaste<Access: PromptPasteAccess> {
    struct Target {
        let pid: pid_t
        let focus: Access.Focus
    }

    let access: Access

    func captureTarget() -> Target? {
        guard access.isTrusted, let pid = access.frontmostPID, pid != access.hostPID,
              let focus = access.focusedInput(in: pid), access.frontmostPID == pid else { return nil }
        return Target(pid: pid, focus: focus)
    }

    func output(
        _ text: String,
        target: Target?,
        isCurrent: () -> Bool,
        isTargetCurrent: () -> Bool
    ) async -> PromptOutput {
        let version = access.clipboardVersion
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        if let target, isTargetCurrent(), access.isTrusted {
            await restoreFocus(to: target.pid) { isCurrent() && isTargetCurrent() }
        }
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        let canPaste = target.map { isTargetCurrent() && hasOriginalFocus($0) } ?? false
        switch access.writeClipboard(text, replacing: version) {
        case .changed: return .clipboardChanged
        case .failed: return .writeFailed
        case .written(let writtenVersion):
            let ready = canPaste && isTargetCurrent() && target.map(hasOriginalFocus) == true
            guard access.clipboardVersion == writtenVersion else { return .clipboardChanged }
            guard ready, let target else { return .copied }
            return access.sendPaste(to: target.pid) ? .pasted : .copied
        }
    }

    private func restoreFocus(to pid: pid_t, isCurrent: () -> Bool) async {
        if access.frontmostPID == access.hostPID, !access.activate(pid) { return }
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(500)
        while isCurrent(), !Task.isCancelled, clock.now < deadline {
            let front = access.frontmostPID
            guard front == access.hostPID || front == pid else { return }
            if front == pid, !access.modifiersHeld { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    private func hasOriginalFocus(_ target: Target) -> Bool {
        access.isTrusted && access.frontmostPID == target.pid && !access.modifiersHeld
            && access.focusedInput(in: target.pid) == target.focus && access.frontmostPID == target.pid
    }
}

@MainActor
struct SystemPromptPasteAccess: PromptPasteAccess {
    struct Focus: Equatable {
        let element: AXUIElement
        let window: AXUIElement

        static func == (lhs: Self, rhs: Self) -> Bool {
            CFEqual(lhs.element, rhs.element) && CFEqual(lhs.window, rhs.window)
        }
    }

    var hostPID: pid_t { ProcessInfo.processInfo.processIdentifier }
    var frontmostPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var isTrusted: Bool { AXIsProcessTrusted() }
    var clipboardVersion: Int { NSPasteboard.general.changeCount }
    var modifiersHeld: Bool {
        !CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
    }

    func focusedInput(in pid: pid_t) -> Focus? {
        let app = AXUIElementCreateApplication(pid)
        guard let window = elementAttribute(kAXFocusedWindowAttribute, of: app),
              owner(of: window) == pid else { return nil }
        if let input = elementAttribute(kAXFocusedUIElementAttribute, of: app),
           belongs(input, to: window, pid: pid), isTextInput(input) {
            return Focus(element: input, window: window)
        }
        let system = AXUIElementCreateSystemWide()
        guard let input = elementAttribute(kAXFocusedUIElementAttribute, of: system),
              belongs(input, to: window, pid: pid), isTextInput(input) else { return nil }
        return Focus(element: input, window: window)
    }

    func activate(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activate() == true
    }

    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return .failed }
        let board = NSPasteboard.general
        guard board.changeCount == version else { return .changed }
        let writtenVersion = board.clearContents()
        if board.writeObjects([item]) { return .written(version: writtenVersion) }
        return board.changeCount == writtenVersion ? .failed : .changed
    }

    func sendPaste(to pid: pid_t) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              frontmostPID == pid, isTrusted else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    private func belongs(_ element: AXUIElement, to window: AXUIElement, pid: pid_t) -> Bool {
        if let elementWindow = elementAttribute(kAXWindowAttribute, of: element) {
            return CFEqual(elementWindow, window)
        }
        return owner(of: element) == pid
    }

    private func isTextInput(_ element: AXUIElement) -> Bool {
        let role = attribute(kAXRoleAttribute, of: element) as? String
        guard role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole else { return false }
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        guard status == .success || status == .noValue || status == .attributeUnsupported,
              subrole as? String != kAXSecureTextFieldSubrole else { return false }
        return isSettable(kAXSelectedTextAttribute, on: element) || isSettable(kAXValueAttribute, on: element)
    }

    private func isSettable(_ attribute: String, on element: AXUIElement) -> Bool {
        var editable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &editable) == .success
            && editable.boolValue
    }

    private func owner(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, 0.08)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func elementAttribute(_ name: String, of element: AXUIElement) -> AXUIElement? {
        guard let value = attribute(name, of: element), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value as AnyObject, to: AXUIElement.self)
    }
}
