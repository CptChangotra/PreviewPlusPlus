import Foundation
import PDFKit
import PreviewCore

/// Keeps the original Markdown as a single PDF metadata keyword for a lossless local round trip.
public enum MarkdownPDFConversion {
    private static let sourceMarker = "PreviewPlusPlusMarkdown:v1:"

    public static func pdfData(_ data: Data, preserving markdown: String) throws -> Data {
        guard let document = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        var attributes = document.documentAttributes ?? [:]
        let payload = Data(markdown.utf8).base64EncodedString()
        attributes[PDFDocumentAttribute.keywordsAttribute] = [sourceMarker + payload]
        document.documentAttributes = attributes
        guard let result = document.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    public static func markdown(from url: URL) throws -> String {
        guard let document = PDFDocument(url: url), !document.isLocked else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let stored = document.documentAttributes?[PDFDocumentAttribute.keywordsAttribute]
        let keywords = (stored as? [String]) ?? (stored as? String).map { [$0] } ?? []
        if let source = keywords.first(where: { $0.hasPrefix(sourceMarker) }),
           let data = Data(base64Encoded: String(source.dropFirst(sourceMarker.count))),
           let markdown = String(data: data, encoding: .utf8) {
            return markdown
        }

        return try DocumentTextRecognition.pdfText(at: url)
            .map { page in
                page.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                    let line = line.replacingOccurrences(of: #"^\s*[•◦▪]\s+"#, with: "- ", options: .regularExpression)
                    return line.trimmingCharacters(in: .newlines)
                }.joined(separator: "\n")
            }
            .joined(separator: "\n\n")
    }
}
