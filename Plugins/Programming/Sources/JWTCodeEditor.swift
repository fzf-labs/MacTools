import AppKit
import MacToolsPluginKit
import SwiftUI

/// Native selectable code with system editing, undo, and appearance-aware syntax colors.
struct JWTCodeEditor: NSViewRepresentable {
    enum Syntax {
        case json, token
    }

    @Binding var text: String
    let syntax: Syntax
    let accessibilityLabel: String
    var isEditable = true
    var focusesOnOpen = false

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = NSTextView()
        editor.isRichText = false
        editor.isEditable = isEditable
        editor.isSelectable = true
        editor.allowsUndo = isEditable
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.baseWritingDirection = .leftToRight
        editor.font = PluginTypography.code.nsFont
        editor.textColor = .textColor
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = context.coordinator
        editor.string = text

        let scroll = FocusScrollView()
        scroll.focusesOnOpen = focusesOnOpen
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let editor = view.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        editor.setAccessibilityLabel(accessibilityLabel)
        guard !editor.hasMarkedText() else { return }
        if editor.string != text {
            context.coordinator.isUpdating = true
            if isEditable {
                editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            } else {
                editor.string = text
                editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
            }
            context.coordinator.isUpdating = false
        }
        context.coordinator.highlight(editor, syntax: syntax)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var isUpdating = false
        private var highlightedText: String?
        private var highlightedSyntax: Syntax?
        private var appearance: NSAppearance.Name?

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
        }

        func highlight(_ editor: NSTextView, syntax: Syntax) {
            let appearance = editor.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            guard editor.string != highlightedText || syntax != highlightedSyntax || appearance != self.appearance,
                  let storage = editor.textStorage
            else { return }
            highlightedText = editor.string
            highlightedSyntax = syntax
            self.appearance = appearance
            storage.beginEditing()
            defer {
                storage.endEditing()
                editor.typingAttributes = [.font: PluginTypography.code.nsFont, .foregroundColor: NSColor.textColor]
            }
            storage.setAttributes(
                [.font: PluginTypography.code.nsFont, .foregroundColor: NSColor.textColor],
                range: NSRange(location: 0, length: storage.length)
            )
            guard editor.string.utf8.count <= JWTCodec.maximumBytes else { return }
            switch syntax {
            case .json:
                for token in (try? JWTJSONDocument.tokens(in: editor.string)) ?? [] {
                    let color: NSColor
                    switch token.kind {
                    case .key: color = .systemBlue
                    case .string: color = .systemGreen
                    case .number: color = .systemPurple
                    case .literal: color = .systemPurple
                    case .punctuation: color = .secondaryLabelColor
                    }
                    storage.addAttribute(.foregroundColor, value: color, range: token.range)
                }
            case .token:
                let parts = editor.string.components(separatedBy: ".")
                if parts.count == 3 {
                    let colors: [NSColor] = [.systemBlue, .systemPurple, .systemOrange]
                    var offset = 0
                    for (part, color) in zip(parts, colors) {
                        let length = (part as NSString).length
                        storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset, length: length))
                        offset += length + 1
                    }
                }
            }
        }
    }

    private final class FocusScrollView: NSScrollView {
        var focusesOnOpen = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard focusesOnOpen, let window, let editor = documentView else { return }
            focusesOnOpen = false
            window.initialFirstResponder = editor
            DispatchQueue.main.async { [weak window, weak editor] in
                guard let window, let editor, editor.window === window else { return }
                window.makeFirstResponder(editor)
            }
        }
    }
}
