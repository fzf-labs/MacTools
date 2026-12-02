# Global panel presentation

Global panels own keyboard focus without normally taking application activation.
Settings remains an ordinary application window. Opening a global panel must not
open Settings, move its Space, or invoke a background settings refresh.

## Shared policy

`PluginPanelPresentation` supplies the nonactivating construction mask, transient
Space/Stage Manager behavior, and AppKit ordering safety. Set the mask when creating
an `NSPanel`; do not toggle nonactivation on an existing window. Subclasses accept
key status but refuse main-window status. Preserve each surface's intentional level,
geometry, and content. A persistent workspace may retain its move-to-active-Space
policy instead of joining every Space.

Persistent plugin work windows use the native close, minimize, and zoom controls.
Restore a minimized window when the user reopens it from the plugin. Transient
palettes, capture overlays, and HUDs use the dismissal behavior of their
respective workflows.

`PluginPanelDismissalMonitor` handles panel focus loss, local/global outside clicks,
and application switches without depending on host activation. Dismissal is deferred
and generation-checked so a temporary focus transfer or an old event cannot close a
reopened panel. Sheets, native menu tracking, IME candidate interaction, and
caller-owned shortcut recording protect the session. End monitoring before ordering
the panel out. Outside interaction dismisses without reactivating the original app.

`PluginPanelFocusRestoration` captures an origin once per presentation. Ordinary
nonactivating cancellation needs no application activation. A compatibility
interaction that deliberately acquires host focus can restore the origin on
cancellation, but not after an explicit target handoff or external focus change.
Do not hide the entire application to dismiss a single panel.

These APIs require host 1.3.1. The current host uses PluginKit v7; plugins must declare the matching ABI and minimum host version.

## Surface audit

| Surface | Policy |
| --- | --- |
| Global command palette | Shared nonactivating presentation and dismissal; recording and confirmation protection |
| Clipboard History | Nonactivating persistent workspace; keeps original paste target and nested action palette; losing key focus invalidates filters; keyword expansion excludes typing owned by host panels |
| AI Prompts | Nonactivating picker that releases keyboard focus before paste and activates MacTools for editing or file dialogs |
| Menu-bar popover | Native anchored popover without application activation on opening; explicit native menu requests acquire activation before tracking, with sibling-window and editing dismissal coordinated by the host |
| Shortcut recorder | Native popover anchored to its owning control; suspends transient-parent dismissal |
| Translator, secondary menu panels, menu-bar detail panels, HUDs, snap guides, screenshot outlines | Already nonactivating; keep their existing specialized lifecycle |
| Settings, task confirmations, file/save dialogs, Launchpad, physical clean mode | Retain task-specific activation and safety behavior; these are not interchangeable with transient command panels |

Menu-bar search and the global shortcut open the standalone command palette.
Settings-local Command-K retains the embedded search surface. Explicit navigation
from either palette to a settings destination opens and activates Settings.

Menu-bar More, layout-editing, and tab context menus share an on-demand native menu
presenter. It waits for activation without polling and cancels requests when their
owner disappears. Detail panels follow host visibility rather than temporary key-window loss.

## Cross-application text insertion

The insertion destination is the text caret or selection the user set in the
original editable field. A mouse click can set that caret. The pointer position
can place the picker on a display.

### Clipboard History reference

[Clipboard History](../../Plugins/ClipboardHistory/Sources/ClipboardHistoryPanel.swift)
captures the previous external application before opening its nonactivating
`NSPanel`. The panel can become key so its search field can accept typing while
the external application stays active.

On Return, Clipboard History prepares the clipboard and records its change
count, orders the panel out, and removes its key monitor. It then activates the
original application and waits for key focus to settle. The [paste
sender](../../Plugins/ClipboardHistory/Sources/ClipboardPrivateCopy.swift)
rechecks Accessibility permission, the foreground process, and the clipboard
change count before sending one Command-V to that process. Ordinary history paste
uses the selection the destination application currently owns. A snippet with
`{{cursor}}` has a [separate post-paste check](../../Plugins/ClipboardHistory/Sources/ClipboardSnippetPasteCursor.swift)
before it moves the caret inside the inserted text.

### AI Prompts focus issue

The reported case starts with a mouse click inside the Codex input field.
Opening AI Prompts moves keyboard focus to its search field and the original
caret disappears. Return was reported to leave the input unchanged.

The original implementation opened an activating workspace. It captured a
focused field before showing search, then attempted to restore the field and
caret while its window remained visible. Field capture could succeed without a
selection range, and an unsuccessful range write did not stop insertion.
The failing stage in the original Codex session has not been verified.

[AI Prompts](../../Plugins/AIPrompts/Sources/AIPromptsPlugin.swift) now uses a
[nonactivating picker](../../Plugins/AIPrompts/Sources/AIPromptsPanel.swift). On
Return it orders the picker out before delivering text. When the original app
stayed active and no outside input interrupted the session, it can send one
native Command-V to the app-owned caret even if Accessibility did not expose
its range. It checks any captured field and selection for a change. When the
handoff requires reactivation, the
[paste implementation](../../Plugins/AIPrompts/Sources/PromptPaste.swift)
requires a captured field and verifies its restored range before insertion.

### Design and regression checks

- Prefer the shared nonactivating presentation for a keyboard picker that
  returns text to another app. Capture the origin before taking keyboard focus.
  If an activating workspace is required, give up its keyboard focus before
  dispatch and keep the pending paste session valid through that transition.
- For exact-caret insertion, verify the original application, window, field,
  and saved selection. Verify that any restored range took effect before either
  direct insertion or Command-V. An uninterrupted nonactivating picker can
  preserve the app-owned caret when its range is unavailable. Use clipboard-only
  output when the original caret was lost and cannot be recovered. Recheck the
  clipboard change count immediately before sending Command-V and keep Return
  in the picker.
- Verify in a native editor and a Chromium-based input such as Codex. Click
  between `Start` and `End` in `StartEnd`, open the picker with the global
  shortcut, type in search, and press Return. Check for `StartPROMPTEnd` when
  the prompt is `PROMPT`. Repeat with text selected and check that the prompt
  replaces exactly that text. Repeat through Launcher or the feature panel
  when that entry point changes.
- Check cancellation, switching to a different app or input, a missing
  Accessibility grant, and a clipboard change during handoff. Confirm that no
  text reaches an unintended field. Synthetic focus tests cover the branching
  logic. Verify the actual editor and insertion offset on the desktop.

## Validation

Run the affected panel, command-input, shortcut, or plugin tests. Reuse existing
coverage for keyboard input, marked text, focus transfer, outside dismissal, and
stale-event rejection; add cases only where the change leaves a meaningful gap.
Shared PluginKit changes follow the [contribution checks](../../CONTRIBUTING.md#validation).

For shared focus or dismissal changes, select affected physical checks: Settings
closed, in the background, or on another Space; full screen and Stage Manager;
multiple displays; Chinese IME candidate clicks; preview pinch/pan; context menus;
shortcut recording; confirmation cancellation; and paste into the original target. Synthetic input and window-property assertions do not establish
physical gesture or Space-transition behavior.

### Local verification, 2026-09-20

The Debug macOS arm64 build and focused regression run passed on macOS 27.0:
651 XCTest cases passed, with no failures and three opt-in appearance-capture
cases skipped. Coverage includes shared dismissal, native text input, IME composition,
settings routing, clipboard keyboard
and paste paths, shortcut control compatibility, and window-ordering safety.
All 270 repository script tests, changelog validation, whitespace checks, and the
PluginKit v6 frozen-client binary compatibility check passed. This is local automated
evidence; the physical acceptance matrix above remains outstanding.
