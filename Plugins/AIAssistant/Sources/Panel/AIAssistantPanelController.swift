import AppKit
import Combine
import MacToolsPluginKit
import SwiftUI

@MainActor
protocol AIAssistantPanelControlling: AnyObject {
    var onAction: ((AIAssistantPanelAction) -> Void)? { get set }

    var isVisible: Bool { get }

    func show(snapshot: AIAssistantPanelSnapshot)
    func update(snapshot: AIAssistantPanelSnapshot)
    /// Hides the panel without destroying it, so the session can be reopened.
    func hide()
    func close()
}

@MainActor
final class AIAssistantPanelController: AIAssistantPanelControlling {
    private static let panelSize = NSSize(width: 606, height: 430)
    private static let screenPadding: CGFloat = 16

    private var panelWindow: AIAssistantPanelWindow?
    private var framesByScreen: [UInt32: NSRect] = [:]
    private let model = AIAssistantPanelModel()
    private let localization: PluginLocalization
    private var localeSubscription: AnyCancellable?

    var onAction: ((AIAssistantPanelAction) -> Void)?

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
        localeSubscription = PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPanelLocalization() }
        }
    }

    var isVisible: Bool {
        panelWindow?.isVisible ?? false
    }

    func show(snapshot: AIAssistantPanelSnapshot) {
        model.snapshot = snapshot
        let panel = panelWindow ?? makePanel()
        panelWindow = panel
        refreshPanelLocalization()

        // Only position and focus a panel that is newly presented. Reapplying
        // the frame on every state update would snap the panel back to its old
        // position mid-drag, and calling makeKey again would steal focus when
        // processing completes.
        guard !panel.isVisible else { return }

        panel.markPresented()
        if !panel.isMiniaturized {
            place(panel)
        }

        PluginPresentationSafety.prepareForWindowOrdering(panel)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.orderFrontRegardless()

        if snapshot.phase != .capturing {
            panel.makeKey()
        }
    }

    func update(snapshot: AIAssistantPanelSnapshot) {
        model.snapshot = snapshot
    }

    func hide() {
        guard let panelWindow else { return }

        rememberFrame(of: panelWindow)
        panelWindow.withoutFocusLossDismissal {
            panelWindow.orderOut(nil)
        }
    }

    func close() {
        guard let panelWindow else { return }

        rememberFrame(of: panelWindow)
        panelWindow.withoutFocusLossDismissal {
            panelWindow.close()
        }
        self.panelWindow = nil
    }

    private func makePanel() -> AIAssistantPanelWindow {
        let panel = AIAssistantPanelWindow(size: Self.panelSize)
        panel.onDismissRequest = { [weak self] in
            self?.onAction?(.hide)
        }
        panel.onMiniaturize = { [weak self] in self?.onAction?(.minimize) }

        let rootView = AIAssistantPanelHostView(model: model, localization: localization) { [weak self, weak panel] action in
            if action == .openSettings, let panel {
                panel.withoutFocusLossDismissal { self?.onAction?(action) }
            } else {
                self?.onAction?(action)
            }
        }
        let hostingView = NSHostingView(rootView: rootView
            .background {
                PluginPaletteSurface(reducesTransparency: false)
                    .ignoresSafeArea(edges: .top)
            })
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        return panel
    }

    private func place(_ panel: NSPanel) {
        guard let screen = PluginWindowPlacement.screenUnderPointer() else { return }
        let remembered = PluginWindowPlacement.displayID(of: screen).flatMap { framesByScreen[$0] }
        panel.setFrame(
            PluginWindowPlacement.frame(
                size: panel.frame.size,
                anchor: .topTrailing(Self.screenPadding),
                remembered: remembered,
                on: screen
            ),
            display: true
        )
    }

    private func rememberFrame(of panel: NSWindow) {
        let screen = panel.screen ?? PluginWindowPlacement.screen(intersecting: panel.frame)
        guard let screen, let displayID = PluginWindowPlacement.displayID(of: screen) else { return }
        framesByScreen[displayID] = panel.frame
    }

    private func refreshPanelLocalization() {
        guard let panelWindow else { return }
        panelWindow.title = localization.string("metadata.title", defaultValue: "AI 助手")
        panelWindow.setAccessibilityTitle(panelWindow.title)
    }

}
