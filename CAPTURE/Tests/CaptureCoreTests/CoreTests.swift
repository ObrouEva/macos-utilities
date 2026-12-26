import CaptureCore
import Foundation
import SQLite3
import Testing

private func folder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("capture-tests-\(UUID().uuidString)")
}
private let utc = TimeZone(identifier: "UTC")!
/// 25 December 2026, 21:45:07 UTC
private let christmas: Millis = 1_798_235_107_000

@Suite(.serialized) struct CoreTests {
    @Test func keepsTextExactly() throws {
        let store = try Store(directory: folder())
        let samples = [
            "simple", "  indented\n\ttabbed\n\nthird", "é è ü ñ œ 日本語 العربية עברית Ελληνικά",
            "👩‍👩‍👧‍👦 🇫🇷 👍🏽", "e\u{301} is not é", "quote ' \" ; DROP TABLE captures; --", "before\0after",
            String(repeating: "long ", count: 50_000) + "end",
        ]
        for (i, s) in samples.enumerated() { try store.add(s, at: Millis(i)) }
        let saved = try store.all().reversed().map(\.content)
        #expect(saved.map { Array($0.utf8) } == samples.map { Array($0.utf8) })
    }

    @Test func ignoresEmptyText() throws {
        let store = try Store(directory: folder())
        for s in ["", " ", "\n\n", " \t\n\u{a0}"] { #expect(try store.add(s) == nil) }
        #expect(try store.all().isEmpty)
        #expect(try store.add("text \n\n")?.content == "text")
    }

    @Test func survivesReopening() throws {
        let dir = folder()
        var store: Store? = try Store(directory: dir)
        let c = try store!.add("kept", at: christmas)
        try store!.setMeta("draft", "unfinished")
        store = nil
        let again = try Store(directory: dir)
        #expect(try again.all() == [c!])
        #expect(try again.meta("draft") == "unfinished")
    }

    @Test func isOnDiskWhenAddReturns() throws {
        let store = try Store(directory: folder())
        try store.add("written")
        // A second connection sees only what was committed.
        let other = try Store(directory: store.url.deletingLastPathComponent())
        #expect(try other.all().map(\.content) == ["written"])
    }

    @Test func addingForgetsTheDraft() throws {
        let store = try Store(directory: folder())
        try store.setMeta("draft", "thought")
        try store.add("thought")
        #expect(try store.meta("draft") == nil)
    }

    @Test func newestFirstEvenWithinOneInstant() throws {
        let store = try Store(directory: folder())
        for i in 1...200 { try store.add("\(i)", at: christmas) }
        try store.add("older", at: christmas - 1)
        let all = try store.all()
        let expected: [String] = (1...200).reversed().map { "\($0)" } + ["older"]
        #expect(all.map(\.content) == expected)
        #expect(Set(all.map(\.id)).count == 201)
    }

    @Test func editing() throws {
        let store = try Store(directory: folder())
        let c = try store.add("before", at: 1)!
        #expect(try store.edit(c.id, "after", at: 2))
        #expect(try store.all() == [Capture(id: c.id, content: "after", created: 1, modified: 2)])
        #expect(try !store.edit(c.id, "after", at: 3))
        #expect(try !store.edit(c.id, "  \n", at: 3))
        #expect(try store.all().first?.modified == 2)
    }

    @Test func deletingAndPuttingBack() throws {
        let store = try Store(directory: folder())
        let a = try store.add("a", at: 1)!, b = try store.add("b", at: 2)!, c = try store.add("c", at: 3)!
        try store.delete(b.id)
        #expect(try store.all() == [c, a])
        try store.insert(b)
        #expect(try store.all() == [c, b, a])
    }

    @Test func backupRestoresEverything() throws {
        let store = try Store(directory: folder())
        for i in 1...5 { try store.add("capture \(i)\n👩‍👩‍👧 é", at: christmas) }
        let original = try store.all()
        let data = try Backup.encode(original)

        let fresh = try Store(directory: folder())
        #expect(try fresh.merge(Backup.decode(data)) == 5)
        #expect(try fresh.all() == original)
        #expect(try fresh.merge(Backup.decode(data)) == 0)
    }

    @Test func restoringNeverLosesNewerWork() throws {
        let store = try Store(directory: folder())
        let a = try store.add("a", at: 1)!, b = try store.add("b", at: 2)!
        let backup = try store.all()
        try store.edit(a.id, "a, edited since", at: 9)
        try store.delete(b.id)
        try store.add("written since", at: 10)
        #expect(try store.merge(backup) == 1)
        #expect(try store.all().map(\.content) == ["written since", "b", "a, edited since"])
    }

    @Test func refusesOtherFiles() {
        for s in ["", "{}", "[]", #"{"app":"SESSION","version":1,"captures":[]}"#, #"{"app":"CAPTURE","version":2,"captures":[]}"#] {
            #expect(throws: Backup.Invalid.self) { try Backup.decode(Data(s.utf8)) }
        }
    }

    @Test func refusesDamagedDatabase() throws {
        let dir = folder()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("capture.db")
        let bytes = Data(repeating: 0x41, count: 8192)
        try bytes.write(to: file)
        #expect(throws: Store.Failure.self) { try Store(directory: dir) }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func search() {
        let text = History.folded("Ask Zoë about the Crème brûlée\nand 東京 ＡＢＣ")
        for q in ["", "zoe", "CREME", "brulee ask", "crème", "東京", "abc", "reme"] { #expect(History.matches(text, query: q)) }
        for q in ["zoe tea", "crepe"] { #expect(!History.matches(text, query: q)) }
    }

    @Test func groupsByLocalDay() {
        var calendar = Calendar(identifier: .gregorian)
        let captures = [christmas + 3 * 3_600_000, christmas].map { Capture(id: "\($0)", content: "x", created: $0, modified: $0) }
        calendar.timeZone = utc
        #expect(History.days(captures, calendar: calendar).map(\.captures.count) == [1, 1])
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        #expect(History.days(captures, calendar: calendar).map(\.captures.count) == [2])
    }

    @Test func exports() {
        let c = Capture(content: "one\ntwo\n\nthree", created: christmas, modified: christmas)
        #expect(Export.plainText([c], zone: utc) == "CAPTURE\n\nFriday, 25 December 2026\n\n21:45:07\none\ntwo\n\nthree\n")
        #expect(Export.markdown([c], zone: utc) == "# CAPTURE\n\n## Friday, 25 December 2026\n\n**21:45:07**\n\none  \ntwo\n\nthree\n")
    }

    // MARK: Completion

    @Test func completionPersistsAndReverses() throws {
        let dir = folder()
        var store: Store? = try Store(directory: dir)
        let c = try store!.add("thought", at: 5)!
        #expect(c.completed == nil)
        try store!.setCompleted(c.id, at: 77)
        store = nil
        store = try Store(directory: dir)
        #expect(try store!.all() == [Capture(id: c.id, content: "thought", created: 5, modified: 5, completed: 77)])
        try store!.setCompleted(c.id, at: nil)
        store = nil
        #expect(try Store(directory: dir).all() == [c])
    }

    @Test func editingDeletingAndRestoringKeepCompletion() throws {
        let store = try Store(directory: folder())
        let c = try store.add("before", at: 1)!
        try store.setCompleted(c.id, at: 50)
        try store.edit(c.id, "after", at: 60)
        let edited = Capture(id: c.id, content: "after", created: 1, modified: 60, completed: 50)
        #expect(try store.all() == [edited])
        try store.delete(c.id)
        try store.insert(edited)
        #expect(try store.all() == [edited])
    }

    @Test func backupsCarryCompletion() throws {
        let store = try Store(directory: folder())
        let a = try store.add("a", at: 1)!, b = try store.add("b", at: 2)!
        try store.setCompleted(a.id, at: 9)
        let data = try Backup.encode(try store.all())
        let fresh = try Store(directory: folder())
        try fresh.merge(Backup.decode(data))
        #expect(try fresh.all() == store.all())
        // What is here decides for captures that are still here.
        try store.setCompleted(a.id, at: nil)
        try store.setCompleted(b.id, at: 10)
        #expect(try store.merge(Backup.decode(data)) == 0)
        #expect(try store.all().map(\.completed) == [10, nil])
        // From 1.0.0, without the field.
        let old = #"{"app":"CAPTURE","version":1,"captures":[{"id":"x","content":"old","created":3,"modified":4}]}"#
        #expect(try Backup.decode(Data(old.utf8)) == [Capture(id: "x", content: "old", created: 3, modified: 4)])
    }

    @Test func filterAndSearchCombine() {
        let all = [("Zoë one", nil), ("zoe two", 5), ("other", 6)].enumerated().map {
            Capture(id: "\($0)", content: $1.0, created: 1, modified: 1, completed: $1.1)
        }
        func found(_ f: Filter, _ q: String) -> [String] {
            all.filter { f.includes($0) && History.matches(History.folded($0.content), query: q) }.map(\.content)
        }
        #expect(found(.all, "zoe") == ["Zoë one", "zoe two"])
        #expect(found(.unchecked, "zoe") == ["Zoë one"])
        #expect(found(.completed, "ZOË") == ["zoe two"])
        #expect(found(.completed, "") == ["zoe two", "other"])
        #expect(found(.unchecked, "other").isEmpty)
    }

    // MARK: Migration

    private func sql(_ file: URL, _ text: String) -> [String] {
        var db: OpaquePointer?, s: OpaquePointer?, out: [String] = []
        sqlite3_open(file.path, &db)
        defer { sqlite3_close(db) }
        if sqlite3_prepare_v2(db, text, -1, &s, nil) == SQLITE_OK {
            while sqlite3_step(s) == SQLITE_ROW { out.append(String(cString: sqlite3_column_text(s, 0))) }
        }
        sqlite3_finalize(s)
        return out
    }

    /// The file as 1.0.0 made it.
    private func version1(_ dir: URL, extra: String = "") throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("capture.db")
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        defer { sqlite3_close(db) }
        let status = sqlite3_exec(db, """
            PRAGMA journal_mode = WAL;
            CREATE TABLE captures (id TEXT PRIMARY KEY NOT NULL, content TEXT NOT NULL, created INTEGER NOT NULL, modified INTEGER NOT NULL);
            CREATE INDEX captures_created ON captures (created);
            CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000)
                INSERT INTO captures SELECT 'id' || i, 'é 👩‍👩‍👧 ' || i || char(10) || '  line' || char(10), i / 3, i FROM n;
            DELETE FROM captures WHERE rowid % 7 = 0;
            INSERT INTO meta VALUES ('draft', 'unfinished'), ('shortcut.capture', '1,768');
            PRAGMA user_version = 1;
            \(extra)
            """, nil, nil, nil)
        try #require(status == SQLITE_OK)
        return file
    }

    @Test func migratesWithoutLoss() throws {
        let dir = folder(), file = try version1(dir)
        let everything = "SELECT rowid || '|' || id || '|' || hex(content) || '|' || created || '|' || modified FROM captures ORDER BY created DESC, rowid DESC"
        let before = sql(file, everything), meta = sql(file, "SELECT key || value FROM meta ORDER BY key")
        #expect(before.count == 2572)
        for _ in 1...2 {
            let store = try Store(directory: dir)
            #expect(try store.all().count == 2572)
            #expect(try store.all().allSatisfy { $0.completed == nil })
            #expect(try store.meta("draft") == "unfinished")
        }
        #expect(sql(file, everything) == before)
        #expect(sql(file, "SELECT key || value FROM meta ORDER BY key") == meta)
        #expect(sql(file, "PRAGMA user_version") == ["2"])
        #expect(sql(file, "PRAGMA integrity_check") == ["ok"])

        // One backup, the old version, complete, standing alone.
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("capture-v1-") }
        #expect(backups.count == 1 && backups[0].hasSuffix(".db"))
        let backup = dir.appendingPathComponent(backups[0])
        #expect(sql(backup, everything) == before)
        #expect(sql(backup, "PRAGMA user_version") == ["1"])
        #expect(sql(backup, "SELECT key || value FROM meta ORDER BY key") == meta)
    }

    @Test func failedMigrationChangesNothing() throws {
        // A column already there makes the update fail after the backup.
        let dir = folder(), file = try version1(dir, extra: "ALTER TABLE captures ADD COLUMN completed INTEGER;")
        #expect(throws: Store.Failure.self) { try Store(directory: dir) }
        #expect(sql(file, "PRAGMA user_version") == ["1"])
        #expect(sql(file, "SELECT count(*) FROM captures") == ["2572"])
    }

    @Test func noMigrationWithoutBackup() throws {
        let dir = folder(), file = try version1(dir)
        // SQLite needs to write only beside the database, never a new name.
        let store = sql(file, "PRAGMA user_version")
        #expect(store == ["1"])
        _ = sql(file, "PRAGMA journal_mode = DELETE")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        #expect(throws: Store.Failure.self) { try Store(directory: dir) }
        #expect(sql(file, "PRAGMA user_version") == ["1"])
    }

    /// Going back to 1.0.0 must keep what was captured since the update.
    @Test func rollbackKeepsNewerCaptures() throws {
        let dir = folder(), file = try version1(dir)
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../tools/rollback.sh").standardizedFileURL
        func rollback() throws -> Int32 {
            let p = Process()
            p.executableURL = script
            p.environment = ["CAPTURE_DATA": dir.path, "PATH": "/usr/bin:/bin:/usr/sbin"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        var store: Store? = try Store(directory: dir)
        let new = try store!.add("written since\nthe update", at: christmas)!
        try store!.setCompleted(new.id, at: 5)
        let all = try store!.all()
        #expect(try rollback() != 0, "CAPTURE has the data open")
        #expect(try store!.all() == all)
        store = nil

        #expect(try rollback() == 0)
        #expect(sql(file, "PRAGMA user_version") == ["1"])
        #expect(sql(file, "SELECT name FROM pragma_table_info('captures')") == ["id", "content", "created", "modified"])
        #expect(sql(file, "SELECT content FROM captures WHERE id = '\(new.id)'") == [new.content])
        #expect(try rollback() != 0, "already done")
        let copy = try #require(FileManager.default.contentsOfDirectory(atPath: dir.path).first { $0.hasPrefix("capture-v2-") && $0.hasSuffix(".db") })
        #expect(sql(dir.appendingPathComponent(copy), "SELECT completed FROM captures WHERE id = '\(new.id)'") == ["5"])

        // And forward once more.
        let again = try Store(directory: dir).all()
        #expect(again == all.map { var c = $0; c.completed = nil; return c })
    }

    @Test func newDataNeedsNoBackup() throws {
        let dir = folder()
        _ = try Store(directory: dir)
        #expect(try !FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasPrefix("capture-v1-") })
    }

    // MARK: Periods

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func hours(_ r: Range<Date>?) -> Double { r!.upperBound.timeIntervalSince(r!.lowerBound) / 3600 }

    @Test func periodsMeetAtMidnight() {
        let c = calendar("Europe/Paris"), now = at("2026-12-26T14:00:00+01:00")
        let midnight = at("2026-12-26T00:00:00+01:00").millis, day: Millis = 86_400_000
        let captures = [midnight + day, midnight + day - 1, midnight, midnight - 1, midnight - day, midnight - day - 1,
                        midnight - 6 * day, midnight - 6 * day - 1, midnight - 29 * day, midnight - 29 * day - 1]
            .map { Capture(id: "\($0)", content: "x", created: $0, modified: $0) }
        func picked(_ p: Period) -> [Int] {
            let ids = p.select(captures, now: now, calendar: c).map(\.id)
            return captures.indices.filter { ids.contains(captures[$0].id) }
        }
        #expect(picked(.today) == [1, 2])
        #expect(picked(.yesterday) == [3, 4])
        #expect(picked(.last7Days) == Array(1...6))
        #expect(picked(.last30Days) == Array(1...8))
        #expect(picked(.all) == Array(0...9))
        let first = at("2026-12-20T23:59:59+01:00"), last = at("2026-12-25T00:00:00+01:00")
        #expect(picked(.custom(first, last)) == Array(3...6))
        #expect(picked(.custom(last, first)) == Array(3...6))
        #expect(picked(.custom(last, last)) == [3, 4])
        #expect(picked(.custom(at("2020-01-01T12:00:00Z"), at("2020-02-01T12:00:00Z"))) == [])
        #expect(Period.today.range(now: at("2026-12-25T23:59:59+01:00"), calendar: c)!.upperBound == Period.today.range(now: at("2026-12-26T00:00:00+01:00"), calendar: c)!.lowerBound)
    }

    @Test func periodsFollowTheTimeZone() {
        // One instant, two dates.
        let now = at("2026-12-26T02:00:00Z")
        #expect(Period.today.range(now: now, calendar: calendar("America/New_York")) == at("2026-12-25T05:00:00Z")..<at("2026-12-26T05:00:00Z"))
        #expect(Period.today.range(now: now, calendar: calendar("Asia/Kolkata")) == at("2026-12-25T18:30:00Z")..<at("2026-12-26T18:30:00Z"))
        #expect(Period.yesterday.range(now: now, calendar: calendar("Pacific/Kiritimati")) == at("2026-12-24T10:00:00Z")..<at("2026-12-25T10:00:00Z"))
    }

    @Test func periodsFollowDaylightSaving() {
        let paris = calendar("Europe/Paris")
        #expect(hours(Period.today.range(now: at("2026-03-29T12:00:00Z"), calendar: paris)) == 23)
        #expect(hours(Period.yesterday.range(now: at("2026-03-30T12:00:00Z"), calendar: paris)) == 23)
        #expect(hours(Period.today.range(now: at("2026-10-25T00:30:00Z"), calendar: paris)) == 25)
        #expect(hours(Period.last7Days.range(now: at("2026-10-26T12:00:00Z"), calendar: paris)) == 169)
        #expect(hours(Period.last30Days.range(now: at("2026-04-02T12:00:00Z"), calendar: paris)) == 719)
        // Clocks that change at midnight: a day without one, a day with two.
        #expect(Period.today.range(now: at("2024-04-26T12:00:00Z"), calendar: calendar("Africa/Cairo")) == at("2024-04-25T22:00:00Z")..<at("2024-04-26T21:00:00Z"))
        #expect(Period.yesterday.range(now: at("2024-04-27T12:00:00Z"), calendar: calendar("Africa/Cairo")) == at("2024-04-25T22:00:00Z")..<at("2024-04-26T21:00:00Z"))
        #expect(hours(Period.today.range(now: at("2024-11-03T17:00:00Z"), calendar: calendar("America/Havana"))) == 25)
        // Consecutive days leave no gap and never overlap, all year round.
        for zone in ["Europe/Paris", "America/New_York", "America/Havana", "Africa/Cairo", "Asia/Beirut", "Australia/Lord_Howe", "America/Santiago"] {
            let c = calendar(zone)
            var end: Date?
            for d in 0..<366 {
                let r = Period.today.range(now: at("2024-01-01T12:00:00Z").addingTimeInterval(Double(d) * 86_400), calendar: c)!
                if let end { #expect(r.lowerBound == end, "\(zone) \(r)") }
                end = r.upperBound
            }
        }
    }

    @Test func completionLeavesDocumentsAlone() {
        var c = Capture(content: "one\ntwo", created: christmas, modified: christmas)
        let before = (Export.markdown([c], zone: utc), Export.plainText([c], zone: utc))
        c.completed = 5
        #expect((Export.markdown([c], zone: utc), Export.plainText([c], zone: utc)) == before)
    }

    // MARK: Lists

    @Test func clipboardLists() {
        let items = [Capture(content: "one\n\n  two\r\nthree", created: christmas, modified: christmas, completed: 5),
                     Capture(content: "- [ ] *é* 👩‍👩‍👧\t", created: christmas - 86_400_000, modified: christmas)]
        #expect(Export.bullets(items) == "- one\n\n    two\r\n  three\n- - [ ] *é* 👩‍👩‍👧\t")
        #expect(Export.checklist(items) == "- [x] one\n\n    two\r\n  three\n- [ ] - [ ] *é* 👩‍👩‍👧\t")
        #expect(Export.timestamped(items, zone: utc) == "- 2026-12-25 21:45:07  one\n\n    two\r\n  three\n- 2026-12-24 21:45:07  - [ ] *é* 👩‍👩‍👧\t")
        #expect(Export.timestamped([items[1]], zone: TimeZone(identifier: "Asia/Tokyo")!).hasPrefix("- 2026-12-25 06:45:07  "))
        #expect(Export.bullets([]) == "" && Export.checklist([]) == "" && Export.timestamped([]) == "")
    }
}
