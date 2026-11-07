import AppKit
import Combine
import SwiftUI
import MacToolsPluginKit

@MainActor
final class LauncherPanel: NSPanel {
    var command: ((NSEvent) -> Bool)?
    var onEscape: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if command?(event) != true { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if command?(event) == true { return true }; return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class LauncherWindowController: NSObject {
    let model: LauncherModel
    private let panel: LauncherPanel
    private let monitor = PluginPanelDismissalMonitor()
    private let restoration = PluginPanelFocusRestoration()
    private let defaults: UserDefaults
    private var localeObserver: AnyCancellable?
    private var appearanceObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var presentationScreenID: NSNumber?
    private var presentationGeneration: UInt = 0
    init(host: PluginHost, defaults: UserDefaults, showSettings: @escaping () -> Void) {
        self.defaults = defaults
        model = LauncherModel(host: host, defaults: defaults)
        panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
                             styleMask: PluginPanelPresentation.styleMask, backing: .buffered, defer: false)
        super.init()
        PluginPanelPresentation.configure(panel); panel.level = .floating
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.isMovable = false; panel.isMovableByWindowBackground = false
        model.dismiss = { [weak self] in self?.dismiss() }
        model.hideForHandoff = { [weak self] in self?.monitor.stop(); self?.panel.orderOut(nil) }
        model.onCompletion = { [weak self] in self?.showRetained() }
        model.onActionsClosed = { [weak self] restoringFocus in
            guard let self, self.panel.isVisible else { return }
            if restoringFocus || self.panel.frame.contains(NSEvent.mouseLocation) { self.showRetained() }
            else { self.dismiss(restoringFocus: false) }
        }
        model.showSettings = { [weak self] in self?.dismiss(); showSettings() }
        panel.contentView = CommandPaletteHostingContainer(rootView: LauncherRootView(model: model))
        panel.onEscape = { [weak model] in model?.back() }
        panel.command = { [weak self] event in
            guard let self else { return false }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if modifiers == .command {
                if event.charactersIgnoringModifiers == "k" { return model.openActions() }
                if event.charactersIgnoringModifiers == "," { model.showSettings(); return true }
                if let value = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(value) { model.quickSelect(value); return true }
            }
            if modifiers.isEmpty, event.keyCode == 124,
               !(panel.firstResponder is NSTextView), !(panel.firstResponder is NSTextField) {
                return model.openActions()
            }
            return false
        }
        localeObserver = PluginRuntimeLocalization.source.$revision.sink { [weak self] _ in self?.panel.setAccessibilityTitle(LauncherText.title) }
        appearanceObserver = NotificationCenter.default.addObserver(forName: AppAppearancePreference.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearance() }
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.panel.isVisible == true { self?.placePanel() } }
            }
    }
    isolated deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }
    func toggle() { if panel.isVisible { dismiss() } else { show() } }
    private func show() {
        presentationGeneration &+= 1
        model.present(deferColdRanking: true)
        restoration.prepareForPresentation()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        presentationScreenID = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        showRetained()
        panel.displayIfNeeded()
    }
    private func placePanel() {
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber) == presentationScreenID
        } ?? panel.screen ?? NSScreen.main
        guard let screen else { return }
        panel.setFrame(LauncherWindowLayout.frame(in: screen.visibleFrame), display: true)
    }
    private func applyAppearance() {
        let appearance = AppAppearancePreference.stored(in: defaults)
        appearance.apply(to: panel); appearance.apply(to: panel.contentView)
    }
    private func showRetained() {
        placePanel()
        applyAppearance()
        monitor.start(for: panel, isSuspended: { [weak model] in model?.isSuspended == true || model?.isBusy == true },
                      onDismiss: { [weak self] in
            self?.dismiss(restoringFocus: false)
        })
        PluginPanelPresentation.present(panel)
    }
    func dismiss(restoringFocus: Bool = true) {
        presentationGeneration &+= 1
        let generation = presentationGeneration
        monitor.stop()
        let visible = panel.isVisible
        panel.orderOut(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.model.reset()
            self.restoration.dismiss(wasVisible: visible, restoringFocus: restoringFocus)
        }
    }
}

/// Search and feedback share a stable frame; only display changes affect geometry.
enum LauncherWindowLayout {
    static func frame(in visibleFrame: CGRect) -> CGRect {
        let width = min(680, max(1, visibleFrame.width - 32))
        let height = min(440, max(1, visibleFrame.height - 32))
        return CGRect(x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
                      width: width, height: height)
    }
}
