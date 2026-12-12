import Foundation
@testable import PreviewCore
import XCTest

final class SQLiteDatabaseTests: XCTestCase {
    @MainActor
    func testConcurrentTransactionsDoNotInterleaveTheirWrites() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        try db.execute("CREATE TABLE writes (worker INTEGER, step INTEGER);")

        try await withThrowingTaskGroup(of: Void.self) { tasks in
            for worker in Int64(0)..<12 {
                tasks.addTask {
                    try db.inTransaction {
                        try db.execute("INSERT INTO writes VALUES (?, 1);", bindings: [.integer(worker)])
                        Thread.sleep(forTimeInterval: 0.001)
                        try db.execute("INSERT INTO writes VALUES (?, 2);", bindings: [.integer(worker)])
                    }
                }
            }
            try await tasks.waitForAll()
        }

        let rows = try db.query("SELECT worker, step FROM writes ORDER BY rowid;") { ($0.int64(at: 0), $0.int(at: 1)) }
        XCTAssertEqual(rows.count, 24)
        for start in stride(from: 0, to: rows.count, by: 2) {
            guard rows.indices.contains(start + 1) else { break }
            XCTAssertEqual(rows[start].0, rows[start + 1].0)
            XCTAssertEqual([rows[start].1, rows[start + 1].1], [1, 2])
        }
    }

    func testBatchedStatementsClearBindingsAndRollbackOnFailure() throws {
        let db = try SQLiteDatabase(path: ":memory:")
        try db.execute("CREATE TABLE entries (id INTEGER PRIMARY KEY, label TEXT);")
        try db.executeBatch("INSERT INTO entries VALUES (?, ?);", bindings: [
            [.integer(1), .text("first")],
            [.integer(2)]
        ])
        XCTAssertThrowsError(try db.inTransaction {
            try db.executeBatch("INSERT INTO entries VALUES (?, ?);", bindings: [
                [.integer(3), .text("discard")],
                [.integer(1), .text("duplicate")]
            ])
        })
        let labels = try db.query("SELECT label FROM entries ORDER BY id;") { $0.string(at: 0) }
        XCTAssertEqual(labels, ["first", nil])
    }
}
