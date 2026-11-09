import AppKit
import MacToolsPluginKit
import SwiftUI

/// Internal comparison for the menu-bar panel. The shipped default is `.polished`.
///
/// Set `MenuBarPanelPresentationVariant` to `current` or `glass` to compare variants.
/// `.current` and `.polished` keep the solid theme shell. `.glass` uses a system glass
/// rim on macOS 26 and later, and popover material on earlier supported systems.
/// A custom theme or Reduce Transparency always keeps the solid shell.
enum MenuBarPanelPresentationVariant: String, Equatable, Sendable {
    case current
    case polished
    case glass

    static let userDefaultsKey = "MenuBarPanelPresentationVariant"
    static let defaultVariant = Self.polished

    var contentStyle: PluginPanelContentStyle {
        self == .current ? .current : .polished
    }

    static func stored(in userDefaults: UserDefaults = .standard) -> Self {
        guard
            let rawValue = userDefaults.string(forKey: userDefaultsKey),
            let variant = Self(rawValue: rawValue)
        else {
            return defaultVariant
        }
        return variant
    }

    func store(in userDefaults: UserDefaults = .standard) {
        userDefaults.set(rawValue, forKey: Self.userDefaultsKey)
    }
}

enum MenuBarPanelShell: Equatable, Sendable {
    case themeFill
    case nativeGlass
    case popoverMaterial
}

enum MenuBarPanelChromeResolver {
    static var supportsNativeGlass: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    /// Increase Contrast does not select a shell. It only strengthens the rim
    /// boundary when a translucent shell is already in use.
    static func shell(
        variant: MenuBarPanelPresentationVariant,
        usesCustomTheme: Bool,
        reducesTransparency: Bool,
        supportsNativeGlass: Bool
    ) -> MenuBarPanelShell {
        guard variant == .glass, !usesCustomTheme, !reducesTransparency else {
            return .themeFill
        }
        return supportsNativeGlass ? .nativeGlass : .popoverMaterial
    }

    static func strengthensContentBoundary(
        shell: MenuBarPanelShell,
        increasesContrast: Bool
    ) -> Bool {
        increasesContrast && shell != .themeFill
    }
}

extension View {
    func menuBarPanelPageSurface(style: PluginPanelContentStyle, color: Color) -> some View {
        background {
            if style == .polished {
                RoundedRectangle(cornerRadius: MenuBarPanelLayout.cornerRadius, style: .continuous)
                    .fill(color)
            } else {
                color
            }
        }
    }

    func menuBarPanelContentBoundary(isActive: Bool, color: Color) -> some View {
        overlay {
            if isActive {
                RoundedRectangle(cornerRadius: MenuBarPanelLayout.cornerRadius, style: .continuous)
                    .strokeBorder(color, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Matches the palette's quiet icon controls while retaining the panel's
/// semantic theme and compact hit target. Baseline labels draw their own hover.
struct MenuBarPanelAccessoryButtonStyle: ButtonStyle {
    @Environment(\.pluginPanelContentStyle) private var contentStyle
    @Environment(\.menuBarPanelTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: PluginPaletteMetrics.rowCornerRadius, style: .continuous)
        configuration.label
            .background {
                if contentStyle == .polished {
                    shape.fill(!isEnabled ? .clear : configuration.isPressed
                        ? theme.surfaces.selected : isHovered ? theme.surfaces.hover : .clear)
                }
            }
            .overlay {
                if contentStyle == .polished && contrast == .increased {
                    shape.strokeBorder(theme.text.primary.opacity(isEnabled ? 0.7 : 0.3), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: isHovered)
    }
}
