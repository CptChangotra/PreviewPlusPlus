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

    public static func read(at url: URL) throws -> Self? {
        var metadata = stat()
        guard stat(url.path, &metadata) == 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        let digest = computeSHA256(at: url)
        return Self(
            device: metadata.st_dev, inode: metadata.st_ino, size: metadata.st_size,
            modifiedSeconds: metadata.st_mtimespec.tv_sec, modifiedNanoseconds: metadata.st_mtimespec.tv_nsec,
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
        guard let version = try Self.read(at: url) else { throw DocumentFileError.missing }
        let value = try read()
        guard try Self.read(at: url) == version else { throw DocumentFileError.changed }
        return (value, version)
    }

    /// Serialize Preview++ saves across processes on the parent directory, whose inode
    /// remains stable when a document is replaced atomically.
    public func replacing<Value>(at url: URL, write: (URL) throws -> Value) throws -> (Value, Self) {
        try Self.withDirectoryLock(around: url) { target in
            guard let current = try Self.read(at: target) else { throw DocumentFileError.missing }
            guard current == self else { throw DocumentFileError.changed }
            guard FileManager.default.isWritableFile(atPath: target.path) else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
            }
            let value = try write(target)
            guard let saved = try Self.read(at: target) else { throw DocumentFileError.missing }
            return (value, saved)
        }
    }

    /// Force-writes over the file on disk regardless of external edits.
    public static func overwrite<Value>(at url: URL, write: (URL) throws -> Value) throws -> (Value, Self) {
        try withDirectoryLock(around: url) { target in
            if try Self.read(at: target) != nil {
                guard FileManager.default.isWritableFile(atPath: target.path) else {
                    throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
                }
            }
            let value = try write(target)
            guard let saved = try Self.read(at: target) else { throw DocumentFileError.missing }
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
