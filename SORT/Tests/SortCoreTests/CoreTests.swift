import AppKit
import Foundation
@testable import SortCore
import Testing

/// A throwaway home folder with the subject folders already in place.
private final class Place {
    let home: Home, data: URL
    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sort-tests-\(UUID().uuidString)")
        for f in ["Downloads", "Desktop", "Inbox/Screenshots", "Documents/01 Courses/Algebra", "Documents/02 Guides", "Documents/06 Pictures"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("home/" + f), withIntermediateDirectories: true)
        }
        home = Home(root.appendingPathComponent("home"))
        data = root.appendingPathComponent("data")
    }
    deinit { try? FileManager.default.removeItem(at: data.deletingLastPathComponent()) }

    func write(_ path: String, _ text: String = "text", from origins: [String] = []) throws {
        let url = home.url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        guard !origins.isEmpty else { return }
        let list = try PropertyListSerialization.data(fromPropertyList: origins, format: .binary, options: 0)
        #expect(list.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, list.count, 0, 0) } == 0)
    }
    func has(_ path: String) -> Bool { Stamp(home.url(path).path) != nil }
    func read(_ path: String) -> String? { try? String(contentsOf: home.url(path), encoding: .utf8) }
    /// Every file and its text, to prove that nothing changed.
    func everything() -> [String: String] {
        var all: [String: String] = [:]
        for case let p as String in FileManager.default.enumerator(atPath: home.url.path)! { all[p] = read(p) ?? "folder" }
        return all
    }
    func scan(_ scope: Scope = .all, _ sources: Set<Source> = Source.standard, now: Date = Date()) -> [Item] {
        Scanner(home: home, screenshots: "Inbox/Screenshots").scan(sources, scope, now: now).items
    }
    func plan(_ book: RuleBook) -> [Proposal] { Planner(home: home, book: book).plan(scan()) }
}
private let algebra = Rule(id: "algebra", words: ["algebra"], destination: "Documents/01 Courses/Algebra")
/// The standard rule, with a folder for each month.
private let monthly: Rule = { var r = RuleBook.standard.rules[0]; r.destination = "Documents/06 Pictures/Screenshots/{month}"; return r }()
private let book = RuleBook(rules: [monthly, algebra], screenshots: "Inbox/Screenshots", review: "Inbox/To review")

@Suite struct ScanTests {
    @Test func findsOnlyLooseVisibleFiles() throws {
        let p = try Place()
        for f in ["Downloads/a.pdf", "Downloads/.hidden", "Downloads/half.pdf.crdownload", "Downloads/Folder/inside.pdf",
                  "Desktop/b.txt", "Desktop/Folder/c.txt", "Inbox/Screenshots/d.png", "Documents/loose.pdf"] { try p.write(f) }
        #expect(Set(p.scan().map(\.path)) == ["Downloads/a.pdf", "Desktop/b.txt", "Desktop/Folder", "Inbox/Screenshots/d.png"])
        #expect(p.scan(.all, [.desktop]).map(\.path) == ["Desktop/b.txt", "Desktop/Folder"])
    }

    @Test func limitsByTheDayAFileArrived() throws {
        let p = try Place()
        try p.write("Downloads/a.pdf")
        let day = 86_400.0, now = Date()
        func found(_ s: Scope, _ days: Double) -> Bool { !p.scan(s, now: now + days * day).isEmpty }
        #expect(found(.today, 0) && !found(.today, 1))
        #expect(found(.week, 6) && !found(.week, 7))
        #expect(found(.month, 29) && !found(.month, 30))
        #expect(found(.all, 4000))
    }

    @Test func reportsAMissingFolder() throws {
        let p = try Place()
        try FileManager.default.removeItem(at: p.home.url("Inbox"))
        let r = Scanner(home: p.home, screenshots: "Inbox/Screenshots").scan(Set(Source.allCases), .all)
        #expect(r.problems == ["Inbox / Screenshots does not exist."])
    }

    @Test func readsWhereAFileCameFrom() throws {
        let p = try Place()
        try p.write("Downloads/a.pdf", from: ["https://www.example.org/course/a.pdf?x=1"])
        #expect(p.scan().first?.origins == ["https://www.example.org/course/a.pdf?x=1"])
    }
}

@Suite struct RuleTests {
    private func item(_ name: String, origins: [String] = [], creator: String? = nil) -> Item {
        Item(source: .downloads, path: "Downloads/" + name, added: Date(), created: Date(timeIntervalSince1970: 1_798_235_107),
             origins: origins, creator: creator, stamp: Stamp(device: 1, inode: 1, size: 1, modified: 1, isFolder: false))
    }

    @Test func matchesWholeWordsWithoutCaseOrAccents() {
        let r = Rule(words: ["Algèbre"], destination: "x")
        #expect(r.match(item("ALGEBRE_1 (2).pdf")) != nil)
        #expect(r.match(item("Algèbre → Checklist.pdf")) != nil)
        #expect(r.match(item("algebres.pdf")) == nil)
        #expect(Rule(words: ["é"], destination: "x").match(item("e.pdf")) != nil)
        #expect(Rule(words: ["  "], destination: "x").match(item("a b.pdf")) == nil)
    }

    @Test func matchesAddressesByWholeParts() {
        let from = ["https://www.example.org/people/COURSE2/exam.pdf"]
        #expect(Rule(origins: ["example.org"], destination: "x").match(item("a", origins: from)) != nil)
        #expect(Rule(origins: ["example.org/people/course2/"], destination: "x").match(item("a", origins: from)) != nil)
        #expect(Rule(origins: ["ample.org"], destination: "x").match(item("a", origins: from)) == nil)
        #expect(Rule(origins: ["course"], destination: "x").match(item("a", origins: from)) == nil)
    }

    @Test func needsEveryCondition() {
        let r = Rule(words: ["logo"], types: ["image"], creators: ["Canva"], destination: "x")
        #expect(r.match(item("logo.png", creator: "Canva")) != nil)
        #expect(r.match(item("logo.pdf", creator: "Canva")) == nil)
        #expect(r.match(item("logo.png")) == nil)
        #expect(Rule(destination: "x").match(item("anything.pdf")) == nil)
    }

    @Test func findsWhereScreenshotsGo() throws {
        let p = try Place(), h = p.home
        #expect(Source.screenshots(at: nil, home: h) == "Desktop" && Source.screenshots(at: "", home: h) == "Desktop")
        #expect(Source.screenshots(at: "~/Inbox/Screenshots", home: h) == "Inbox/Screenshots")
        #expect(Source.screenshots(at: h.url("Inbox/Screenshots").path + "/", home: h) == "Inbox/Screenshots")
        // Outside the home folder, or all of it.
        #expect(Source.screenshots(at: "/Volumes/Elsewhere", home: h) == "Desktop" && Source.screenshots(at: h.url.path, home: h) == "Desktop")
    }
    @Test func theStandardRuleWorksInANewHome() throws {
        let p = try Place(), shot = "Desktop/Screenshot 2026-12-01 at 10.00.00.png"
        try FileManager.default.createDirectory(at: p.home.url("Pictures"), withIntermediateDirectories: true)
        try p.write(shot)
        let plan = p.plan(.standard)
        #expect(plan.count == 1 && plan[0].destination == "Pictures/Screenshots" && plan[0].status == .proposed)
        let batch = try Mover(home: p.home, store: Store(directory: p.data)).organise(plan, protected: [])
        #expect(batch.organised.count == 1 && p.has("Pictures/Screenshots/Screenshot 2026-12-01 at 10.00.00.png") && !p.has(shot))
    }
    @Test func filesScreenshotsByMonth() {
        let r = monthly
        let utc = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
        #expect(r.destination(for: item("Screenshot 2026-06-08 at 14.24.09.png")) == "Documents/06 Pictures/Screenshots/2026-06")
        #expect(r.destination(for: item("Screenshot.png"), calendar: utc) == "Documents/06 Pictures/Screenshots/2026-12")
        #expect(r.match(item("Screenshot 2026-06-08 at 14.24.09.png")) != nil)
        #expect(r.match(item("Screenshot notes.pdf")) == nil)
    }

    @Test func keepsRulesInAReadableFile() throws {
        let p = try Place(), url = p.home.url("rules.json")
        #expect(try RuleBook.load(url) == .standard)
        try book.save(url)
        #expect(try RuleBook.load(url) == book)
        try p.write("rules.json", #"{"rules": [{"words": ["tax"], "destination": "Documents/05"}]}"#)
        let r = try RuleBook.load(url)
        #expect(r.rules.count == 1 && r.rules[0].on && r.screenshots == Source.standardScreenshots)
        try p.write("rules.json", "{ broken")
        #expect(throws: (any Error).self) { try RuleBook.load(url) }
    }
}

@Suite struct PlanTests {
    @Test func planningMovesNothing() throws {
        let p = try Place()
        for f in ["Downloads/algebra.pdf", "Downloads/ghj.pdf", "Desktop/Screenshot 2026-12-01 at 10.00.00.png"] { try p.write(f) }
        let before = p.everything()
        let plan = p.plan(book)
        #expect(p.everything() == before)
        #expect(plan.map(\.status) == [.proposed, .unidentified, .proposed])
        #expect(plan[0].destination == "Documents/01 Courses/Algebra" && plan[0].included && plan[0].reason.contains("algebra"))
        #expect(plan[1].destination == nil && !plan[1].isGoing)
    }

    @Test func leavesDoubtToTheUser() throws {
        let p = try Place()
        try p.write("Downloads/algebra bank statement.pdf")
        try p.write("Downloads/algebra python.pdf")
        try p.write("Downloads/history.pdf")
        try p.write("Downloads/algebra.pdf"); try p.write("Documents/01 Courses/Algebra/algebra.pdf", "older")
        let rules = book.rules + [Rule(words: ["python"], destination: "Documents/02 Guides"),
                                  Rule(words: ["history"], destination: "Documents/09 History/Notes")]
        let plan = Dictionary(uniqueKeysWithValues: p.plan(RuleBook(rules: rules)).map { ($0.item.name, $0) })
        #expect(plan.values.allSatisfy { $0.status == .unidentified && !$0.isGoing })
        #expect(plan["algebra bank statement.pdf"]!.reason == "May be a personal record")
        #expect(plan["algebra python.pdf"]!.reason == "Rules disagree")
        #expect(plan["history.pdf"]!.reason == "Documents / 09 History does not exist yet")
        #expect(plan["algebra.pdf"]!.reason.hasPrefix("That name is already in"))
    }

    @Test func prefersTheMoreSpecificRule() throws {
        let p = try Place()
        try p.write("Downloads/algebra.png")
        let both = RuleBook(rules: [algebra, Rule(words: ["algebra"], types: ["image"], destination: "Documents/06 Pictures")])
        #expect(p.plan(both)[0].destination == "Documents/06 Pictures")
    }

    @Test func protectsProjectsWhereverTheyAre() throws {
        let p = try Place()
        try p.write("Desktop/Site/deep/er/package.json")
        try p.write("Desktop/Repo/.git/HEAD")
        try p.write("Desktop/Named/a.txt")
        try p.write("Desktop/Plain/a.txt")
        try p.write("Downloads/app.sqlite")
        try FileManager.default.createSymbolicLink(at: p.home.url("Desktop/link"), withDestinationURL: p.home.url("Documents"))
        let plan = p.plan(RuleBook(rules: [Rule(types: ["sqlite"], destination: "Documents/02 Guides")], protected: ["Desktop/named/"]))
        let status = Dictionary(uniqueKeysWithValues: plan.map { ($0.item.name, $0.status) })
        #expect(status == ["Site": .protected, "Repo": .protected, "Named": .protected, "app.sqlite": .protected, "link": .protected,
                           "Plain": .unidentified])
        var site = plan.first { $0.item.name == "Site" }!
        site.choose("Documents/02 Guides")
        #expect(!site.isGoing && site.destination == nil)
    }

    @Test func refusesDestinationsThatAreNotForFiles() throws {
        let p = try Place()
        try p.write("Documents/04 Code/App/package.json")
        try p.write("Projects/x/a.txt"); try p.write("Library/a.txt"); try p.write("Documents/_to_delete/a.txt")
        try FileManager.default.createSymbolicLink(at: p.home.url("Documents/out"), withDestinationURL: URL(fileURLWithPath: "/private/tmp"))
        let guardian = Protection(home: p.home, named: ["Documents/Notes"])
        for closed in ["", "Projects", "Projects/x", "Library", "library/x", "Desktop", "Desktop/x", "Downloads", "../x", "Documents/../..", "/etc",
                       "Documents/.hidden/x", "Documents/_to_delete", "Documents/04 Code/App", "Documents/04 Code/App/src",
                       "Documents/out", "Documents/Notes/x", "Documents/New/Folder", "Nowhere"] {
            #expect(guardian.whyClosed(closed) != nil, "\(closed)")
        }
        for open in ["Documents/01 Courses", "Documents/01 Courses/New", "Documents/06 Pictures/Screenshots/2026-12", "Inbox/To review", "Documents/04 Code"] {
            #expect(guardian.whyClosed(open) == nil, "\(open)")
        }
    }
}

@Suite struct MoveTests {
    @Test func movesOnlyWhatWasApproved() throws {
        let p = try Place(), store = try Store(directory: p.data), mover = try Mover(home: p.home, store: store)
        for f in ["Downloads/algebra 1.pdf", "Downloads/algebra 2.pdf", "Downloads/ghj.pdf", "Downloads/other.pdf"] { try p.write(f, f) }
        var plan = p.plan(book)
        plan[1].included = false
        plan[2].choose("Documents/02 Guides")
        let batch = try mover.organise(plan, protected: [])
        #expect(batch.organised.map(\.from) == ["Downloads/algebra 1.pdf", "Downloads/ghj.pdf"])
        #expect(p.read("Documents/01 Courses/Algebra/algebra 1.pdf") == "Downloads/algebra 1.pdf")
        #expect(p.read("Documents/02 Guides/ghj.pdf") == "Downloads/ghj.pdf")
        #expect(p.has("Downloads/algebra 2.pdf") && p.has("Downloads/other.pdf"))
    }

    @Test func checksAgainJustBeforeMoving() throws {
        let p = try Place(), store = try Store(directory: p.data), mover = try Mover(home: p.home, store: store)
        for n in ["changed", "gone", "replaced", "taken", "fine"] { try p.write("Downloads/algebra \(n).pdf") }
        let plan = p.plan(book)
        #expect(plan.filter(\.isGoing).count == 5)
        try p.write("Documents/01 Courses/Algebra/algebra taken.pdf", "already here")
        let handle = try FileHandle(forWritingTo: p.home.url("Downloads/algebra changed.pdf"))
        try handle.seekToEnd(); try handle.write(contentsOf: Data("more".utf8)); try handle.close()
        try FileManager.default.removeItem(at: p.home.url("Downloads/algebra gone.pdf"))
        try p.write("Downloads/new"); _ = rename(p.home.url("Downloads/new").path, p.home.url("Downloads/algebra replaced.pdf").path)

        let batch = try mover.organise(plan, protected: [])
        #expect(batch.organised.map(\.name) == ["algebra fine.pdf"])
        let why = Dictionary(uniqueKeysWithValues: batch.skipped.map { ($0.name, $0.problem ?? "") })
        #expect(why == ["algebra changed.pdf": "Changed since the scan", "algebra gone.pdf": "No longer there",
                        "algebra replaced.pdf": "Changed since the scan", "algebra taken.pdf": "That name is already taken there"])
        #expect(p.read("Documents/01 Courses/Algebra/algebra taken.pdf") == "already here")
        #expect(p.has("Downloads/algebra taken.pdf"))
    }

    @Test func neverOverwritesWhenTwoFilesShareAName() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try p.write("Downloads/ghj.pdf", "one"); try p.write("Desktop/GHJ.pdf", "two")
        var plan = p.plan(book)
        for i in plan.indices { plan[i].choose("Documents/02 Guides") }
        let batch = try mover.organise(plan, protected: [])
        #expect(batch.organised.count == 1 && batch.skipped.count == 1)
        #expect(Set([p.read("Documents/02 Guides/ghj.pdf"), p.read(batch.skipped[0].from)]) == ["one", "two"])
    }

    @Test func refusesAProtectedFolderEvenIfApproved() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try p.write("Downloads/a.pdf"); try p.write("Downloads/b.pdf"); try p.write("Projects/x/.git/HEAD")
        try p.write("Desktop/Work/a.txt")
        var plan = p.plan(book)
        for i in plan.indices { plan[i].choose(plan[i].item.name == "a.pdf" ? "Projects/x" : "Documents/02 Guides") }
        try p.write("Desktop/Work/.git/HEAD")   // became a project after the scan
        let batch = try mover.organise(plan, protected: ["Downloads/b.pdf"])
        #expect(batch.organised.isEmpty && batch.skipped.count == 3)
        #expect(p.has("Desktop/Work/a.txt") && p.has("Downloads/a.pdf") && p.has("Downloads/b.pdf"))
    }

    @Test func waitsForAFileThatIsBeingWritten() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try p.write("Downloads/algebra.pdf"); try p.write("Downloads/algebra read.pdf")
        // Another process holds one open for writing and the other for reading.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "exec 3>>\"$1\" 4<\"$2\"; echo ready; exec sleep 20", "sh",
                          p.home.url("Downloads/algebra.pdf").path, p.home.url("Downloads/algebra read.pdf").path]
        let pipe = Pipe(); task.standardOutput = pipe
        try task.run(); _ = pipe.fileHandleForReading.availableData
        defer { task.terminate() }
        let batch = try mover.organise(p.plan(book), protected: [])
        #expect(batch.skipped.map(\.problem) == ["Being written by another application"])
        #expect(batch.organised.map(\.name) == ["algebra read.pdf"])
    }

    @Test func movesAnOrdinaryFolderWhole() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try p.write("Desktop/Trip/a.txt", "a"); try p.write("Desktop/Trip/in/b.txt", "b")
        var plan = p.plan(book)
        plan[0].choose("Inbox/To review")
        let batch = try mover.organise(plan, protected: [])
        #expect(p.read("Inbox/To review/Trip/in/b.txt") == "b" && !p.has("Desktop/Trip"))
        #expect(try mover.undo(batch.id).returned.count == 1)
        #expect(p.read("Desktop/Trip/in/b.txt") == "b")
    }
}

@Suite struct UndoTests {
    @Test func undoesAfterARestart() throws {
        let p = try Place()
        for i in 1...5 { try p.write("Downloads/algebra \(i).pdf", "\(i)") }
        let before = p.everything()
        let id = try Mover(home: p.home, store: Store(directory: p.data)).organise(p.plan(book), protected: []).id
        #expect(!p.has("Downloads/algebra 1.pdf"))
        let store = try Store(directory: p.data)
        #expect(try store.batches().map(\.organised.count) == [5])
        let batch = try Mover(home: p.home, store: store).undo(id)
        #expect(batch.returned.count == 5 && p.everything() == before)
        #expect(try store.batches()[0].returned.count == 5)
    }

    @Test func putsBackOnlyWhatIsStillThere() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        for n in ["changed", "moved", "blocked", "fine"] { try p.write("Downloads/algebra \(n).pdf", n) }
        let id = try mover.organise(p.plan(book), protected: []).id, folder = "Documents/01 Courses/Algebra/"
        try p.write(folder + "algebra changed.pdf", "edited since")
        try FileManager.default.moveItem(at: p.home.url(folder + "algebra moved.pdf"), to: p.home.url("Documents/elsewhere.pdf"))
        try p.write("Downloads/algebra blocked.pdf", "new one")
        let batch = try mover.undo(id)
        #expect(batch.returned.map(\.name) == ["algebra fine.pdf"])
        #expect(Set(batch.organised.compactMap(\.problem)) == ["Changed since it was moved", "No longer where SORT put it", "That name is already taken there"])
        #expect(p.read("Downloads/algebra blocked.pdf") == "new one" && p.read(folder + "algebra blocked.pdf") == "blocked")
        // Once the name is free, the same undo finishes the job.
        try FileManager.default.removeItem(at: p.home.url("Downloads/algebra blocked.pdf"))
        #expect(try mover.undo(id).returned.count == 2)
    }

    @Test func recoversFromAnInterruption() throws {
        struct Stop: Error {}
        let p = try Place(), store = try Store(directory: p.data)
        for i in 1...3 { try p.write("Downloads/algebra \(i).pdf") }
        let going = p.plan(book).filter(\.isGoing)
        // The plan is written and one file has moved when the power goes.
        let batch = try store.plan(going.map { ($0.item.path, $0.destination! + "/" + $0.item.name, $0.item.stamp, $0.rule, false) }, at: Date())
        _ = rename(p.home.url(batch.moves[0].from).path, p.home.url(batch.moves[0].to).path)
        let mover = try Mover(home: p.home, store: Store(directory: p.data))
        let after = try store.batches()[0]
        #expect(after.moves.map(\.state) == [.moved, .skipped, .skipped])
        #expect(try mover.undo(batch.id).returned.count == 1)
        #expect(p.has("Downloads/algebra 1.pdf"))

        // The same, in the middle of an undo.
        let again = try mover.organise(p.plan(book), protected: [])
        var first = again.moves[0], second = again.moves[1]
        first.state = .returning; second.state = .returning
        try store.set(first); try store.set(second)
        _ = rename(p.home.url(first.to).path, p.home.url(first.from).path)
        _ = try Mover(home: p.home, store: Store(directory: p.data))
        #expect(try store.batches()[0].moves.map(\.state) == [.returned, .moved, .moved])
    }

    @Test func survivesBeingKilledWhileMoving() throws {
        // Every state a stop can leave: before, between and after the moves.
        for stop in 0...4 {
            let p = try Place(), store = try Store(directory: p.data)
            for i in 1...4 { try p.write("Downloads/algebra \(i).pdf", "\(i)") }
            let before = p.everything(), going = p.plan(book)
            let batch = try store.plan(going.map { ($0.item.path, $0.destination! + "/" + $0.item.name, $0.item.stamp, $0.rule, false) }, at: Date())
            for m in batch.moves.prefix(stop) { _ = rename(p.home.url(m.from).path, p.home.url(m.to).path) }
            let mover = try Mover(home: p.home, store: try Store(directory: p.data))
            #expect(try store.batches()[0].organised.count == stop)
            _ = try mover.undo(batch.id)
            #expect(p.everything() == before)
        }
    }
}

@Suite struct LearningTests {
    /// Files each name by hand, in one approval each, and returns what SORT suggests.
    private func teach(_ p: Place, _ learning: Learning, _ mover: Mover, _ book: RuleBook, _ files: [(String, String, [String])]) throws -> Learning.Suggestion? {
        for (name, folder, origins) in files {
            try p.write("Downloads/" + name, from: origins)
            var plan = p.plan(book)
            let i = plan.firstIndex { $0.item.name == name }!
            plan[i].choose(folder)
            _ = try learning.record(plan, mover.organise(plan, protected: []), book)
        }
        return try learning.suggestion(book)
    }
    private func setUp() throws -> (Place, Learning, Mover) {
        let p = try Place(), store = try Store(directory: p.data)
        return (p, Learning(store: store), try Mover(home: p.home, store: store))
    }
    private let to = "Documents/02 Guides", none = RuleBook(rules: [])

    @Test func suggestsAfterThreeDecisions() throws {
        let (p, learning, mover) = try setUp()
        #expect(try teach(p, learning, mover, none, [("orchid a.pdf", to, []), ("orchid b.pdf", to, [])]) == nil)
        let s = try #require(try teach(p, learning, mover, none, [("c orchid.pdf", to, [])]))
        #expect(s.rule.words == ["orchid"] && s.rule.destination == to && s.files == 3)
        // Nothing applies until it is approved.
        try p.write("Downloads/orchid d.pdf")
        #expect(p.plan(none)[0].status == .unidentified)
        let approved = RuleBook(rules: [s.rule])
        #expect(p.plan(approved)[0].destination == to)
        #expect(try learning.suggestion(approved) == nil)
    }

    @Test func prefersThePageAFileCameFrom() throws {
        let (p, learning, mover) = try setUp()
        let s = try teach(p, learning, mover, none, (1...3).map { ("exam \($0).pdf", to, ["https://www.example.org/course/net2/exam-\($0).pdf"]) })
        #expect(s?.rule.origins == ["example.org/course/net2"])
    }

    @Test func oneContraryDecisionIsEnough() throws {
        let (p, learning, mover) = try setUp()
        let s = try teach(p, learning, mover, none, [("orchid a.pdf", to, []), ("orchid b.pdf", to, []), ("orchid c.pdf", to, []),
                                                    ("orchid d.pdf", "Documents/06 Pictures", [])])
        #expect(s == nil)
    }

    @Test func doesNotLearnFromSitesOrWordsThatMeanNothing() throws {
        let (p, learning, mover) = try setUp()
        let s = try teach(p, learning, mover, none, (1...4).map { ("Untitled document (\($0)).pdf", to, ["https://docs.google.com/document/d/\($0)/export"]) })
        #expect(s == nil)
    }

    @Test func remembersARefusal() throws {
        let (p, learning, mover) = try setUp()
        let s = try #require(try teach(p, learning, mover, none, (1...3).map { ("orchid \($0).pdf", to, []) }))
        try learning.decline(s)
        #expect(try Learning(store: Store(directory: p.data)).suggestion(none) == nil)
    }

    @Test func anUndoneOrganisationTeachesNothing() throws {
        let (p, learning, mover) = try setUp()
        _ = try teach(p, learning, mover, none, [("orchid a.pdf", to, []), ("orchid b.pdf", to, [])])
        try p.write("Downloads/orchid c.pdf")
        var plan = p.plan(none); plan[0].choose(to)
        let batch = try mover.organise(plan, protected: [])
        _ = try learning.record(plan, batch, none)
        #expect(try learning.suggestion(none) != nil)
        _ = try learning.undone(mover.undo(batch.id), none)
        #expect(try learning.suggestion(none) == nil)
    }

    @Test func pausesARuleAfterTwoCorrections() throws {
        let (p, learning, mover) = try setUp()
        var rules = RuleBook(rules: [algebra])
        func round(_ n: Int, _ change: (inout Proposal) -> Void) throws {
            try p.write("Downloads/algebra \(n).pdf")
            var plan = p.plan(rules)
            change(&plan[0])
            rules = try learning.record(plan, mover.organise(plan, protected: []), rules)
        }
        try round(1) { $0.choose("Documents/02 Guides") }
        #expect(rules.rules[0].corrections == 1 && rules.rules[0].on)
        try round(2) { _ in }                       // right again: forgiven
        #expect(rules.rules[0].corrections == 0)
        try round(3) { $0.choose("Documents/02 Guides") }
        try round(4) { $0.choose("Documents/02 Guides") }
        #expect(rules.rules[0].isPaused)
        try p.write("Downloads/algebra 5.pdf")
        let after = p.plan(rules)[0]
        #expect(after.status == .unidentified && after.suggestion == algebra.destination)
        #expect(after.reason == "Its rule is paused after corrections")
    }

    @Test func countsOneOrganisationOnce() throws {
        let (p, learning, mover) = try setUp()
        for i in 1...3 { try p.write("Downloads/algebra \(i).pdf") }
        var plan = p.plan(book)
        plan[0].included = false
        let batch = try mover.organise(plan, protected: [])
        let after = try learning.record(plan, batch, book)
        #expect(after.rules.last!.corrections == 1)
        let undone = try learning.undone(mover.undo(batch.id), after)
        #expect(undone.rules.last!.corrections == 1 && undone.rules.last!.on)
        #expect(try learning.undone(store(batch.id, p), undone) == undone)
    }
    private func store(_ id: Int64, _ p: Place) throws -> Batch { try Store(directory: p.data).batch(id)! }
}

@Suite struct NamingTests {
    private func item(_ name: String, title: String? = nil, origins: [String] = [], folder: String = "Downloads") -> Item {
        Item(source: .downloads, path: folder + "/" + name, added: Date(), created: Date(timeIntervalSince1970: 1_798_235_107),
             origins: origins, creator: nil, title: title, stamp: Stamp(device: 1, inode: 1, size: 1, modified: 1, isFolder: false))
    }

    @Test func tellsGenericNamesFromMeaningfulOnes() {
        for g in ["Untitled document (3)", "IMG_0042", "DSC00012", "scan 2", "ghj", "asdf", "9f3c1a7b22", "document", "Copie de Document",
                  "3f2504e0-4f89-11d3-9a0c-0305e82c3301", "712354", "Sans titre 2", "img12"] {
            #expect(Naming.isGeneric(g), "\(g)")
        }
        for m in ["Algebra chapter 2", "cv", "TD3", "sql", "Lettre", "2026-12-24", "scan 2026-12-24", "20261224_103000", "1984", "Screenshot 2026-06-08 at 14.24.09",
                  "invoice 12", "exam 3", "UNIX2", "decade", "été"] {
            #expect(!Naming.isGeneric(m), "\(m)")
        }
    }

    @Test func suggestsOnlyWhatIsRecorded() {
        func name(_ i: Item, _ pattern: String? = nil) -> String? { Naming.suggest(i, pattern: pattern)?.stem }
        #expect(name(item("ghj.pdf", title: "Linear algebra, chapter 2")) == "Linear algebra, chapter 2")
        #expect(name(item("ghj.pdf", title: "Microsoft Word - Course notes.docx")) == "Course notes")
        #expect(name(item("ghj.pdf", title: "A/B: the test\nline")) == "A-B- the test line")
        #expect(name(item("ghj.pdf", origins: ["https://example.org/x/network%20setup.pdf?d=1", "https://example.org/x/"])) == "Network setup")
        // Nothing known, a title as empty as the name, two answers, or another type.
        #expect(name(item("ghj.pdf")) == nil)
        #expect(name(item("ghj.pdf", title: "Untitled document")) == nil)
        #expect(name(item("ghj.pdf", title: "PowerPoint Presentation")) == nil)
        #expect(name(item("ghj.pdf", origins: ["https://a.org/first.pdf", "https://a.org/second.pdf"])) == nil)
        #expect(name(item("ghj.pdf", origins: ["https://a.org/viewer.html"])) == nil)
        // A name that means something stays, whatever the title says.
        #expect(name(item("Algebra.pdf", title: "Something else entirely")) == nil)
    }

    @Test func followsAnApprovedPattern() {
        func name(_ i: Item, _ pattern: String) -> String? { Naming.suggest(i, pattern: pattern)?.stem }
        #expect(name(item("ghj.pdf", title: "Course notes"), "UNIX - {title}") == "UNIX - Course notes")
        #expect(name(item("ghj.pdf"), "UNIX - {title}") == nil)
        #expect(name(item("ghj.pdf"), "Scan {month}") == "Scan 2026-12")
        #expect(name(item("Algebra.pdf"), "Scan {month}") == nil)
    }

    @Test func keepsTheExtension() {
        #expect(Naming.split("a.tar.gz") == ("a", ".tar.gz") && Naming.split("README") == ("README", "") && Naming.split("x.PDF") == ("x", ".PDF"))
        var p = Proposal(item("ghj.PDF"), .unidentified, "")
        p.rename("Notes.pdf")
        #expect(p.target == "Downloads/Notes.PDF")
        p.rename("Notes.txt")
        #expect(p.target == "Downloads/Notes.txt.PDF")
        for bad in ["", "  ", ".x", "a/b", "a:b", String(repeating: "é", count: 130)] { #expect(Naming.problem(bad, ending: ".pdf") != nil) }
    }

    private let site = RuleBook(rules: [Rule(id: "r", origins: ["example.org"], destination: "Documents/02 Guides")])
    private func from(_ n: String) -> [String] { ["https://example.org/\(n).pdf"] }

    @Test func renamingAndMovingAreApprovedApart() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        for (f, n) in [("ghj", "Both"), ("asdf", "Only moved"), ("qwe", "Only renamed"), ("jkl", "Neither one")] {
            try p.write("Downloads/\(f).pdf", f, from: from(n))
        }
        let before = p.everything()
        var plan = p.plan(site)
        #expect(plan.allSatisfy { $0.isMoving && $0.isRenaming } && p.everything() == before)
        for i in plan.indices {
            if ["asdf.pdf", "jkl.pdf"].contains(plan[i].item.name) { plan[i].renamed = false }
            if ["qwe.pdf", "jkl.pdf"].contains(plan[i].item.name) { plan[i].included = false }
        }
        let batch = try mover.organise(plan, protected: [])
        #expect(p.read("Documents/02 Guides/Both.pdf") == "ghj" && p.read("Documents/02 Guides/asdf.pdf") == "asdf")
        #expect(p.read("Downloads/Only renamed.pdf") == "qwe" && p.read("Downloads/jkl.pdf") == "jkl")
        // The history has the original names and paths, and undo restores both.
        #expect(Set(batch.organised.map(\.from)) == ["Downloads/ghj.pdf", "Downloads/asdf.pdf", "Downloads/qwe.pdf"])
        #expect(batch.organised.filter(\.isRenaming).count == 2 && batch.organised.filter(\.isMoving).count == 2)
        let again = try Store(directory: p.data)
        #expect(try Mover(home: p.home, store: again).undo(batch.id).returned.count == 3)
        #expect(p.everything() == before)
    }

    @Test func anUnidentifiedFileStaysUntouchedUntilTicked() throws {
        let p = try Place()
        try p.write("Downloads/ghj.pdf", from: ["https://other.org/Course notes.pdf".replacingOccurrences(of: " ", with: "%20")])
        var plan = p.plan(site)
        #expect(plan[0].status == .unidentified && plan[0].stem == "Course notes" && !plan[0].isGoing)
        plan[0].renamed = true
        #expect(plan[0].target == "Downloads/Course notes.pdf" && plan[0].isGoing)
        plan[0].choose(nil)
        #expect(!plan[0].isGoing)
    }

    @Test func neverSuggestsANameForAPersonalRecord() {
        let p = Planner(home: Home(URL(fileURLWithPath: "/nowhere")), book: site).plan([item("ghj.pdf", title: "Relevé de compte", origins: from("x"))])
        #expect(p[0].status == .unidentified && p[0].stem == nil && p[0].reason == "May be a personal record")
    }

    @Test func preventsCollisions() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try p.write("Downloads/ghj.pdf", "1", from: from("Notes")); try p.write("Downloads/jkl.pdf", "2", from: from("notes"))
        try p.write("Downloads/qwe.pdf", "3", from: from("Taken")); try p.write("Documents/02 Guides/Taken.pdf", "old")
        var plan = p.plan(site)
        #expect(plan.filter(\.isRenaming).count == 1 && plan.filter(\.isMoving).count == 3)
        #expect(Proposal.problems(plan, p.home).isEmpty)
        // Typed by hand, a clash is shown before approval, and refused at the end in any case.
        for i in plan.indices { plan[i].rename("Taken") }
        #expect(Proposal.problems(plan, p.home).count == 3)
        #expect(try mover.organise(plan, protected: []).organised.isEmpty)
        #expect(p.read("Documents/02 Guides/Taken.pdf") == "old")
        plan[0].rename("x/../../out")
        #expect(try mover.organise([plan[0]], protected: []).skipped.first?.problem == "A name cannot contain / or :")
    }

    @Test func changesOnlyTheCaseOfAName() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try p.write("Downloads/notes.pdf")
        var plan = p.plan(site)
        plan[0].rename("Notes")
        #expect(Proposal.problems(plan, p.home).isEmpty)
        let batch = try mover.organise(plan, protected: [])
        #expect(p.scan().map(\.name) == ["Notes.pdf"])
        _ = try mover.undo(batch.id)
        #expect(p.scan().map(\.name) == ["notes.pdf"])
    }

    @Test func aRejectedNameDoesNotBlameTheRule() throws {
        let p = try Place(), store = try Store(directory: p.data), learning = Learning(store: store)
        let mover = try Mover(home: p.home, store: store)
        try p.write("Downloads/ghj.pdf", from: from("Notes"))
        var plan = p.plan(site)
        plan[0].renamed = false
        #expect(try learning.record(plan, mover.organise(plan, protected: []), site).rules[0].corrections == 0)
        // Renaming in place teaches no destination.
        try p.write("Downloads/loose.pdf")
        var loose = p.plan(site)
        loose[0].rename("Loose notes")
        _ = try learning.record(loose, mover.organise(loose, protected: []), site)
        #expect(try store.decisions().count == 1)
    }
}

/// Real files with real text in them, made for the test.
private enum Make {
    typealias Line = (text: String, size: CGFloat)
    static func draw(_ lines: [Line], _ c: CGContext, _ size: CGSize) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        var y = size.height - 60
        for l in lines {
            y -= l.size * 1.5
            NSAttributedString(string: l.text, attributes: [.font: NSFont(name: "Helvetica", size: l.size)!, .foregroundColor: NSColor.black]).draw(at: NSPoint(x: 50, y: y))
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    static func image(_ lines: [Line], _ size: CGSize = CGSize(width: 1200, height: 900)) -> CGImage {
        let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(.white); c.fill(CGRect(origin: .zero, size: size))
        draw(lines, c, size)
        return c.makeImage()!
    }
    static func png(_ lines: [Line], _ url: URL) throws {
        try NSBitmapImageRep(cgImage: image(lines)).representation(using: .png, properties: [:])!.write(to: url)
    }
    static func pdf(_ lines: [Line], _ url: URL, title: String? = nil, scanned: Bool = false, password: String? = nil) {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842), about: [CFString: Any] = [:]
        if let title { about[kCGPDFContextTitle] = title }
        if let password { about[kCGPDFContextUserPassword] = password; about[kCGPDFContextOwnerPassword] = password }
        let c = CGContext(url as CFURL, mediaBox: &box, about as CFDictionary)!
        c.beginPDFPage(nil)
        if scanned { c.draw(image(lines.map { ($0.text, $0.size * 2) }, CGSize(width: 1190, height: 1684)), in: box) } else { draw(lines, c, box.size) }
        c.endPDFPage(); c.closePDF()
    }
    static func word(_ lines: [Line], _ url: URL) throws {
        let s = NSMutableAttributedString()
        for l in lines { s.append(NSAttributedString(string: l.text + "\n", attributes: [.font: NSFont(name: "Helvetica", size: l.size)!])) }
        try s.data(from: NSRange(location: 0, length: s.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]).write(to: url)
    }
}

@Suite(.serialized) struct ContentTests {
    private let course: [Make.Line] = [("Algèbre linéaire", 26), ("Université, licence 1", 12), ("Les espaces vectoriels et leurs bases.", 12),
                                       ("Une famille libre et génératrice est une base.", 12), ("Exercice 1. Montrer que la famille est libre.", 12)]
    private let rules = RuleBook(rules: [monthly, Rule(id: "maths", words: ["algèbre"], destination: "Documents/01 Courses/Algebra")])
    private func plan(_ p: Place, _ book: RuleBook) -> [String: Proposal] {
        let all = Planner(home: p.home, book: book).plan(p.scan(), reader: Reader(home: p.home, book: book))!
        return Dictionary(uniqueKeysWithValues: all.map { ($0.item.name, $0) })
    }
    private func at(_ p: Place, _ name: String) -> URL { p.home.url("Downloads/" + name) }

    @Test func readsEveryKindOfDocument() throws {
        let p = try Place()
        Make.pdf(course, at(p, "ghj.pdf"))
        Make.pdf(course, at(p, "scan 1.pdf"), scanned: true)
        try Make.word(course, at(p, "document.docx"))
        try Make.png(course.map { ($0.text, $0.size * 2) }, at(p, "IMG_0042.png"))
        try p.write("Downloads/untitled.md", "\n# Algèbre linéaire\n\nLes bases.")
        try p.write("Downloads/new.txt", "Algèbre linéaire\n\nLes espaces vectoriels et leurs bases.\n")
        let before = p.everything(), plan = plan(p, rules)
        #expect(plan.count == 6 && p.everything() == before)
        for (name, one) in plan {
            #expect(one.status == .proposed && one.destination == "Documents/01 Courses/Algebra", "\(name): \(one.reason)")
            if name != "scan 1.pdf" { #expect(one.stem == "Algèbre linéaire", "\(name): \(one.stem ?? "no name")") }
            #expect(one.reason == "“algèbre” in its heading", "\(name)")
        }
        // Two PDFs cannot both have the name: the second keeps its own.
        #expect(plan["scan 1.pdf"]!.stem == nil)
    }

    @Test func leavesWhatItCannotUnderstand() throws {
        let p = try Place()
        // No larger line, no rule, no text, a locked file and one that is not what it says.
        Make.pdf([("one line of ordinary text", 12), ("another line of ordinary text", 12), ("a third line of ordinary text", 12)], at(p, "ghj.pdf"))
        Make.pdf([], at(p, "scan 2.pdf"))
        Make.pdf(course, at(p, "scan 3.pdf"), password: "x")
        try p.write("Downloads/scan 4.pdf", "not a pdf")
        try p.write("Downloads/scan 5.docx", "not a document")
        try p.write("Downloads/scan 6.png", "not an image")
        for (name, one) in plan(p, rules) { #expect(one.status == .unidentified && one.stem == nil && !one.isGoing, "\(name)") }
    }

    @Test func opensOnlyWhatLeavesAQuestion() throws {
        let p = try Place(), reader = Reader(home: p.home, book: rules)
        // Its name says enough: the text, which says otherwise, is not used.
        let two = RuleBook(rules: rules.rules + [Rule(words: ["history"], destination: "Documents/02 Guides")])
        Make.pdf(course, at(p, "History of Rome.pdf"))
        let one = plan(p, two)["History of Rome.pdf"]!
        #expect(one.destination == "Documents/02 Guides" && one.stem == nil)
        // Switched off, nothing is opened.
        Make.pdf(course, at(p, "ghj.pdf"))
        var off = rules; off.readDocuments = false
        #expect(plan(p, off)["ghj.pdf"]!.status == .unidentified)
        try Make.png(course, at(p, "img 1.png"))
        off = rules; off.readImages = false
        #expect(plan(p, off)["img 1.png"]!.status == .unidentified && plan(p, off)["ghj.pdf"]!.status == .proposed)
        // A rule may ask for its words in names only.
        let names = RuleBook(rules: [Rule(words: ["algèbre"], destination: "Documents/02 Guides", inside: false)])
        #expect(plan(p, names)["ghj.pdf"]!.status == .unidentified)
        #expect(!reader.canRead(Item(source: .downloads, path: "Downloads/key.pem", added: Date(), created: Date(), origins: [], creator: nil,
                                     stamp: Stamp(device: 1, inode: 1, size: 9, modified: 1, isFolder: false))))
    }

    @Test func keepsPersonalRecordsApart() throws {
        let p = try Place()
        Make.pdf([("Algèbre bancaire", 26), ("Relevé de compte de décembre", 12), ("Solde", 12)], at(p, "ghj.pdf"))
        Make.pdf([("Algèbre", 26), ("Virement", 12), ("FR76 3000 6000 0112 3456 7890 189", 12)], at(p, "scan.pdf"))
        try p.write("Downloads/untitled.txt", "Algèbre\n\nserver login\nPassword: hunter2\n")
        for (name, one) in plan(p, rules) {
            #expect(one.status == .unidentified && one.stem == nil && one.suggestion == nil && one.reason == "May be a personal record", "\(name)")
        }
        // Everyday words in a course are not a record.
        Make.pdf([("Algèbre et logique", 26)] + course.dropFirst() + [("State the problem statement, its contract and the health of the tax.", 12)] , at(p, "document 7.pdf"))
        try p.write("Downloads/untitled 8.md", "# Algèbre notes\n" + String(repeating: "line\n", count: 12) + "the contract of this function, a tax on speed\n")
        #expect(plan(p, rules)["untitled 8.md"]!.status == .proposed)
    }

    @Test func aPassingMentionIsNotASubject() throws {
        let p = try Place(), filler = String(repeating: "Something else entirely.\n", count: 12)
        try p.write("Downloads/one.md", "# Holiday plans\n" + filler + "I also like algèbre.\n")
        try p.write("Downloads/three.md", "# Reading list\n" + filler + "algèbre algèbre, algèbre\n")
        let plan = plan(p, rules)
        #expect(plan["one.md"]!.status == .unidentified && plan["one.md"]!.reason == "No rule matches its name or text")
        #expect(plan["three.md"]!.reason == "“algèbre” 3 times in its text")
    }

    @Test func keepsTheDateOfAScreenshot() throws {
        let p = try Place(), shot = "Screenshot 2026-12-01 at 10.00.00"
        try Make.png([("Network settings", 60), ("Interface and address", 24), ("Gateway and mask", 24), ("Apply the changes", 24)], at(p, shot + ".png"))
        let one = plan(p, rules)[shot + ".png"]!
        #expect(one.stem == shot + " - Network settings")
        #expect(one.destination == "Documents/06 Pictures/Screenshots/2026-12")
    }

    @Test func distrustsATitleTheTextDoesNotRepeat() throws {
        let p = try Place()
        Make.pdf(course, at(p, "ghj.pdf"), title: "Budget template 2019")
        #expect(plan(p, rules)["ghj.pdf"]!.stem == "Algèbre linéaire")
    }

    @Test func readsOnlyUnmistakableDates() {
        func date(_ s: String) -> String? { Excerpt(heading: nil, top: s, text: s).date }
        #expect(date("Paris, le 1er décembre 2026") == "2026-12-01")
        #expect(date("December 24, 2026") == "2026-12-24" && date("24 December 2026") == "2026-12-24")
        #expect(date("2026-12-24") == "2026-12-24" && date("24/12/2026") == "2026-12-24" && date("12/24/2026") == "2026-12-24")
        #expect(date("03/04/2026") == nil)            // March or April
        #expect(date("1 May 2026 to 3 May 2026") == nil && date("December 2026") == nil && date("12 décembre") == nil)
    }

    @Test func usesTheDateToTellTwoDocumentsApart() throws {
        let p = try Place()
        for (file, day) in [("ghj.md", "12 mai 2025"), ("jkl.md", "14 mai 2026")] { try p.write("Downloads/" + file, "# Examen d’algèbre\n\n\(day)\n\nSujet") }
        #expect(Set(plan(p, rules).values.compactMap(\.stem)) == ["Examen d’algèbre", "Examen d’algèbre - 2026-05-14"])
        var named = rules; named.rules[1].name = "{date} - {title}"
        #expect(Set(plan(p, named).values.compactMap(\.stem)) == ["2025-05-12 - Examen d’algèbre", "2026-05-14 - Examen d’algèbre"])
    }

    @Test func keepsNoText() throws {
        let p = try Place(), store = try Store(directory: p.data)
        try p.write("Downloads/ghj.md", "# Algèbre linéaire\n\nxylophonesecret in the body")
        let all = Planner(home: p.home, book: rules).plan(p.scan(), reader: Reader(home: p.home, book: rules))!
        let mover = try Mover(home: p.home, store: store)
        let batch = try mover.organise(all, protected: [])
        try Learning(store: store).record(all, batch, rules).save(p.data.appendingPathComponent("rules.json"))
        #expect(p.has("Documents/01 Courses/Algebra/Algèbre linéaire.md"))
        for f in try FileManager.default.contentsOfDirectory(at: p.data, includingPropertiesForKeys: nil) {
            #expect(try Data(contentsOf: f).range(of: Data("xylophonesecret".utf8)) == nil, "\(f.lastPathComponent)")
        }
        #expect(try mover.undo(batch.id).returned.count == 1 && p.has("Downloads/ghj.md"))
    }

    @Test func canBeStopped() throws {
        let p = try Place()
        for i in 1...3 { try p.write("Downloads/scan \(i).md") }
        #expect(Planner(home: p.home, book: rules).plan(p.scan(), reader: nil) { done, _ in done < 1 } == nil)
    }
}

@Suite struct BinTests {
    /// A Bin of its own beside the test home. Like the one of macOS, it renames what it has to.
    private func bin(_ p: Place) -> (URL) throws -> URL {
        let folder = p.data.deletingLastPathComponent().appendingPathComponent(".Trash")
        return { url in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var to = folder.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: to.path) { to = folder.appendingPathComponent(UUID().uuidString + " " + url.lastPathComponent) }
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
    }
    private func inBin(_ p: Place) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: p.data.deletingLastPathComponent().appendingPathComponent(".Trash").path)) ?? []
    }

    @Test func stagingMovesNothing() throws {
        let p = try Place()
        try p.write("Downloads/algebra.pdf"); try p.write("Downloads/other.pdf"); try p.write("Desktop/Site/package.json")
        let before = p.everything()
        var plan = p.plan(book)
        #expect(plan.allSatisfy { !$0.binned })
        for i in plan.indices { plan[i].bin(true) }
        let state = Dictionary(uniqueKeysWithValues: plan.map { ($0.item.name, $0) })
        #expect(p.everything() == before)
        #expect(state["algebra.pdf"]!.isBinning && !state["algebra.pdf"]!.isMoving && state["other.pdf"]!.isBinning)
        #expect(!state["Site"]!.binned && !state["Site"]!.isGoing)   // Protected.
        // Taken off again, each is as it was. Another choice also takes it off.
        for i in plan.indices { plan[i].bin(false) }
        #expect(plan.filter(\.isGoing).map(\.item.name) == ["algebra.pdf"])
        plan[0].included = false; plan[0].bin(true); plan[0].bin(false)
        #expect(!plan[0].isGoing)
        plan[0].bin(true); plan[0].choose("Documents/02 Guides")
        #expect(plan[0].isMoving && !plan[0].isBinning)
    }

    @Test func binsWhatIsApprovedAndUndoesAfterARestart() throws {
        let p = try Place()
        for f in ["Downloads/same.pdf", "Desktop/same.pdf", "Downloads/kept.pdf", "Downloads/algebra.pdf"] { try p.write(f, f) }
        let before = p.everything()
        var plan = p.plan(book)
        for i in plan.indices where plan[i].item.name != "algebra.pdf" { plan[i].bin(true) }
        plan[plan.firstIndex { $0.item.name == "kept.pdf" }!].included = false
        let batch = try Mover(home: p.home, store: Store(directory: p.data), bin: bin(p)).organise(plan, protected: [])
        #expect(batch.binned.count == 2 && batch.organised.count == 3 && inBin(p).count == 2)
        #expect(p.has("Downloads/kept.pdf") && !p.has("Desktop/same.pdf") && !p.has("Downloads/same.pdf"))
        let store = try Store(directory: p.data)
        #expect(try store.batches()[0].binned.map(\.name) == ["same.pdf", "same.pdf"])
        #expect(try Mover(home: p.home, store: store, bin: bin(p)).undo(batch.id).returned.count == 3)
        #expect(p.everything() == before && inBin(p).isEmpty)
    }

    @Test func reportsWhatCanNoLongerBeRecovered() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data), bin: bin(p))
        for n in ["gone", "taken"] { try p.write("Downloads/\(n).pdf", n) }
        var plan = p.plan(book)
        for i in plan.indices { plan[i].bin(true) }
        let batch = try mover.organise(plan, protected: [])
        try FileManager.default.removeItem(at: p.home.url(batch.moves.first { $0.name == "gone.pdf" }!.to))
        try p.write("Downloads/taken.pdf", "new one")
        let after = try mover.undo(batch.id)
        #expect(Set(after.organised.compactMap(\.problem)) == ["No longer in the Bin", "That name is already taken there"])
        #expect(p.read("Downloads/taken.pdf") == "new one" && inBin(p) == ["taken.pdf"])
    }

    @Test func checksBeforeBinning() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data), bin: bin(p))
        try p.write("Downloads/a.pdf"); try p.write("Downloads/b.pdf"); try p.write("Desktop/Work/a.txt")
        var plan = p.plan(book)
        for i in plan.indices { plan[i].bin(true) }
        try p.write("Downloads/a.pdf", "changed since the scan")
        try p.write("Desktop/Work/.git/HEAD")
        let batch = try mover.organise(plan, protected: ["Downloads/b.pdf"])
        #expect(batch.organised.isEmpty && batch.skipped.count == 3 && inBin(p).isEmpty)
    }

    @Test func aRefusalLeavesTheFile() throws {
        struct No: Error {}
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data), bin: { _ in throw No() })
        try p.write("Downloads/a.pdf")
        var plan = p.plan(book)
        plan[0].bin(true)
        #expect(try mover.organise(plan, protected: []).skipped.first?.problem?.hasPrefix("macOS did not move it to the Bin") == true)
        #expect(p.has("Downloads/a.pdf"))
    }

    @Test func recoversFromAnInterruption() throws {
        for stopped in [false, true] {
            let p = try Place(), store = try Store(directory: p.data)
            try p.write("Downloads/a.pdf", "a")
            let item = p.scan()[0]
            let batch = try store.plan([(item.path, "/.Trash", item.stamp, nil, true)], at: Date())
            if stopped { _ = try bin(p)(p.home.url(item.path)) }   // In the Bin, with nothing written about it.
            let mover = try Mover(home: p.home, store: store, bin: bin(p))
            #expect(try store.batches()[0].moves[0].state == (stopped ? .moved : .skipped))
            #expect(try mover.undo(batch.id).returned.count == (stopped ? 1 : 0))
            #expect(p.read("Downloads/a.pdf") == "a")
        }
    }

    @Test func teachesNothing() throws {
        let p = try Place(), store = try Store(directory: p.data), mover = try Mover(home: p.home, store: store, bin: bin(p))
        try p.write("Downloads/algebra.pdf")
        var plan = p.plan(book)
        plan[0].bin(true)
        #expect(try Learning(store: store).record(plan, mover.organise(plan, protected: []), book) == book)
        #expect(try store.decisions().isEmpty)
    }

    @Test func opensAHistoryFromBeforeTheBin() throws {
        let p = try Place()
        try p.write("Downloads/algebra.pdf")
        let id = try Mover(home: p.home, store: Store(directory: p.data)).organise(p.plan(book), protected: []).id
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        old.arguments = [p.data.appendingPathComponent("sort.db").path, "DROP TABLE names; ALTER TABLE moves DROP COLUMN bin; PRAGMA user_version = 1;"]
        try old.run(); old.waitUntilExit()
        #expect(old.terminationStatus == 0)
        #expect(try Mover(home: p.home, store: Store(directory: p.data)).undo(id).returned.count == 1 && p.has("Downloads/algebra.pdf"))
    }
}

@Suite struct FolderTests {
    private func place() throws -> (Place, Folders) {
        let p = try Place()
        try p.write("Documents/01 Courses/Algèbre 1/Exercises/a.txt")
        try p.write("Documents/04 Code/App/package.json"); try p.write("Documents/04 Code/App/src/a.swift")
        try p.write("Documents/Vault/Notes/a.txt"); try p.write("Documents/_to_delete/x/a.txt"); try p.write("Documents/.hidden/x/a.txt")
        try p.write("Downloads/01 Courses/a.txt"); try p.write("Projects/x/a.txt"); try p.write("Library/x/a.txt"); try p.write("Desktop/Trip/a.txt")
        try p.write("Documents/Thing.app/Contents/a.txt")
        try FileManager.default.createSymbolicLink(at: p.home.url("Documents/out"), withDestinationURL: URL(fileURLWithPath: "/private/tmp"))
        return (p, Folders(home: p.home, protected: ["Documents/Vault"]))
    }

    @Test func showsTheRealFolders() throws {
        let (p, f) = try place()
        #expect(f.top().map(\.path) == ["Documents", "Downloads", "Inbox"])
        let documents = f.inside("Documents")
        #expect(documents.map(\.name) == ["_to_delete", "01 Courses", "02 Guides", "04 Code", "06 Pictures", "Vault"])
        #expect(documents.filter { !$0.opens }.map(\.name) == ["_to_delete", "Vault"])
        #expect(documents.first { $0.name == "Vault" }!.closed == "Documents / Vault is protected")
        #expect(f.inside("Documents/04 Code")[0].closed == "Documents / 04 Code / App contains a project")
        // A folder made meanwhile is there the next time.
        try p.write("Documents/01 Courses/New/a.txt")
        #expect(f.inside("Documents/01 Courses").map(\.name) == ["Algebra", "Algèbre 1", "New"])
    }

    @Test func downloadsOpensButIsNoDestination() throws {
        let (p, f) = try place()
        defer { withExtendedLifetime(p) {} }
        let downloads = f.top().first { $0.path == "Downloads" }!
        #expect(downloads.opens && downloads.closed != nil && f.inside("Downloads").map(\.path) == ["Downloads/01 Courses"])
    }

    @Test func offersOnlyWhatTheMoverAccepts() throws {
        let (p, f) = try place(), all = try #require(f.all()), guardian = Protection(home: p.home, named: ["Documents/Vault"])
        #expect(all.map(\.path).contains("Documents/01 Courses/Algèbre 1/Exercises"))
        for one in all { #expect(guardian.whyClosed(one.path) == nil, "\(one.path)") }
        #expect(!all.contains { $0.path.contains("App") || $0.path.contains("Vault") || $0.path.contains("delete") || $0.path.contains("Desktop") })
        #expect(f.all(stop: { true }) == nil)
    }

    @Test func searchesWithoutAccents() throws {
        let (p, f) = try place(), all = withExtendedLifetime(p) { f.all()! }
        #expect(Folders.search("algebre", in: all).map(\.path) == ["Documents/01 Courses/Algèbre 1"])
        #expect(Folders.search("courses exerc", in: all).map(\.name) == ["Exercises"])
        #expect(Folders.search("alg", in: all).map(\.name) == ["Algebra", "Algèbre 1"])
        #expect(Folders.search("  ", in: all).isEmpty && Folders.search("nothing", in: all).isEmpty)
    }
}

@Suite(.serialized) struct InspectorTests {
    private let rules = RuleBook(rules: [Rule(id: "maths", words: ["algebra"], destination: "Documents/01 Courses/Algebra")])
    private func inspect(_ p: Place, _ scope: Scope = .all, _ hashes: Hashes = Hashes()) -> (plan: [Proposal], found: Findings) {
        let plan = Planner(home: p.home, book: rules).plan(p.scan(scope))
        return (plan, Inspector(home: p.home, book: rules, hashes: hashes).inspect(plan, sources: Set(Source.allCases))!)
    }
    private func at(_ p: Place, _ name: String) -> URL { p.home.url("Downloads/" + name) }

    @Test func findsIdenticalFilesWhateverTheirName() throws {
        let p = try Place(), big = String(repeating: "0123456789", count: 30_000)
        try p.write("Downloads/one.bin", big); try p.write("Desktop/two.dat", big)
        // The same size and the same ends, but not the same file.
        try p.write("Downloads/other.bin", String(big.prefix(150_000)) + "x" + String(big.suffix(149_999)))
        try p.write("Downloads/size.txt", "abc"); try p.write("Downloads/size2.txt", "abd")
        let before = p.everything(), found = inspect(p).found
        #expect(p.everything() == before)
        #expect(found.identical.count == 1 && Set(found.identical[0].copies.map(\.path)) == ["Downloads/one.bin", "Desktop/two.dat"])
        #expect(found.identical[0].recoverable == 300_000)
        #expect(found.similar.isEmpty)
    }

    @Test func comparesWithOrganisedFiles() throws {
        let p = try Place()
        try p.write("Downloads/algebra (1).pdf", "same"); try p.write("Documents/01 Courses/Algebra/deep/notes.pdf", "same")
        // Protected, hidden and unrelated places are not looked at.
        try p.write("Documents/01 Courses/App/package.json"); try p.write("Documents/01 Courses/App/copy.pdf", "same")
        try p.write("Documents/01 Courses/_to_delete/copy.pdf", "same"); try p.write("Documents/02 Guides/copy.pdf", "same"); try p.write("Pictures/copy.pdf", "same")
        let g = try #require(inspect(p).found.identical.first)
        #expect(g.copies.map(\.path) == ["Documents/01 Courses/Algebra/deep/notes.pdf", "Downloads/algebra (1).pdf"])
        #expect(g.why == "already in its folder" && !g.copies[0].isScanned && g.recoverable == 4)
    }

    @Test func neverOpensPersonalRecords() throws {
        let p = try Place()
        try p.write("Downloads/bank statement.pdf", "same"); try p.write("Downloads/bank statement (1).pdf", "same")
        try p.write("Documents/01 Courses/Algebra/bank statement.pdf", "same"); try p.write("Downloads/other.txt", "same")
        let found = inspect(p).found
        #expect(found.identical.isEmpty && found.similar.isEmpty && found.doubts.isEmpty)
    }

    @Test func aPasswordIsNotDamage() throws {
        let p = try Place()
        try (Data([0xD0, 0xCF, 0x11, 0xE0]) + Data(count: 600)).write(to: at(p, "locked.docx"))
        #expect(inspect(p).found.doubts.isEmpty)
    }

    @Test func suggestsWhichCopyToKeep() throws {
        for (names, best, why) in [(["report (1).pdf", "report.pdf", "report copy.pdf"], "report.pdf", "original name"),
                                   (["ghj.pdf", "Course notes.pdf"], "Course notes.pdf", "clearer name"),
                                   (["zebra.pdf", "algebra.pdf"], "algebra.pdf", "a rule knows its place")] {
            let p = try Place()
            for n in names { try p.write("Downloads/" + n, "same") }
            let g = inspect(p).found.identical[0]
            #expect(g.copies[0].name == best && g.why == why, "\(g.copies[0].name): \(g.why)")
        }
    }

    @Test func recognisesRepeatedDownloads() throws {
        for (stem, base) in [("notes (1)", "notes"), ("notes(12)", "notes"), ("notes copy", "notes"), ("notes copy 3", "notes"), ("notes - Copie", "notes"),
                             ("notes (1) copy", "notes"), ("notes", nil), ("photocopy", nil), ("chapter 2", nil), ("(1)", nil), ("report (2026)", nil)] as [(String, String?)] {
            #expect(Inspector.original(stem) == base, "\(stem)")
        }
        let p = try Place()
        try p.write("Downloads/report.pdf", "first"); try p.write("Downloads/report (1).pdf", "second, longer")
        try p.write("Downloads/Untitled document (3).pdf", "a"); try p.write("Downloads/Untitled document (4).pdf", "bb")
        try p.write("Downloads/report (1).txt", "another type")
        let found = inspect(p).found
        #expect(found.identical.isEmpty && found.similar.count == 1)
        #expect(Set(found.similar[0].copies.map(\.name)) == ["report.pdf", "report (1).pdf"] && found.similar[0].kind == .similar("Same name, different content"))
        #expect(found.similar[0].recoverable == 0)
    }

    @Test func recognisesEmptyAndDamagedFiles() throws {
        let p = try Place(), text: [Make.Line] = [("Heading", 40), ("Some text", 20)]
        Make.pdf(text, at(p, "good.pdf")); Make.pdf(text, at(p, "locked.pdf"), password: "x")
        try Make.png(text, at(p, "good.png")); try Make.word(text, at(p, "good.docx"))
        try NSBitmapImageRep(cgImage: Make.image(text)).representation(using: .jpeg, properties: [:])!.write(to: at(p, "good.jpg"))
        func box(_ name: String, _ n: Int) -> Data { withUnsafeBytes(of: UInt32(n + 8).bigEndian) { Data($0) } + Data(name.utf8) + Data(count: n) }
        try (box("ftyp", 8) + box("mdat", 5000) + box("moov", 100)).write(to: at(p, "good.mp4"))
        for n in ["good.png", "good.docx", "good.jpg", "good.mp4"] {
            let d = try Data(contentsOf: at(p, n))
            try d.prefix(d.count * 2 / 3).write(to: at(p, "cut" + n.dropFirst(4)))
        }
        try p.write("Downloads/page.pdf", "<html>Not found</html>"); try p.write("Downloads/empty.txt", ""); try p.write("Downloads/plain.txt", "x")
        try p.write("Downloads/secret.txt", "x"); chmod(at(p, "secret.txt").path, 0)
        let doubts = Dictionary(uniqueKeysWithValues: inspect(p).found.doubts.map { (($0.key as NSString).lastPathComponent, $0.value) })
        #expect(Set(doubts.keys) == ["cut.png", "cut.docx", "cut.jpg", "cut.mp4", "page.pdf", "empty.txt", "secret.txt"], "\(doubts)")
        #expect(doubts["empty.txt"] == "Empty file" && doubts["secret.txt"]!.hasPrefix("Cannot be read"))
        chmod(at(p, "secret.txt").path, 0o600)
    }

    private func picture(_ url: URL, _ grey: CGFloat, dot: Bool = false, alpha: CGFloat = 1) throws {
        let c = CGContext(data: nil, width: 2400, height: 1500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: alpha)); c.fill(CGRect(x: 0, y: 0, width: 2400, height: 1500))
        if dot { c.setFillColor(CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)); c.fill(CGRect(x: 700, y: 700, width: 2, height: 2)) }
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
    }

    @Test func recognisesOnlyEntirelyBlankPictures() throws {
        let p = try Place()
        try picture(at(p, "black.png"), 0); try picture(at(p, "white.png"), 1); try picture(at(p, "grey.png"), 0.5); try picture(at(p, "clear.png"), 0, alpha: 0)
        // Four faint pixels are something.
        try picture(at(p, "dot.png"), 0, dot: true)
        let (plan, found) = inspect(p)
        let doubts = Dictionary(uniqueKeysWithValues: found.doubts.map { (($0.key as NSString).lastPathComponent, $0.value) })
        #expect(doubts == ["black.png": "Entirely black", "white.png": "Entirely white", "grey.png": "One plain colour", "clear.png": "Entirely transparent"])
        #expect(plan.allSatisfy { !$0.binned })
    }

    @Test func putsAlmostIdenticalScreenshotsSideBySide() throws {
        let p = try Place()
        let page: [Make.Line] = [("Network settings", 60), ("Interface and address", 40), ("Gateway and mask", 40), ("Apply the changes", 40)]
        try Make.png(page + [("12:01", 14)], at(p, "Screenshot 2026-12-01 at 10.00.00.png"))
        try Make.png(page + [("12:02", 14)], at(p, "Screenshot 2026-12-01 at 10.01.00.png"))
        try Make.png([("Network settings", 60), ("Another page altogether", 40), ("With other words", 40), ("And buttons", 40)], at(p, "Screenshot 2026-12-01 at 10.02.00.png"))
        let found = inspect(p).found
        #expect(found.identical.isEmpty && found.similar.count == 1)
        #expect(found.similar.first?.copies.map(\.name) == ["Screenshot 2026-12-01 at 10.00.00.png", "Screenshot 2026-12-01 at 10.01.00.png"])
        #expect(found.similar.first?.kind == .similar("Look almost the same") && found.similar.first?.recoverable == 0)
    }

    @Test func readsNothingTwiceAndCanBeStopped() throws {
        let p = try Place(), hashes = Hashes()
        try p.write("Downloads/a.bin", "same"); try p.write("Downloads/b.bin", "same")
        #expect(inspect(p, .all, hashes).found.identical.count == 1)
        // Unreadable now, but known, and unchanged as far as the disk says.
        let s = Stamp(at(p, "a.bin").path)!
        chmod(at(p, "a.bin").path, 0)
        #expect(hashes.hash(at(p, "a.bin").path, s, whole: true, stop: { false }) != nil)
        chmod(at(p, "a.bin").path, 0o600)
        let plan = p.plan(rules)
        #expect(Inspector(home: p.home, book: rules).inspect(plan, sources: [.downloads], stop: { true }) == nil)
    }

    @Test func oneCopyHasToStay() throws {
        let bin: (URL) throws -> URL = { url in
            let to = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("bin-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
        for changed in [false, true] {
            let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data), bin: bin)
            try p.write("Downloads/algebra.pdf", "same"); try p.write("Downloads/algebra (1).pdf", "same")
            var (plan, found) = inspect(p)
            let copies = found.identical[0].copies
            for i in plan.indices { plan[i].twins = copies.filter { $0.path != plan[i].id } }
            let spare = plan.firstIndex { $0.item.name == "algebra (1).pdf" }!
            plan[spare].bin(true)
            if changed { try p.write("Downloads/algebra.pdf", "edited since") }
            let batch = try mover.organise(plan, protected: [])
            // The copy that stays is itself moved in the same plan.
            #expect(batch.binned.count == (changed ? 0 : 1) && p.has("Downloads/algebra (1).pdf") == changed)
            if changed { #expect(batch.skipped.contains { $0.problem == "The copy that should stay has changed" }) } else {
                #expect(p.has("Documents/01 Courses/Algebra/algebra.pdf"))
                #expect(try mover.undo(batch.id).returned.count == 2 && p.read("Downloads/algebra (1).pdf") == "same")
            }
        }
    }

    @Test func aHeldFileDoesNotBlameItsRule() throws {
        let p = try Place(), store = try Store(directory: p.data), mover = try Mover(home: p.home, store: store)
        try p.write("Downloads/algebra.pdf")
        var plan = p.plan(rules)
        plan[0].hold()
        #expect(plan[0].destination != nil && !plan[0].isGoing)
        #expect(try Learning(store: store).record(plan, mover.organise(plan, protected: []), rules) == rules)
    }

    @Test func learnsHowNamesAreChanged() throws {
        let p = try Place(), store = try Store(directory: p.data), mover = try Mover(home: p.home, store: store), learning = Learning(store: store)
        var book = RuleBook(rules: [Rule(id: "r", origins: ["example.org"], destination: "Documents/02 Guides")]), last: Batch!
        for (i, title) in ["Vectors", "Matrices", "Kernels"].enumerated() {
            #expect(try learning.suggestion(book) == nil)
            try p.write("Downloads/scan \(i).pdf", from: ["https://example.org/\(title).pdf"])
            var plan = p.plan(book)
            plan[0].rename("Maths - " + title)
            last = try mover.organise(plan, protected: [])
            book = try learning.record(plan, last, book)
        }
        let s = try #require(try learning.suggestion(book))
        #expect(s.rule.id == "r" && s.rule.name == "Maths - {title}" && s.files == 3 && book.rules[0].name.isEmpty)
        // Undone, it is forgotten; declined, it is not asked again.
        try learning.decline(s)
        #expect(try learning.suggestion(book) == nil)
        _ = try learning.undone(mover.undo(last.id), book)
        #expect(try store.names().count == 2)
    }
}

@Suite(.serialized) struct DocumentsTests {
    private let book = RuleBook(rules: [Rule(id: "shots", words: ["screenshot"], destination: "Documents/06 Pictures/Screenshots")])
    private func fill(_ p: Place) throws {
        try p.write("Documents/Screenshot 2026-11-02 at 10.00.00.png", "a"); try p.write("Documents/Screenshot 2026-11-02 at 10.00.00 (1).png", "a")
        try p.write("Documents/06 Pictures/Screenshot 2026-01-01 at 10.00.00.png", "deep"); try p.write("Documents/Old.app/Contents/x", "x")
        try p.write("Documents/.hidden", "x")
        try FileManager.default.createSymbolicLink(at: p.home.url("Documents/link.png"), withDestinationURL: p.home.url("Documents/06 Pictures/Screenshot 2026-01-01 at 10.00.00.png"))
    }

    @Test func isNotTickedAtFirst() {
        #expect(Source.standard == [.downloads, .desktop, .screenshots] && Source.allCases.last == .documents)
    }

    @Test func onlyItsLooseFilesAreScanned() throws {
        let p = try Place()
        try fill(p); try p.write("Documents/store.sqlite", "x")
        #expect(Set(p.scan(.all, [.documents]).map(\.name)) == ["Screenshot 2026-11-02 at 10.00.00.png", "Screenshot 2026-11-02 at 10.00.00 (1).png", "store.sqlite"])
        #expect(p.scan(.all, Source.standard).isEmpty)
    }

    @Test func theyAreOrganisedLikeAnyOther() throws {
        let p = try Place(), mover = try Mover(home: p.home, store: Store(directory: p.data))
        try fill(p)
        let before = p.everything()
        var plan = Planner(home: p.home, book: book).plan(p.scan(.all, [.documents]))
        let found = Inspector(home: p.home, book: book).inspect(plan, sources: [.documents])!
        #expect(p.everything() == before)
        #expect(found.identical.count == 1 && found.identical[0].copies[0].name == "Screenshot 2026-11-02 at 10.00.00.png")
        // Its own folder is not a movement.
        let spare = plan.firstIndex { $0.item.name.contains("(1)") }!
        plan[spare].choose("Documents")
        #expect(!plan[spare].isGoing)
        let batch = try mover.organise(plan, protected: [])
        #expect(batch.organised.count == 1 && p.has("Documents/06 Pictures/Screenshots/Screenshot 2026-11-02 at 10.00.00.png"))
        _ = try mover.undo(batch.id)
        #expect(p.has("Documents/Screenshot 2026-11-02 at 10.00.00.png"))
    }

    @Test func filesOfAProjectThereAreProtected() throws {
        let p = try Place()
        try fill(p); try p.write("Documents/.obsidian/app.json", "{}")
        let plan = Planner(home: p.home, book: book).plan(p.scan(.all, [.documents]))
        #expect(!plan.isEmpty && plan.allSatisfy { $0.status == .protected })
    }
}
