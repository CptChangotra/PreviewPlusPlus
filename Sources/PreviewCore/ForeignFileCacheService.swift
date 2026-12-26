import CryptoKit
import Foundation

public struct ForeignFileCacheEntry: Codable, Hashable, Sendable {
    public let cacheID: UUID
    public let sessionID: UUID
    public var originalPath: String
    public var bookmarkData: Data?
    public let contentSHA256: String
    public let byteCount: Int64
    public let relativeCachePath: String

    public init(
        cacheID: UUID,
        sessionID: UUID,
        originalPath: String,
        bookmarkData: Data?,
        contentSHA256: String,
        byteCount: Int64,
        relativeCachePath: String
    ) {
        self.cacheID = cacheID
        self.sessionID = sessionID
        self.originalPath = originalPath
        self.bookmarkData = bookmarkData
        self.contentSHA256 = contentSHA256
        self.byteCount = byteCount
        self.relativeCachePath = relativeCachePath
    }
}

public enum ForeignFileCacheResult: Sendable {
    case cached(ForeignFileCacheEntry)
    case capExceeded(limitBytes: Int64)
    case failed(String)
}

public enum ForeignFileRestoreResolution: Sendable {
    case original(URL)
    case cache(URL, ForeignFileCacheEntry)
    case unavailable
}

/// Manages session-scoped temporary snapshot copies of foreign PDFs opened via drag-and-drop,
/// keeping Cmd+Shift+T functional without copying files into any workspace folder.
public final class ForeignFileCacheService: @unchecked Sendable {
    public static let defaultCapBytes: Int64 = 500 * 1024 * 1024

    public let baseDirectoryURL: URL
    public let capBytes: Int64

    private let lock = NSLock()
    private var entriesBySession: [UUID: [ForeignFileCacheEntry]] = [:]

    public init(baseDirectoryURL: URL? = nil, capBytes: Int64 = defaultCapBytes) {
        if let baseDirectoryURL {
            self.baseDirectoryURL = baseDirectoryURL.standardizedFileURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let bundleID = Bundle.main.bundleIdentifier ?? "com.previewplusplus.app"
            self.baseDirectoryURL = caches
                .appendingPathComponent(bundleID, isDirectory: true)
                .appendingPathComponent("ForeignFiles", isDirectory: true)
                .standardizedFileURL
        }
        self.capBytes = max(0, capBytes)
        ensureExcludedDirectory(self.baseDirectoryURL)
    }

    public func cacheFile(_ fileURL: URL, forSession sessionID: UUID) -> ForeignFileCacheResult {
        let standardized = fileURL.standardizedFileURL
        let fm = FileManager.default
        let data: Data
        do {
            data = try Data(contentsOf: standardized)
        } catch {
            return .failed(error.localizedDescription)
        }

        let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let byteCount = Int64(data.count)
        let bookmarkData = try? standardized.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        return lock.withLock {
            var sessionEntries = entriesBySession[sessionID] ?? []

            // Dedupe by original path or SHA256 if snapshot already exists on disk.
            if var existing = sessionEntries.first(where: {
                ($0.originalPath == standardized.path || $0.contentSHA256 == sha256)
                    && cacheFileExistsLocked(for: $0)
            }) {
                if existing.originalPath != standardized.path || existing.bookmarkData != bookmarkData {
                    existing.originalPath = standardized.path
                    if let bookmarkData { existing.bookmarkData = bookmarkData }
                    if let idx = sessionEntries.firstIndex(where: { $0.cacheID == existing.cacheID }) {
                        sessionEntries[idx] = existing
                        entriesBySession[sessionID] = sessionEntries
                    }
                }
                return .cached(existing)
            }

            let usedBytes = sessionEntries.reduce(Int64(0)) { $0 + $1.byteCount }
            if usedBytes + byteCount > capBytes {
                return .capExceeded(limitBytes: capBytes)
            }

            let sessionDir = baseDirectoryURL.appendingPathComponent(sessionID.uuidString, isDirectory: true)
            ensureExcludedDirectory(sessionDir)

            let cacheID = UUID()
            let relative = "\(sessionID.uuidString)/\(cacheID.uuidString).pdf"
            var destURL = sessionDir.appendingPathComponent("\(cacheID.uuidString).pdf")

            do {
                try data.write(to: destURL, options: .atomic)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? destURL.setResourceValues(values)
            } catch {
                return .failed(error.localizedDescription)
            }

            guard fm.fileExists(atPath: destURL.path) else {
                return .failed("Cache file verification failed.")
            }

            let entry = ForeignFileCacheEntry(
                cacheID: cacheID,
                sessionID: sessionID,
                originalPath: standardized.path,
                bookmarkData: bookmarkData,
                contentSHA256: sha256,
                byteCount: byteCount,
                relativeCachePath: relative
            )
            sessionEntries.append(entry)
            entriesBySession[sessionID] = sessionEntries
            return .cached(entry)
        }
    }

    /// Copies a snapshot into another session's folder, for a tab that moves there.
    /// `ignoringCap` is for a tab whose snapshot is the only copy left.
    public func copy(_ entry: ForeignFileCacheEntry, toSession sessionID: UUID, ignoringCap: Bool) -> ForeignFileCacheEntry? {
        guard let source = cacheFileURL(for: entry) else { return nil }
        return lock.withLock {
            var sessionEntries = entriesBySession[sessionID] ?? []
            let usedBytes = sessionEntries.reduce(Int64(0)) { $0 + $1.byteCount }
            guard ignoringCap || usedBytes + entry.byteCount <= capBytes else { return nil }

            let sessionDir = baseDirectoryURL.appendingPathComponent(sessionID.uuidString, isDirectory: true)
            ensureExcludedDirectory(sessionDir)
            let cacheID = UUID()
            var destination = sessionDir.appendingPathComponent("\(cacheID.uuidString).pdf")
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? destination.setResourceValues(values)
            } catch {
                return nil
            }
            let copy = ForeignFileCacheEntry(
                cacheID: cacheID,
                sessionID: sessionID,
                originalPath: entry.originalPath,
                bookmarkData: entry.bookmarkData,
                contentSHA256: entry.contentSHA256,
                byteCount: entry.byteCount,
                relativeCachePath: "\(sessionID.uuidString)/\(cacheID.uuidString).pdf"
            )
            sessionEntries.append(copy)
            entriesBySession[sessionID] = sessionEntries
            return copy
        }
    }

    public func cacheFileURL(for entry: ForeignFileCacheEntry?) -> URL? {
        guard let entry else { return nil }
        let candidate = baseDirectoryURL.appendingPathComponent(entry.relativeCachePath).standardizedFileURL
        guard isDescendant(candidate, of: baseDirectoryURL) else { return nil }
        return candidate
    }

    public func sessionEntries(for sessionID: UUID) -> [ForeignFileCacheEntry] {
        lock.withLock { entriesBySession[sessionID] ?? [] }
    }

    public func resolveForRestore(entry: ForeignFileCacheEntry?, fallbackPath: String) -> ForeignFileRestoreResolution {
        let fm = FileManager.default
        let primaryPath = entry?.originalPath ?? fallbackPath
        if !primaryPath.isEmpty, fm.fileExists(atPath: primaryPath) {
            return .original(URL(fileURLWithPath: primaryPath))
        }
        if fallbackPath != primaryPath, !fallbackPath.isEmpty, fm.fileExists(atPath: fallbackPath) {
            return .original(URL(fileURLWithPath: fallbackPath))
        }

        if let bookmarkData = entry?.bookmarkData {
            var isStale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), fm.fileExists(atPath: resolved.path) {
                return .original(resolved)
            }
        }

        if let entry, let cacheURL = cacheFileURL(for: entry), fm.fileExists(atPath: cacheURL.path) {
            return .cache(cacheURL, entry)
        }
        return .unavailable
    }

    public func purgeSession(_ sessionID: UUID) {
        lock.withLock {
            entriesBySession.removeValue(forKey: sessionID)
            let sessionDir = baseDirectoryURL.appendingPathComponent(sessionID.uuidString, isDirectory: true).standardizedFileURL
            guard isDescendant(sessionDir, of: baseDirectoryURL),
                  FileManager.default.fileExists(atPath: sessionDir.path) else { return }
            try? FileManager.default.removeItem(at: sessionDir)
        }
    }

    public func sweepOrphans(retaining activeSessionIDs: Set<UUID>) {
        lock.withLock {
            let fm = FileManager.default
            guard let children = try? fm.contentsOfDirectory(
                at: baseDirectoryURL,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: []
            ) else { return }

            for child in children {
                let standardized = child.standardizedFileURL
                guard isDescendant(standardized, of: baseDirectoryURL) else { continue }
                if let resource = try? standardized.resourceValues(forKeys: [.isSymbolicLinkKey]),
                   resource.isSymbolicLink == true {
                    try? fm.removeItem(at: standardized)
                    continue
                }
                if let sessionUUID = UUID(uuidString: standardized.lastPathComponent),
                   activeSessionIDs.contains(sessionUUID) {
                    continue
                }
                try? fm.removeItem(at: standardized)
            }
        }
    }

    private func cacheFileExistsLocked(for entry: ForeignFileCacheEntry) -> Bool {
        guard let url = cacheFileURL(for: entry) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func isDescendant(_ url: URL, of root: URL) -> Bool {
        let baseComponents = root.standardizedFileURL.pathComponents
        let childComponents = url.standardizedFileURL.pathComponents
        return childComponents.count > baseComponents.count
            && Array(childComponents.prefix(baseComponents.count)) == baseComponents
    }

    private func ensureExcludedDirectory(_ url: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }
}
