import SwiftUI

/// Content treatment is independent of the host's choice of outer material.
public enum PluginPanelContentStyle: Equatable, Sendable {
    case current
    case polished
}

private struct PluginPanelContentStyleKey: EnvironmentKey {
    static let defaultValue = PluginPanelContentStyle.current
}

public extension EnvironmentValues {
    var pluginPanelContentStyle: PluginPanelContentStyle {
        get { self[PluginPanelContentStyleKey.self] }
        set { self[PluginPanelContentStyleKey.self] = newValue }
    }
}

/// Preserves a widget's original silhouette in the comparison baseline while
/// adopting the shared card geometry in both polished host variants.
public struct PluginPanelCardBackground: View {
    @Environment(\.pluginPanelContentStyle) private var style
    private let legacyCornerRadius: CGFloat

    public init(legacyCornerRadius: CGFloat) {
        self.legacyCornerRadius = legacyCornerRadius
    }

    public var body: some View {
        PluginComponentCardBackground(cornerRadius: style == .current
            ? legacyCornerRadius : PluginPanelWidgetLayoutMetrics.cardCornerRadius)
    }
}
