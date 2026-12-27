import Foundation
import SQLite3

/// Values bindable to a statement parameter.
enum SQLiteValue {
    case null
    case int(Int64)
    case real(Double)
    case text(String)

    static func optionalText(_ value: String?) -> SQLiteValue {
        guard let value else { return .null }
        return .text(value)
    }

    static func optionalDate(_ value: Date?) -> SQLiteValue {
        guard let value else { return .null }
        return .real(value.timeIntervalSince1970)
    }
}

/// One result row, read by column index.
struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    func isNull(_ index: Int32) -> Bool {
        sqlite3_column_type(statement, index) == SQLITE_NULL
    }

    func text(_ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }

    func optionalText(_ index: Int32) -> String? {
        isNull(index) ? nil : text(index)
    }

    func int(_ index: Int32) -> Int64 {
        sqlite3_column_int64(statement, index)
    }

    func date(_ index: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }

    func optionalDate(_ index: Int32) -> Date? {
        isNull(index) ? nil : date(index)
    }
}

/// Minimal synchronous SQLite connection. Not thread-safe: callers serialize
/// access (`TaskStore` does so with a lock).
final class SQLiteConnection {
    private var db: OpaquePointer?

    /// `SQLITE_TRANSIENT`: SQLite copies bound strings before we release them.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            db = nil
            throw TaskStoreError.sqlite(message)
        }
        // Another process (the MCP server or the app) may hold the write lock
        // briefly; wait instead of failing with SQLITE_BUSY.
        sqlite3_busy_timeout(db, 3_000)
    }

    deinit {
        sqlite3_close(db)
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw lastError()
        }
    }

    func run(_ sql: String, _ values: [SQLiteValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw lastError()
        }
    }

    func query<T>(_ sql: String, _ values: [SQLiteValue] = [], map: (SQLiteRow) throws -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var results: [T] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw lastError() }
            results.append(try map(SQLiteRow(statement: statement)))
        }
        return results
    }

    var changes: Int {
        Int(sqlite3_changes(db))
    }

    var lastInsertRowID: Int64 {
        sqlite3_last_insert_rowid(db)
    }

    /// Runs `body` inside `BEGIN IMMEDIATE`, so concurrent writers queue on
    /// the busy timeout instead of failing mid-transaction.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String, _ values: [SQLiteValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw lastError()
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .null: sqlite3_bind_null(statement, index)
            case let .int(number): sqlite3_bind_int64(statement, index, number)
            case let .real(number): sqlite3_bind_double(statement, index, number)
            case let .text(string): sqlite3_bind_text(statement, index, string, -1, Self.transient)
            }
        }
        return statement
    }

    private func lastError() -> TaskStoreError {
        .sqlite(db.map { String(cString: sqlite3_errmsg($0)) } ?? "no connection")
    }
}
