# Translator

In **Translation Services**, click **Add** and choose a service type. For **Language Model Translation**, select an API format, then choose a provider preset or **Custom**. Chat Completions includes OpenAI, DeepSeek, and Tencent Hunyuan. The other formats have presets for OpenAI Responses, Anthropic Claude, and Google Gemini. Each preset fills in the address and suggests a model. Enter a key issued by the selected service, click **Add**, then **Save** in Translator settings.

For a custom model service, enter its base URL and model ID. Select the format documented by your provider. Gemini accepts model IDs with or without the `models/` prefix. Existing model services use Chat Completions by default.

For Anthropic Claude, use an API key scoped to a single Claude Console workspace.

DeepL requires a Free or Pro plan and its Auth Key. Baidu Translate and Youdao Zhiyun require an application ID and secret.

Enable several services to compare their results in one window. Each enabled remote service receives the submitted text and language choices.

Microsoft Azure Translator uses a Translator resource key. For a regional or multi-service resource, also enter the region code shown in the Azure portal. Leave it blank for a global Translator resource. Google Cloud Translation uses the Basic (v2) API. Enable Cloud Translation in your Google Cloud project and use a key for that project.

Apple Translation requires macOS 26 or later and runs on the device without an API key. Choose two languages under **Preferred Languages** and enable Apple Translation. If a language pack is missing, click **Open System Settings**, then open **Translation Languages** in Language & Region to download it. Translator checks installation status again when you return.

Under **Screenshot Text Recognition**, keep automatic language detection or choose a language supported by the built-in Vision engine. Turn off language correction for text such as code or identifiers. OCR runs on the device. Translation services receive the recognized text and do not receive the screenshot.

| Action | Default shortcut | What it does |
| --- | --- | --- |
| Selection Translation | Option-D | Translate selected text. Allow Accessibility access and approve browser automation when requested. |
| Screenshot Translation | Option-S | Drag to select a screen region, then translate the recognized text. Allow Screen Recording access. |
| Input Translation | Option-A | Open the text editor for typing or pasting. This action does not require either capture permission. |

All three actions are available from the MacTools command palette. If a global shortcut conflicts with another action, change its binding in MacTools settings.

To translate copied text, open Launcher with Option-Space and paste into the search field. When that text can be translated, **Input Translation** is recommended at the top and shows the pasted text. Press Return to open the translation window with the original line breaks.

The window toolbar also starts screenshot translation. Drag a side edge to adjust the window width. The height fits the content, and long results scroll when the window reaches the screen limit.

In the translation window, edit the source or choose languages from the two menus. With automatic settings, Translator detects the source and uses your preferred language pair to choose the target. Click the detected language under the source text to correct it. Use the swap button when both languages are known. Press Return in the editor or click **Translate** to submit. Shift-Return and Command-Return insert a line break. Command-R submits the current draft and language choices again.

For a word or short phrase, click the book button to look it up in the enabled macOS dictionaries. Lookup works without a translation service. If no definition appears, check which dictionaries are enabled in the macOS Dictionary app.

Expand or collapse each service result independently. The controls on a result copy or speak that service's translation. Command-P keeps the window visible while you work in another app. Close it with Escape or Command-W. The gear opens Translator settings in the same window, and **Back** returns to the translation.
