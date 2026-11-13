import AppKit
import MacToolsPluginKit
import SwiftUI

struct HostsSyntaxEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.cancelPendingHighlighting()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)

        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindBar = true
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = PluginTypography.code.nsFont
        textView.typingAttributes = Self.baseAttributes
        textView.string = text
        Self.applyHighlighting(to: textView)
        context.coordinator.lastText = text
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView, !context.coordinator.isHighlighting else { return }
        guard text != context.coordinator.lastText else { return }
        context.coordinator.cancelPendingHighlighting()
        context.coordinator.lastText = text
        let selection = textView.selectedRange()
        textView.string = text
        Self.applyHighlighting(to: textView)
        let location = min(selection.location, (text as NSString).length)
        textView.setSelectedRange(NSRange(location: location, length: 0))
    }

    private static var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: PluginTypography.code.nsFont,
            .foregroundColor: NSColor.labelColor,
        ]
    }

    private static let addressExpression: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?<![\w:])(?:(?:\d{1,3}\.){3}\d{1,3}|(?:[A-Fa-f0-9]{0,4}:){2,7}[A-Fa-f0-9]{0,4})(?![\w:])"#
    )
    private static let commentExpression: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"#.*$"#,
        options: .anchorsMatchLines
    )

    static func applyHighlighting(to textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let string = textView.string
        let range = NSRange(location: 0, length: (string as NSString).length)
        let selected = textView.selectedRange()
        let origin = textView.enclosingScrollView?.contentView.bounds.origin
        textView.undoManager?.disableUndoRegistration()
        defer { textView.undoManager?.enableUndoRegistration() }
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: range)
        addressExpression?.enumerateMatches(in: string, range: range) { match, _, _ in
            guard let match else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: match.range)
        }
        commentExpression?.enumerateMatches(in: string, range: range) { match, _, _ in
            guard let match else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range)
        }
        storage.endEditing()
        textView.typingAttributes = baseAttributes
        textView.setSelectedRange(selected)
        if let scrollView = textView.enclosingScrollView, let origin {
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HostsSyntaxEditor
        var isHighlighting = false
        var lastText = ""
        private var pending: DispatchWorkItem?

        init(_ parent: HostsSyntaxEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isHighlighting, let textView = notification.object as? NSTextView else { return }
            lastText = textView.string
            parent.text = textView.string
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView, !textView.hasMarkedText() else { return }
                self.isHighlighting = true
                defer { self.isHighlighting = false }
                HostsSyntaxEditor.applyHighlighting(to: textView)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }

        func cancelPendingHighlighting() {
            pending?.cancel()
            pending = nil
        }
    }
}
