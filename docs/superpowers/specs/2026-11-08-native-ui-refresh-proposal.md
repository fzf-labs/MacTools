# MacTools Native UI Refresh Proposal

Date: 2026-11-08  
Status: Implemented comparison and shared UI foundation; native visual acceptance pending  
Scope: Menu-bar panel and the plugin cards inside it, then plugin work windows, then floating palettes and settings

## 1. The look

MacTools should look like a small, precise macOS instrument: a quiet glass edge, a stable page of information, and controls that feel like the system. Plugins use that same page. A temperature card, a cleanup window, and a settings form differ in density, and they share the same materials, type, and feedback.

The beauty comes from one silhouette per surface, readable content, and consistent light and motion. It does not come from coating every card in glass, and it does not come from a separate theme per plugin.

Plugin UI uses the following surfaces. Each one gets the look through the shared layer it already uses:

| Place | What the user sees | How it becomes consistent |
| --- | --- | --- |
| Menu-bar panel | Plugin rows, icon controls, and widgets | Host renderers and `PluginComponentCardBackground` |
| Work window | Disk Clean, Wallpaper, Programming tools, and other windows using `PluginWorkspaceWindowPresenter` | One shared page inside the existing `PluginWorkspaceWindow` |
| Floating task panel | Clipboard History, Window Switcher, and their companion panels | Shared visual roles within their existing panel containers and presentation contracts |
| Settings | Plugin preferences | The host form and `PluginSettingsTheme` |
| Short overlay | Screenshot controls, choosers, and HUDs | The existing glass shell, with readable content on top |

The first prototype is the menu-bar panel at its real size, about 316 points wide, filled with the plugins that are actually installed there. An empty chrome frame is not a reviewable result. Work windows are the next prototype, because they are the plugins the panel does not draw.

The code implements the comparison and shared UI foundation below. On 2026-11-09 the polished solid panel became the default at the user's request. Stored color themes remain unchanged; native glass remains a separate comparison variant requiring visual acceptance.

## 2. Why the panel looks flat today

Two layers paint the same theme color, so the popover reads as one solid slab.

| Layer | Where | What it paints |
| --- | --- | --- |
| Popover shell | `MenuBarPanelBackgroundView` in [MenuBarPanelPresenter.swift](../../../Sources/App/MenuBarPanelPresenter.swift) | The whole popover, including the attachment arrow. `isOpaque` is true. `popover.hasFullSizeContent` exists so this fill continues into the arrow. |
| Content fill | `MenuBarUnifiedPanelContent` in the same file | `theme.surfaces.panel` behind the header and widgets, inside the safe area. |

The hosted SwiftUI view is pinned to the popover safe area, about 13 points in from the edge. That margin is already there. It is invisible because it uses the same color as the page.

System-default cards are not solid plates. [PluginComponentTheme.swift](../../../Sources/MacToolsPluginKit/PluginComponentTheme.swift) tints them about 5% black or 7% white and states that the host supplies an opaque window background. A full-bleed glass page would show the wallpaper through every reading. Custom themes are the opposite: `base00` and the card colors in [MenuBarPanelThemeStyle.swift](../../../Sources/App/MenuBarPanelThemeStyle.swift) are solid theme colors.

Command Palette, Window Switcher, and Screenshot already use `NSGlassEffectView` on macOS 26, with different fallbacks. Those differences are listed in section 8. They are not a reason to invent a new renderer.

## 3. Material stack

Use two layers. Do not blend them into one effect.

### Outer shell

The shell is the existing popover margin and arrow.

- macOS 26 and later, system appearance, transparency allowed: `NSGlassEffectView`, regular style, no theme tint.
- macOS 14 and 15, same conditions: `NSVisualEffectView` with popover material and behind-window blending. This is the designed look on the supported floor, not a broken glass effect.
- Reduce Transparency, or any explicit solid choice: one opaque semantic fill. The shell and the page become the same surface so there is no fake glass rim.
- Increase Contrast keeps the glass or material shell. Strengthen the boundary between the rim and the page, as the palette already strengthens its strokes. Do not treat Increase Contrast as a solid fallback.
- The shell does not sample wallpaper in custom drawing, and it does not use a blur shader.

### Content surface

The page inside the safe area stays a readable surface.

- System default: the current semantic panel color, `windowBackgroundColor`, or a successor that keeps the existing card tints legible.
- Widgets, charts, and text sit on this surface. Cards stay subtle tonal fills. They do not become nested glass.
- Custom themes keep today's full-bleed theme color across the shell and the page, including the arrow. A neutral glass rim around a chosen palette fights the theme. Theme storage does not change in the prototype.

The rim is whatever margin the popover already insets. The first material comparison does not add padding to make the rim thicker or move widgets between the polished solid and glass variants. If the rim looks heavy or too thin, evaluate an inset adjustment separately. Keep both variants' content geometry identical and review the arrow again so an inset change cannot be mistaken for a material improvement.

## 4. Panel composition

Keep the current tabs, plugin entries, layout editing, and widget placement. Change how the chrome and the readings are separated.

**Header.** One quiet row: panel tabs, then the existing accessory actions. The selected tab is a soft fill using the theme selection color. Accessories use hover and press fills only, matching `PluginPaletteToolbarControlStyle`. The header does not grow into a toolbar and does not gain a second title.

**Page.** The header, the widget list, and the editing bar share one content surface. Groups separate by spacing first. A card exists only where a widget is its own object. Do not put a card inside a card, and do not add a border that repeats the card fill.

**Readings.** One primary number in a group uses `PluginTypography.metric` or `prominentMetric` through `PluginMetricValue`. The unit is secondary. Related numbers keep a stable column. Supplementary text uses `detail` or `caption` and the theme's secondary text color. Remove a repeated description before shrinking type. Ordinary text stays at least 10 points.

**Color.** Chrome, fills, and separators stay neutral. Accent marks the selected tab, focus, and a primary action. Status colors mark real success, warning, and failure. Chart thresholds, calendar colors, and brand colors stay with their features.

**Motion.** Opening may fade and settle. Use the current hover slide only if a side-by-side recording shows it still feels native. Selection and hover use a short ease, on the order of the palette's existing 0.1 second. Changing numbers do not animate and do not move neighboring controls. Reduce Motion removes presentation-only animation. A hidden panel does not keep animating.

## 5. Plugins

### Cards and rows in the panel

Dashboard widgets are the plugin. System Status, Device Battery, Power Status, Activity Bar, and the other cards already draw `PluginComponentCardBackground` and read `pluginComponentTheme`. The host draws feature rows and icon controls. Improving those shared pieces changes every plugin that uses them.

The shared card radius is already `PluginPanelWidgetLayoutMetrics.cardCornerRadius` (12). Device Battery, Power Status, Calendar, Key Stats, and the other shared-token cards keep it. Two widgets still pass a literal radius: System Status dashboard uses 10, and Container Indicator uses 8. Point those at the shared radius. That cleanup is not the main visual gap. The card fill stays the subtle theme tint on the content surface. Text and series colors come from the theme. A widget may keep a domain color for a threshold, a calendar, or a brand mark.

The implementation uses `PluginPanelCardBackground(legacyCornerRadius:)` for those exceptions. It retains 10 and 8 respectively in A and adopts the shared radius in B/C. Outside an explicitly polished host environment, the original silhouette remains intact, including System Status HUD cards.

The first prototype reviews the panel with its real widgets and rows. A plugin that paints its own solid background or a private font is listed and corrected in that same pass when the correction is a shared token. A chart or custom layout stays in the plugin, using the shared type and color roles.

### Work windows

`PluginWorkspaceWindow` in [PluginWorkspaceWindow.swift](../../../Sources/MacToolsPluginKit/PluginWorkspaceWindow.swift) is a normal titled, resizable window. The system draws its titlebar. On macOS 26 that titlebar already follows the system glass. The plugin supplies an unstyled page. Many pages then paint `windowBackgroundColor` across the whole view, and a few add a local material. That is why two plugins can feel like two apps.

The work window uses the system window, then one shared page:

- The page background is the semantic window background. Do not cover the titlebar with a second material.
- Margins, section headers, and row spacing come from `PluginSettingsTheme.Spacing` and `PluginTypography`.
- A list uses one row style: icon, title, secondary line, trailing value or action. Selection and hover match the palette row.
- An editor, log, or preview sits in a recessed inset. The surrounding page stays quiet.
- Toolbars use native toolbar items or the existing small bordered buttons. Do not build a glass toolbar inside the page.

A sidebar, when the task needs one, uses the system sidebar. The detail column stays the readable page. Captured images, code, and folder colors keep their own content colors.

Build the page once in PluginKit when the first work window needs it. The second window must use that same type, which is the check that it is shared. Record the minimum host. Do not raise the plugin ABI. Plugins that already have a correct native list can adopt the spacing and row style without replacing their data or actions.

The first two windows are Disk Clean and one Programming tool that already use `PluginWorkspaceWindowPresenter`. They exercise a review interface and an editor with fields. After the shared page is accepted on those two, other windows using the same presenter can adopt it. They do not invent a new radius, font, or material.

Clipboard History is a separate floating task panel. [ClipboardHistoryPanel.swift](../../../Plugins/ClipboardHistory/Sources/ClipboardHistoryPanel.swift) creates its own `NSPanel`, with dedicated focus, paste, placement, and lifecycle behavior. It is not a consumer of `PluginWorkspaceWindowPresenter` and must not be moved into the new work-window page as part of this pass. Review its main panel and companions in the floating-surface phase, preserving their material and interaction contracts.

### Settings and short overlays

Plugin preference pages are host forms. They pick up the settings pass in section 7. A custom section follows Fan Control and does not draw another outer card.

Screenshot controls, confirmation choosers, and HUDs stay short-lived shells. Content on them stays readable. They do not gain a work-window page, and the menu-bar shell does not gain their tint.

## 6. First prototype

Keep three internal comparison variants of the menu-bar panel, with the installed plugin rows and widgets still in them. B is now the default; A remains available as the original baseline and C remains the glass comparison.

| Variant | Content treatment | Outer shell | What the comparison establishes |
| --- | --- | --- | --- |
| A: Current baseline | Current typography, cards, and grouping | Current solid theme background | Reference for the overall change |
| B: Native polish | Proposed typography, cards, and grouping | Solid theme background | A versus B isolates the content and hierarchy improvements |
| C: Selective glass | Exactly the same content treatment and geometry as B | Proposed system-following glass or older-system material shell | B versus C isolates the material change |

Use the same plugins, panel size, widget order, expansion state, and scroll position. Keep B and C identical in typography, spacing, card radii, content-surface bounds, and animation settings. Use comparable data states so changing readings do not dominate the comparison. Include at least one live reading, one chart or list widget, and one feature row. Review the following scenes:

1. System default, light and dark, on a plain desktop and on a bright photograph.
2. The same scenes with Reduce Transparency, and separately with Increase Contrast. Reduce Transparency is one solid surface. Increase Contrast keeps the shell and shows a stronger rim.
3. One saved custom theme, unchanged. B and C must use the same full-bleed solid theme colors in this scene; C must not add glass around a custom theme.
4. The macOS 14/15 material shell if that OS is available. Record it as open work if the machine cannot show it.

Judge four things before any other surface changes:

- The arrow, the rim, and the page read as one popover, with one shadow and no clipped corner.
- Primary readings stay readable on the photograph.
- At the same panel size, the same information is still visible.
- Opening the panel does not activate the app. The hover anchor remains a nonactivating panel.

Judge the content improvements with A versus B: neighboring cards share one radius and one content inset, primary numbers line up, and a widget's own chart or list is still recognizable. Then judge B versus C for readability, silhouette, interaction, and rendering cost. Prefer C only if the material comparison supports it. If glass adds no clear benefit or fails the popover checks, B remains the candidate for release once its own acceptance checks pass. Record the two comparison outcomes separately.

## 7. What follows, only after the panel is accepted

**Work windows.** Apply section 5 to Disk Clean and the selected Programming tool. Review them side by side in light and dark. Accept the shared page before any third work window changes.

**Command Palette.** Keep `PluginPaletteSurface`, the search header, selection contrast, input method behavior, and the single content shadow documented in [palette-appearance.md](../../plugins/palette-appearance.md). Bring result title, subtitle, icon, and shortcut hint into the same rhythm as the panel. Change a shared control only when the panel and the palette disagree on the same role.

**Other floating plugins.** Review Clipboard History's main panel and companions, and Window Switcher, for selection, hover, and shortcut hints that should share the accepted rhythm. Keep their layouts, materials, focus and paste behavior, drag handles, resizing, and previews. Do not migrate Clipboard History to the work-window page or replace Window Switcher's AppKit surface with the SwiftUI palette view.

**Settings.** Keep the split view, grouped forms, and host-owned headers. Plugin preference pages ride that pass. Use Fan Control's custom section as the baseline. Work is limited to a repeated description, a drifting column, or a nested card that hides the native form.

The remaining work windows using `PluginWorkspaceWindowPresenter` can adopt the accepted page after those two windows. Floating task panels retain their existing containers and share appropriate visual roles instead.

## 8. Existing glass, left in place

| Surface | Keep |
| --- | --- |
| Shared floating panels | [PluginPaletteComponents.swift](../../../Sources/MacToolsPluginKit/PluginPaletteComponents.swift): regular glass on macOS 26, `.regularMaterial` before that, solid `windowBackgroundColor` when Reduce Transparency or Solid is on. No tint. Content stays outside the backdrop so dragging and typing still hit the content view. |
| Window Switcher | [WindowSwitcherPaletteSurface.swift](../../../Plugins/WindowSwitcher/Sources/WindowSwitcherPaletteSurface.swift): its own glass view. Older systems use popover material. Reduce Transparency is AppKit's responsibility on the glass path. Do not unify this until a screenshot shows a real mismatch. |
| Screenshot controls | [Glass.swift](../../../Sources/PluginSupport/ScreenCapture/Glass.swift) provides task chrome, including tint. Keep the menu-bar shell on its own theme. |

The panel shell is host-local. It should not call `PluginFloatingPanelSurface`. That view clips to a rounded rectangle or capsule, reads the palette appearance preference, and cannot draw a popover arrow.

## 9. Boundaries

- Do not change plugin identity, item placement, actions, shortcuts, or saved window frames.
- Do not retint stored themes or add a panel-material preference during the prototype.
- Keep the popover shell in the host. Do not route it through `PluginFloatingPanelSurface`.
- Add the shared work-window page in PluginKit when the first work window needs it. The second window uses that type. Record its minimum host, and do not raise the plugin ABI or edit released catalogs.
- Keep Clipboard History and other specialized floating panels outside that work-window migration. Preserve their presentation and interaction contracts.
- Follow macOS and Solid remain the floating-palette preference. The panel does not gain that switch in the first prototype.
- Permission prompts, confirmations, and feature safety behavior stay as they are.
- New product copy stays short Chinese, with the localization catalog updated when copy changes.

## 10. Acceptance

Review the scenes in section 6. Also exercise opening, Escape dismissal, tab switching, layout editing, typing in any field the panel opens, and reopening on a second display. For the two work windows, check search, selection, scrolling, and the settings page inside the window.

For the shell, compare B and C under equivalent Release build conditions: panel closed, panel open, and panel open while readings update. Evaluate any open-animation change separately with the same shell and content in both runs. Record the OS, hardware, appearance, workload, and whether a hidden panel still spends time drawing. Use Instruments if those observations show extra work that needs investigation.

Automated tests do not lock colors, radii, or spacing. Start with the smallest existing test class if dismissal, sizing, or theme selection behavior changes. Validate host presentation compilation with `make build`.

For shared work-page or other PluginKit changes, record new public API in the minimum-host compatibility inventory and align each adopting plugin's `minHostVersion` with the first released host containing it. Run `make script-tests` when a plugin newly consumes public PluginKit API. Before pushing any cross-module or PluginKit change, run `make ci`, including the required script and compatibility checks. A host build or focused XCTest does not replace that check.

Record user-visible changes in concise English fragments under `changes/unreleased/`, using the affected release channel. Host-only changes use `release: app`; plugin-package changes use `release: plugin`. If a change affects both channels, write one fragment for each with distinct descriptions of the host and plugin impact. Run `make validate-changelog` whenever those fragments change, before committing or pushing. Update the affected plugin contracts and contribution guidance when integration rules or public APIs change.

## 11. Decisions still open

1. B's solid shell and hierarchy improvements are enabled by default at the user's request. Any future promotion of C still needs a separate material comparison, including matched content geometry for rim-inset adjustments.
2. Whether a future release lets a custom theme opt into the glass rim. The default in this proposal is no.
3. Whether the panel ever shares the palette's Follow macOS / Solid preference. Not in the first prototype.
4. Which Window Switcher accessibility difference is worth a shared fix, after both surfaces are seen on the same desktop.

## 12. Contracts

- [Repository agent instructions](../../../AGENTS.md)
- [Visual and interaction design](../../plugins/development-guidelines.md#visual-and-interaction-design)
- [Floating palette appearance](../../plugins/palette-appearance.md)
- [Typography](../../plugins/typography.md)
- [Plugin surfaces](../../plugins/plugin-surfaces.md)
- [Plugin settings](../../plugins/plugin-settings.md)
- [Global panel presentation](../../plugins/global-panel-presentation.md)
- [Presentation performance](../../plugins/presentation-performance.md)
- [Apple: Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass)

## 13. Implementation and local comparison

| Area | Implemented behavior |
| --- | --- |
| Comparison policy | A selects current content and solid material. B selects polished content and solid material. C selects exactly B's content with the system-following shell. |
| Main panel | B/C share rounded readable content, shared card geometry, quieter tab and accessory chrome, regular-weight feature titles, and consistent title/description spacing. Item frames and saved placement remain host-owned. |
| Accessibility | Reduce Transparency preserves solid material. Increase Contrast strengthens the content boundary. Hover presentation and selection transitions honor Reduce Motion. |
| Work windows | Every existing `PluginWorkspaceWindowPresenter` consumer receives `PluginWorkspacePage`. The wrapper owns background and default text/control roles, without adding another padding or scrolling layer. |
| Reference windows | Disk Clean uses a native sidebar label; Programming's shared input/result panes use the same section and editable-inset components. Existing split views and action lifetimes stay intact. |
| Palettes | Command Palette adopts shared title/description rhythm and reduced-motion scrolling. Clipboard keeps its quiet selection and paste behavior, sharing neutral hover colors. Window Switcher keeps native table selection and uses the shared row spacing roles. |
| Settings | Existing native forms, themes, and headers remain the baseline. Long descriptions truncate at the end with their full text available through help. |
| Compatibility | Additive APIs target the unreleased 2.2.1 host line, following the latest local app tag v2.2.0. System Status and Container Indicator declare 2.2.1 because they consume the new comparison-aware card wrapper. PluginKit remains v7. |

Build and sync the current checkout using `make run`. Quit the development app normally before launching a comparison; an already running process does not reread launch arguments. Foundation's argument domain selects a variant for that process without changing the persisted preference:

```sh
open "$HOME/Applications/MacTools Dev.app" --args -MenuBarPanelPresentationVariant current
```

Repeat after quitting with `polished` for B or `glass` for C. Launch normally to use the stored preference, whose fallback is now `polished`. Explicitly stored comparison choices remain honored. Keep the same layout and data context throughout the comparison. This internal switch is not a new product preference.

The new shared components and the baseline split are implemented, with polished solid content enabled by default. The glass arrow/refraction/shadow appearance, real desktop performance, older-system material, and multi-display native interaction still require the manual acceptance in sections 6 and 10. Passing model or compatibility tests does not close these visual checks or promote the glass variant automatically.

The [implementation evidence](../evidence/2026-11-09-native-ui-refresh/README.md) records light/dark shared-component renders, the successful CI run, and the limits of that verification.
