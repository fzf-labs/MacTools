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
    func insert(_ text: String, into focus: Focus) async -> PromptInsertionAttempt
    func originalCaretMatches(_ focus: Focus, allowingUnreportedSelection: Bool) async -> Bool
    func insertionLanded(_ text: String, in focus: Focus, previous: String?) async -> Bool
    func allowsNativePaste(in pid: pid_t) async -> Bool
    func activate(_ pid: pid_t) -> Bool
    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite
    func sendPaste(to pid: pid_t) -> Bool
}

enum PromptInsertionAttempt {
    case caretUnavailable
    case ready(previous: String?, accepted: Bool)
}

enum PromptInputMethod: Equatable {
    case accessibilityReplacement
    case keyboardPaste

    static func resolve(
        role: String?,
        isUnprotected: () -> Bool,
        isSettable: (String) -> Bool,
        webAttributes: () -> [String]
    ) -> Self? {
        let isTextControl = role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole
        guard isTextControl || role == kAXGroupRole, isUnprotected() else { return nil }
        if isTextControl, isSettable(kAXSelectedTextAttribute) { return .accessibilityReplacement }
        if isTextControl, isSettable(kAXValueAttribute) { return .keyboardPaste }
        // Chromium can expose editable rich text as a group with only a writable selection.
        guard isSettable(kAXSelectedTextRangeAttribute) else { return nil }
        let attributes = webAttributes()
        return attributes.contains(kAXNumberOfCharactersAttribute) && attributes.contains("AXSelectedTextMarkerRange")
            ? .keyboardPaste : nil
    }
}

enum PromptClipboardWrite: Equatable {
    case written(version: Int)
    case changed
    case failed
}

enum PromptCaretRestore {
    static func range(saved: CFRange?, savedValue: String?, currentValue: String?) -> CFRange? {
        guard let saved, let savedValue, let currentValue, savedValue.utf16.elementsEqual(currentValue.utf16),
              saved.location >= 0, saved.length >= 0 else { return nil }
        let length = (currentValue as NSString).length
        guard saved.location <= length, saved.length <= length - saved.location else { return nil }
        return saved
    }

    static func matches(_ expected: CFRange, current: CFRange?) -> Bool {
        current?.location == expected.location && current?.length == expected.length
    }
}

enum PromptOutput: Equatable {
    case pasted
    case pasteDispatched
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

    func captureTarget(in requestedPID: pid_t? = nil, isCurrent: () -> Bool = { true }) async -> Target? {
        guard let pid = requestedPID ?? access.frontmostPID, pid > 0, pid != access.hostPID,
              canCapture(from: pid, isCurrent: isCurrent) else { return nil }
        guard let focus = await access.focusedInput(in: pid) else { return nil }
        guard canCapture(from: pid, isCurrent: isCurrent),
              await access.elementStillFocused(focus, in: pid),
              canCapture(from: pid, isCurrent: isCurrent) else {
            access.discard(focus)
            return nil
        }
        return Target(pid: pid, focus: focus)
    }

    private func canCapture(from pid: pid_t, isCurrent: () -> Bool) -> Bool {
        let front = access.frontmostPID
        return isCurrent() && !Task.isCancelled && access.isTrusted && (front == pid || front == access.hostPID)
    }

    func output(
        _ text: String,
        target: Target?,
        nativeOrigin: pid_t? = nil,
        isNativeOriginCurrent: () -> Bool = { false },
        releaseKeyboardFocus: () -> Void = {},
        isCurrent: () -> Bool,
        isTargetCurrent: () -> Bool
    ) async -> PromptOutput {
        let version = access.clipboardVersion
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        let nativePID: pid_t? = nativeOrigin.flatMap { pid in
            guard pid > 0, pid != access.hostPID, access.isTrusted,
                  access.frontmostPID == pid, isNativeOriginCurrent() else { return nil }
            return pid
        }
        if nativePID != nil || (target != nil && access.isTrusted && isTargetCurrent()) {
            releaseKeyboardFocus()
            await Task.yield()
        }
        let ready = nativePID == nil ? await prepareTarget(target) {
            isCurrent() && isTargetCurrent() && !Task.isCancelled
        } : nil
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        switch access.writeClipboard(text, replacing: version) {
        case .changed: return .clipboardChanged
        case .failed: return .writeFailed
        case .written(let writtenVersion):
            guard access.clipboardVersion == writtenVersion else { return .clipboardChanged }
            if let nativePID {
                return await pasteAtNativeCaret(
                    pid: nativePID, capturedTarget: target, version: writtenVersion,
                    isCurrent: isCurrent, isOriginCurrent: isNativeOriginCurrent
                )
            }
            guard let ready, isTargetCurrent(), await access.focusStillMatches(ready.focus, in: ready.pid) else {
                return .copied
            }
            guard isCurrent(), !Task.isCancelled else { return .cancelled }
            guard isTargetCurrent() else { return .copied }
            guard access.clipboardVersion == writtenVersion else { return .clipboardChanged }
            guard case let .ready(previous, accepted) = await access.insert(text, into: ready.focus) else {
                return .copied
            }
            if accepted {
                if await access.insertionLanded(text, in: ready.focus, previous: previous) { return .pasted }
                let current = await access.textValue(ready.focus)
                if previous == nil || current != previous { return .copied }
            }
            guard isCurrent(), isTargetCurrent(), !Task.isCancelled,
                  await access.focusStillMatches(ready.focus, in: ready.pid),
                  await access.originalCaretMatches(ready.focus, allowingUnreportedSelection: false) else { return .copied }
            guard isCurrent(), !Task.isCancelled else { return .cancelled }
            guard isTargetCurrent() else { return .copied }
            guard access.clipboardVersion == writtenVersion else { return .clipboardChanged }
            guard access.sendPaste(to: ready.pid) else { return .copied }
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(250)
            while isCurrent(), !Task.isCancelled, clock.now < deadline {
                if await access.insertionLanded(text, in: ready.focus, previous: previous) { return .pasted }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return isCurrent() ? .copied : .cancelled
        }
    }

    private func pasteAtNativeCaret(
        pid: pid_t, capturedTarget: Target?, version: Int, isCurrent: () -> Bool, isOriginCurrent: () -> Bool
    ) async -> PromptOutput {
        let deadline = ContinuousClock.now + .milliseconds(300)
        while access.modifiersHeld, isCurrent(), isOriginCurrent(), !Task.isCancelled,
              ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(15))
        }
        // Give the external window time to reclaim key focus after the picker orders out.
        try? await Task.sleep(for: .milliseconds(80))
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        guard isOriginCurrent(), access.frontmostPID == pid, !access.modifiersHeld,
              await access.allowsNativePaste(in: pid) else { return .copied }
        if let capturedTarget {
            guard capturedTarget.pid == pid, await access.focusStillMatches(capturedTarget.focus, in: pid),
                  await access.originalCaretMatches(capturedTarget.focus, allowingUnreportedSelection: true)
            else { return .copied }
        }
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        guard isOriginCurrent(), access.frontmostPID == pid else { return .copied }
        guard access.clipboardVersion == version else { return .clipboardChanged }
        return access.sendPaste(to: pid) ? .pasteDispatched : .copied
    }

    private func prepareTarget(_ target: Target?, isCurrent: () -> Bool) async -> Target? {
        guard let target, isCurrent(), access.isTrusted, await activateTarget(target.pid, isCurrent: isCurrent) else {
            return nil
        }
        if await access.focusStillMatches(target.focus, in: target.pid) { return target }
        guard canRestoreField(in: target.pid, isCurrent: isCurrent) else { return nil }
        await access.refocus(target.focus)
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(250)
        while canRestoreField(in: target.pid, isCurrent: isCurrent) {
            if await access.focusStillMatches(target.focus, in: target.pid) { return target }
            guard clock.now < deadline else { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    private func canRestoreField(in pid: pid_t, isCurrent: () -> Bool) -> Bool {
        isCurrent() && access.isTrusted && access.frontmostPID == pid && !access.modifiersHeld
    }

    private func activateTarget(_ pid: pid_t, isCurrent: () -> Bool) async -> Bool {
        if access.frontmostPID == access.hostPID, !access.activate(pid) { return false }
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(500)
        while isCurrent(), clock.now < deadline {
            let front = access.frontmostPID
            guard front == access.hostPID || front == pid else { return false }
            if front == pid, !access.modifiersHeld { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return false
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
    var secureInputEnabled: Bool { IsSecureEventInputEnabled() }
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
        guard isTrusted, frontmostPID == pid, !modifiersHeld,
              await PromptFieldRegistry.shared.matches(focus, pid: pid) else { return false }
        return isTrusted && frontmostPID == pid && !modifiersHeld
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

    func insert(_ text: String, into focus: UUID) async -> PromptInsertionAttempt {
        await PromptFieldRegistry.shared.insert(text, into: focus)
    }

    func originalCaretMatches(_ focus: UUID, allowingUnreportedSelection: Bool) async -> Bool {
        await PromptFieldRegistry.shared.originalCaretMatches(focus, allowingUnreportedSelection: allowingUnreportedSelection)
    }

    func insertionLanded(_ text: String, in focus: UUID, previous: String?) async -> Bool {
        await PromptFieldRegistry.shared.insertionLanded(text, in: focus, previous: previous)
    }

    func activate(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activate() == true
    }

    func allowsNativePaste(in pid: pid_t) async -> Bool {
        guard isTrusted, frontmostPID == pid, !secureInputEnabled,
              !(await PromptFieldRegistry.shared.hasSecureField(in: pid)) else { return false }
        return isTrusted && frontmostPID == pid && !secureInputEnabled
    }

    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite {
        PromptClipboardEditor.write(text, to: .general, replacing: version)
    }

    func sendPaste(to pid: pid_t) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              frontmostPID == pid, isTrusted, !modifiersHeld, !secureInputEnabled else { return false }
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
    private static let messagingTimeout: Float = 0.08

    private struct Input {
        let element: AXUIElement
        let method: PromptInputMethod
    }

    private struct Field {
        let pid: pid_t
        let input: Input
        let window: AXUIElement
        let selection: CFRange?
        let value: String?

        var element: AXUIElement { input.element }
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
                let app = AXUIElementCreateApplication(pid)
                guard let field = self.fields[id], field.pid == pid,
                      let window = self.elementAttribute(kAXFocusedWindowAttribute, of: app),
                      CFEqual(field.window, window),
                      let input = self.focusedInput(in: app, window: window, pid: pid) else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: CFEqual(field.element, input.element))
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
                    AXUIElementSetMessagingTimeout(field.window, Self.messagingTimeout)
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
                continuation.resume(returning: self.textValue(of: element))
            }
        }
    }

    func insert(_ text: String, into id: UUID) async -> PromptInsertionAttempt {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let field = self.fields[id] else {
                    continuation.resume(returning: .caretUnavailable)
                    return
                }
                let previous = self.textValue(of: field.element)
                guard self.restoreCaret(field, currentValue: previous) else {
                    continuation.resume(returning: .caretUnavailable)
                    return
                }
                guard field.input.method == .accessibilityReplacement else {
                    continuation.resume(returning: .ready(previous: previous, accepted: false))
                    return
                }
                let status = AXUIElementSetAttributeValue(
                    field.element, kAXSelectedTextAttribute as CFString, text as CFString
                )
                continuation.resume(returning: .ready(previous: previous, accepted: status == .success))
            }
        }
    }

    func originalCaretMatches(_ id: UUID, allowingUnreportedSelection: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let field = self.fields[id] else {
                    continuation.resume(returning: false)
                    return
                }
                guard let selection = field.selection else {
                    continuation.resume(returning: allowingUnreportedSelection)
                    return
                }
                let currentValue = self.textValue(of: field.element)
                if field.value != nil || !allowingUnreportedSelection {
                    guard PromptCaretRestore.range(saved: selection, savedValue: field.value, currentValue: currentValue) != nil
                    else {
                        continuation.resume(returning: false)
                        return
                    }
                }
                continuation.resume(
                    returning: PromptCaretRestore.matches(selection, current: self.selectedRange(of: field.element))
                )
            }
        }
    }

    func hasSecureField(in pid: pid_t) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let app = AXUIElementCreateApplication(pid)
                let element = self.elementAttribute(kAXFocusedUIElementAttribute, of: app)
                    ?? self.elementAttribute(kAXFocusedUIElementAttribute, of: AXUIElementCreateSystemWide())
                let secure = element.map {
                    self.attribute(kAXSubroleAttribute, of: $0) as? String == kAXSecureTextFieldSubrole
                }
                continuation.resume(returning: secure == true)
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
                guard let previous, let current = self.textValue(of: element) else {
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
              owner(of: window) == pid,
              let input = focusedInput(in: app, window: window, pid: pid) else { return nil }
        return Field(
            pid: pid,
            input: input,
            window: window,
            selection: selectedRange(of: input.element),
            value: textValue(of: input.element)
        )
    }

    private func focusedInput(in app: AXUIElement, window: AXUIElement, pid: pid_t) -> Input? {
        if let input = verifiedInput(of: app, window: window, pid: pid) {
            return input
        }
        return verifiedInput(of: AXUIElementCreateSystemWide(), window: window, pid: pid)
    }

    private func verifiedInput(of application: AXUIElement, window: AXUIElement, pid: pid_t) -> Input? {
        guard let element = elementAttribute(kAXFocusedUIElementAttribute, of: application),
              belongs(element, to: window, pid: pid),
              let method = inputMethod(for: element) else { return nil }
        return Input(element: element, method: method)
    }

    private func restoreCaret(_ field: Field, currentValue: String?) -> Bool {
        guard var range = PromptCaretRestore.range(
            saved: field.selection, savedValue: field.value, currentValue: currentValue
        ) else { return false }
        if PromptCaretRestore.matches(range, current: selectedRange(of: field.element)) { return true }
        guard let value = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(field.element, kAXSelectedTextRangeAttribute as CFString, value) == .success
        else { return false }
        return PromptCaretRestore.matches(range, current: selectedRange(of: field.element))
    }

    private func selectedRange(of element: AXUIElement) -> CFRange? {
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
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
        if let elementWindow = elementAttribute(kAXWindowAttribute, of: element)
            ?? elementAttribute(kAXTopLevelUIElementAttribute, of: element) {
            return CFEqual(elementWindow, window)
        }
        return owner(of: element) == pid
    }

    private func inputMethod(for element: AXUIElement) -> PromptInputMethod? {
        PromptInputMethod.resolve(
            role: attribute(kAXRoleAttribute, of: element) as? String,
            isUnprotected: {
                var subrole: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
                return (status == .success || status == .noValue || status == .attributeUnsupported)
                    && subrole as? String != kAXSecureTextFieldSubrole
            },
            isSettable: { isSettable($0, on: element) },
            webAttributes: { enabledWebAttributes(of: element) }
        )
    }

    private func enabledWebAttributes(of element: AXUIElement) -> [String] {
        guard (attribute(kAXEnabledAttribute, of: element) as? Bool) != false else { return [] }
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    private func textValue(of element: AXUIElement) -> String? {
        let value = attribute(kAXValueAttribute, of: element)
        return (value as? String) ?? (value as? NSAttributedString)?.string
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
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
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
