import SwiftUI

/// The common readable page inside a titled plugin window. Full-window lists,
/// split views, and editors retain ownership of their scrolling and insets.
public struct PluginWorkspacePage<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .font(PluginTypography.body.font)
            .controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// A shared section label for task pages, without another page-level title.
public struct PluginWorkspaceSectionHeader: View {
    private let title: String
    private let systemImage: String?

    public init(_ title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    public var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: PluginSystemImage.resolvedName(systemImage))
            } else {
                Text(title)
            }
        }
        .font(PluginSettingsTheme.Typography.sectionTitle)
        .foregroundStyle(.secondary)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Native list selection owns the emphasis; the label adds no private tile or
/// selection background that could conflict with the surrounding sidebar.
public struct PluginWorkspaceNavigationLabel: View {
    private let title: String
    private let systemImage: String

    public init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    public var body: some View {
        Label(title, systemImage: PluginSystemImage.resolvedName(systemImage))
            .font(PluginTypography.body.font)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .help(title)
    }
}

/// A semantic editable inset. The caller retains native input, selection, code
/// fonts, and syntax colors; the surface only owns the field and its boundary.
public struct PluginWorkspaceEditorSurface: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field, style: .continuous)
        content
            .background(PluginSettingsTheme.Palette.fieldBackground, in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    contrast == .increased ? Color.primary : Color(nsColor: .separatorColor),
                    lineWidth: contrast == .increased ? 1.5 : 0.5
                )
                .allowsHitTesting(false)
            }
    }
}
