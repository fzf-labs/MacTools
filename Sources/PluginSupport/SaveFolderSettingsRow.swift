import AppKit
import SwiftUI

/// A native folder menu with secondary actions and an optional automatic destination.
struct SaveFolderSettingsRow: View {
    let folder: URL?
    let title: String
    let chooseTitle: String
    let revealTitle: String
    let copyTitle: String
    let identifierPrefix: String
    let choose: () -> Void
    let reveal: () -> Void
    var defaultTitle = ""
    var reset: (title: String, action: () -> Void)?

    private var displayName: String {
        folder.map { FileManager.default.displayName(atPath: $0.path) } ?? defaultTitle
    }

    var body: some View {
        LabeledContent {
            Menu {
                if let folder {
                    Text(verbatim: (folder.path as NSString).abbreviatingWithTildeInPath)
                    Divider()
                }
                Button(chooseTitle, action: choose)
                    .accessibilityIdentifier("\(identifierPrefix).chooseFolder")
                if let folder {
                    Button(revealTitle, action: reveal)
                        .accessibilityIdentifier("\(identifierPrefix).revealFolder")
                    Button(copyTitle) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(folder.path, forType: .string)
                    }
                    .accessibilityIdentifier("\(identifierPrefix).copyFolder")
                    if let reset {
                        Divider()
                        Button(reset.title, action: reset.action)
                    }
                }
            } label: {
                Text(verbatim: displayName)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .help(folder?.path ?? defaultTitle)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(verbatim: folder?.path ?? defaultTitle))
            .accessibilityIdentifier("\(identifierPrefix).folderMenu")
        } label: {
            Text(title)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}
