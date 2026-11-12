import AppKit
import SwiftUI

struct TranslatorSourceEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let isEditable: Bool
    let focusID: UUID?
    let onSubmit: () -> Void
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let editor = scrollView.documentView as? NSTextView else { return scrollView }
        scrollView.drawsBackground = false
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticTextReplacementEnabled = false
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.delegate = context.coordinator
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let editor = scrollView.documentView as? NSTextView else { return }
        editor.isEditable = isEditable
        editor.setAccessibilityLabel(label)
        if !editor.hasMarkedText(), editor.string != text {
            editor.string = text
        }
        if let focusID, coordinator.focusID != focusID {
            coordinator.focusID = focusID
            DispatchQueue.main.async { [weak editor, weak coordinator] in
                guard coordinator?.parent.focusID == focusID, let editor, editor.isEditable else { return }
                editor.window?.makeFirstResponder(editor)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TranslatorSourceEditor
        var focusID: UUID?

        init(_ parent: TranslatorSourceEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onClose()
                return true
            }
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            if modifiers.contains(.shift) || modifiers.contains(.command) {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                parent.text = textView.string
                parent.onSubmit()
            }
            return true
        }
    }
}
