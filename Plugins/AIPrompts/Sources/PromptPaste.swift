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
    func focusedInput(in pid: pid_t) async -> Focus?
    func elementStillFocused(_ focus: Focus, in pid: pid_t) async -> Bool
    func focusStillMatches(_ focus: Focus, in pid: pid_t) async -> Bool
    func discard(_ focus: Focus)
    func refocus(_ focus: Focus) async
    func textValue(_ focus: Focus) async -> String?
    func insert(_ text: String, into focus: Focus) async -> Bool
    func insertionLanded(_ text: String, in focus: Focus, previous: String?) async -> Bool
    func activate(_ pid: pid_t) -> Bool
    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite
    func sendPaste(to pid: pid_t) -> Bool
}

enum PromptClipboardWrite: Equatable {
    case written(version: Int)
    case changed
    case failed
}

enum PromptCaretRestore {
    static func range(saved: CFRange?, savedValue: String?, currentValue: String?) -> CFRange? {
        guard let saved, let savedValue, let currentValue, currentValue == savedValue,
              saved.location >= 0, saved.length >= 0 else { return nil }
        let length = (currentValue as NSString).length
        guard saved.location <= length, saved.length <= length - saved.location else { return nil }
        return saved
    }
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

    func captureTarget() async -> Target? {
        guard access.isTrusted, let pid = access.frontmostPID, pid != access.hostPID else { return nil }
        guard let focus = await access.focusedInput(in: pid) else { return nil }
        guard access.frontmostPID == pid, await access.focusStillMatches(focus, in: pid) else {
            access.discard(focus)
            return nil
        }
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
            await access.refocus(target.focus)
        }
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        let ready = await readyTarget(target, isTargetCurrent: isTargetCurrent)
        switch access.writeClipboard(text, replacing: version) {
        case .changed: return .clipboardChanged
        case .failed: return .writeFailed
        case .written(let writtenVersion):
            guard access.clipboardVersion == writtenVersion else { return .clipboardChanged }
            guard let ready, isTargetCurrent(), await access.focusStillMatches(ready.focus, in: ready.pid) else {
                return .copied
            }
            let previous = await access.textValue(ready.focus)
            if await access.insert(text, into: ready.focus) {
                if await access.insertionLanded(text, in: ready.focus, previous: previous) { return .pasted }
                let current = await access.textValue(ready.focus)
                if previous == nil || current != previous { return .copied }
            }
            guard isCurrent(), await access.focusStillMatches(ready.focus, in: ready.pid),
                  access.sendPaste(to: ready.pid) else { return .copied }
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(250)
            while isCurrent(), !Task.isCancelled, clock.now < deadline {
                if await access.insertionLanded(text, in: ready.focus, previous: previous) { return .pasted }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return isCurrent() ? .copied : .cancelled
        }
    }

    private func readyTarget(_ target: Target?, isTargetCurrent: () -> Bool) async -> Target? {
        guard let target, isTargetCurrent(), await access.focusStillMatches(target.focus, in: target.pid) else {
            return nil
        }
        return target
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
}

@MainActor
enum PromptClipboardEditor {
    struct Backup {
        var items: [[NSPasteboard.PasteboardType: Data]] = []
    }

    private static let unreadTypes: Set<String> = [
        "com.apple.filepromise",
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
    ]

    static func write(
        _ text: String,
        to board: NSPasteboard,
        replacing version: Int,
        commit: ((NSPasteboard, NSPasteboardItem) -> Bool)? = nil
    ) -> PromptClipboardWrite {
        guard board.changeCount == version else { return .changed }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return .failed }
        let backup = snapshot(board)
        guard board.changeCount == version else { return .changed }
        let wrote = commit?(board, item) ?? defaultCommit(item, to: board)
        guard wrote else {
            restore(backup, to: board)
            return .failed
        }
        return .written(version: board.changeCount)
    }

    static func snapshot(_ board: NSPasteboard) -> Backup {
        var items: [[NSPasteboard.PasteboardType: Data]] = []
        for item in board.pasteboardItems ?? [] {
            var payloads: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types where !unreadTypes.contains(type.rawValue) {
                if let data = item.data(forType: type) {
                    payloads[type] = data
                }
            }
            if payloads[.string] == nil, let text = item.string(forType: .string)?.data(using: .utf8) {
                payloads[.string] = text
            }
            if !payloads.isEmpty { items.append(payloads) }
        }
        return Backup(items: items)
    }

    static func restore(_ backup: Backup, to board: NSPasteboard) {
        board.clearContents()
        let items = backup.items.compactMap { payloads -> NSPasteboardItem? in
            let item = NSPasteboardItem()
            var wrote = false
            for (type, data) in payloads where item.setData(data, forType: type) {
                wrote = true
            }
            return wrote ? item : nil
        }
        if !items.isEmpty { board.writeObjects(items) }
    }

    private static func defaultCommit(_ item: NSPasteboardItem, to board: NSPasteboard) -> Bool {
        _ = board.clearContents()
        return board.writeObjects([item])
    }
}

@MainActor
struct SystemPromptPasteAccess: PromptPasteAccess {
    var hostPID: pid_t { ProcessInfo.processInfo.processIdentifier }
    var frontmostPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var isTrusted: Bool { AXIsProcessTrusted() }
    var clipboardVersion: Int { NSPasteboard.general.changeCount }
    var modifiersHeld: Bool {
        !CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
    }

    func focusedInput(in pid: pid_t) async -> UUID? {
        await PromptFieldRegistry.shared.capture(pid: pid)
    }

    func elementStillFocused(_ focus: UUID, in pid: pid_t) async -> Bool {
        await PromptFieldRegistry.shared.matches(focus, pid: pid)
    }

    func focusStillMatches(_ focus: UUID, in pid: pid_t) async -> Bool {
        guard isTrusted, frontmostPID == pid, !modifiersHeld else { return false }
        return await PromptFieldRegistry.shared.matches(focus, pid: pid)
    }

    func discard(_ focus: UUID) {
        PromptFieldRegistry.shared.discard(focus)
    }

    func refocus(_ focus: UUID) async {
        await PromptFieldRegistry.shared.refocus(focus)
    }

    func textValue(_ focus: UUID) async -> String? {
        await PromptFieldRegistry.shared.textValue(focus)
    }

    func insert(_ text: String, into focus: UUID) async -> Bool {
        await PromptFieldRegistry.shared.insert(text, into: focus)
    }

    func insertionLanded(_ text: String, in focus: UUID, previous: String?) async -> Bool {
        await PromptFieldRegistry.shared.insertionLanded(text, in: focus, previous: previous)
    }

    func activate(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activate() == true
    }

    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite {
        PromptClipboardEditor.write(text, to: .general, replacing: version)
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
}

/// Remote Accessibility reads stay on one serial queue so a slow app cannot block the main thread.
final class PromptFieldRegistry: @unchecked Sendable {
    static let shared = PromptFieldRegistry()

    private struct Field {
        let pid: pid_t
        let element: AXUIElement
        let window: AXUIElement
        let selection: CFRange?
        let value: String?
    }

    private let queue = DispatchQueue(label: "com.mactools.ai-prompts.accessibility")
    private var fields: [UUID: Field] = [:]

    func capture(pid: pid_t) async -> UUID? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.store(self.field(in: pid)))
            }
        }
    }

    func matches(_ id: UUID, pid: pid_t) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let field = self.fields[id], field.pid == pid,
                      let current = self.field(in: pid) else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: CFEqual(field.element, current.element) && CFEqual(field.window, current.window))
            }
        }
    }

    func discard(_ id: UUID) {
        queue.async { self.fields[id] = nil }
    }

    func refocus(_ id: UUID) async {
        await withCheckedContinuation { continuation in
            queue.async {
                if let field = self.fields[id] {
                    AXUIElementPerformAction(field.window, kAXRaiseAction as CFString)
                    AXUIElementSetAttributeValue(field.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                }
                continuation.resume()
            }
        }
    }

    func textValue(_ id: UUID) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let element = self.fields[id]?.element else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: self.attribute(kAXValueAttribute, of: element) as? String)
            }
        }
    }

    func insert(_ text: String, into id: UUID) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let field = self.fields[id] else {
                    continuation.resume(returning: false)
                    return
                }
                self.restoreCaret(field)
                let status = AXUIElementSetAttributeValue(
                    field.element, kAXSelectedTextAttribute as CFString, text as CFString
                )
                continuation.resume(returning: status == .success)
            }
        }
    }

    func insertionLanded(_ text: String, in id: UUID, previous: String?) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let element = self.fields[id]?.element else {
                    continuation.resume(returning: false)
                    return
                }
                if let selected = self.attribute(kAXSelectedTextAttribute, of: element) as? String, selected == text {
                    continuation.resume(returning: true)
                    return
                }
                guard let previous, let current = self.attribute(kAXValueAttribute, of: element) as? String else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: current != previous && current.contains(text))
            }
        }
    }

    private func store(_ field: Field?) -> UUID? {
        guard let field else { return nil }
        let id = UUID()
        fields[id] = field
        return id
    }

    private func field(in pid: pid_t) -> Field? {
        let app = AXUIElementCreateApplication(pid)
        guard let window = elementAttribute(kAXFocusedWindowAttribute, of: app),
              owner(of: window) == pid else { return nil }
        if let input = elementAttribute(kAXFocusedUIElementAttribute, of: app),
           belongs(input, to: window, pid: pid), isTextInput(input) {
            return captured(input, pid: pid, window: window)
        }
        let system = AXUIElementCreateSystemWide()
        guard let input = elementAttribute(kAXFocusedUIElementAttribute, of: system),
              belongs(input, to: window, pid: pid), isTextInput(input) else { return nil }
        return captured(input, pid: pid, window: window)
    }

    private func captured(_ input: AXUIElement, pid: pid_t, window: AXUIElement) -> Field {
        Field(
            pid: pid,
            element: input,
            window: window,
            selection: selectedRange(of: input),
            value: attribute(kAXValueAttribute, of: input) as? String
        )
    }

    private func restoreCaret(_ field: Field) {
        let current = attribute(kAXValueAttribute, of: field.element) as? String
        guard var range = PromptCaretRestore.range(
            saved: field.selection, savedValue: field.value, currentValue: current
        ), let value = AXValueCreate(.cfRange, &range) else { return }
        AXUIElementSetAttributeValue(field.element, kAXSelectedTextRangeAttribute as CFString, value)
    }

    private func selectedRange(of element: AXUIElement) -> CFRange? {
        AXUIElementSetMessagingTimeout(element, 0.08)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let rangeValue = raw as! AXValue
        guard AXValueGetType(rangeValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &range) else { return nil }
        return range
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
