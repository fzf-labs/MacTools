# Plugin surfaces

Use this when deciding what a plugin should show. It records how plugins in this repository actually split their UI. The [panel item API](panel-items.md), [settings rules](development-guidelines.md#visual-and-interaction-design), and [global panel contract](global-panel-presentation.md) still own the implementation details.

A plugin does not implement a fixed set of three screens. Pick one primary surface for the task, then add only the entry points that open or configure it.

## Where UI can live

| Place | Who owns the window | What the plugin supplies |
| --- | --- | --- |
| Menu-bar panels | Host. Left-click opens the dashboard. Right-click or Option-click opens the feature panel. Many plugins share each panel. | `panelItems`: a row, a widget, an icon control, or a combination. |
| Settings | Host Settings window. One page per plugin. | `settingsPage`: nothing, a form, or one workspace. |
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

Return at most one `PluginSettingsPage`. Match `capabilities.settings` in `plugin.json`: `none`, `form`, or `workspace`. The host draws the page title, icon, description, permission cards, and shortcut cards. The page the user sees is specified in [plugin settings](plugin-settings.md).

Settings has one of two jobs:

- **Preferences.** `PluginSettingsPage.form`. Toggles, pickers, and shortcuts. A custom section is enough for one complex region, as in Fan Control. Clipboard, Screenshot, Keep Awake, and Window Switcher use this role.
- **The product.** `PluginSettingsPage.workspace`. Lists, review flows, and editors that need the settings content area. Homebrew, Storage Explorer, Wallpaper, Xcode Clean, Launch Control, Right Click, Input Remapping, Mac Settings, Saved Scripts, Zsh Config, Apple Shortcuts, System Data, IP Overview, and Cloudflare R2 use this role.

Do not put the product in a workspace and also build a second copy in a plugin window. If the window is the product, settings stays a form.

No settings page is normal for a one-step control. Lock Screen, Empty Trash, Night Shift, and Hide Notch leave `settingsPage` at the protocol default.

## Plugin-owned windows

Create a window only when the task needs its own size, keyboard focus, or lifetime. Follow [global panel presentation](global-panel-presentation.md) for a nonactivating panel. These are the shapes already in the tree:

| Shape | Lifetime | Examples |
| --- | --- | --- |
| Workspace | Stays open while the user searches, reviews, or edits. | Clipboard History, Disk Clean, Translator, AI Assistant, Voice Control, Window Switcher, Launchpad |
| Session overlay | Covers the work area until the session ends. | Screenshot selection, Physical Clean Mode |
| Short chooser | Closes after one confirmation. | Quit Apps selection, Xcode Clean confirmation |
| HUD or mask | Feedback or a visual effect. Not the product UI. | Auto Input source HUD, clipboard privacy HUD, window-layout drag HUD, display brightness shade, screenshot pin |

The menu-bar item for these plugins is the launcher. Clipboard's history, search, and snippets live in `ClipboardHistoryPanel`, not in the feature panel and not in Settings.

Action Grid is different: its settings workspace configures the grid, and the host presents the grid near the pointer. Notch Hover also asks the host to present the shared menu-bar panel. Neither plugin owns that window.

## Pick one primary surface

| The task is… | Primary surface | Menu bar | Settings | Examples |
| --- | --- | --- | --- | --- |
| A switch or one action | Feature-panel row, often with an icon button | That control is the product | Form only when there are options | Night Shift, Microphone Mute, Hide Notch, Empty Trash, Lock Screen, Stage Manager |
| A live reading | Dashboard widget | The card is the product | Form for display and refresh options | System Status, Calendar, Device Battery, AI Usage |
| A review or manager that can live inside Settings | Settings workspace | A row or icon that calls `requestSettingsPresentation` | The workspace is the product | Homebrew, Storage Explorer, Wallpaper, Mac Settings |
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

1. Name the primary surface: row, dashboard card, settings workspace, or one plugin-window shape.
2. Decide what the menu-bar item does: perform the action, or open the primary surface.
3. Choose settings: none, a preference form, or the product workspace. Use a workspace only when no plugin window holds the same UI.
4. Add commands, permissions, shortcuts, or a private status item only for a behavior the primary surface does not already cover.
5. Keep business state in the plugin model. Call `onStateChange` after it changes. Panel getters and view factories read the current snapshot.
