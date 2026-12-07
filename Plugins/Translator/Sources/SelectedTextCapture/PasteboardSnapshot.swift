import AppKit
import Foundation

@MainActor
struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let capturedItems = (pasteboard.pasteboardItems ?? []).map { item in
            var capturedTypes: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                capturedTypes[type] = data
            }
            return capturedTypes
        }

        return PasteboardSnapshot(items: capturedItems)
    }

    func restore(to pasteboard: NSPasteboard, ifUnchangedSince version: Int) -> Bool {
        var restoredItems: [NSPasteboardItem] = []
        for capturedTypes in items {
            let item = NSPasteboardItem()
            for (type, data) in capturedTypes {
                guard item.setData(data, forType: type) else { return false }
            }
            restoredItems.append(item)
        }

        guard !Task.isCancelled, pasteboard.changeCount == version else { return false }
        pasteboard.clearContents()
        return restoredItems.isEmpty || pasteboard.writeObjects(restoredItems)
    }
}
