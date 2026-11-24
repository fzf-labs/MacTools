# Screen Recording

Screen Recording is a separate plugin package from Screenshot. Its selection and recording code lives only in this plugin. It does not link Screenshot or any shared capture library, and it can be installed on its own. It records a region, a chosen display, one window, or one application's windows on the selected display. Install it through the plugin flow, then open **Screen Recording** from the launcher, its feature panel, unified search, or an optional shortcut.

Recording requires macOS 15 or later. Screenshot, annotation, recognition, pinning, and scrolling capture stay in the Screenshot plugin and remain available on macOS 14.

## Record

Choose **Screen Recording**. A mode bar appears on the live desktop first. It offers Entire Screen, Selected Area, Application, Window, and Settings. Left and Right move the highlight, and Return or Space confirms it. Entire Screen, Window, and Application open the same chooser. Entire Screen shows a still preview of each connected display, with the display under the mode bar already selected, and does not freeze the desktop. Window and Application show still previews or app icons for one display; a switch at the top changes that display. Pick one, then start. Previews are captured when the chooser opens and when it is refreshed. The same chooser sets resolution, frame rate, and pointer visibility, and keeps those choices for the next recording, including a selected area. Window and application recordings can also use a white or black background. Selected Area freezes the desktop so you can drag a rectangle, and does not snap to a window. Settings closes the bar and opens this plugin's settings. Save and Recording are separate sidebar categories, with Back and Forward above the selected category.

Escape cancels preparation. Window capture follows the window rather than a fixed screen rectangle. Application capture includes that app's windows on the selected display and leaves out the desktop, Dock, and other apps. MacTools windows are excluded from window and application choices.

Screen recording does not capture system audio or a microphone. Auto Zoom and the save folder are under More. Auto Zoom applies to region and display recordings. It is on by default, follows clicks and scrolling inside the recording, and does not observe the keyboard. Window and application targets leave it unavailable because their content can move independently.

The recording saves as a MOV file. The default folder is `~/Desktop/recordings` unless Screenshot already had a chosen save folder, in which case that folder is kept. Screen Recording settings can choose another folder. Show in Finder is offered when a movie is ready. If processing fails or you keep the original, the original movie remains in the folder.

An existing Screenshot recording shortcut is moved to this plugin the next time MacTools launches. A screenshot and a recording cannot be prepared at the same time.

## Permissions

The plugin uses the shared Screen Recording permission. It does not request microphone access.

Movies you export stay where you saved them. Uninstalling the plugin removes its private settings and does not delete those files or revoke MacTools' Screen Recording permission.
