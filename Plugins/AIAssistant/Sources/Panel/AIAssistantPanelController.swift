import AppKit
import Combine
import MacToolsPluginKit
import SwiftUI

@MainActor
protocol AIAssistantPanelControlling: AnyObject {
    var onAction: ((AIAssistantPanelAction) -> Void)? { get set }

    var isVisible: Bool { get }

    func setTemplates(_ templates: [AIAssistantPanelTemplate], selectedID: String)
    func show(snapshot: AIAssistantPanelSnapshot)
    func update(snapshot: AIAssistantPanelSnapshot)
    /// Hides the panel without destroying it, so the session can be reopened.
    func hide()
    func close()
}

@MainActor
final class AIAssistantPanelController: NSObject, AIAssistantPanelControlling, NSToolbarDelegate {
    private static let defaultWidth: CGFloat = 520
    private static let minimumWidth: CGFloat = 430
    private static let screenPadding: CGFloat = 16

    private static let settingsItem = NSToolbarItem.Identifier("ai-assistant.settings")
    private static let toolbarItems: [NSToolbarItem.Identifier] = [.flexibleSpace, settingsItem]

    private var panelWindow: AIAssistantPanelWindow?
    private var framesByScreen: [UInt32: NSRect] = [:]
    private let model = AIAssistantPanelModel()
    private var contentHeight = AIAssistantPanelHeight.initial
    private let dismissalMonitor = PluginPanelDismissalMonitor()
    private let localization: PluginLocalization
    private var localeSubscription: AnyCancellable?

    var onAction: ((AIAssistantPanelAction) -> Void)?

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
        super.init()
        localeSubscription = PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPanelLocalization() }
        }
    }

    var isVisible: Bool {
        panelWindow?.isVisible ?? false
    }

    func setTemplates(_ templates: [AIAssistantPanelTemplate], selectedID: String) {
        model.templates = templates
        model.selectedTemplateID = selectedID
    }

    func show(snapshot: AIAssistantPanelSnapshot) {
        update(snapshot: snapshot)
        let panel = panelWindow ?? makePanel()
        panelWindow = panel
        refreshPanelLocalization()

        // Only position and focus a panel that is newly presented. Reapplying
        // the frame on every state update would snap the panel back to its old
        // position mid-drag, and calling makeKey again would steal focus when
        // processing completes.
        guard !panel.isVisible || panel.isMiniaturized else { return }

        if !panel.isMiniaturized {
            place(panel)
        } else {
            resize(panel)
        }

        PluginPresentationSafety.prepareForWindowOrdering(panel)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.orderFrontRegardless()

        if snapshot.phase != .capturing {
            panel.makeKey()
        }
        dismissalMonitor.start(for: panel) { [weak self] in
            self?.onAction?(.hide)
        }
    }

    func update(snapshot: AIAssistantPanelSnapshot) {
        guard model.snapshot != snapshot else { return }
        if let templateID = snapshot.templateID, model.snapshot.templateID != templateID {
            model.selectedTemplateID = templateID
        }
        model.snapshot = snapshot
    }

    func hide() {
        guard let panelWindow else { return }

        dismissalMonitor.stop()
        rememberFrame(of: panelWindow)
        panelWindow.orderOut(nil)
    }

    func close() {
        guard let panelWindow else { return }

        dismissalMonitor.stop()
        rememberFrame(of: panelWindow)
        panelWindow.close()
        self.panelWindow = nil
        contentHeight = .initial
    }

    private func makePanel() -> AIAssistantPanelWindow {
        let panel = AIAssistantPanelWindow(size: NSSize(width: Self.defaultWidth, height: contentHeight.preferred))
        panel.onDismissRequest = { [weak self] in
            self?.onAction?(.hide)
        }
        panel.onMiniaturize = { [weak self] in
            self?.dismissalMonitor.stop()
            self?.onAction?(.minimize)
        }
        panel.onResizeEnd = { [weak self, weak panel] in
            if let panel { self?.resize(panel) }
        }

        let content = NSHostingView(rootView: AIAssistantPanelHostView(
            model: model,
            localization: localization,
            onHeightChange: { [weak self, weak panel] height in
                DispatchQueue.main.async {
                    guard let self, let panel, panel === self.panelWindow, height.fixed > 0,
                          height != self.contentHeight else { return }
                    self.contentHeight = height
                    if panel.isVisible, !panel.isMiniaturized { self.resize(panel) }
                }
            },
            onAction: { [weak self] in self?.onAction?($0) }
        ))
        content.sizingOptions = []
        panel.contentView = content

        let toolbar = NSToolbar(identifier: "ai-assistant.window")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        panel.toolbar = toolbar
        return panel
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.toolbarItems
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.toolbarItems
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard identifier == Self.settingsItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        item.isBordered = true
        item.target = self
        item.action = #selector(openSettings)
        localizeSettingsItem(item)
        return item
    }

    @objc private func openSettings() {
        onAction?(.hide)
        onAction?(.openSettings)
    }

    private func place(_ panel: AIAssistantPanelWindow) {
        guard let screen = PluginWindowPlacement.screenUnderPointer() else {
            resize(panel)
            return
        }
        let remembered = PluginWindowPlacement.displayID(of: screen).flatMap { framesByScreen[$0] }
        panel.setFrame(
            PluginWindowPlacement.frame(
                size: windowSize(for: panel),
                anchor: .topTrailing(Self.screenPadding),
                remembered: remembered,
                on: screen
            ),
            display: true
        )
    }

    private func resize(_ panel: AIAssistantPanelWindow) {
        guard !panel.inLiveResize, !panel.isZoomed else { return }
        let size = windowSize(for: panel)
        guard size.height != panel.frame.height else { return }
        if let screen = panel.screen ?? PluginWindowPlacement.screen(intersecting: panel.frame) {
            panel.setFrame(
                PluginWindowPlacement.frame(
                    size: size, anchor: .topTrailing(Self.screenPadding), remembered: panel.frame, on: screen
                ),
                display: true
            )
        } else {
            panel.setContentSize(size)
        }
    }

    private func windowSize(for panel: AIAssistantPanelWindow) -> NSSize {
        let titlebarHeight = panel.titlebarHeight
        let minimumHeight = contentHeight.minimum + titlebarHeight
        panel.contentMinSize = NSSize(width: Self.minimumWidth, height: minimumHeight)
        let height = panel.hasUserResized
            ? max(minimumHeight, panel.frame.height)
            : contentHeight.preferred + titlebarHeight
        return NSSize(width: panel.frame.width, height: height)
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
        if let settings = panelWindow.toolbar?.items.first(where: { $0.itemIdentifier == Self.settingsItem }) {
            localizeSettingsItem(settings)
        }
    }

    private func localizeSettingsItem(_ item: NSToolbarItem) {
        let title = localization.string("panel.window.settings", defaultValue: "设置")
        item.label = title
        item.toolTip = title
    }
}
