import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ArchiveError: Error, Equatable {
    case sqlite(Int32, String)
    case keychain(Int32)
    case corrupt(String)
}

enum Value {
    case int(Int64)
    case text(String)
    case blob(Data)
    case null
}

struct Row {
    let statement: OpaquePointer
    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
    func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
    func text(_ i: Int32) -> String {
        guard let p = sqlite3_column_text(statement, i) else { return "" }
        return String(cString: p)
    }
    func blob(_ i: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(statement, i))
        guard count > 0, let p = sqlite3_column_blob(statement, i) else { return Data() }
        return Data(bytes: p, count: count)
    }
}

/// Small SQLite wrapper. One connection, serialized by the caller.
final class Database {
    private var handle: OpaquePointer?

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        guard code == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open"
            sqlite3_close_v2(handle)
            handle = nil
            throw ArchiveError.sqlite(code, message)
        }
        sqlite3_busy_timeout(handle, 5000)
        try exec("PRAGMA journal_mode=WAL")
    }

    deinit { sqlite3_close_v2(handle) }

    private func fail(_ code: Int32) -> ArchiveError {
        .sqlite(code, String(cString: sqlite3_errmsg(handle)))
    }

    func exec(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw fail(code) }
    }

    private func prepare(_ sql: String, _ args: [Value]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { throw fail(code) }
        for (offset, value) in args.enumerated() {
            let i = Int32(offset + 1)
            let bound: Int32
            switch value {
            case .int(let v): bound = sqlite3_bind_int64(statement, i, v)
            case .text(let v): bound = sqlite3_bind_text(statement, i, v, -1, transient)
            case .blob(let v):
                bound = v.withUnsafeBytes { sqlite3_bind_blob(statement, i, $0.baseAddress, Int32(v.count), transient) }
            case .null: bound = sqlite3_bind_null(statement, i)
            }
            guard bound == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw fail(bound)
            }
        }
        return statement
    }

    func run(_ sql: String, _ args: [Value] = []) throws {
        let statement = try prepare(sql, args)
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw fail(code) }
    }

    func query(_ sql: String, _ args: [Value] = [], _ each: (Row) throws -> Void) throws {
        let statement = try prepare(sql, args)
        defer { sqlite3_finalize(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw fail(code) }
            try each(Row(statement: statement))
        }
    }

    func scalar(_ sql: String, _ args: [Value] = []) throws -> Int64? {
        var result: Int64?
        try query(sql, args) { row in if result == nil, !row.isNull(0) { result = row.int(0) } }
        return result
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try exec("COMMIT")
            return value
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}
