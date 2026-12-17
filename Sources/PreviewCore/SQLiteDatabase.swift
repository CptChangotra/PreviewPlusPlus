import Foundation
import SQLite3

public enum SQLiteError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case bindFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): "SQLite open failed: \(msg)"
        case .prepareFailed(let msg): "SQLite prepare failed: \(msg)"
        case .stepFailed(let msg): "SQLite step failed: \(msg)"
        case .bindFailed(let msg): "SQLite bind failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Sendable {
    case text(String)
    case integer(Int64)
    case real(Double)
    case blob(Data)
    case null
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Minimal, zero-dependency native SQLite3 wrapper optimized for low memory and battery footprint.
public final class SQLiteDatabase: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.previewplusplus.sqlite", qos: .userInitiated)

    private let queueKey = DispatchSpecificKey<Bool>()

    public let path: String

    public init(path: String, readOnly: Bool = false) throws {
        self.path = path
        queue.setSpecific(key: queueKey, value: true)
        if !readOnly && path != ":memory:" {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_FULLMUTEX | (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        if sqlite3_open_v2(path, &handle, flags, nil) != SQLITE_OK {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            sqlite3_close(handle)
            throw SQLiteError.openFailed(message)
        }
        self.db = handle

        guard !readOnly else { return }
        try execute("PRAGMA foreign_keys = ON;")
        if path != ":memory:" {
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA synchronous = NORMAL;")
        }
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    public func execute(_ sql: String, bindings: [SQLiteValue] = []) throws {
        try withConnection {
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            try bind(bindings, to: stmt)
            try step(stmt)
        }
    }

    /// Reuses one prepared statement for a sequence of binding sets.
    func executeBatch<Rows: Sequence>(_ sql: String, bindings rows: Rows) throws where Rows.Element == [SQLiteValue] {
        try withConnection {
            var iterator = rows.makeIterator()
            guard let first = iterator.next() else { return }
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }

            try bind(first, to: stmt)
            try step(stmt)
            while let row = iterator.next() {
                guard sqlite3_reset(stmt) == SQLITE_OK, sqlite3_clear_bindings(stmt) == SQLITE_OK else {
                    throw SQLiteError.bindFailed(lastErrorMessage())
                }
                try bind(row, to: stmt)
                try step(stmt)
            }
        }
    }

    public func query<T>(
        _ sql: String,
        bindings: [SQLiteValue] = [],
        mapRow: (SQLiteRow) throws -> T
    ) throws -> [T] {
        try withConnection {
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            try bind(bindings, to: stmt)

            var results: [T] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    let row = SQLiteRow(statement: stmt)
                    results.append(try mapRow(row))
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw SQLiteError.stepFailed(lastErrorMessage())
                }
            }
            return results
        }
    }

    public func inTransaction(_ body: () throws -> Void) throws {
        // Keep the connection reserved from BEGIN through COMMIT or ROLLBACK.
        try withConnection {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                try body()
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    private func withConnection<T>(_ body: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            return try body()
        }
        return try queue.sync(execute: body)
    }

    private func step(_ statement: OpaquePointer) throws {
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw SQLiteError.stepFailed(lastErrorMessage())
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let db else {
            throw SQLiteError.openFailed("Database handle is closed")
        }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            throw SQLiteError.prepareFailed("\(lastErrorMessage()) [SQL: \(sql)]")
        }
        guard let prepared = stmt else {
            throw SQLiteError.prepareFailed("Null statement returned")
        }
        return prepared
    }

    private func bind(_ values: [SQLiteValue], to stmt: OpaquePointer) throws {
        for (index, value) in values.enumerated() {
            let column = Int32(index + 1)
            let rc: Int32
            switch value {
            case .text(let string):
                rc = sqlite3_bind_text(stmt, column, string, -1, sqliteTransient)
            case .integer(let intVal):
                rc = sqlite3_bind_int64(stmt, column, intVal)
            case .real(let doubleVal):
                rc = sqlite3_bind_double(stmt, column, doubleVal)
            case .blob(let data):
                if data.isEmpty {
                    rc = sqlite3_bind_zeroblob(stmt, column, 0)
                } else {
                    rc = data.withUnsafeBytes { rawBuffer in
                        sqlite3_bind_blob(
                            stmt,
                            column,
                            rawBuffer.baseAddress,
                            Int32(data.count),
                            sqliteTransient
                        )
                    }
                }
            case .null:
                rc = sqlite3_bind_null(stmt, column)
            }
            if rc != SQLITE_OK {
                throw SQLiteError.bindFailed(lastErrorMessage())
            }
        }
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Closed database" }
        return String(cString: sqlite3_errmsg(db))
    }
}

public struct SQLiteRow {
    private let statement: OpaquePointer

    fileprivate init(statement: OpaquePointer) {
        self.statement = statement
    }

    public func string(at index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: ptr)
    }

    public func int(at index: Int32) -> Int {
        Int(sqlite3_column_int64(statement, index))
    }

    public func int64(at index: Int32) -> Int64 {
        sqlite3_column_int64(statement, index)
    }

    public func double(at index: Int32) -> Double {
        sqlite3_column_double(statement, index)
    }

    public func optionalDouble(at index: Int32) -> Double? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return sqlite3_column_double(statement, index)
    }

    public func bool(at index: Int32) -> Bool {
        sqlite3_column_int64(statement, index) != 0
    }

    public func data(at index: Int32) -> Data? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        let byteCount = Int(sqlite3_column_bytes(statement, index))
        guard byteCount > 0, let bytes = sqlite3_column_blob(statement, index) else {
            return Data()
        }
        return Data(bytes: bytes, count: byteCount)
    }
}
