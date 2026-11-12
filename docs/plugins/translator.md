# Translator

Enable an OpenAI-compatible translation service in Translator settings. You can enable several profiles to compare translations in the same window. Each configured service receives the submitted text and language choices. Screen capture and text recognition run locally, and the screenshot itself is not sent to the translation service.

| Action | Default shortcut | What it does |
| --- | --- | --- |
| Selection Translation | Option-D | Translate selected text. Allow Accessibility access and approve browser automation when requested. |
| Screenshot Translation | Option-S | Drag to select a screen region, then translate the recognized text. Allow Screen Recording access. |
| Input Translation | Option-A | Open the text editor for typing or pasting. This action does not require either capture permission. |

All three actions are available from the MacTools command palette. If a global shortcut conflicts with another action, change its binding in MacTools settings.

The window toolbar also starts screenshot translation or translates the current clipboard text. Use the input toggle to hide the source editor while reading results. Drag a side edge to adjust the window width. The height fits the content, and long results scroll when the window reaches the screen limit.

In the translation window, edit the source or choose languages from the two menus. With automatic settings, Translator detects the source and uses your preferred language pair to choose the target. Click the detected language under the source text to correct it. Use the swap button when both languages are known. Press Return in the editor or click **Translate** to submit. Shift-Return and Command-Return insert a line break. Command-R submits the current draft and language choices again.

For a word or short phrase, click the book button to look it up in the enabled macOS dictionaries. Lookup works without a translation service. If no definition appears, check which dictionaries are enabled in the macOS Dictionary app.

Expand or collapse each service result independently. The controls on a result copy or speak that service's translation. Command-P keeps the window visible while you work in another app. Close it with Escape or Command-W. The gear opens Translator settings in the same window, and **Back** returns to the translation.
