import AppKit
import Observation

/// The text system edits this storage directly. Keep document-level attributes
/// (such as margins and paper size) alongside the character and paragraph runs.
@Observable
public final class RTFDocument {
    // Only observers of the rendered text (such as Find) need to refresh on each keystroke.
    public var text: String {
        access(keyPath: \.text)
        return storage.string
    }

    public func didEdit() {
        withMutation(keyPath: \.text) {}
    }

    public let storage: NSTextStorage
    public let readOnlyReason: String?
    private let attributes: [NSAttributedString.DocumentAttributeKey: Any]

    /// Reuse the open buffer after a reload so native undo still targets its attributed runs.
    public init(storage: NSTextStorage, metadataFrom document: RTFDocument) {
        self.storage = storage
        self.attributes = document.attributes
        self.readOnlyReason = document.readOnlyReason
    }

    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.starts(with: #"{\rtf"#.utf8) else { throw CocoaError(.fileReadCorruptFile) }
        var attributes: NSDictionary?
        let content = try NSAttributedString(
            data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: &attributes
        )
        self.storage = NSTextStorage(attributedString: content)
        let options = attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]
        self.attributes = options
        if Self.hasEmbeddedObjects(data) || content.containsAttachments(in: NSRange(location: 0, length: content.length)) {
            readOnlyReason = "Read-only. Embedded pictures or objects may be missing from this view."
        } else if (options[.readOnly] as? NSNumber)?.intValue ?? 0 > 0 {
            readOnlyReason = "This rich text document is marked read-only."
        } else {
            readOnlyReason = nil
        }
    }

    // AppKit silently drops RTF pictures and OLE objects on import, before we can
    // inspect the attributed string. Ignore escaped backslashes in ordinary text.
    private static func hasEmbeddedObjects(_ data: Data) -> Bool {
        for word in [#"\pict"#, #"\object"#, #"\NeXTGraphic"#] {
            let marker = Data(word.utf8)
            var start = data.startIndex
            while let match = data.range(of: marker, in: start..<data.endIndex) {
                var index = match.lowerBound
                while index > data.startIndex && data[index - 1] == 92 { index -= 1 }
                if (match.lowerBound - index).isMultiple(of: 2) { return true }
                start = match.upperBound
            }
        }
        return false
    }

    public func data() throws -> Data {
        guard readOnlyReason == nil else { throw CocoaError(.fileWriteNoPermission) }
        guard !storage.containsAttachments(in: NSRange(location: 0, length: storage.length)) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "RTF cannot save attachments."])
        }
        var options = attributes
        options[.documentType] = NSAttributedString.DocumentType.rtf
        return try storage.data(from: NSRange(location: 0, length: storage.length), documentAttributes: options)
    }

    public static func emptyData() throws -> Data {
        try NSAttributedString(string: "").data(
            from: NSRange(location: 0, length: 0), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }
}
