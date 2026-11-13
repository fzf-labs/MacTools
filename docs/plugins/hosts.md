# Hosts

Keep several hosts groups and write the enabled ones into `/etc/hosts`.

## Open

Open Hosts from the menu bar or the Launcher. The sidebar lists a read-only view of the system lines and your groups. New Group and Restore from Backup sit at the bottom of the sidebar. Save stays at the trailing edge of the detail toolbar and is available when the enabled groups differ from the system file.

## Edit

Entries shows one address, hostnames, and an optional comment per line. Turn an entry off to keep it in the group as a comment. Source edits the same text directly, including comments.

New Group starts empty and off. Paste hosts text into Source when you want to bring in an existing block.

## Write

Turning a group on or off writes the enabled groups into `/etc/hosts`. Lines before and after the MacTools markers stay as they are, including the usual `localhost` entries. The first write adds the markers. Turning every group off removes the block.

Writing tidies spaces and tabs in every group before the confirmation. It keeps comments, blank lines, disabled entries, and the original line order.

Before macOS asks for an administrator password, Hosts shows the lines that will be added or removed. It also lists hostnames that appear more than once. The earliest enabled line is the one that takes effect, including lines above the managed block. Later lines with another address stay in the file but do not change the result. You can still write after reading that list.

Cancelling the confirmation puts the switch back. Cancelling the password prompt leaves `/etc/hosts` unchanged. A group that contains a line that is not a comment, a blank line, or an `address hostname` entry is not written, and its switch stays off. The managed markers cannot be placed inside a group. Writing also stops when the result would be an empty file, when `/etc/hosts` is not a regular file, or when the markers are incomplete.

Edits inside a group that is already on stay in the group until you choose Save. That opens the same confirmation. The button stays disabled while the system file already matches.

Each write first saves the previous system file in the plugin's local `backups` folder. These copies stay on this Mac and are not included in preferences backup. Restore from Backup writes one of those copies back over `/etc/hosts` and asks for an administrator password. Restoring does not change your groups.
