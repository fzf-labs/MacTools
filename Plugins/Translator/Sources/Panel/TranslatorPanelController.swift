import AppKit
import Combine
import MacToolsPluginKit
import SwiftUI

@MainActor
final class TranslatorPanelController: TranslatorPanelControlling {
    private static let defaultPanelWidth: CGFloat = 520
    private static let initialHeight: CGFloat = 192
    private static let maximumHeight: CGFloat = 760
    private static let preferencesSize = NSSize(width: 760, height: 560)
    private static let screenPadding: CGFloat = 16

    private var panelWindow: TranslatorPanelWindow?
    private var lastFrame: NSRect?
    private var presentedQueryID: UUID?
    private let preferencesNavigation = PluginWindowPageNavigation()
    private let model = TranslatorPanelModel()
    private let localization: PluginLocalization
    private var localeSubscription: AnyCancellable?
    private var navigationSubscription: AnyCancellable?
    private var panelWidth = TranslatorPanelController.defaultPanelWidth
    private var contentHeight = TranslatorPanelController.initialHeight

    var onAction: ((TranslatorPanelAction) -> Void)?

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
        localeSubscription = PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPanelLocalization() }
        }
        navigationSubscription = preferencesNavigation.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.resizeVisiblePanel() }
        }
    }

    func show(snapshot: TranslatorPanelSnapshot) {
        model.snapshot = snapshot
        let panel = panelWindow ?? makePanel()
        panelWindow = panel
        // Results from the current query can arrive after the user minimizes the window.
        guard !panel.isMiniaturized || snapshot.queryID != presentedQueryID else { return }
        presentedQueryID = snapshot.queryID
        refreshPanelLocalization()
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

        preferencesNavigation.showWorkspace()
        lastFrame = panelWindow.frame
        panelWindow.withoutFocusLossDismissal {
            panelWindow.close()
        }
    }

    func preferencesLeaveAction() -> (() -> Void)? {
        guard preferencesNavigation.isShowingPreferences else { return nil }
        return { [weak self] in self?.dismissPreferences() }
    }

    func dismissPreferences() {
        preferencesNavigation.showWorkspace()
        resizeVisiblePanel()
    }

    func openPluginPreferencesNavigation() -> PluginWindowPageNavigation? {
        guard let panelWindow, panelWindow.isVisible else { return nil }
        if !preferencesNavigation.isShowingPreferences {
            panelWindow.makeFirstResponder(nil)
            if !panelWindow.isZoomed, let visibleFrame = panelWindow.screen?.visibleFrame {
                let size = frameSize(for: Self.preferencesSize, in: panelWindow)
                var frame = panelWindow.frame
                frame.origin.y += max(0, visibleFrame.midY + size.height / 2 - frame.maxY)
                panelWindow.setFrame(clampedFrame(frame, size: size, within: visibleFrame), display: true)
            }
        }
        PluginPanelPresentation.present(panelWindow)
        return preferencesNavigation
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

        let rootView = TranslatorPanelHostView(model: model, localization: localization, onHeightChange: { [weak self] height in
            guard let self, height.isFinite, height > 0 else { return }
            let height = min(height.rounded(.up), Self.maximumHeight)
            guard height != contentHeight else { return }
            contentHeight = height
            DispatchQueue.main.async { [weak self] in self?.resizeVisiblePanel() }
        }) { [weak self] action in
            guard let self else { return }
            if action == .togglePin, let panelWindow {
                panelWindow.isPinned.toggle()
                model.isPinned = panelWindow.isPinned
            } else {
                onAction?(action)
            }
        }
        panel.preferencesNavigation = preferencesNavigation
        let hostingView = NSHostingView(rootView: preferencesNavigation.pages { rootView }
            .background {
                PluginPaletteSurface(reducesTransparency: false)
                    .ignoresSafeArea(edges: .top)
            })
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        if let visibleFrame = (panel.screen ?? NSScreen.main)?.visibleFrame {
            let size = frameSize(for: size, in: panel)
            let initialFrame = lastFrame ?? NSRect(
                x: visibleFrame.maxX - size.width - Self.screenPadding,
                y: visibleFrame.maxY - size.height - Self.screenPadding,
                width: size.width, height: size.height
            )
            panel.setFrame(clampedFrame(initialFrame, size: size, within: visibleFrame), display: true)
        }
        return panel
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
              let visibleFrame = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let contentSize = preferencesNavigation.isShowingPreferences ? Self.preferencesSize : translationSize
        let size = frameSize(for: contentSize, in: panel)
        let frame = clampedFrame(panel.frame, size: size, within: visibleFrame)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    private func frameSize(for contentSize: NSSize, in panel: NSPanel) -> NSSize {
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
