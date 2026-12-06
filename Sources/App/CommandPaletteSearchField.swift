import AppKit
import MacToolsPluginKit
import SwiftUI

/// Keeps ordinary palette editing behavior while preserving an explicit action message verbatim.
struct CommandPaletteSearchField: NSViewRepresentable {
    @Binding private var text: String
    private let placeholder: String
    private let accessibilityLabel: String
    private let accessibilityIdentifier: String
    private let focusRequestID: UInt
    private let alternateSubmitModifier: NSEvent.ModifierFlags?
    private let onCommand: (PluginPaletteSearchCommand) -> Void
    private let preservesText: (String) -> Bool
    private let onMarkedTextChange: (Bool) -> Void
    private let completion: () -> String?
    private let inputState: CommandPaletteSearchInputState?
    private let onTrailingRightArrow: (() -> Bool)?
    private let onPaste: ((String) -> String?)?

    init(
        text: Binding<String>,
        placeholder: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        focusRequestID: UInt,
        alternateSubmitModifier: NSEvent.ModifierFlags? = nil,
        onCommand: @escaping (PluginPaletteSearchCommand) -> Void,
        preservesText: @escaping (String) -> Bool,
        onMarkedTextChange: @escaping (Bool) -> Void,
        completion: @escaping () -> String? = { nil },
        inputState: CommandPaletteSearchInputState? = nil,
        onTrailingRightArrow: (() -> Bool)? = nil,
        onPaste: ((String) -> String?)? = nil
    ) {
        _text = text
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.focusRequestID = focusRequestID
        self.alternateSubmitModifier = alternateSubmitModifier
        self.onCommand = onCommand
        self.preservesText = preservesText
        self.onMarkedTextChange = onMarkedTextChange
        self.completion = completion
        self.inputState = inputState
        self.onTrailingRightArrow = onTrailingRightArrow
        self.onPaste = onPaste
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = SearchTextField(frame: .zero)
        field.inputEditor.onInputStateChange = { [weak field, weak coordinator = context.coordinator] editor in
            guard let field else { return }
            coordinator?.inputStateDidChange(field, editor: editor)
        }
        field.inputEditor.onPaste = { [weak field, weak coordinator = context.coordinator] editor in
            guard let field, let coordinator else { return false }
            guard field.currentEditor() === editor else { return false }
            return coordinator.pasteIntoSearchField(editor)
        }
        inputState?.editor = field.inputEditor
        field.onAlternateSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onCommand(.alternateSubmit)
        }
        field.delegate = context.coordinator
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.lineBreakMode = .byTruncatingTail
        configure(field)
        context.coordinator.focus(field, for: focusRequestID)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        configure(field)
        Self.synchronizeText(text, in: field)
        context.coordinator.focus(field, for: focusRequestID)
    }

    static func synchronizeText(_ text: String, in field: NSTextField) {
        if let editor = field.currentEditor() as? NSTextView {
            // The cell's value can lag behind its field editor. Reassigning an already
            // current editor resets its selection, so compare the visible text first.
            guard !editor.hasMarkedText(), editor.string != text else { return }
            field.stringValue = text
        } else if field.stringValue != text {
            field.stringValue = text
        }
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.cancelPendingFocus()
        (field as? SearchTextField)?.inputEditor.onInputStateChange = nil
        (field as? SearchTextField)?.inputEditor.onPaste = nil
        field.delegate = nil
    }

    private func configure(_ field: NSTextField) {
        field.placeholderString = placeholder
        field.setAccessibilityLabel(accessibilityLabel)
        field.setAccessibilityIdentifier(accessibilityIdentifier)
        guard let field = field as? SearchTextField else { return }
        field.alternateSubmitModifier = alternateSubmitModifier
    }

    static func canOpenTrailingActions(text: String, selection: NSRange,
                                       hasMarkedText: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        !hasMarkedText && selection.length == 0 && selection.location == text.utf16.count
            && modifiers.intersection([.command, .option, .control, .shift]).isEmpty
    }

    @MainActor
    final class SearchCell: NSTextFieldCell {
        let inputEditor = CommandPaletteMessageEditor.CompositionTextView(frame: .zero)

        override func fieldEditor(for controlView: NSView) -> NSTextView? {
            inputEditor.isFieldEditor = true
            inputEditor.isRichText = false
            return inputEditor
        }
    }

    @MainActor
    final class SearchTextField: NSTextField {
        fileprivate var alternateSubmitModifier: NSEvent.ModifierFlags?
        fileprivate var onAlternateSubmit: (() -> Void)?
        var inputEditor: CommandPaletteMessageEditor.CompositionTextView { (cell as! SearchCell).inputEditor }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            cell = SearchCell(textCell: "")
            configureSingleLineEditing()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            cell = SearchCell(textCell: "")
            configureSingleLineEditing()
        }

        override var intrinsicContentSize: NSSize {
            var size = super.intrinsicContentSize
            if let font {
                size.height = ceil(font.ascender - font.descender + font.leading)
            }
            return size
        }

        private func configureSingleLineEditing() {
            isEditable = true
            isSelectable = true
            usesSingleLineMode = true
            maximumNumberOfLines = 1
            cell?.usesSingleLineMode = true
            cell?.wraps = false
            cell?.isScrollable = true
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if (currentEditor() as? NSTextView)?.hasMarkedText() != true,
               PluginPaletteSearchField.isAlternateSubmitKeyEquivalent(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags,
                alternateSubmitModifier: alternateSubmitModifier
            ) {
                onAlternateSubmit?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandPaletteSearchField
        private var isNormalizingText = false
        private var hasMarkedText = false
        private let focusState: PaletteSearchFocus

        init(
            parent: CommandPaletteSearchField,
            focusClaim: (@MainActor (NSTextField) -> Bool)? = nil
        ) {
            self.parent = parent
            focusState = PaletteSearchFocus(claim: focusClaim ?? Self.claimFocus)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            guard let editor = field.currentEditor() as? NSTextView else { return }
            guard (editor as? CommandPaletteMessageEditor.CompositionTextView)?.isPerformingInputOperation != true else { return }
            inputStateDidChange(field, editor: editor)
        }

        func inputStateDidChange(_ field: NSTextField, editor: NSTextView) {
            guard !isNormalizingText else { return }
            let originalText = editor.string
            let marked = editor.hasMarkedText()
            if marked { updateComposition(true) }
            defer { if !marked { updateComposition(false) } }
            if parent.preservesText(originalText) {
                parent.text = originalText
                return
            }
            guard !marked else {
                parent.text = originalText
                return
            }
            let normalizedText = PaletteSearchText.normalizedSingleLineText(originalText)
            guard normalizedText != originalText else {
                parent.text = originalText
                return
            }

            let normalizedSelection = PaletteSearchText.normalizedSelection(
                editor.selectedRange(),
                in: originalText
            )
            isNormalizingText = true
            field.stringValue = normalizedText
            editor.string = normalizedText
            editor.setSelectedRange(normalizedSelection)
            parent.text = normalizedText
            isNormalizingText = false
        }

        func pasteIntoSearchField(_ editor: NSTextView) -> Bool {
            guard let onPaste = parent.onPaste, !editor.hasMarkedText(),
                  let text = NSPasteboard.general.string(forType: .string) else { return false }
            let fullRange = NSRange(location: 0, length: editor.string.utf16.count)
            // A partial edit stays a normal search paste. Replacing the whole field, including
            // an empty field whose caret is not a full-range selection, can carry the original text.
            guard editor.string.isEmpty || editor.selectedRange() == fullRange else { return false }
            guard let display = onPaste(text) else { return false }
            editor.insertText(display, replacementRange: fullRange)
            return true
        }

        private func updateComposition(_ marked: Bool) {
            guard hasMarkedText != marked else { return }
            hasMarkedText = marked
            parent.onMarkedTextChange(marked)
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy selector: Selector
        ) -> Bool {
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            if selector == #selector(NSResponder.insertTab(_:)), !textView.hasMarkedText(),
               modifiers.intersection([.shift, .command, .control, .option]).isEmpty,
               let completed = parent.completion(), let field = control as? NSTextField {
                field.stringValue = completed
                textView.string = completed
                textView.setSelectedRange(NSRange(location: (completed as NSString).length, length: 0))
                parent.text = completed
                return true
            }
            if selector == #selector(NSResponder.moveRight(_:)),
               CommandPaletteSearchField.canOpenTrailingActions(text: textView.string, selection: textView.selectedRange(),
                   hasMarkedText: textView.hasMarkedText() || hasMarkedText, modifiers: modifiers),
               parent.onTrailingRightArrow?() == true { return true }
            guard let command = PluginPaletteSearchField.command(
                for: selector,
                hasMarkedText: textView.hasMarkedText(),
                modifierFlags: NSApp.currentEvent?.modifierFlags ?? [],
                alternateSubmitModifier: parent.alternateSubmitModifier
            ) else {
                return false
            }
            parent.onCommand(command)
            return true
        }

        func focus(_ field: NSTextField, for requestID: UInt) {
            focusState.request(field, id: requestID)
        }

        func cancelPendingFocus() {
            focusState.cancel()
        }

        private static func claimFocus(_ field: NSTextField) -> Bool {
            guard let window = field.window,
                  window.isVisible,
                  window.isKeyWindow else {
                return false
            }
            if let editor = field.currentEditor(), window.firstResponder === editor { return true }
            guard window.makeFirstResponder(field) else { return false }
            return field.currentEditor() != nil
        }
    }
}

/// Submission checks native state as well as the published composition snapshot.
@MainActor
final class CommandPaletteSearchInputState: ObservableObject {
    weak var editor: NSTextView?
    var hasMarkedText: Bool { editor?.hasMarkedText() == true }
}
