import Foundation
import SQLite3

public struct Limits: Equatable, Sendable {
    public var days: Int, items: Int, bytes: Int64
    public init(days: Int = 30, items: Int = 1000, bytes: Int64 = 500_000_000) {
        self.days = days
        self.items = items
        self.bytes = bytes
    }
}

public struct Usage: Equatable, Sendable {
    public var items = 0, bytes: Int64 = 0, pinned = 0, pinnedBytes: Int64 = 0
    public init(items: Int = 0, bytes: Int64 = 0, pinned: Int = 0, pinnedBytes: Int64 = 0) {
        (self.items, self.bytes, self.pinned, self.pinnedBytes) = (items, bytes, pinned, pinnedBytes)
    }
}

/// What the list shows. The content itself stays on disk.
public struct Entry: Equatable, Sendable {
    public let id: Int64, kind: Kind, title: String, lines: Int, isRich: Bool
    public let used: Millis, pinned: Bool, bytes: Int64, width: Int, height: Int
    /// The name of its thumbnail, for a picture.
    public let file: String?
}

public enum Filter: Int, CaseIterable, Sendable {
    case all = 0, text, images, links, code, pinned
    public var name: String { ["All", "Text", "Images", "Links", "Code", "Pinned"][rawValue] }
}

/// The SQLite file, with pictures as files beside it. Safe to use from several threads.
public final class Store: @unchecked Sendable {
    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }
    public enum Added: Equatable, Sendable {
        case new(Int64), moved(Int64)
        /// Only what is pinned is left, and with this it would not fit.
        case full
    }

    /// Searching looks at the beginning of very long texts.
    public static let searched = 100_000

    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    /// One addition at a time, while its files are written outside the lock.
    private let adding = NSLock()
    public let directory: URL
    private let images: URL, thumbnails: URL
    public private(set) var limits = Limits()

    public init(directory: URL) throws {
        self.directory = directory
        images = directory.appendingPathComponent("images")
        thumbnails = directory.appendingPathComponent("thumbnails")
        let manager = FileManager.default
        for folder in [directory, images, thumbnails] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        var folder = directory, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        let path = directory.appendingPathComponent("clip.db").path
        // Made first, so that SQLite gives its journals the same permissions.
        if !manager.fileExists(atPath: path) { manager.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            let e = failure()
            sqlite3_close(db)
            throw e
        }
        sqlite3_busy_timeout(db, 2000)
        // secure_delete writes zeros over what is removed; temp_store keeps sorting out of temporary files.
        try execute("PRAGMA auto_vacuum = INCREMENTAL; PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA fullfsync = ON; PRAGMA secure_delete = ON; PRAGMA temp_store = MEMORY; PRAGMA foreign_keys = ON; PRAGMA cache_size = -4000;")
        let version = try rows("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
        guard version <= 1 else { throw Failure(message: "This data was written by a newer version of CLIP.") }
        if version == 0 {
            try transaction {
                // The searched text comes last: the list is read without touching it.
                try execute("""
                    CREATE TABLE items (
                        id INTEGER PRIMARY KEY AUTOINCREMENT, identity BLOB NOT NULL UNIQUE, rank INTEGER NOT NULL,
                        used INTEGER NOT NULL, kind INTEGER NOT NULL, pinned INTEGER NOT NULL DEFAULT 0, deleted INTEGER NOT NULL DEFAULT 0,
                        bytes INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, rich INTEGER NOT NULL,
                        lines INTEGER NOT NULL, file TEXT, title TEXT NOT NULL, search TEXT NOT NULL
                    );
                    CREATE INDEX items_rank ON items (rank);
                    CREATE INDEX items_used ON items (used);
                    CREATE TABLE formats (
                        item INTEGER NOT NULL REFERENCES items (id) ON DELETE CASCADE,
                        part INTEGER NOT NULL, place INTEGER NOT NULL, type TEXT NOT NULL,
                        file TEXT, packed INTEGER NOT NULL DEFAULT 0, data BLOB,
                        PRIMARY KEY (item, part, place)
                    ) WITHOUT ROWID;
                    CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                    PRAGMA user_version = 1;
                    """)
            }
        }
        if let v = try meta("limits")?.split(separator: ",").compactMap({ Int64($0) }), v.count == 3 {
            limits = Limits(days: Int(v[0]), items: Int(v[1]), bytes: v[2])
        }
        try tidy()
    }

    deinit { sqlite3_close(db) }

    // MARK: Adding

    @discardableResult
    public func add(_ c: Clipping, at now: Millis = Date().millis) throws -> Added {
        adding.lock()
        defer { adding.unlock() }
        if let known = try locked({ try moveUp(c.identity, now) }) { return .moved(known) }

        var records: [(part: Int, place: Int, type: String, file: String?, packed: Bool, data: Data?)] = []
        var files: [(url: URL, data: Data)] = []
        var bytes: Int64 = 0, shown: String?
        let title = Self.title(c.text), search = String(Look.folded(String(c.text.prefix(Self.searched))))
        for (part, item) in c.items.enumerated() {
            for (place, f) in item.enumerated() {
                guard f.isPicture else {
                    records.append((part, place, f.type, nil, false, f.data))
                    bytes += Int64(f.data.count)
                    continue
                }
                // TIFF is often not compressed at all. This gives back every byte.
                let small = f.type == Format.tiff ? (try? (f.data as NSData).compressed(using: .lzfse) as Data).flatMap { $0.count < f.data.count ? $0 : nil } : nil
                let name = UUID().uuidString.lowercased()
                files.append((images.appendingPathComponent(name), small ?? f.data))
                bytes += Int64((small ?? f.data).count)
                records.append((part, place, f.type, name, small != nil, nil))
                if shown == nil, let p = c.picture {
                    shown = name
                    files.append((thumbnails.appendingPathComponent(name), p.thumbnail))
                    bytes += Int64(p.thumbnail.count)
                }
            }
        }
        bytes += Int64(title.utf8.count + search.utf8.count)

        // Before anything is written: could it stay at all?
        let kept = try usage()
        guard kept.pinned < limits.items, kept.pinnedBytes + bytes <= limits.bytes else { return .full }
        do {
            for f in files { try Self.write(f.data, to: f.url) }
            return try locked {
                var id: Int64 = 0
                try transaction {
                    try run("""
                        INSERT INTO items (identity, rank, used, kind, bytes, width, height, rich, lines, file, title, search)
                        VALUES (?, (SELECT ifnull(max(rank), 0) + 1 FROM items), ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, c.identity, now, Int64(c.kind.rawValue), bytes, Int64(c.picture?.width ?? 0), Int64(c.picture?.height ?? 0),
                        Int64(c.isRich ? 1 : 0), Int64(Self.lines(c.text)), shown, title, search)
                    id = sqlite3_last_insert_rowid(db)
                    for r in records {
                        try run("INSERT INTO formats (item, part, place, type, file, packed, data) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                id, Int64(r.part), Int64(r.place), r.type, r.file, Int64(r.packed ? 1 : 0), r.data)
                    }
                }
                try expire(at: now)
                return .new(id)
            }
        } catch {
            for f in files { try? FileManager.default.removeItem(at: f.url) }
            throw error
        }
    }

    private func moveUp(_ identity: Data, _ now: Millis) throws -> Int64? {
        guard let id = try rows("SELECT id FROM items WHERE identity = ?", identity, read: { sqlite3_column_int64($0, 0) }).first else { return nil }
        try use(id, at: now)
        return id
    }

    /// Copied again: to the top, with a new life.
    public func use(_ id: Int64, at now: Millis = Date().millis) throws {
        try locked { _ = try run("UPDATE items SET rank = (SELECT max(rank) + 1 FROM items), used = ?, deleted = 0 WHERE id = ?", now, id) }
    }

    /// New, private, on disk when this returns, and never under another name first.
    static func write(_ data: Data, to url: URL) throws {
        let file = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Failure(message: String(cString: strerror(errno))) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
    }

    /// The first three lines, shortened.
    static func title(_ text: String) -> String {
        text.prefix(4000).split(whereSeparator: \.isNewline).lazy.filter { !Words.isBlank(String($0)) }.prefix(3)
            .map { String($0.prefix(300)).replacingOccurrences(of: "\t", with: "    ") }.joined(separator: "\n")
    }
    private static func lines(_ text: String) -> Int {
        var n = text.isEmpty ? 0 : 1
        for c in text.utf8 where c == 10 { n += 1 }
        return text.last?.isNewline == true ? n - 1 : n
    }

    // MARK: Reading

    /// Newest first. Every word of the search has to be there, in any order.
    public func entries(_ filter: Filter = .all, matching query: String = "") throws -> [Entry] {
        let words = Look.folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
        var conditions = ["deleted = 0"]
        switch filter {
        case .all: break
        case .text: conditions.append("kind = 0")
        case .images: conditions.append("kind = 1")
        case .links: conditions.append("kind = 2")
        case .code: conditions.append("kind = 3")
        case .pinned: conditions.append("pinned = 1")
        }
        conditions += words.map { _ in "instr(search, ?) > 0" }
        return try locked {
            try rows("SELECT id, kind, title, lines, rich, used, pinned, bytes, width, height, file FROM items WHERE \(conditions.joined(separator: " AND ")) ORDER BY rank DESC", list: words) {
                Entry(id: sqlite3_column_int64($0, 0), kind: Kind(rawValue: Int(sqlite3_column_int64($0, 1))) ?? .text, title: text($0, 2),
                      lines: Int(sqlite3_column_int64($0, 3)), isRich: sqlite3_column_int64($0, 4) != 0, used: sqlite3_column_int64($0, 5),
                      pinned: sqlite3_column_int64($0, 6) != 0, bytes: sqlite3_column_int64($0, 7), width: Int(sqlite3_column_int64($0, 8)),
                      height: Int(sqlite3_column_int64($0, 9)), file: sqlite3_column_type($0, 10) == SQLITE_NULL ? nil : text($0, 10))
            }
        }
    }

    /// Everything that was copied, byte for byte.
    public func content(_ id: Int64) throws -> [[Format]] {
        let found = try locked {
            try rows("SELECT part, type, file, packed, data FROM formats WHERE item = ? ORDER BY part, place", id) {
                (part: Int(sqlite3_column_int64($0, 0)), type: text($0, 1), file: sqlite3_column_type($0, 2) == SQLITE_NULL ? nil : text($0, 2),
                 packed: sqlite3_column_int64($0, 3) != 0, data: blob($0, 4))
            }
        }
        var items: [[Format]] = []
        for f in found {
            while items.count <= f.part { items.append([]) }
            items[f.part].append(Format(f.type, try f.file.map { try file($0, packed: f.packed) } ?? f.data))
        }
        return items
    }

    func outline(_ id: Int64) throws -> [[String]] {
        var parts: [[String]] = []
        for (part, type) in try locked({ try rows("SELECT part, type FROM formats WHERE item = ? ORDER BY part, place", id) { (Int(sqlite3_column_int64($0, 0)), text($0, 1)) } }) {
            while parts.count <= part { parts.append([]) }
            parts[part].append(type)
        }
        return parts
    }
    /// Where the picture that an item shows is kept, and how.
    func source(_ id: Int64) throws -> (file: URL, type: String, packed: Bool)? {
        try locked {
            try rows("SELECT f.file, f.type, f.packed FROM formats f JOIN items i ON i.id = f.item AND i.file = f.file WHERE i.id = ?", id) {
                (images.appendingPathComponent(text($0, 0)), text($0, 1), sqlite3_column_int64($0, 2) != 0)
            }.first
        }
    }

    /// The picture that an item shows.
    public func picture(_ id: Int64) throws -> Data? {
        let found = try locked {
            try rows("SELECT f.file, f.packed FROM formats f JOIN items i ON i.id = f.item AND i.file = f.file WHERE i.id = ?", id) { (text($0, 0), sqlite3_column_int64($0, 1) != 0) }
        }
        return try found.first.map { try file($0.0, packed: $0.1) }
    }
    private func file(_ name: String, packed: Bool) throws -> Data {
        let data = try Data(contentsOf: images.appendingPathComponent(name))
        return packed ? try (data as NSData).decompressed(using: .lzfse) as Data : data
    }
    public func thumbnail(_ name: String) -> URL { thumbnails.appendingPathComponent(name) }

    public func usage() throws -> Usage {
        try locked {
            try rows("SELECT count(*), total(bytes), total(pinned), total(bytes * pinned) FROM items WHERE deleted = 0") {
                Usage(items: Int(sqlite3_column_int64($0, 0)), bytes: sqlite3_column_int64($0, 1), pinned: Int(sqlite3_column_int64($0, 2)), pinnedBytes: sqlite3_column_int64($0, 3))
            }[0]
        }
    }
    /// Pinned items alone reach a limit, so nothing new can be kept.
    public func isFull() throws -> Bool {
        let u = try usage()
        return u.pinned >= limits.items || u.pinnedBytes >= limits.bytes
    }

    // MARK: Changing

    public func pin(_ id: Int64, _ on: Bool) throws {
        try locked {
            _ = try run("UPDATE items SET pinned = ? WHERE id = ?", Int64(on ? 1 : 0), id)
        }
    }
    /// Out of sight, until it is restored or `purge` removes it.
    public func delete(_ id: Int64) throws { try locked { _ = try run("UPDATE items SET deleted = 1 WHERE id = ?", id) } }
    public func restore(_ id: Int64) throws { try locked { _ = try run("UPDATE items SET deleted = 0 WHERE id = ?", id) } }

    /// Removes for good what was deleted.
    public func purge() throws { try remove("deleted = 1") }
    public func clear(pinnedToo: Bool) throws { try remove(pinnedToo ? "1" : "pinned = 0 OR deleted = 1") }

    public func setLimits(_ new: Limits, at now: Millis = Date().millis) throws {
        try locked {
            try setMeta("limits", "\(new.days),\(new.items),\(new.bytes)")
            limits = new
            try expire(at: now)
        }
    }

    /// Removes what is too old, then the oldest until the rest fits. Never what is pinned.
    @discardableResult
    public func expire(at now: Millis = Date().millis) throws -> Int {
        try locked {
            var gone = try remove("pinned = 0 AND deleted = 0 AND used < ?", now - Int64(limits.days) * 86_400_000)
            let u = try usage()
            guard u.items > limits.items || u.bytes > limits.bytes else { return gone }
            // Newest first, next to what is pinned: everything after the first that does not fit goes.
            var items = u.pinned, bytes = u.pinnedBytes, last: Int64?
            for (rank, size) in try rows("SELECT rank, bytes FROM items WHERE pinned = 0 AND deleted = 0 ORDER BY rank DESC", read: { (sqlite3_column_int64($0, 0), sqlite3_column_int64($0, 1)) }) {
                items += 1
                bytes += size
                if items > limits.items || bytes > limits.bytes { last = rank; break }
            }
            if let last { gone += try remove("pinned = 0 AND deleted = 0 AND rank <= ?", last) }
            return gone
        }
    }

    @discardableResult
    private func remove(_ condition: String, _ values: Any?...) throws -> Int {
        try locked {
            let files = try rows("SELECT file FROM formats WHERE file IS NOT NULL AND item IN (SELECT id FROM items WHERE \(condition))", list: values) { text($0, 0) }
            let ids = Set(try rows("SELECT id FROM items WHERE \(condition)", list: values) { sqlite3_column_int64($0, 0) })
            try query("DELETE FROM items WHERE \(condition)", values) { _ in }
            let count = Int(sqlite3_changes(db))
            guard count > 0 else { return 0 }
            // The rows go first. If CLIP stops here, the files are found and removed at the next start.
            for f in files { for folder in [images, thumbnails] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) } }
            takeBack(items: ids)
            try wipe()
            return count
        }
    }

    /// Gives back the freed space and empties the journal, which still holds what was removed.
    private func wipe() throws {
        try query("PRAGMA incremental_vacuum", []) { _ in }
        try query("PRAGMA wal_checkpoint(TRUNCATE)", []) { _ in }
    }

    /// At the start: finishes what an interruption left undone.
    private func tidy() throws {
        takeBackAll()
        try remove("deleted = 1")
        let known = Set(try rows("SELECT file FROM formats WHERE file IS NOT NULL") { text($0, 0) })
        let shown = Set(try rows("SELECT file FROM items WHERE file IS NOT NULL") { text($0, 0) })
        let manager = FileManager.default
        for (folder, wanted) in [(images, known), (thumbnails, shown)] {
            for name in try manager.contentsOfDirectory(atPath: folder.path) where !wanted.contains(name) {
                try? manager.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        for name in known where !manager.fileExists(atPath: images.appendingPathComponent(name).path) {
            try remove("id IN (SELECT item FROM formats WHERE file = ?)", name)
        }
        try expire()
        try wipe()
    }

    // MARK: Settings

    public func meta(_ key: String) throws -> String? {
        try locked { try rows("SELECT value FROM meta WHERE key = ?", key) { text($0, 0) }.first }
    }
    public func setMeta(_ key: String, _ value: String?) throws {
        try locked {
            if let value { _ = try run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", key, value) }
            else { _ = try run("DELETE FROM meta WHERE key = ?", key) }
        }
    }

    // MARK: SQLite

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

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

    private func rows<T>(_ sql: String, _ values: Any?..., read: (OpaquePointer) -> T) throws -> [T] { try rows(sql, list: values, read: read) }
    private func rows<T>(_ sql: String, list values: [Any?], read: (OpaquePointer) -> T) throws -> [T] {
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
            case let v as Int64: status = sqlite3_bind_int64(statement, n, v)
            case let v as String: status = sqlite3_bind_text(statement, n, v, Int32(v.utf8.count), transient)
            case let v as Data: status = v.withUnsafeBytes { sqlite3_bind_blob(statement, n, $0.baseAddress, Int32(v.count), transient) }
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
    private func text(_ s: OpaquePointer, _ column: Int32) -> String { String(decoding: blob(s, column), as: UTF8.self) }
    private func blob(_ s: OpaquePointer, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(s, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, column)))
    }
}
