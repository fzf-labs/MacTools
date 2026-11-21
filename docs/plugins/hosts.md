# Hosts

Keep several hosts groups and write the enabled ones into `/etc/hosts`.

## Open

Open Hosts from the menu bar or the Launcher. The sidebar lists a read-only view of the system lines and your groups. New Group and Restore from Backup sit at the bottom of the sidebar. Turning a group on or off writes the system file immediately.

## Edit

Entries shows one address, hostnames, and an optional comment per line. Turn an entry off to keep it in the group as a comment. Source edits the same text directly, including comments, with a fixed line-number column. A red warning button on the group list opens repeated hostnames, including a group that is turned off. When those groups are on together, the earliest address is the one that takes effect. Unrecognized lines are marked in the source view.

New Group starts empty and off. Paste hosts text into Source when you want to bring in an existing block.

## Write

Turning a group on or off writes the enabled groups into `/etc/hosts` immediately. Lines before and after the MacTools markers stay as they are, including the usual `localhost` entries. The first write adds the markers. Turning every group off removes the block. If nothing remains outside it, Hosts writes the standard `localhost` entries instead of an empty file.

Edits, renames, and reordering inside a group that is already on write themselves after a short pause. A group that is off stays on this Mac until you turn it on. Writing tidies spaces and tabs. It keeps comments, blank lines, disabled entries, and the original line order.

When the same hostname appears in more than one group, a warning button lists it even if one of those groups is off. While the groups are on together, the earliest enabled line is the one that takes effect, including lines above the managed block. Later lines with another address stay in the file.

The first write grants the current user permission to update `/etc/hosts`. macOS asks for an administrator password for that grant. Later writes update the file directly. The file stays owned by root. Cancelling the password prompt leaves `/etc/hosts` unchanged and puts the switch back.

A group that contains a line that is not a comment, a blank line, or an `address hostname` entry is not written, and its switch stays off. The managed markers cannot be placed inside a group. Writing also stops when `/etc/hosts` is not a regular file, or when the markers are incomplete.

Each write first saves the previous system file in the plugin's local `backups` folder. These copies stay on this Mac and are not included in preferences backup. Restore from Backup writes one of those copies back over `/etc/hosts`. Restoring does not change your groups. If the current user still cannot write the file, restore asks for an administrator password once.
