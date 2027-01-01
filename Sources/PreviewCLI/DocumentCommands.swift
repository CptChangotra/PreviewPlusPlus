import Foundation
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewPDF

enum DocumentCommands {
    static let names = ["list", "search", "read", "ocr", "annotations"]

    private struct ListedFile: Encodable {
        let path: String
        let kind: DocumentKind
    }

    private struct FileText: Encodable {
        let path: String
        let text: String
    }

    private struct FileAnnotation: Encodable {
        let page: Int
        let type: String
        let text: String
        let bounds: CGRect
    }

    static func run(_ arguments: [String]) -> Int32? {
        guard let command = arguments.first, names.contains(command) else { return nil }
        if command == "search" { return runSearch(Array(arguments.dropFirst())) }
        guard arguments.count == 2 || (command == "list" && arguments.count == 1) else {
            stderr("Usage: ppp \(command) \(command == "list" ? "[folder]" : "<file>")")
            return 64
        }

        let url = URL(fileURLWithPath: arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
            .standardizedFileURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else {
            stderr("File or folder not found: \(url.path)")
            return 66
        }

        do {
            if command == "list" {
                guard directory.boolValue else {
                    stderr("Expected a folder: \(url.path)")
                    return 64
                }
                let keys: [URLResourceKey] = [.isDirectoryKey]
                _ = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
                let files = FileSystemService().listSupportedFiles(at: url).sorted {
                    $0.path.localizedStandardCompare($1.path) == .orderedAscending
                }
                try output(files.map { ListedFile(path: $0.path, kind: DocumentKind.detect(for: $0)) })
                return 0
            }
            let kind = DocumentKind.detect(for: url)
            // An unpacked book is a folder that opens as a file.
            guard !directory.boolValue || kind == .epub else {
                stderr("Expected a file: \(url.path)")
                return 64
            }

            switch (command, kind) {
            case ("annotations", .pdf):
                let engine = PDFDocumentEngine()
                let document = try engine.openDocument(at: url)
                guard !document.isLocked else { throw CocoaError(.fileReadNoPermission) }
                try output(engine.collectAnnotations(in: document).map {
                    FileAnnotation(page: $0.pageIndex + 1, type: $0.kindLabel, text: $0.excerpt, bounds: $0.annotation.bounds)
                })
            case ("annotations", .epub):
                try output(try bookAnnotations(for: url))
            case ("ocr", .image), ("read", .image):
                let lines = try DocumentTextRecognition.imageLines(at: url)
                try output(FileText(path: url.path, text: lines.map(\.text).joined(separator: "\n")))
            case ("ocr", .pdf), ("read", .pdf):
                let pages = try DocumentTextRecognition.pdfText(at: url, recognizeScanned: command == "ocr")
                try output(FileText(path: url.path, text: pages.joined(separator: "\n\n")))
            case ("read", .markdown), ("read", .text), ("read", .json):
                try output(FileText(path: url.path, text: try String(contentsOf: url, encoding: .utf8)))
            case ("read", .rtf):
                try output(FileText(path: url.path, text: try RTFDocument(contentsOf: url).storage.string))
            case ("read", .epub):
                let epub = try EPUBDocumentEngine().openEPUB(at: url)
                let text = try epub.chapters.map { try EPUBChapterText.read(from: $0.fileURL) }.joined(separator: "\n\n")
                try output(FileText(path: url.path, text: text))
            default:
                stderr("Unsupported format for \(command): \(url.lastPathComponent)")
                return 65
            }
            return 0
        } catch {
            stderr(error.localizedDescription)
            return 74
        }
    }

    static func output(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: data)
    }

    static func stderr(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
