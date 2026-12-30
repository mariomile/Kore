import Foundation
import SQLite3

/// One connection to the index. Its statements are prepared once and its
/// callers take turns, so any thread may ask.
final class SQLite: @unchecked Sendable {
    enum Value { case text(String), int(Int64), real(Double), null

        /// A vault path: composed, as the index keeps them, since the disk may
        /// hand back `é` as two characters and SQLite compares bytes.
        static func path(_ path: String) -> Value { .text(path.precomposedStringWithCanonicalMapping) }
        static func optional(_ text: String?) -> Value { text.map(Value.text) ?? .null }
    }

    struct Failure: Error, CustomStringConvertible {
        let code: Int32
        let description: String
        var wasInterrupted: Bool { code == SQLITE_INTERRUPT }
        /// The file itself is broken, rather than busy or the disk full.
        var isDamage: Bool { [SQLITE_CORRUPT, SQLITE_NOTADB].contains(code & 0xFF) }
        /// This connection cannot use its file any more, though a new one may:
        /// macOS answers so for good once the file is deleted under it.
        var isCutOff: Bool { [SQLITE_IOERR, SQLITE_CANTOPEN, SQLITE_READONLY].contains(code & 0xFF) }
        /// The question names a table the file doesn't have, or is worded wrong.
        var isUnknownName: Bool { code & 0xFF == SQLITE_ERROR }
    }

    /// The row a statement stands on.
    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ column: Int32) -> String {
            guard let bytes = sqlite3_column_text(statement, column) else { return "" }
            return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
        }

        func optional(_ column: Int32) -> String? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : text(column) }
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func real(_ column: Int32) -> Double? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column) }
        func bool(_ column: Int32) -> Bool { int(column) != 0 }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let db: OpaquePointer
    private let lock = NSRecursiveLock()
    private var statements: [String: OpaquePointer] = [:]

    init(_ url: URL, readOnly: Bool) throws {
        var handle: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_NOMUTEX
        let code = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard code == SQLITE_OK, let handle else {
            let failure = Failure(code: code, description: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no memory")
            sqlite3_close(handle)
            throw failure
        }
        db = handle
        sqlite3_busy_timeout(db, 5_000)
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(db)
    }

    /// Stops the query running now, from any thread.
    func interrupt() { sqlite3_interrupt(db) }

    /// Several statements with nothing to bind.
    func script(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    func run(_ sql: String, _ values: Value...) throws {
        _ = try rows(sql, values) { _ in }
    }

    func rows<T>(_ sql: String, _ values: [Value] = [], _ read: (Row) -> T) throws -> [T] {
        lock.lock()
        defer { lock.unlock() }
        let statement = try prepared(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() {
            let at = Int32(index + 1)
            switch value {
            case .text(let text): try check(sqlite3_bind_text(statement, at, text, Int32(text.utf8.count), Self.transient))
            case .int(let number): try check(sqlite3_bind_int64(statement, at, number))
            case .real(let number): try check(sqlite3_bind_double(statement, at, number))
            case .null: try check(sqlite3_bind_null(statement, at))
            }
        }
        var found: [T] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return found }
            guard step == SQLITE_ROW else { throw failure(step) }
            found.append(read(Row(statement: statement)))
        }
    }

    /// Everything `body` writes, or nothing.
    func transaction(_ body: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try script("BEGIN IMMEDIATE")
        do {
            try body()
            try script("COMMIT")
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    var lastInserted: Int64 { sqlite3_last_insert_rowid(db) }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let known = statements[sql] { return known }
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        guard let statement else { throw Failure(code: SQLITE_MISUSE, description: "empty statement") }
        // Searches are worded by what was asked: keep the fixed ones only.
        if statements.count >= 64 {
            statements.values.forEach { sqlite3_finalize($0) }
            statements = [:]
        }
        statements[sql] = statement
        return statement
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else { throw failure(code) }
    }

    private func failure(_ code: Int32) -> Failure { Failure(code: code, description: String(cString: sqlite3_errmsg(db))) }
}
