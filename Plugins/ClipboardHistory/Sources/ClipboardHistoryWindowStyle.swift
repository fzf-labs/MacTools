import MacToolsPluginKit
import SwiftUI

enum ClipboardHistoryWindowContent {
    @MainActor
    static func makeHostingView<Content: View>(rootView: Content) -> ClipboardHistoryHostingContainer<Content> {
        ClipboardHistoryHostingContainer(rootView: rootView)
    }
}

/// A plain AppKit content view keeps SwiftUI's top-level window sizing behavior
/// out of the panel. The hosting view follows the user's frame, never vice versa.
@MainActor
final class ClipboardHistoryHostingContainer<Content: View>: NSView {
    let hostingView: NSHostingView<Content>

    init(rootView: Content) {
        hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        hostingView.frame = bounds
    }
}

/// Clipboard History's companion palettes use the host's system-managed surface.
struct ClipboardHistoryWindowSurface: View {
    enum Role {
        case actions
        case queue
    }

    let role: Role
    let reducesTransparency: Bool

    var body: some View {
        PluginPaletteSurface(reducesTransparency: reducesTransparency)
    }
}
