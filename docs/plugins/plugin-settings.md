# Plugin settings

Every installed plugin has one page in Settings. The page tells the user how to use that plugin. It uses the same three sections for a menu-bar switch, a plugin with its own window, and a plugin with extra options. Hide a section that has nothing to show. Do not hide the whole page.

The task itself stays on its own surface. A cleanup review, a clipboard history list, or a menu-bar switch stays where it already works. See [plugin surfaces](plugin-surfaces.md) for that choice. This page only manages the plugin.

Turning the whole plugin on or off, and uninstalling it, stay on the plugin list.

## Permissions

Show each system permission the plugin needs, and whether it is granted. Omit the section when the plugin needs none.

## Functions

One row for each thing the user can do. A plugin with one action has one row. A plugin with several actions has one row each. Turning a row off removes that action from the places below. The plugin stays installed, and its other rows stay available.

| Column | What the user sees |
| --- | --- |
| Function | The action name, such as Open Cleanup or Open History. |
| Enabled | Whether this action is available. |
| Shortcut | The shortcut for this action only. Empty when none is set. |
| Shown in | Menu bar, command palette, Action Grid, or shortcut only. One action can appear in more than one place. Do not split it into a row per place. |

The row is how the user learns what kind of plugin this is. A switch row shown in the menu bar is a menu-bar switch. A row named Open Cleanup opens the plugin window. Do not add a separate explanation of windows, switches, or settings.

This page does not choose what appears in the launcher. Launcher inclusion stays with the launcher.

## Plugin options

Show a value here only when it still applies after the window or panel closes. Disk Cleanup's deletion mode is this kind of option. Omit the section when the plugin has none.

Do not put the task UI here: review lists, history, scan logs, or a second copy of the plugin window.

## Examples

### Disk Cleanup

One function. The review window is not on this page.

| Function | Enabled | Shortcut | Shown in |
| --- | --- | --- | --- | --- |
| Open Cleanup | On | None | Menu bar, command palette |

Permissions: Full Disk Access.

Plugin options: deletion mode. App uninstall and suspected leftovers always use the Trash; say that on the option. Cleanup categories and records stay in the window.

### Clipboard

Several functions. Each row is independent.

| Function | Enabled | Shortcut | Shown in |
| --- | --- | --- | --- | --- |
| Open History | On | Its own shortcut | Menu bar |
| Paste Sequentially | On | Its own shortcut | Shortcut only |

Open History opens the clipboard window. Paste Sequentially pastes the queue without leaving that window open. Turning off Paste Sequentially leaves Open History in place.

Permissions: Accessibility, when the actions need it.

Plugin options: the existing history and snippet preferences. The history list stays in the window.

### Night Shift

A menu-bar switch. The page is still shown.

| Function | Enabled | Shortcut | Shown in |
| --- | --- | --- | --- | --- |
| Night Shift | On | None, unless the user sets one | Menu bar |

No permission section and no plugin options, unless the plugin grows one. There is no window to open.
