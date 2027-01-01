import Foundation
import CryptoKit
import Darwin

/// The on-disk revision a document was loaded or last saved from.
public struct DocumentFileVersion: Equatable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    private let size: off_t
    private let modifiedSeconds: Int
    private let modifiedNanoseconds: Int
    private let contentDigest: Data?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.device == rhs.device,
           lhs.inode == rhs.inode,
           lhs.size == rhs.size,
           lhs.modifiedSeconds == rhs.modifiedSeconds,
           lhs.modifiedNanoseconds == rhs.modifiedNanoseconds {
            return true
        }
        if let a = lhs.contentDigest, let b = rhs.contentDigest, lhs.size == rhs.size {
            return a == b
        }
        return false
    }

    public var hasContentDigest: Bool { contentDigest != nil }

    private static let eagerDigestByteLimit: off_t = 256 * 1024

    public static func read(at url: URL, includeDigest: Bool = true) throws -> Self? {
        guard let base = try readStat(at: url) else { return nil }
        guard includeDigest else { return base }
        return base.withComputedDigest(at: url)
    }

    private static func readStat(at url: URL) throws -> Self? {
        var metadata = stat()
        guard stat(url.path, &metadata) == 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        return Self(
            device: metadata.st_dev, inode: metadata.st_ino, size: metadata.st_size,
            modifiedSeconds: metadata.st_mtimespec.tv_sec, modifiedNanoseconds: metadata.st_mtimespec.tv_nsec,
            contentDigest: nil
        )
    }

    public func withComputedDigest(at url: URL) -> Self {
        guard contentDigest == nil else { return self }
        let digest = Self.computeSHA256(at: url)
        return Self(
            device: device, inode: inode, size: size,
            modifiedSeconds: modifiedSeconds, modifiedNanoseconds: modifiedNanoseconds,
            contentDigest: digest
        )
    }

    private static func computeSHA256(at url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return Data(hasher.finalize())
    }

    public static func checkedRead<Value>(at url: URL, read: () throws -> Value) throws -> (Value, Self) {
        guard let before = try Self.readStat(at: url) else { throw DocumentFileError.missing }
        let value = try read()
        guard let after = try Self.readStat(at: url) else { throw DocumentFileError.missing }
        if after == before {
            let version = before.size <= eagerDigestByteLimit ? before.withComputedDigest(at: url) : before
            return (value, version)
        }
        let beforeHashed = before.withComputedDigest(at: url)
        let afterHashed = after.withComputedDigest(at: url)
        guard afterHashed == beforeHashed else { throw DocumentFileError.changed }
        return (value, afterHashed)
    }

    /// Serialize Preview++ saves across processes on the parent directory, whose inode
    /// remains stable when a document is replaced atomically.
    public func replacing<Value>(at url: URL, write: (URL) throws -> Value) throws -> (Value, Self) {
        try Self.withDirectoryLock(around: url) { target in
            guard let currentStat = try Self.readStat(at: target) else { throw DocumentFileError.missing }
            if currentStat != self {
                guard self.contentDigest != nil else { throw DocumentFileError.changed }
                let currentHashed = currentStat.withComputedDigest(at: target)
                guard currentHashed == self else { throw DocumentFileError.changed }
            }
            guard FileManager.default.isWritableFile(atPath: target.path) else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
            }
            let value = try write(target)
            guard let savedStat = try Self.readStat(at: target) else { throw DocumentFileError.missing }
            let saved = savedStat.size <= Self.eagerDigestByteLimit ? savedStat.withComputedDigest(at: target) : savedStat
            return (value, saved)
        }
    }

    /// Force-writes over the file on disk regardless of external edits.
    public static func overwrite<Value>(at url: URL, write: (URL) throws -> Value) throws -> (Value, Self) {
        try withDirectoryLock(around: url) { target in
            if try Self.readStat(at: target) != nil {
                guard FileManager.default.isWritableFile(atPath: target.path) else {
                    throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
                }
            }
            let value = try write(target)
            guard let savedStat = try Self.readStat(at: target) else { throw DocumentFileError.missing }
            let saved = savedStat.size <= eagerDigestByteLimit ? savedStat.withComputedDigest(at: target) : savedStat
            return (value, saved)
        }
    }

    private static func withDirectoryLock<T>(around url: URL, _ body: (URL) throws -> T) throws -> T {
        let target = url.resolvingSymlinksInPath()
        let directory = target.deletingLastPathComponent()
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw DocumentFileError.saveInProgress }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try body(target)
    }
}

extension FileManager {
    /// Changes what is in a file and keeps what belongs to it, such as Finder tags and its creation date.
    /// An atomic write puts a new file in its place, without them.
    public func replaceContents(of url: URL, with data: Data) throws {
        guard fileExists(atPath: url.path) else { return try data.write(to: url, options: .atomic) }
        do {
            let folder = try self.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
            defer { try? removeItem(at: folder) }
            let replacement = folder.appendingPathComponent(url.lastPathComponent)
            try data.write(to: replacement)
            _ = try replaceItemAt(url, withItemAt: replacement)
        } catch {
            // Not every disk can do this. Saving the text matters more than the tags.
            try data.write(to: url, options: .atomic)
        }
    }
}

public enum DocumentFileError: LocalizedError {
    case missing
    case changed
    case invalidMarkdown
    case saveInProgress

    public var errorDescription: String? {
        switch self {
        case .missing: "The original file was moved or deleted."
        case .changed: "The file has changed on disk since it was opened."
        case .invalidMarkdown: "This file is not valid UTF-8 text."
        case .saveInProgress: "Another Preview++ save is in progress in this folder. Try again."
        }
    }
}
