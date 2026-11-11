# Kill Process

Find a stuck process and quit it without waiting for a shell command.

## Open

Open Kill Process from the menu bar or the Launcher. The window lists processes for the current user first. Switch to All Processes to include processes owned by other users.

The first list appears as soon as the process table is read. CPU is filled in from a second sample a moment later. Memory is the physical footprint. Click a column heading to sort by that column, and click it again to reverse the order. CPU and memory start with the largest value first. Search matches the name, PID, path, or bundle identifier, and an exact name or PID stays above a partial match. The highlighted row is the one Quit acts on, and the first match starts highlighted.

## Quit

Return, or Quit, asks a graphical app to quit and sends terminate to anything else. Command-Return, or Force Quit, ends the process immediately. Force quitting more than one process asks for confirmation. Unsaved work in those processes can be lost.

These processes stay running: launchd, kernel_task, WindowServer, loginwindow, and MacTools itself. A process that exits and reuses the same PID between the listing and the quit is left alone.

Quit Apps remains the way to quit graphical apps together. Kill Process lists each process, including helpers and command-line tools.
