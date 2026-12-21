import Compression
import Foundation

/// Reads single files straight out of a zipped book, without unpacking it.
/// Finder's preview needs this because its sandbox can't run `/usr/bin/unzip`, which the reader uses.
/// Every number in the archive comes from a stranger, so each one is checked before use.
struct EPUBArchive: Sendable {
    static let maxFileSize = 50_000_000
    private static let maxFiles = 50_000

    private struct Entry { let path: String; let flags, method, packedSize, size, offset: Int }
    private let data: Data
    private let entries: [String: Entry]

    init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    init(data: Data) throws {
        self.data = data
        // The file list's position is stored at the end, before a comment of at most 65535 bytes.
        let last = data.count - 22
        guard last >= 0, let end = stride(from: last, through: max(0, last - 65_535), by: -1)
            .first(where: { (try? Self.number(data, $0, 4)) == 0x0605_4B50 }) else { throw CocoaError(.fileReadCorruptFile) }
        let count = try Self.number(data, end + 10, 2)
        var position = try Self.number(data, end + 16, 4)
        var entries: [String: Entry] = [:]
        for _ in 0..<min(count, Self.maxFiles) {
            guard try Self.number(data, position, 4) == 0x0201_4B50 else { throw CocoaError(.fileReadCorruptFile) }
            let nameLength = try Self.number(data, position + 28, 2)
            let name = try Self.bytes(data, position + 46, nameLength)
            let path = String(decoding: name, as: UTF8.self)
            entries[Self.key(path)] = Entry(
                path: path,
                flags: try Self.number(data, position + 8, 2),
                method: try Self.number(data, position + 10, 2),
                packedSize: try Self.number(data, position + 20, 4),
                size: try Self.number(data, position + 24, 4),
                offset: try Self.number(data, position + 42, 4)
            )
            position += try 46 + nameLength + Self.number(data, position + 30, 2) + Self.number(data, position + 32, 2)
        }
        self.entries = entries
    }

    var paths: [String] { entries.values.map(\.path) }

    func contains(_ path: String) -> Bool { entries[Self.key(path)] != nil }

    func contents(of path: String) throws -> Data {
        guard let entry = entries[Self.key(path)] else { throw CocoaError(.fileReadNoSuchFile) }
        let isEncrypted = entry.flags & 1 != 0
        guard !isEncrypted, entry.size <= Self.maxFileSize,
              try Self.number(data, entry.offset, 4) == 0x0403_4B50 else { throw CocoaError(.fileReadCorruptFile) }
        let start = try entry.offset + 30 + Self.number(data, entry.offset + 26, 2) + Self.number(data, entry.offset + 28, 2)
        let packed = try Self.bytes(data, start, entry.packedSize)
        switch entry.method {
        case 0: return Data(packed)
        case 8 where entry.size == 0: return Data()
        case 8:
            // The buffer has the size the archive declares, so a file that unpacks to more can't take more memory.
            var output = Data(count: entry.size)
            let written = output.withUnsafeMutableBytes { target in
                packed.withUnsafeBytes { source in
                    guard let to = target.bindMemory(to: UInt8.self).baseAddress,
                          let from = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(to, entry.size, from, source.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw CocoaError(.fileReadCorruptFile) }
            return output
        default: throw CocoaError(.fileReadCorruptFile)
        }
    }

    /// Unpacked books sit on a disk that ignores case and accent encoding, so sloppy links work there. They must work here too.
    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    private static func bytes(_ data: Data, _ start: Int, _ count: Int) throws -> Data {
        guard start >= 0, count >= 0, start <= data.count - count else { throw CocoaError(.fileReadCorruptFile) }
        return data[(data.startIndex + start)..<(data.startIndex + start + count)]
    }

    private static func number(_ data: Data, _ start: Int, _ count: Int) throws -> Int {
        try bytes(data, start, count).reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}
