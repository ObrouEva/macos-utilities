import Foundation
import SQLite3

public struct Move: Identifiable, Equatable, Sendable {
    public enum State: String, Sendable {
        /// Written down, not done yet. Only seen after an interruption.
        case planned
        case moved, skipped
        case returning, returned
    }
    public let id: Int64
    /// Both from the home folder.
    public let from: String
    /// For the Bin, the full path macOS gave it there.
    public internal(set) var to: String
    public let isBinned: Bool
    public let stamp: Stamp
    public let rule: String?
    public internal(set) var state: State
    public internal(set) var problem: String?
    public var name: String { (from as NSString).lastPathComponent }
    public var newName: String { (to as NSString).lastPathComponent }
    public var isRenaming: Bool { !isBinned && name != newName }
    public var isMoving: Bool { !isBinned && (from as NSString).deletingLastPathComponent != (to as NSString).deletingLastPathComponent }
}

public struct Batch: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let date: Date
    public internal(set) var moves: [Move]
    public var organised: [Move] { moves.filter { $0.state == .moved } }
    public var binned: [Move] { organised.filter(\.isBinned) }
    public var skipped: [Move] { moves.filter { $0.state == .skipped } }
    public var returned: [Move] { moves.filter { $0.state == .returned } }
}

/// What the user decided about one file, as evidence for new rules.
struct Decision {
    let file: String, destination: String
    let clues: [String]
    /// Chosen by hand, rather than accepted.
    let byHand: Bool
}

/// The history, the decisions and the settings, in one SQLite file.
public final class Store: @unchecked Sendable {
    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(directory.appendingPathComponent("sort.db").path, &db) == SQLITE_OK else {
            let e = failure()
            sqlite3_close(db)
            throw e
        }
        sqlite3_busy_timeout(db, 2000)
        try execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA fullfsync = ON;")
        let version = try rows("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
        guard version <= 3 else { throw Failure(message: "This data was written by a newer version of SORT.") }
        if version == 0 {
            try transaction {
                try execute("""
                    CREATE TABLE batches (id INTEGER PRIMARY KEY AUTOINCREMENT, date REAL NOT NULL);
                    CREATE TABLE moves (
                        id INTEGER PRIMARY KEY AUTOINCREMENT, batch INTEGER NOT NULL REFERENCES batches (id),
                        source TEXT NOT NULL, target TEXT NOT NULL,
                        device INTEGER NOT NULL, inode INTEGER NOT NULL, size INTEGER NOT NULL, modified INTEGER NOT NULL,
                        folder INTEGER NOT NULL, rule TEXT, state TEXT NOT NULL, problem TEXT
                    );
                    CREATE INDEX moves_batch ON moves (batch);
                    CREATE TABLE decisions (
                        batch INTEGER NOT NULL, file TEXT NOT NULL, destination TEXT NOT NULL, clues TEXT NOT NULL, by_hand INTEGER NOT NULL
                    );
                    CREATE TABLE declined (rule TEXT PRIMARY KEY NOT NULL);
                    CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                    PRAGMA user_version = 1;
                    """)
            }
        }
        if version < 2 {
            try transaction { try execute("ALTER TABLE moves ADD COLUMN bin INTEGER NOT NULL DEFAULT 0; PRAGMA user_version = 2;") }
        }
        if version < 3 {
            try transaction { try execute("CREATE TABLE names (batch INTEGER NOT NULL, rule TEXT NOT NULL, pattern TEXT NOT NULL, file TEXT NOT NULL); PRAGMA user_version = 3;") }
        }
    }
    deinit { sqlite3_close(db) }

    // MARK: History

    /// Newest first.
    public func batches() throws -> [Batch] {
        let moves = Dictionary(grouping: try rows("""
            SELECT id, source, target, device, inode, size, modified, folder, rule, state, problem, batch, bin FROM moves ORDER BY id
            """) { s in
            (sqlite3_column_int64(s, 11), Move(
                id: sqlite3_column_int64(s, 0), from: text(s, 1)!, to: text(s, 2)!, isBinned: sqlite3_column_int64(s, 12) != 0,
                stamp: Stamp(device: sqlite3_column_int64(s, 3), inode: sqlite3_column_int64(s, 4), size: sqlite3_column_int64(s, 5),
                             modified: sqlite3_column_int64(s, 6), isFolder: sqlite3_column_int64(s, 7) != 0),
                rule: text(s, 8), state: Move.State(rawValue: text(s, 9)!) ?? .skipped, problem: text(s, 10)))
        }, by: \.0)
        return try rows("SELECT id, date FROM batches ORDER BY id DESC") { s in
            let id = sqlite3_column_int64(s, 0)
            return Batch(id: id, date: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), moves: (moves[id] ?? []).map(\.1))
        }
    }
    public func batch(_ id: Int64) throws -> Batch? { try batches().first { $0.id == id } }

    /// The whole plan is on disk before the first file moves.
    func plan(_ moves: [(from: String, to: String, stamp: Stamp, rule: String?, bin: Bool)], at date: Date) throws -> Batch {
        var id: Int64 = 0
        try transaction {
            try run("INSERT INTO batches (date) VALUES (?)", date.timeIntervalSince1970)
            id = sqlite3_last_insert_rowid(db)
            for m in moves {
                try run("""
                    INSERT INTO moves (batch, source, target, device, inode, size, modified, folder, rule, bin, state)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'planned')
                    """, id, m.from, m.to, m.stamp.device, m.stamp.inode, m.stamp.size, m.stamp.modified,
                    Int64(m.stamp.isFolder ? 1 : 0), m.rule, Int64(m.bin ? 1 : 0))
            }
        }
        return try batch(id)!
    }
    func set(_ move: Move) throws {
        try run("UPDATE moves SET target = ?, state = ?, problem = ? WHERE id = ?", move.to, move.state.rawValue, move.problem, move.id)
    }

    // MARK: Decisions

    func add(_ decisions: [Decision], batch: Int64) throws {
        try transaction {
            for d in decisions {
                try run("INSERT INTO decisions (batch, file, destination, clues, by_hand) VALUES (?, ?, ?, ?, ?)",
                        batch, d.file, d.destination, d.clues.joined(separator: "\n"), Int64(d.byHand ? 1 : 0))
            }
        }
    }
    func decisions() throws -> [Decision] {
        try rows("SELECT file, destination, clues, by_hand FROM decisions ORDER BY rowid") { s in
            Decision(file: text(s, 0)!, destination: text(s, 1)!, clues: text(s, 2)!.split(separator: "\n").map(String.init),
                     byHand: sqlite3_column_int64(s, 3) != 0)
        }
    }
    /// How the user changed suggested names, as patterns.
    func add(names: [(rule: String, pattern: String, file: String)], batch: Int64) throws {
        try transaction {
            for n in names { try run("INSERT INTO names (batch, rule, pattern, file) VALUES (?, ?, ?, ?)", batch, n.rule, n.pattern, n.file) }
        }
    }
    func names() throws -> [(rule: String, pattern: String, file: String)] {
        try rows("SELECT rule, pattern, file FROM names ORDER BY rowid") { (text($0, 0)!, text($0, 1)!, text($0, 2)!) }
    }
    func forget(batch: Int64) throws {
        try run("DELETE FROM decisions WHERE batch = ?", batch)
        try run("DELETE FROM names WHERE batch = ?", batch)
    }
    func decline(_ key: String) throws { try run("INSERT OR IGNORE INTO declined (rule) VALUES (?)", key) }
    func declined() throws -> Set<String> { Set(try rows("SELECT rule FROM declined") { text($0, 0)! }) }

    // MARK: Settings

    public func meta(_ key: String) throws -> String? { try rows("SELECT value FROM meta WHERE key = ?", key) { text($0, 0)! }.first }
    public func setMeta(_ key: String, _ value: String?) throws {
        if let value { try run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", key, value) } else {
            try run("DELETE FROM meta WHERE key = ?", key)
        }
    }

    // MARK: SQLite

    private func failure() -> Failure { Failure(message: String(cString: sqlite3_errmsg(db))) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }
    private func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
    private func run(_ sql: String, _ values: Any?...) throws { try query(sql, values) { _ in } }
    private func rows<T>(_ sql: String, _ values: Any?..., read: (OpaquePointer) -> T) throws -> [T] {
        var result: [T] = []
        try query(sql, values) { result.append(read($0)) }
        return result
    }
    private func query(_ sql: String, _ values: [Any?], row: (OpaquePointer) -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else { throw failure() }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1), status: Int32
            switch value {
            case nil: status = sqlite3_bind_null(statement, n)
            case let v as Int64: status = sqlite3_bind_int64(statement, n, v)
            case let v as Double: status = sqlite3_bind_double(statement, n, v)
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
    private func text(_ s: OpaquePointer, _ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(s, column) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(s, column))), as: UTF8.self)
    }
}
