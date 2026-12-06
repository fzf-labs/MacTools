import AppKit
import MacToolsPluginKit
import SwiftUI

struct ProgrammingPlainEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable = true
    let accessibilityLabel: String
    var highlightedRanges: [NSRange]?
    var limitText: ((String) -> String)?
    var focusesOnceOnAppear = false

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, limitText: limitText)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = highlightedRanges == nil ? NSTextView() : NSTextView(usingTextLayoutManager: false)
        editor.isRichText = false
        editor.isEditable = isEditable
        editor.isSelectable = true
        editor.allowsUndo = isEditable
        if !isEditable {
            editor.insertionPointColor = .clear
        }
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.enabledTextCheckingTypes = 0
        editor.baseWritingDirection = .leftToRight
        editor.font = PluginTypography.code.nsFont
        editor.textColor = .textColor
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.lineBreakMode = .byCharWrapping
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        editor.string = text

        let scroll = ProgrammingEditorScrollView()
        scroll.focusesOnAppear = isEditable
        scroll.focusesOnceOnAppear = focusesOnceOnAppear
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let editor = view.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        context.coordinator.limitText = limitText
        editor.isEditable = isEditable
        editor.setAccessibilityLabel(accessibilityLabel)
        let font = PluginTypography.code.nsFont
        if editor.font != font {
            editor.font = font
        }
        editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        guard !editor.hasMarkedText() else { return }
        let unchanged = highlightedRanges == nil ? editor.string == text : editor.string.utf16.elementsEqual(text.utf16)
        if !unchanged {
            context.coordinator.setHighlights([], in: editor)
            context.coordinator.isUpdating = true
            editor.string = text
            context.coordinator.isUpdating = false
        }
        context.coordinator.setHighlights(highlightedRanges ?? [], in: editor)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var limitText: ((String) -> String)?
        var isUpdating = false
        private var highlights: [NSRange] = []

        init(text: Binding<String>, limitText: ((String) -> String)?) {
            self.text = text
            self.limitText = limitText
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let editor = notification.object as? NSTextView, editor.isEditable else { return }
            setHighlights([], in: editor)
            let current = editor.string
            let limited = limitText?(current) ?? current
            if limited != current {
                isUpdating = true
                editor.string = limited
                editor.setSelectedRange(NSRange(location: limited.utf16.count, length: 0))
                isUpdating = false
            }
            text.wrappedValue = limited
        }

        func setHighlights(_ ranges: [NSRange], in editor: NSTextView) {
            guard ranges != highlights, let layout = editor.layoutManager, let storage = editor.textStorage else { return }
            let document = NSRange(location: 0, length: storage.length)
            if !highlights.isEmpty, document.length > 0 {
                layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: document)
            }
            highlights = ranges.filter { $0.length > 0 && NSMaxRange($0) <= document.length }
            for range in highlights {
                layout.addTemporaryAttribute(
                    .backgroundColor,
                    value: NSColor.findHighlightColor.withAlphaComponent(0.4),
                    forCharacterRange: range
                )
            }
        }
    }
}

private final class ProgrammingEditorScrollView: NSScrollView {
    var focusesOnAppear = false
    var focusesOnceOnAppear = false
    private var didFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesOnAppear, let editor = documentView as? NSTextView, let window else { return }
        guard focusesOnceOnAppear else {
            window.makeFirstResponder(editor)
            return
        }
        guard !didFocus else { return }
        didFocus = true
        window.initialFirstResponder = editor
        DispatchQueue.main.async { [weak window, weak editor] in
            guard let window, let editor, editor.window === window else { return }
            window.makeFirstResponder(editor)
        }
    }
}
