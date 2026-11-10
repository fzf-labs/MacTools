# LAN File Share

LAN File Share lets someone on the same network download files you choose. Start sharing, then add one or more files; files added while sharing appear on the download page. Folders cannot be added. Give the other device the `http://IP:port` address shown in the window. The page lists each file on its own row. A file downloads from the button that appears when the pointer is over it. The page is Chinese by default, and a control switches it to English. A QR code opens the same address from a phone.

## What is shared

Only the files in the current selection are available. One share holds at most 2000 files.

The selection lasts until you remove it, stop the plugin, or quit MacTools. It is not restored on the next launch. The port is the only saved preference.

## Who can download

Sharing does not ask for an account or password. Anyone who can reach the address on the local network can download the current files. Stop sharing when you are finished. Quitting MacTools also stops it.

The page is plain HTTP. Use it on a network you trust.

macOS may ask to allow incoming connections the first time sharing starts. If another device cannot open the address, allow MacTools in the firewall and confirm both devices are on the same network. The window lists one address per Wi-Fi, Ethernet, or bridge interface. VPN and proxy tunnels are not listed. When no LAN address is found, the page is only reachable on this Mac.

Download All packages the current files without compression. That download is unavailable when the archive would be larger than 4 GiB; the individual files can still be downloaded.
