import Foundation
import SQLite3

/// The one SQLite file. Every change is on disk when the call returns.
public final class Store {
    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    private var db: OpaquePointer?
    public let url: URL

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        url = directory.appendingPathComponent("capture.db")
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            let e = failure()
            sqlite3_close(db)
            throw e
        }
        sqlite3_busy_timeout(db, 2000)
        // fullfsync: macOS otherwise reports data as written while the disk still holds it in its cache.
        try execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA fullfsync = ON;")
        let version = try rows("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
        guard version <= 2 else { throw Failure(message: "This data was written by a newer version of CAPTURE.") }
        if version == 0 {
            try transaction {
                try execute("""
                    CREATE TABLE captures (
                        id TEXT PRIMARY KEY NOT NULL,
                        content TEXT NOT NULL,
                        created INTEGER NOT NULL,
                        modified INTEGER NOT NULL,
                        completed INTEGER
                    );
                    CREATE INDEX captures_created ON captures (created);
                    CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                    PRAGMA user_version = 2;
                    """)
            }
        } else if version == 1 {
            try backUp(as: "capture-v1-\(UUID().uuidString.prefix(8)).db")
            // Empty for every existing capture: none is completed.
            try transaction {
                try execute("ALTER TABLE captures ADD COLUMN completed INTEGER; PRAGMA user_version = 2;")
            }
        }
    }

    /// An exact copy beside the original, read back before anything relies on it.
    private func backUp(as name: String) throws {
        let final = url.deletingLastPathComponent().appendingPathComponent(name)
        let partial = final.appendingPathExtension("partial")
        var copy: OpaquePointer?
        defer {
            sqlite3_close(copy)
            for end in ["", "-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: partial.path + end) }
        }
        func value(_ db: OpaquePointer?, _ sql: String) -> String? {
            var s: OpaquePointer?
            defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s, sqlite3_step(s) == SQLITE_ROW else { return nil }
            return text(s, 0)
        }
        let count = "SELECT count(*) || ' ' || total(length(content)) || ' ' || total(created) FROM captures"
        guard sqlite3_open(partial.path, &copy) == SQLITE_OK,
              sqlite3_exec(copy, "PRAGMA synchronous = FULL; PRAGMA fullfsync = ON;", nil, nil, nil) == SQLITE_OK,
              let work = sqlite3_backup_init(copy, "main", db, "main") else {
            throw Failure(message: "The data could not be backed up before the update.")
        }
        sqlite3_backup_step(work, -1)
        guard sqlite3_backup_finish(work) == SQLITE_OK,
              // One file that stands alone, without a log beside it.
              value(copy, "PRAGMA journal_mode = DELETE") == "delete",
              value(copy, "PRAGMA integrity_check") == "ok",
              let copied = value(copy, count), copied == value(db, count),
              sqlite3_close(copy) == SQLITE_OK else {
            throw Failure(message: "The data could not be backed up before the update.")
        }
        copy = nil
        try FileManager.default.moveItem(at: partial, to: final)
    }

    deinit { sqlite3_close(db) }

    // MARK: Captures

    /// Newest first.
    public func all() throws -> [Capture] {
        try rows("SELECT id, content, created, modified, completed FROM captures ORDER BY created DESC, rowid DESC") {
            Capture(id: text($0, 0), content: text($0, 1),
                    created: sqlite3_column_int64($0, 2), modified: sqlite3_column_int64($0, 3),
                    completed: sqlite3_column_type($0, 4) == SQLITE_NULL ? nil : sqlite3_column_int64($0, 4))
        }
    }

    /// Keeps the text and forgets the draft it came from. Nil if there was nothing to keep.
    @discardableResult
    public func add(_ text: String, at now: Millis = Date().millis) throws -> Capture? {
        guard let content = Capture.kept(text) else { return nil }
        let c = Capture(content: content, created: now, modified: now)
        try transaction {
            try insert(c)
            try setMeta("draft", nil)
        }
        return c
    }

    /// False, with nothing changed, if the text is empty or the same.
    @discardableResult
    public func edit(_ id: String, _ text: String, at now: Millis = Date().millis) throws -> Bool {
        guard let content = Capture.kept(text) else { return false }
        return try run("UPDATE captures SET content = ?1, modified = ?2 WHERE id = ?3 AND content <> ?1", content, now, id) > 0
    }

    /// Marks as completed at a moment, or with nil as not completed. Not an edit:
    /// the text and its dates stay as they are.
    public func setCompleted(_ id: String, at moment: Millis?) throws {
        try run("UPDATE captures SET completed = ? WHERE id = ?", moment, id)
    }

    public func delete(_ id: String) throws { try run("DELETE FROM captures WHERE id = ?", id) }

    /// Puts a deleted capture back, with its identity, dates and completion.
    public func insert(_ c: Capture) throws {
        try run("INSERT INTO captures (id, content, created, modified, completed) VALUES (?, ?, ?, ?, ?)",
                c.id, c.content, c.created, c.modified, c.completed)
    }

    /// Adds what is missing. For a capture present on both sides, the latest edit wins
    /// and completion stays as it is here.
    /// Returns how many captures changed.
    @discardableResult
    public func merge(_ captures: [Capture]) throws -> Int {
        var changed = 0
        try transaction {
            // Oldest first, so that captures of the same instant keep their order.
            for c in captures.reversed() {
                changed += try run("""
                    INSERT INTO captures (id, content, created, modified, completed) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET content = excluded.content, modified = excluded.modified
                    WHERE excluded.modified > modified
                    """, c.id, c.content, c.created, c.modified, c.completed)
            }
        }
        return changed
    }

    // MARK: Draft and settings

    public func meta(_ key: String) throws -> String? {
        try rows("SELECT value FROM meta WHERE key = ?", key) { text($0, 0) }.first
    }

    public func setMeta(_ key: String, _ value: String?) throws {
        if let value {
            try run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", key, value)
        } else {
            try run("DELETE FROM meta WHERE key = ?", key)
        }
    }

    // MARK: SQLite

    private func failure() -> Failure { Failure(message: String(cString: sqlite3_errmsg(db))) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    @discardableResult
    private func run(_ sql: String, _ values: Any?...) throws -> Int {
        try query(sql, values) { _ in }
        return Int(sqlite3_changes(db))
    }

    private func rows<T>(_ sql: String, _ values: Any?..., read: (OpaquePointer) -> T) throws -> [T] {
        var result: [T] = []
        try query(sql, values) { result.append(read($0)) }
        return result
    }

    private func query(_ sql: String, _ values: [Any?], row: (OpaquePointer) -> Void) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else { throw failure() }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1)
            let status: Int32
            switch value {
            case nil: status = sqlite3_bind_null(statement, n)
            case let v as Millis: status = sqlite3_bind_int64(statement, n, v)
            case let v as String: status = sqlite3_bind_text(statement, n, v, Int32(v.utf8.count), transient)
            default: preconditionFailure("unsupported value")
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    /// By length, so that a NUL inside the text does not cut it.
    private func text(_ s: OpaquePointer, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(s, column) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(s, column))), as: UTF8.self)
    }
}
