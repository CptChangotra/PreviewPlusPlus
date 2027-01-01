import AppKit
import Foundation
import PDFKit
import PreviewCore

/// Pure PDFKit + CoreGraphics engine for viewing, annotating, and editing PDFs.
public final class PDFDocumentEngine: @unchecked Sendable {
    let thumbnailCache = PDFThumbnailCache()

    public init() {}

    public func openDocument(at url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url), document.isLocked || document.pageCount > 0 else {
            throw PDFEngineError.unreadableDocument(url)
        }
        PDFFormActions.keep(in: document)
        return document
    }

    public func openUnlockedDocument(at url: URL, passwordProvider: ((URL) -> String?)? = nil) throws -> PDFDocument {
        let document = try openDocument(at: url)
        if document.isLocked {
            if let password = passwordProvider?(url), document.unlock(withPassword: password), !document.isLocked {
                guard document.pageCount > 0 else { throw PDFEngineError.unreadableDocument(url) }
                PDFFormActions.keep(in: document)
                return document
            }
            throw PDFEngineError.lockedDocument(url)
        }
        guard document.pageCount > 0 else {
            throw PDFEngineError.unreadableDocument(url)
        }
        return document
    }

    public func save(
        _ document: PDFDocument, to url: URL, flattenAnnotations: Bool = false, beforeCommit: () throws -> Void = {}
    ) throws {
        let dir = url.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(UUID().uuidString).pdf.tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let options: [PDFDocumentWriteOption: Any]? = flattenAnnotations ? [.burnInAnnotationsOption: true] : nil
        guard Self.withoutLostOutlineEntries(in: document, { document.write(to: tempURL, withOptions: options) }) else {
            throw PDFEngineError.failedToWriteDocument(url)
        }
        try PDFFormActions.restoreNames(in: tempURL, of: document)
        // PDFKit writes a protected PDF back with its passwords and permissions. Never replace one with an open copy.
        if document.isEncrypted, PDFDocument(url: tempURL)?.isEncrypted != true {
            throw PDFEngineError.encryptedWriteUnsupported
        }
        try beforeCommit()
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url, NSUnderlyingErrorKey: error])
        }
    }
}

public extension PDFDocument {
    /// A PDF opened with its password can be marked up like any other, unless its author forbids it.
    var canBeAnnotated: Bool { !isLocked && allowsCommenting }
}
