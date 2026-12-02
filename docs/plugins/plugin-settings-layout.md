# Plugin settings layout

Use this layout for every plugin-owned preferences surface. The host page in MacTools Settings is a different surface: it holds permissions, functions, and shortcuts, and is specified in [plugin settings](plugin-settings.md). This document covers the page the user opens from a plugin window or panel to change that plugin's own preferences.

Declare preferences with `PluginSettingsPage.form`. The host creates a dedicated settings window per plugin and draws the sidebar, search, category navigation, and grouped form in `PluginSystemSettingsLayout`. The native window controls own closing, minimizing, and zooming. Closing preferences restores focus to the originating window when it is still available and MacTools is active.

## Page structure

```text
┌──────────────────────┬──────────────────────────┐
│ [● ● ●]              │ [‹ ›]  Category title    │
│ [Search]             │                          │
│ Category             │ Grouped form             │
│ Category             │                          │
└──────────────────────┴──────────────────────────┘
```

### Search and categories

Place the search field above the category list. It is a 26-point capsule with a magnifying glass, the prompt `搜索`, and a clear button while the query is non-empty. Filter categories and their visible rows by localized title, description, footer, and keywords. Clearing the query or choosing a category restores the full list.

Each category is one sidebar row, 30 points tall, with an SF Symbol and a single-line title. The selected row uses the system accent while the window is active, and the unemphasized selection color when it is not. Increase Contrast adds a border to the selected row. Select the first category when the page opens. A plugin with one category still uses this sidebar and shows that one row.

Search, category selection, and category history belong to the host for ordinary forms. Do not add another search field in the form.

### Category history and title

The right toolbar is 52 points tall. When the plugin has more than one category, put Back and Forward together at its leading edge, in one capsule. Each button is borderless, 36×36, and icon only: `chevron.backward` then a short divider then `chevron.forward`. Help text is `后退` and `前进`. Disable a direction that has no destination. Choosing a category pushes the current one onto the back stack and clears the forward stack. These buttons move between categories. They do not leave settings.

Hide the pair when there is only one category. The category title still leads the toolbar.

Show the current category title once, in `PluginSettingsTheme.Typography.sectionTitle`, as a header. Do not repeat it as a section header in the form. An optional header accessory from the section stays at the trailing edge of the toolbar.

In a dedicated window, align this band with the native title bar. The sidebar and divider continue beside the window controls.

### Form

The selected category is one independently scrolling grouped form under the toolbar. Related rows stay in labeled groups, and controls align on the trailing edge. Use the shared form renderer. Do not wrap the form in another card or add a second page title.

Put an action beside the setting it changes. Keep reorder and delete with the item they affect. Use a stable footer under the form only when the page needs an explicit Save. Otherwise apply changes as the user edits them.

## What a plugin declares

Prefer typed rows: toggles, pickers, steppers, text fields, and sliders. Use the shared collection editor for editable lists. Use one custom section for a region the shared controls cannot express. Keep task lists, editors, charts, drag and drop, and session state in the work window.

Screenshot, Screen Recording, and Image Batch share the native folder menu. Use `PluginSettingsControl.folderLocation` for a declarative destination with an optional default. A selected folder supports change, reveal, and path copying. A destination derived from the input can also return to its default.

Use a labeled switch for a Boolean preference. Put a single switch's explanation in the section footer, as in Key Stats. A category with custom bindings and several native groups can declare `.groupedForm` and return one SwiftUI `Form`. The host supplies the grouped style and scrolling area. Let the form draw its own row insets and dividers.

Section titles are the sidebar labels. Give each section a stable ID and an SF Symbol. User-facing copy stays short and in Chinese. A title names the setting. A subtitle states the effect or the current value. Do not write operating instructions into the row.

Use `PluginSettingsTheme` for typography, spacing, and surfaces. Do not depend on host settings styles or copy a private font size, color, or control style into the plugin. Extend `PluginSettingsTheme` when a shared token is missing.

Permissions, global shortcuts, and Launcher discovery stay on the host page in MacTools Settings. A window shortcut sits next to the behavior it controls.

## Editable collections

Implement the optional `PluginSettingsCollectionProviding` protocol and declare each collection as a titled form section with an empty row list. The host makes one session per collection for the lifetime of a preferences window. The session provides ordered items, an editor, commands, and save feedback. Use existing settings rows for ordinary fields and the shared multiline editor for long text.

Handle events by stable item and field IDs. Keep the draft, validation, and persistence in the plugin. Return an error with an item and field ID to reveal the failing field. A nil snapshot invalidates the draft after external changes. Only supply newly entered credentials as secure field values. Saved credentials stay in plugin storage. This additive PluginKit v7 interface requires host 2.2.1.
