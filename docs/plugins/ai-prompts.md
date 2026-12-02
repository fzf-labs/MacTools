# AI Prompts

Open AI Prompts from Launcher or the feature panel. The window opens at 900 by
600 points when space allows. Drag a window edge to resize it. To open the window
directly from an input field, assign a shortcut on the **AI Prompts** function
row in the plugin's MacTools Settings page.

Click in the destination input field to place the text caret, or select the text
you want to replace, before opening AI Prompts. Search by title or text and use
the arrow keys to preview a prompt. The search field temporarily takes keyboard
focus. Click a prompt or press Return to insert at the original caret or
selection. Command-Return copies the prompt.
Enable Accessibility in the plugin's permission card for direct insertion.
The picker gives keyboard focus back to the destination before inserting.
When the original insertion point is unavailable, Return copies the prompt
to the clipboard.
Insertion leaves submission to the destination app's usual controls. If copying
fails, the previous clipboard contents are put back.

Frequently used prompts move up when you reopen the window. Each successful
insertion or copy adds to the score, and older uses count half as much every
30 days. Favorites take priority among equally matching prompts.

The [cross-application insertion contract](global-panel-presentation.md#cross-application-text-insertion)
records the focus handoff, the Codex report, and the regression checks.

Choose **New** from the **More** menu or press Command-N to create a prompt.
Placeholders such as `{{name}}` can be filled in after pasting. You can edit,
duplicate, or delete the starter prompts.

The library stays on this Mac and is excluded from MacTools preferences backup
and sync. Export and import it as JSON from the More menu. If the saved file
is damaged or unreadable, start an empty library; the old file stays in the
same folder. Copying or pasting places the prompt text on the system clipboard.
