# AI Prompts

Open AI Prompts from Launcher or the feature panel. The window opens at the same
size as the Launcher panel, 680 by 440 points. To open it directly from an
input field, assign a shortcut on the **AI Prompts** function row in the plugin's
MacTools Settings page.

Search by title or text. Arrow keys highlight a prompt so you can read it.
The original cursor is recorded before this window opens. Click a prompt, or press
Return, to insert it at that cursor. Command-Return copies instead. Existing
selected text is replaced; an empty selection leaves the surrounding text in place.
Enable Accessibility in the plugin's permission card when you want direct
insertion. The window closes only when the original field has received the text.
Otherwise the prompt stays on the clipboard. Insertion does not submit the
field. If copying fails, the previous clipboard contents are put back.

Use Command-N to save a prompt. Text such as `{{name}}` is pasted unchanged;
edit it in the destination field afterwards. You can edit, duplicate, or delete
the starter prompts.

The library stays on this Mac and is excluded from MacTools preferences backup
and sync. Export and import it as JSON from the More menu. If the saved file
is damaged or unreadable, start an empty library; the old file stays in the
same folder. Copying or pasting places the prompt text on the system clipboard.
