import AppKit
import SwiftUI

/// A plugin whose task UI lives in its own window instead of inside Settings.
///
/// The host presents this window for Launcher workspace entries and menu-bar
/// actions. Plugin preferences use a form and the shared in-window navigation;
/// the host hides the legacy "Open Window" settings row.
///
/// This is an additive optional protocol: plugins that do not host task UI need
/// no change. Adopting plugins raise `minHostVersion` to the first host that
/// ships it.
@MainActor
public protocol PluginWorkspaceWindowPresenting: AnyObject {
    func presentPluginWorkspaceWindow()
    func closePluginWorkspaceWindow()
}

/// Opens or raises the plugin's work surface for in-window preferences.
@MainActor
public protocol PluginPreferencesPagePresenting: AnyObject {
    func openPluginPreferencesNavigation() -> PluginWindowPageNavigation?
}

/// Keeps the work view mounted while a settings page is visible.
@MainActor
public final class PluginWindowPageNavigation: ObservableObject {
    @Published fileprivate var preferences: AnyView?

    public init() {}

    public var isShowingPreferences: Bool { preferences != nil }

    public func showPreferences(_ page: AnyView) {
        preferences = page
    }

    public func showWorkspace() {
        guard preferences != nil else { return }
        preferences = nil
    }

    public func pages<Workspace: View>(@ViewBuilder workspace: () -> Workspace) -> some View {
        PluginWindowPages(navigation: self, workspace: workspace())
    }
}

private struct PluginWindowPages<Workspace: View>: View {
    @ObservedObject var navigation: PluginWindowPageNavigation
    let workspace: Workspace

    var body: some View {
        let showingPreferences = navigation.isShowingPreferences
        ZStack {
            workspace
                .opacity(showingPreferences ? 0 : 1)
                .allowsHitTesting(!showingPreferences)
                .disabled(showingPreferences)
                .accessibilityHidden(showingPreferences)

            navigation.preferences
        }
    }
}

/// Shared identifiers and the standard form page for a window plugin.
public enum PluginWorkspaceWindowControl {
    /// The `PluginSettingsRow.id` used by the "Open Window" row.
    public static let openID = "open-plugin-workspace-window"

    /// The `PluginSettingsSection.id` used by the "Open Window" section.
    public static let sectionID = "workspace-window"

    /// Builds the `form` page a window plugin returns from `settingsPage`.
    /// The three keys are resolved through the plugin's own localization table.
    public static func settingsPage(
        localization: PluginLocalization,
        description: String?
    ) -> PluginSettingsPage {
        let sectionTitle = localization.string(
            "settings.workspaceWindow.section",
            defaultValue: "Workspace Window"
        )
        let rowTitle = localization.string(
            "settings.workspaceWindow.title",
            defaultValue: "Open Window"
        )
        return PluginSettingsPage.form(
            description: description,
            sections: [
                PluginSettingsSection(
                    id: sectionID,
                    title: sectionTitle,
                    systemImage: "macwindow",
                    rows: [
                        PluginSettingsRow(
                            id: openID,
                            title: rowTitle,
                            description: localization.string(
                                "settings.workspaceWindow.description",
                                defaultValue: "Open the plugin workspace in a separate window."
                            ),
                            keywords: ["window", "workspace"],
                            control: .action(title: rowTitle, role: .prominent)
                        )
                    ]
                )
            ]
        )
    }
}

/// Owns one activating plugin window. Confirmation dialogs, search fields, and
/// authorization prompts need a normal window, so this intentionally does not
/// use the nonactivating command-panel style.
@MainActor
public final class PluginWorkspaceWindowPresenter {
    private let title: String
    private let contentSize: NSSize
    private let minimumSize: NSSize
    private let usesIntegratedToolbar: Bool
    private let makeContent: () -> AnyView
    private let onPresent: (() -> Void)?
    private let onClose: (() -> Void)?
    private var window: PluginWorkspaceWindow?
    private let navigation = PluginWindowPageNavigation()

    public init(
        title: String,
        contentSize: NSSize = NSSize(width: 960, height: 680),
        minimumSize: NSSize = NSSize(width: 760, height: 520),
        usesIntegratedToolbar: Bool = false,
        onPresent: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil,
        content: @escaping () -> AnyView
    ) {
        self.title = title
        self.contentSize = contentSize
        self.minimumSize = minimumSize
        self.usesIntegratedToolbar = usesIntegratedToolbar
        self.makeContent = content
        self.onPresent = onPresent
        self.onClose = onClose
    }

    public func present() {
        navigation.showWorkspace()
        presentWindow()
    }

    public func openPluginPreferencesNavigation() -> PluginWindowPageNavigation {
        presentWindow()
        if !navigation.isShowingPreferences {
            window?.makeFirstResponder(nil)
        }
        return navigation
    }

    private func presentWindow() {
        let isNew = window == nil
        let window = self.window ?? PluginWorkspaceWindow(
            title: title,
            contentSize: contentSize,
            minimumSize: minimumSize,
            usesIntegratedToolbar: usesIntegratedToolbar,
            content: AnyView(navigation.pages { makeContent() })
        )
        if isNew {
            window.onClose = { [weak self] in
                self?.window = nil
                self?.navigation.showWorkspace()
                self?.onClose?()
            }
            self.window = window
        }
        fit(window, centering: isNew)
        PluginPresentationSafety.prepareForWindowOrdering(window)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        onPresent?()
    }

    public func close() {
        window?.close()
    }

    private func fit(_ window: NSWindow, centering: Bool) {
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        let screen = (centering ? pointerScreen : window.screen) ?? pointerScreen ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }

        window.minSize = NSSize(
            width: min(minimumSize.width, visibleFrame.width),
            height: min(minimumSize.height, visibleFrame.height)
        )
        let frame = centering
            ? WindowSnapGeometry.defaultFrame(contentSize: window.frame.size, visibleFrame: visibleFrame)
            : WindowSnapGeometry.clampedFrame(window.frame, in: visibleFrame)
        if frame != window.frame { window.setFrame(frame, display: false) }
    }
}

private struct PluginWorkspaceContent: View {
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    let content: AnyView

    var body: some View {
        let locale = runtimeLocale.locale
        PluginWorkspacePage { content }
            .environment(\.locale, locale)
            .environment(
                \.layoutDirection,
                locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
            )
    }
}

@MainActor
private final class PluginWorkspaceWindow: NSWindow {
    var onClose: (() -> Void)?

    init(
        title: String,
        contentSize: NSSize,
        minimumSize: NSSize,
        usesIntegratedToolbar: Bool,
        content: AnyView
    ) {
        var styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        if usesIntegratedToolbar { styleMask.insert(.fullSizeContentView) }
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        self.title = title
        self.minSize = minimumSize
        if usesIntegratedToolbar {
            toolbarStyle = .unified
            titlebarAppearsTransparent = true
            titlebarSeparatorStyle = .none
        }
        isReleasedWhenClosed = false
        let hostingView = NSHostingView(rootView: PluginWorkspaceContent(content: content))
        hostingView.sizingOptions = []
        contentView = hostingView
    }

    override func close() {
        let callback = onClose
        onClose = nil
        super.close()
        callback?()
    }
}
