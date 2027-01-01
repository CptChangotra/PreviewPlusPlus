import CryptoKit
import Foundation

enum EPUBExtractionCache {
    /// The most a book may unpack to: its own size plus 20 times that, where the extra is at least 100 MB and at most 1 GB.
    /// Pictures and audio barely shrink in an archive, so large real books stay well under this.
    static func unpackedSizeLimit(forArchiveSize size: Int64) -> Int64 {
        size + min(max(size * 20, 100_000_000), 1_000_000_000)
    }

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
        let tooLargeMarker = destination.appendingPathComponent(".too-large")
        if forceRefresh {
            try? fileManager.removeItem(at: destination)
        } else if fileManager.fileExists(atPath: marker.path) {
            return destination
        } else if fileManager.fileExists(atPath: tooLargeMarker.path) {
            // Search visits every book again on each query, so don't unpack a rejected one twice.
            throw EPUBEngineError.unpacksTooLarge(epubURL)
        }

        // Publish a complete directory in one move so concurrent readers never see partial extraction.
        let staging = cacheRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        // unzip reads `[1]`, `*` and `?` in a name as a pattern, and then unpacks another book that fits it.
        let archive = staging.appendingPathExtension("epub")
        try fileManager.createSymbolicLink(at: archive, withDestinationURL: epubURL)
        defer { try? fileManager.removeItem(at: archive) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", archive.path, "-d", staging.path]
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        // unzip ignores the sizes an archive declares, so measure what it really writes.
        let limit = unpackedSizeLimit(forArchiveSize: size)
        var isTooLarge = false
        while finished.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            if diskUsage(of: staging, exceeds: limit) {
                isTooLarge = true
                process.terminate()
                finished.wait()
                break
            }
        }
        if isTooLarge || diskUsage(of: staging, exceeds: limit) {
            try? fileManager.removeItem(at: staging)
            try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            try? Data().write(to: tooLargeMarker)
            throw EPUBEngineError.unpacksTooLarge(epubURL)
        }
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

    private static func diskUsage(of directory: URL, exceeds limit: Int64) -> Bool {
        let keys: Set<URLResourceKey> = [.fileSizeKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else { return false }
        var total: Int64 = 0
        for case let file as URL in files {
            // Every item takes disk space, so an archive of countless empty files counts too.
            total += max(4096, Int64((try? file.resourceValues(forKeys: keys))?.fileSize ?? 0))
            if total > limit { return true }
        }
        return false
    }
}
