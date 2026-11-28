# Plugin settings

## Scope

Every plugin with functions, permissions, or options has one page in Settings. The page holds host-managed permissions, functions, shortcuts, and discovery controls. See [plugin surfaces](plugin-surfaces.md) for that choice.

A plugin may return no settings page. The host still synthesizes the permission and function regions; the plugin contributes no custom options. With no functions, permissions, or options, there is no page.

Do not put the task on this page: review lists, history, scan logs, editors, charts, or a second copy of the plugin window.

Turning the whole plugin on or off, and uninstalling it, stay on the plugin list. This page has no per-function switch. Launcher inclusion is a discovery filter, not an enable switch.

## Page anatomy

Show the following regions when applicable:

1. Permissions
2. Functions and host-managed shortcuts

The host derives the permission and function regions from plugin declarations. It uses the plugin's form to render the settings page. A plugin never writes the function table itself, so every page keeps the same shape and stays current when actions change.

## Permissions

Show each system permission the plugin declares, and whether it is granted. Omit the region when the plugin declares none.

Recovery links and guidance stay host-owned. Do not repeat permission explanations in a custom section.

## Functions

One row for each thing the user can do. A function can be backed by several actions, a panel item, and several shortcuts. Do not list internal actions as separate functions.

The host derives the rows from the plugin's declarations. The list follows the actions the plugin publishes at runtime, including dynamic instances. A template that expands per app or preset needs a declaration; otherwise each instance becomes its own row. A plugin with a preferences page gets a row named after the plugin, such as Clipboard Settings, at the end of Functions.

To put a global shortcut on the function row that opens a plugin window, use `PluginWorkspaceWindowControl.openID` as the shortcut definition's action ID and handle it by opening the window. Keep the definition ID stable so existing bindings carry over.

### Row layout

Keep each function on one line. Place Info, hidden status, and warnings next to the name. Put descriptions and surface locations behind Info, and give status icons a tooltip and an accessibility label. Align the alias, shortcut, and favorite controls in a compact group before More. Show the saved alias and shortcut in their controls. Use distinct icon colors and keep the symbol and accessibility label meaningful on their own. Reserve positions when a control does not apply to a row. Open multiple bindings for one function from that row's shortcut control.

Show local search when the plugin has at least eight functions. A conflict summary appears when shortcuts conflict and lets the user narrow the list to affected rows. Show availability and conflict reasons beside affected functions. Keep keyboard recording and conflict replacement available where the shortcut appears.

Use the More menu at the trailing edge for execution, permission recovery, resetting shortcuts to their defaults, Launcher visibility, and run-link copy commands. Show commands only when the function supports them. For grouped functions, identify the target before executing an action or copying its run link.

Function rows and Launcher results share favorites, search aliases, and visibility when they map to the same result. Hiding applies to Launcher results and can be reversed from the same function row or Launcher Settings. Both surfaces use the existing `LauncherResult.id` and preferences. Menu bar placement stays in the panel editor.

### Keyboard shortcuts

Plugin settings pages must omit standalone Shortcuts sections. Edit function shortcuts in **Functions** using the assigned key symbols or the keyboard icon. The host gives commands that only declare a shortcut their own function row, including mode-specific commands such as exiting Clean Mode. Offer Clear Shortcut inside the recorder when the binding can be removed. Make new optional shortcuts unassigned by default and keep definition IDs, scopes, existing bindings, and conflict checks when moving controls.

Window commands such as arrow navigation, Return, and Escape remain available in the relevant window. Place an editable window shortcut alongside the behavior it controls in the plugin's preferences. A specialized recorder that needs to pause input handling belongs with its functions. A mode-specific safety exit remains available while that mode is active.

Use window commands to act on the current selection. Do not assign shortcuts to individual clipboard records, chooser entries, or other items. A window may offer positional selection keys that follow the currently visible list. Named executable functions such as saved scripts can offer a global shortcut through their function row.

### Function identity

The host can list actions today, but a function is not an action. A plugin may declare its groups; the host reads them at runtime so dynamic instances can be grouped:

- A function has a stable ID, a title, the actions it runs, and optionally the panel item IDs and shortcut definition IDs it owns. Actions are identified by key or by concrete reference, so a declaration can group dynamic instances. A window-opening row may have no action.
- Every declared action belongs to at most one function. The host rejects duplicate action IDs, unknown IDs, and IDs owned by another plugin.
- Without a declaration, the host falls back to one row per action. Every window plugin also gets one function row for the Launcher entry that opens its window, ahead of those actions. A page remains only if the plugin has functions, permissions, or options.

The declaration is optional and additive. It does not change the PluginKit ABI; a plugin that adopts it raises its `minHostVersion` to the first host that ships it. Do not derive functions from localized titles or ID substrings.

## Plugin settings page

A plugin with preferences has a settings page, even when it has only one preference. For a plugin with a dedicated work window, Settings switches that window to the preferences page. Place a borderless Back control at the top-left of the sidebar, above search. Back returns to the work page with its search, selection, and scroll position intact. Keep the work page mounted and suspend its input while settings are visible.

Open a work window from the Launcher or the plugin’s panel and action entry points. Open its preferences from the Settings control in that window or panel. Settings search may also navigate directly to a matching preference. An open floating work panel switches pages in place. Opening settings while a temporary tool panel is closed can use a native settings window without starting a tool session.

For configuration-first plugins, such as Auto Input and Right Click, the standalone window is the settings surface and opens directly to its first settings category. Plugins without preferences omit the Settings entry.

Follow the [plugin settings layout](plugin-settings-layout.md) for this page. The sidebar contains the work-page Back control, search, and categories. The detail column contains category history, the current category title, and a scrollable grouped form. Keep the work-page Back action distinct from category history.

Use the existing preference storage and apply behavior. Preserve saved values and function shortcut bindings. Keep permissions and global shortcut editors on the host page. Use the Launcher for discovery preferences. A workflow may show a related binding as a read-only hint.

Move persistent behavioral preferences, such as retention, privacy rules, default paths, and automatic refresh cadence, into the settings page. Keep task commands, session filters, previews, and the primary objects a plugin exists to edit in its work surface. For example, a saved scripts manager still edits scripts, and a wallpaper browser still chooses an image or changes the current wallpaper.

## Examples

The lists below name functions and their field values; they are not a layout. Each item renders as the compact row described above.

### Disk Cleanup

Permissions: Full Disk Access.

- Open Cleanup — Menu bar, Launcher; no shortcut, no search term; available.

Task controls, such as the categories selected for the current scan, and scan history stay in the cleanup window. Persistent cleanup preferences belong in the settings page.

### Clipboard

Permissions: Accessibility when the actions need it.

- Open History — Menu bar, Launcher; its own shortcut; no search term; available.
- Paste Sequentially — Shortcut only; its own shortcut; no search term; available.
- Previous Queue Item — Shortcut only; its own shortcut; no search term; available.

Clipboard Settings contains history retention, snippet and queue behavior, privacy rules, window shortcuts, and local data controls. Saved clips and snippets remain in the library after upgrading. History follows the configured retention policy.

The history list and its search field stay in the window.

### Homebrew

Permissions: none.

- Open Homebrew — Menu bar, Launcher; no shortcut, no search term; available.
- Upgrade All — Launcher, shortcut only; no shortcut, no search term; available.
- Doctor — Launcher, shortcut only; no shortcut, no search term; available.

Packages, diagnostics, and logs stay in the manager window. The Homebrew executable path is a preference.

## What is not here

- Per-function enable switches. Deferred; the only switch is the plugin-level one on the plugin list.
- Host-wide integration status. The Apple Shortcuts, Siri, and Spotlight card lives in General > System integration, not on each plugin page.
- Task UI, including managers, editors, charts, and lists.
- Plugin-drawn page chrome: titles, descriptions, permission cards, shortcut recorders, or search fields.
