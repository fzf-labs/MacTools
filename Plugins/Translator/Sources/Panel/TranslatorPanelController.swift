import AppKit
import Combine
import MacToolsPluginKit
import SwiftUI

@MainActor
final class TranslatorPanelController: TranslatorPanelControlling {
    private static let defaultPanelWidth: CGFloat = 520
    private static let initialHeight: CGFloat = 192
    private static let maximumHeight: CGFloat = 760
    private static let screenPadding: CGFloat = 16

    private var panelWindow: TranslatorPanelWindow?
    private var framesByScreen: [UInt32: NSRect] = [:]
    private var placementScreenID: UInt32?
    private var presentedQueryID: UUID?
    private let model = TranslatorPanelModel()
    private let localization: PluginLocalization
    private var localeSubscription: AnyCancellable?
    private var panelWidth = TranslatorPanelController.defaultPanelWidth
    private var contentHeight = TranslatorPanelController.initialHeight

    var onAction: ((TranslatorPanelAction) -> Void)?

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
        localeSubscription = PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPanelLocalization() }
        }
    }

    func show(snapshot: TranslatorPanelSnapshot) {
        model.snapshot = snapshot
        let panel = panelWindow ?? makePanel()
        panelWindow = panel
        // Results from the current query can arrive after the user minimizes the window.
        guard !panel.isMiniaturized || snapshot.queryID != presentedQueryID else { return }
        // A new invocation moves the window even when it is already visible on another display.
        // Later snapshots of the same query only resize, so a result update cannot pull it back.
        let isNewPresentation = !panel.isVisible || snapshot.queryID != presentedQueryID
        presentedQueryID = snapshot.queryID
        refreshPanelLocalization()
        if isNewPresentation {
            placeOnPointerScreen(panel)
        }
        resizeVisiblePanel(includingHidden: true)

        PluginPresentationSafety.prepareForWindowOrdering(panel)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.orderFrontRegardless()

        // Keep the panel non-key while capturing so the frontmost app keeps keyboard focus
        // for AX selection and simulated Cmd-C. Result states become key to support buttons,
        // text selection, and Esc close without activating the whole app.
        if snapshot.phase != .capturing {
            panel.makeKey()
        }
    }

    func update(snapshot: TranslatorPanelSnapshot) {
        model.snapshot = snapshot
    }

    func close() {
        guard let panelWindow else { return }

        rememberFrame(of: panelWindow)
        panelWindow.withoutFocusLossDismissal {
            panelWindow.close()
        }
    }

    private func makePanel() -> TranslatorPanelWindow {
        let size = translationSize
        let panel = TranslatorPanelWindow(size: size)
        panel.onCloseRequest = { [weak self] in
            self?.onAction?(.close)
        }
        panel.onResizeEnd = { [weak self] width in
            guard let self else { return }
            panelWidth = width
            resizeVisiblePanel()
        }
        panel.onRestore = { [weak self] in self?.resizeVisiblePanel(includingHidden: true) }
        panel.onFrameChange = { [weak self] in self?.syncPlacementScreen() }

        let handleAction: (TranslatorPanelAction) -> Void = { [weak self] action in
            guard let self else { return }
            if action == .togglePin, let panelWindow {
                panelWindow.isPinned.toggle()
                model.isPinned = panelWindow.isPinned
            } else if action == .openSettings, let panelWindow {
                panelWindow.withoutFocusLossDismissal { onAction?(action) }
            } else {
                onAction?(action)
            }
        }
        let rootView = TranslatorPanelHostView(model: model, localization: localization, onHeightChange: { [weak self] height in
            guard let self, height.isFinite, height > 0 else { return }
            let height = min(height.rounded(.up), Self.maximumHeight)
            guard height != contentHeight else { return }
            contentHeight = height
            DispatchQueue.main.async { [weak self] in self?.resizeVisiblePanel() }
        }, onAction: handleAction)
        let hostingView = NSHostingView(rootView: rootView
            .background {
                PluginPaletteSurface(reducesTransparency: false)
                    .ignoresSafeArea(edges: .top)
            })
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        let titlebarView = NSHostingView(rootView: TranslatorPanelTitlebar(
            model: model, localization: localization, onAction: handleAction
        ))
        titlebarView.frame.size = titlebarView.fittingSize
        titlebarView.sizingOptions = []
        let titlebarAccessory = NSTitlebarAccessoryViewController()
        titlebarAccessory.layoutAttribute = .right
        titlebarAccessory.view = titlebarView
        panel.addTitlebarAccessoryViewController(titlebarAccessory)
        return panel
    }

    /// Moves the panel onto the display under the pointer and keeps later resizes on that display.
    private func placeOnPointerScreen(_ panel: NSWindow) {
        guard let screen = PluginWindowPlacement.screenUnderPointer() else { return }
        placementScreenID = PluginWindowPlacement.displayID(of: screen)
        let remembered = placementScreenID.flatMap { framesByScreen[$0] }
        let size = frameSize(for: translationSize, in: panel)
        panel.setFrame(
            PluginWindowPlacement.frame(
                size: size,
                anchor: .topTrailing(Self.screenPadding),
                remembered: remembered,
                on: screen
            ),
            display: true
        )
    }

    private func syncPlacementScreen() {
        guard let panelWindow,
              let screen = PluginWindowPlacement.screen(intersecting: panelWindow.frame),
              let displayID = PluginWindowPlacement.displayID(of: screen) else { return }
        placementScreenID = displayID
    }

    private func placementScreen() -> NSScreen? {
        if let placementScreenID,
           let screen = NSScreen.screens.first(where: { PluginWindowPlacement.displayID(of: $0) == placementScreenID }) {
            return screen
        }
        guard let panelWindow else { return nil }
        return PluginWindowPlacement.screen(intersecting: panelWindow.frame) ?? panelWindow.screen
    }

    private func rememberFrame(of panel: NSWindow) {
        let screen = panel.screen ?? PluginWindowPlacement.screen(intersecting: panel.frame)
        guard let screen, let displayID = PluginWindowPlacement.displayID(of: screen) else { return }
        framesByScreen[displayID] = panel.frame
    }

    private func refreshPanelLocalization() {
        guard let panelWindow else { return }
        panelWindow.title = localization.string("metadata.title", defaultValue: "翻译")
        panelWindow.setAccessibilityTitle(panelWindow.title)
    }

    private var translationSize: NSSize {
        NSSize(width: panelWidth, height: contentHeight)
    }

    private func resizeVisiblePanel(includingHidden: Bool = false) {
        guard let panel = panelWindow, !panel.inLiveResize, !panel.isZoomed, includingHidden || panel.isVisible,
              let visibleFrame = placementScreen()?.visibleFrame else { return }
        let size = frameSize(for: translationSize, in: panel)
        let frame = clampedFrame(panel.frame, size: size, within: visibleFrame)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    private func frameSize(for contentSize: NSSize, in panel: NSWindow) -> NSSize {
        let titlebarHeight = max(0, panel.frame.height - panel.contentLayoutRect.maxY)
        return NSSize(width: contentSize.width, height: contentSize.height + titlebarHeight)
    }

    private func clampedFrame(_ frame: NSRect, size desiredSize: NSSize, within visibleFrame: NSRect) -> NSRect {
        let bounds = visibleFrame.insetBy(dx: Self.screenPadding, dy: Self.screenPadding)
        let size = NSSize(width: min(desiredSize.width, bounds.width), height: min(desiredSize.height, bounds.height))
        let x = min(max(frame.maxX, bounds.minX + size.width), bounds.maxX) - size.width
        let y = min(max(frame.maxY, bounds.minY + size.height), bounds.maxY) - size.height
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}
