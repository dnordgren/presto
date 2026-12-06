#if canImport(AppKit)
import AppKit
import ExpanderCore

/// Reads plain text for `{{clipboard}}` and snapshots every pasteboard item so a
/// multiline expansion can paste without discarding what the user had copied.
final class ClipboardService: ClipboardReading {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func plainText() -> String {
        pasteboard.string(forType: .string) ?? ""
    }

    func snapshot() -> ClipboardSnapshot {
        let items = pasteboard.pasteboardItems ?? []
        let representations = items.map { item in
            item.types.compactMap { type -> ClipboardRepresentation? in
                guard let data = item.data(forType: type) else { return nil }
                return ClipboardRepresentation(type: type.rawValue, data: data)
            }
        }
        return ClipboardSnapshot(items: representations, changeCount: pasteboard.changeCount)
    }

    /// Clears the pasteboard, writes `text` as a string, and returns the change count after the write.
    /// Transient and concealed markers ask clipboard managers not to record the expansion.
    /// UNVERIFIED on macOS.
    @discardableResult
    func writeString(_ text: String) -> Int {
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, transient, concealed], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: transient)
        pasteboard.setString("", forType: concealed)
        return pasteboard.changeCount
    }

    /// Restores a snapshot only when the pasteboard still holds the expansion we wrote.
    @discardableResult
    func restore(_ snapshot: ClipboardSnapshot, ifChangeCountEquals expected: Int) -> Bool {
        guard pasteboard.changeCount == expected else { return false }
        pasteboard.clearContents()
        let items: [NSPasteboardItem] = snapshot.items.map { representations in
            let item = NSPasteboardItem()
            for representation in representations {
                item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
        return true
    }
}

struct ClipboardRepresentation {
    var type: String
    var data: Data
}

struct ClipboardSnapshot {
    var items: [[ClipboardRepresentation]]
    var changeCount: Int
}
#endif
