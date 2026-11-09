# Plugin surfaces

Use this when deciding what a plugin should show. It records how plugins in this repository split their UI. The Settings rules below are the target of the [plugin settings refactor plan](../superpowers/plans/2026-11-04-plugin-settings-refactor.md); the [plugin settings contract](plugin-settings.md) also defines in-window preferences navigation. The [panel item API](panel-items.md), [settings rules](development-guidelines.md#visual-and-interaction-design), and [global panel contract](global-panel-presentation.md) still own the implementation details.

A plugin does not implement a fixed set of three screens. Pick one primary surface for the task, then add only the entry points that open or configure it.

## Where UI can live

| Place | Who owns the window | What the plugin supplies |
| --- | --- | --- |
| Menu-bar panels | Host. Left-click opens the dashboard. Right-click or Option-click opens the feature panel. Many plugins share each panel. | `panelItems`: a row, a widget, an icon control, or a combination. |
| Settings | Host plugin page and a preferences page when the plugin owns preferences. | `settingsPage`: nothing, or a declarative form. |
| Plugin window | The plugin. It creates the `NSPanel` or `NSWindow` and decides when it opens and closes. | The task UI itself. |

`initialPlacement` only suggests the dashboard or the feature panel the first time. Users can move items later. A plugin does not get a private menu-bar popup by adding a panel item.

## Menu-bar items

Declare items with `MacToolsPlugin.panelItems`. Read a cached snapshot. Do not scan or fetch inside the getter.

| Kind | Use it for | Usual first placement |
| --- | --- | --- |
| Row | A switch, button, slider, or a short set of actions. | Feature panel |
| Icon control | One button or toggle. Often the control that opens another surface. | Library, then the user or a companion row places it |
| Widget | A card the plugin draws itself: a chart, list, or preview. | Dashboard |

Clipboard uses a row plus an icon button, and both open its own window. Disk Clean uses a row that opens its own window. System Status, Calendar, and Device Battery put the reading on a dashboard widget.

## Settings

Return at most one `PluginSettingsPage`. Manifest values are `none` or `form`; `workspace` is a frozen legacy value that only installed old packages may still decode. The host draws the page title, icon, description, permissions, and function rows. The page the user sees is specified in [plugin settings](plugin-settings.md).

The host page holds common MacTools controls. Plugin preferences use the [settings page](plugin-settings.md#plugin-settings-page):

- **Plugin preferences.** Declare toggles and pickers with `PluginSettingsPage.form`. Use a custom section for a complex region, as in Fan Control. The host renders these controls in the plugin's settings page.
- **Work windows.** Task UI lives in a plugin-owned window (`PluginWorkspaceWindowPresenter`). The Launcher and plugin actions provide window entry points. The host hides the legacy Open Window row and lists that Launcher entry in Functions. A configuration-first window opens directly to its controls. New plugins do not return the retired `PluginSettingsPage.workspace`.

A plugin with functions, permissions, or options has a page, because shortcut and search-term editing lives there. The plugin may return `nil`; the host synthesizes the permission and function regions. With none of the three, there is no page.

## Plugin-owned windows

Create a window only when the task needs its own size, keyboard focus, or lifetime. Follow [global panel presentation](global-panel-presentation.md) for a nonactivating panel. These are the shapes already in the tree:

| Shape | Lifetime | Examples |
| --- | --- | --- |
| Workspace | Stays open while the user searches, reviews, or edits. | Clipboard History, Disk Clean, Translator, AI Assistant, Voice Control, Window Switcher, Launchpad |
| Session overlay | Covers the work area until the session ends. | Screenshot selection, Physical Clean Mode |
| Short chooser | Closes after one confirmation. | Quit Apps selection, Xcode Clean confirmation |
| HUD or mask | Feedback or a visual effect. Not the product UI. | Auto Input source HUD, clipboard privacy HUD, window-layout drag HUD, display brightness shade, screenshot pin |

The menu-bar item for these plugins is the launcher. Clipboard's history, search, and snippets live in `ClipboardHistoryPanel`, not in the feature panel and not in Settings.

### Shared work-window page

`PluginWorkspaceWindowPresenter` wraps its task and preference content in `PluginWorkspacePage`, which supplies a semantic window background, the shared body font, and small native controls. Lists, split views, and editors retain their own scrolling and insets; the page adds no outer padding or extra card. Existing presenter users receive this baseline without changing their window lifetime or navigation.

Use `PluginWorkspaceSectionHeader` for task sections, `PluginWorkspaceNavigationLabel` inside native sidebars, and `PluginWorkspaceEditorSurface` for editable insets. Disk Clean and Programming's input/result panes demonstrate these components. They require host 2.2.1. Retain content-specific fonts, syntax colors, native selection, and the plugin's existing data and actions.

Floating panels such as Clipboard History and Window Switcher keep their specialized containers and the [palette appearance contract](palette-appearance.md). They do not adopt the work-window page. A shared appearance does not require replacing their focus, paste, or dismissal behavior.

Action Grid and Notch Hover are different: the host presents the shared panel near the pointer, so neither plugin owns that window. Action Grid's grid editor now runs in its own plugin window, opened from its settings row.

## Pick one primary surface

| The task is… | Primary surface | Menu bar | Settings | Examples |
| --- | --- | --- | --- | --- |
| A switch or one action | Feature-panel row, often with an icon button | That control is the product | Function row, plus options when present | Night Shift, Hide Notch, Stage Manager, Eject Disks |
| A live reading | Dashboard widget | The card is the product | Form for display and refresh options | System Status, Calendar, Device Battery, AI Usage |
| A review or manager | Plugin window | A row or icon that opens the window | Form for preferences and shortcuts | Homebrew, Storage Explorer, Wallpaper, Mac Settings |
| Search, capture, or a focused session | Plugin window of the matching shape | A row or icon that opens the window | Form for preferences and shortcuts | Clipboard, Disk Clean, Window Switcher, Launchpad, Translator, Screenshot, Quit Apps |
| Background behavior | No standing page | A switch or status, if the user needs one | Form for the rules | Middle Click, Trackpad Gestures, Dock Click to Minimize, Keep Awake, Window Layouts |

A plugin can combine a small menu-bar control with its primary surface. It should not promote every column in this table into a separate page.

## Optional capabilities

These are not extra screens. Add one only when the feature needs it.

- **Commands.** `PluginActionProviding` exposes the task to the command palette, shortcuts, and automation. Clipboard's open action shows its window. Disk Clean's scan action opens its window and starts a scan.
- **Permissions and shortcuts.** Declare `permissionRequirements` and `shortcutDefinitions`. The host registers them and renders the cards.
- **Another status item.** AI Usage, Duo Status, and System Status can show their own menu-bar icon. That icon is not the shared dashboard or feature panel.
- **Background work.** Start it in `activate(context:)` and stop it in `deactivate(reason:)`. Opening a panel is not activation.

## Clipboard and Disk Clean

Clipboard is a window plugin:

- The feature-panel row and dashboard icon open the window.
- `ClipboardHistoryPanel` owns history, search, and snippets.
- Settings is a form for preferences and shortcuts.

Disk Clean is a window plugin:

- The feature-panel row opens `DiskCleanWorkspaceWindow`.
- That window hosts `DiskCleanWorkspaceView`: junk cleanup, app uninstall, installers, project cleanup, and records.
- The scan action opens the same window and starts a scan.
- Settings is a form. It keeps the Full Disk Access card and a button that opens the window. Deletion mode stays in the window's Settings & Records section.

## Planning checklist

1. Name the primary surface: row, dashboard card, or one plugin-window shape.
2. Decide what the menu-bar item does: perform the action, or open the primary surface.
3. Declare plugin preferences in a form and expose Settings on the work surface. Keep task controls in the work window.
4. Add commands, permissions, shortcuts, or a private status item only for a behavior the primary surface does not already cover.
5. Keep business state in the plugin model. Call `onStateChange` after it changes. Panel getters and view factories read the current snapshot.
