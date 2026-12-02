import Foundation
import SQLite3

// Owned by LibraryRepository. Statements and the connection never cross its actor boundary.
final class Database {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open database"
            if let handle { sqlite3_close(handle) }
            handle = nil
            throw LibraryError.database(message)
        }
        sqlite3_busy_timeout(handle, 5000)
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = FULL")
        try execute("CREATE TABLE IF NOT EXISTS assets (id TEXT PRIMARY KEY, digest TEXT UNIQUE NOT NULL, added REAL NOT NULL, payload TEXT NOT NULL)")
        try execute("CREATE INDEX IF NOT EXISTS assets_added ON assets(added DESC)")
        try execute("CREATE TABLE IF NOT EXISTS folders (id TEXT PRIMARY KEY, name TEXT NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS smartfolders (id TEXT PRIMARY KEY, name TEXT NOT NULL, payload TEXT NOT NULL)")
        try execute("PRAGMA user_version = 1")
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String, values: [String] = []) throws {
        let statement = try prepare(sql, values: values)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { throw error() }
    }

    func rows(_ sql: String, values: [String] = []) throws -> [[String]] {
        let statement = try prepare(sql, values: values)
        defer { sqlite3_finalize(statement) }
        var rows: [[String]] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return rows }
            guard result == SQLITE_ROW else { throw error() }
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
            })
        }
    }

    private func prepare(_ sql: String, values: [String]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw error()
            }
        }
        return statement
    }

    private func error() -> LibraryError { .database(String(cString: sqlite3_errmsg(handle))) }
}
