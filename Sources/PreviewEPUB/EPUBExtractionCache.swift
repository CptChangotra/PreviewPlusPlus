import CryptoKit
import Foundation

enum EPUBExtractionCache {
    static func directory(for epubURL: URL, forceRefresh: Bool = false) throws -> URL {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: epubURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return epubURL
        }
        let attributes = try? fileManager.attributesOfItem(atPath: epubURL.path)
        let modification = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let input = "\(epubURL.path)|\(modification)|\(size)"
        let hash = SHA256.hash(data: Data(input.utf8)).prefix(12)
        let directoryName = hash.map { String(format: "%02x", $0) }.joined()
        let cacheRoot = fileManager.temporaryDirectory.appendingPathComponent("PreviewPlusPlusEPUB", isDirectory: true)
        let destination = cacheRoot.appendingPathComponent(directoryName, isDirectory: true)
        let marker = destination.appendingPathComponent(".extracted")
        if forceRefresh {
            try? fileManager.removeItem(at: destination)
        } else if fileManager.fileExists(atPath: marker.path) {
            return destination
        }

        // Publish a complete directory in one move so concurrent readers never see partial extraction.
        let staging = cacheRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", epubURL.path, "-d", staging.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        // unzip exit code 1 indicates non-fatal warnings (e.g. extra bytes or encoding/backslash notices).
        let extractedItems = (try? fileManager.contentsOfDirectory(atPath: staging.path)) ?? []
        guard (process.terminationStatus == 0 || process.terminationStatus == 1), !extractedItems.isEmpty else {
            throw EPUBEngineError.unreadableArchive(epubURL)
        }
        try Data().write(to: staging.appendingPathComponent(".extracted"))
        do {
            try fileManager.moveItem(at: staging, to: destination)
        } catch {
            // Another extraction of the same version may have won the race.
            guard fileManager.fileExists(atPath: marker.path) else { throw error }
        }
        return destination
    }
}
