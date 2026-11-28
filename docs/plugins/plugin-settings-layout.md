# Plugin settings layout

Use this layout for every plugin-owned preferences surface. The host page in MacTools Settings is a different surface: it holds permissions, functions, and shortcuts, and is specified in [plugin settings](plugin-settings.md). This document covers the page the user opens from a plugin window or panel to change that plugin's own preferences.

Declare those preferences with `PluginSettingsPage.form`. The host draws the chrome in `PluginSystemSettingsLayout` for every ordinary preferences form. Do not draw a second sidebar, a page title, or a full-width back bar in the plugin.

Draw the chrome inside the plugin only when the sidebar cannot be a list of declared sections. Translator does this because its sidebar includes services the user adds and removes. Screen Recording does this for its own settings window. Match the layout below. Translator settings are the reference implementation.

## Where the page opens

A plugin with a work window keeps that window and replaces the work page with preferences. The work page stays mounted. Its search, selection, and scroll position remain, and its input is suspended while preferences are visible. Back returns to the work page.

A configuration-first plugin has no separate work page. Its window opens directly on the first settings category and does not show Back.

The window title is the plugin name. Do not repeat that name as a page title inside the page.

## Page structure

```text
┌──────────────────────┬──────────────────────────────────────────┐
│ [‹]                  │ [‹ ›]  Category title                    │
│ [Search]             │                                          │
│ Category             │ Grouped form for the selected category   │
│ Category             │                                          │
└──────────────────────┴──────────────────────────────────────────┘
```

The left column is 220 points wide. A divider separates it from the detail column. The sidebar uses the system sidebar material, or the solid window background when Reduce Transparency is on. The detail column uses `PluginSettingsTheme.Palette.fieldBackground`.

### Back to the work page

Show this control only when settings replace a work page. Place a borderless 36×36 button at the top-left of the sidebar, with 4 points of leading and top padding. The symbol is `chevron.backward`, shown as the icon only. Its help text is `返回` followed by the plugin name, for example `返回 翻译`.

Escape returns to the work page. The host button uses the cancel shortcut. A plugin that already handles Escape on its panel, such as Translator, does not also attach that shortcut to the button.

This control is not the category history control. Do not put it in the right toolbar, and do not add a bar of Back, a settings title, and a divider across the top of the page.

A standalone settings window omits the button. The sidebar search then uses the normal top inset.

### Search and categories

Place the search field under Back, above the category list. It is a 26-point capsule with a magnifying glass, the prompt `搜索`, and a clear button while the query is non-empty. Filter categories and their visible rows by localized title, description, footer, and keywords. Clearing the query or choosing a category restores the full list.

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

Prefer typed rows: toggles, pickers, steppers, text fields, and sliders. Use one custom section for a region the row types cannot express, such as a preset list. Keep task lists, editors, charts, drag and drop, and session state in the work window.

Screenshot, Screen Recording, and Image Batch share the native folder menu. Use `PluginSettingsControl.folderLocation` for a declarative destination with an optional default. A selected folder supports change, reveal, and path copying. A destination derived from the input can also return to its default.

Use a labeled switch for a Boolean preference. Put a single switch's explanation in the section footer, as in Key Stats. A category with custom bindings and several native groups can declare `.groupedForm` and return one SwiftUI `Form`. The host supplies the grouped style and scrolling area. Let the form draw its own row insets and dividers.

Section titles are the sidebar labels. Give each section a stable ID and an SF Symbol. User-facing copy stays short and in Chinese. A title names the setting. A subtitle states the effect or the current value. Do not write operating instructions into the row.

Use `PluginSettingsTheme` for typography, spacing, and surfaces. Do not depend on host settings styles or copy a private font size, color, or control style into the plugin. Extend `PluginSettingsTheme` when a shared token is missing.

Permissions, global shortcuts, and Launcher discovery stay on the host page in MacTools Settings. A window shortcut sits next to the behavior it controls.

## Custom chrome

A plugin that draws this layout itself follows the same columns, sizes, materials, and the two different back actions. Show the work-page button only while that plugin's own window is showing preferences. A settings-only window has no work page to return to, so it omits the button.

Keep the button in the plugin. Do not add a PluginKit environment or other public symbol only to pass the back action through the host. When the sidebar shape is needed by another plugin, extend the shared host layout instead of copying it.
