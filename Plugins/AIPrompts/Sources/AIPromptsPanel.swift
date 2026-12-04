import AppKit
import MacToolsPluginKit
import SwiftUI

@MainActor
final class AIPromptsPanel: NSPanel {
    private static let style: NSWindow.StyleMask = [
        .titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel,
    ]

    var onClose: (() -> Void)?
    var onResignKey: (() -> Void)?
    var onSubmit: ((_ copyOnly: Bool) -> Void)?

    init(plugin: AIPromptsPlugin) {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        super.init(
            contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: Self.style),
            styleMask: Self.style, backing: .buffered, defer: false
        )
        title = plugin.metadata.title
        setAccessibilityTitle(title)
        PluginPanelPresentation.configure(self)
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        let hostingView = NSHostingView(rootView: AIPromptsPanelContent(plugin: plugin))
        hostingView.sizingOptions = []
        contentView = hostingView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present(centering: Bool) {
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        if let visibleFrame = ((centering ? pointerScreen : screen) ?? pointerScreen ?? NSScreen.main)?.visibleFrame {
            minSize = NSSize(width: min(520, visibleFrame.width), height: min(340, visibleFrame.height))
            let fitted = centering
                ? WindowSnapGeometry.defaultFrame(contentSize: frame.size, visibleFrame: visibleFrame)
                : WindowSnapGeometry.clampedFrame(frame, in: visibleFrame)
            if fitted != frame { setFrame(fitted, display: false) }
        }
        if isMiniaturized { deminiaturize(nil) }
        PluginPanelPresentation.present(self)
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func keyDown(with event: NSEvent) {
        if attachedSheet == nil,
           !(firstResponder is NSTextView),
           !(firstResponder is NSTextField),
           event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            onSubmit?(false)
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if attachedSheet == nil, modifiers == .command, event.charactersIgnoringModifiers == "w" {
            performClose(self)
            return true
        }
        if attachedSheet == nil,
           !(firstResponder is NSTextView),
           !(firstResponder is NSTextField),
           PluginPaletteSearchField.isAlternateSubmitKeyEquivalent(
               keyCode: event.keyCode,
               modifierFlags: event.modifierFlags,
               alternateSubmitModifier: .command
           ) {
            onSubmit?(true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func close() {
        let callback = onClose
        onClose = nil
        super.close()
        callback?()
    }
}

private struct AIPromptsPanelContent: View {
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    let plugin: AIPromptsPlugin

    var body: some View {
        let locale = runtimeLocale.locale
        PluginWorkspacePage { AIPromptsView(plugin: plugin) }
            .environment(\.locale, locale)
            .environment(
                \.layoutDirection,
                locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
            )
    }
}
