import Foundation

/// Turns repeated decisions into rules that wait for the user's approval.
public struct Learning {
    /// Different files that must have gone to the same folder by hand.
    public static let decisionsNeeded = 3

    /// A rule that could be added. Nothing applies until it is.
    public struct Suggestion: Sendable {
        /// New, or a rule there is already with a pattern for names.
        public let rule: Rule
        public let files: Int
        let key: String
    }
    let store: Store
    public init(store: Store) { self.store = store }

    /// Remembers what was approved, and counts corrections against the rules
    /// that were wrong. Returns the rules as they are now.
    public func record(_ proposals: [Proposal], _ batch: Batch, _ book: RuleBook) throws -> RuleBook {
        let moved = Set(batch.organised.map(\.from))
        try store.add(proposals.filter { $0.isMoving && moved.contains($0.item.path) && !$0.item.stamp.isFolder }.map {
            Decision(file: "\($0.item.stamp.device).\($0.item.stamp.inode)", destination: $0.destination!,
                     clues: Self.clues($0.item), byHand: $0.isChosen)
        }, batch: batch.id)

        // A plan counts once for each rule, however many files it touched.
        var wrong: Set<String> = [], right: Set<String> = []
        for p in proposals {
            // Throwing a file away says nothing about where it belonged.
            guard let rule = p.rule, p.status == .proposed, !p.binned else { continue }
            if p.held && !p.isMoving { continue }
            if p.isChosen || !p.isMoving { wrong.insert(rule) } else if moved.contains(p.item.path) { right.insert(rule) }
        }
        try store.add(names: proposals.compactMap { p in
            guard moved.contains(p.item.path), p.isRenaming, !p.isChosen, let rule = p.rule, let pattern = Self.pattern(p) else { return nil }
            return (rule, pattern, "\(p.item.stamp.device).\(p.item.stamp.inode)")
        }, batch: batch.id)
        if !wrong.isEmpty { try store.setMeta("corrected \(batch.id)", wrong.sorted().joined(separator: "\n")) }
        return Self.correct(book, wrong: wrong, right: right.subtracting(wrong))
    }

    /// An organisation that was undone teaches nothing, and counts against its
    /// rules, once: not again for those already corrected in the same plan.
    public func undone(_ batch: Batch, _ book: RuleBook) throws -> RuleBook {
        try store.forget(batch: batch.id)
        let key = "corrected \(batch.id)"
        let counted = Set((try store.meta(key) ?? "").split(separator: "\n").map(String.init))
        let wrong = Set(batch.returned.compactMap(\.rule)).subtracting(counted)
        if !wrong.isEmpty { try store.setMeta(key, counted.union(wrong).sorted().joined(separator: "\n")) }
        return Self.correct(book, wrong: wrong, right: [])
    }

    private static func correct(_ book: RuleBook, wrong: Set<String>, right: Set<String>) -> RuleBook {
        var book = book
        for i in book.rules.indices where book.rules[i].on {
            if right.contains(book.rules[i].id) { book.rules[i].corrections = 0 }
            guard wrong.contains(book.rules[i].id) else { continue }
            book.rules[i].corrections += 1
            if book.rules[i].corrections >= Rule.correctionsAllowed { book.rules[i].on = false }
        }
        return book
    }

    // MARK: Suggesting

    public func suggestion(_ book: RuleBook) throws -> Suggestion? {
        let all = try store.decisions(), declined = try store.declined()
        var folders: [String: Set<String>] = [:], files: [String: Set<String>] = [:]
        for d in all {
            for clue in d.clues {
                folders[clue, default: []].insert(d.destination)
                if d.byHand { files[clue, default: []].insert(d.file) }
            }
        }
        func rank(_ clue: String) -> Int { clue.hasPrefix("page ") ? 2 : clue.hasPrefix("site ") ? 1 : 0 }
        let best = files.compactMap { clue, files -> (clue: String, to: String, files: Int)? in
            // One decision the other way is enough to say nothing.
            guard files.count >= Self.decisionsNeeded, let to = folders[clue], to.count == 1,
                  !declined.contains(clue + "\n" + to.first!), !Self.known(clue, book) else { return nil }
            return (clue, to.first!, files.count)
        }.max { a, b in (a.files, rank(a.clue), a.clue.count, b.clue) < (b.files, rank(b.clue), b.clue.count, a.clue) }
        guard let best else { return try naming(book, declined) }
        let value = String(best.clue.dropFirst(5))
        let rule = best.clue.hasPrefix("word ") ? Rule(words: [value], destination: best.to) : Rule(origins: [value], destination: best.to)
        return Suggestion(rule: rule, files: best.files, key: best.clue + "\n" + best.to)
    }
    /// What the user made of the title: "Maths - {title}". Nil when the title is no longer in the name.
    private static func pattern(_ p: Proposal) -> String? {
        guard let title = p.naming?.title, !Naming.isAutomatic(Naming.split(p.item.name).stem), let r = p.stem?.range(of: title) else { return nil }
        let made = p.stem!.replacingCharacters(in: r, with: "{title}")
        return made.count <= 60 ? made : nil
    }
    /// The same change to several names under one rule, and no other, is offered as its pattern.
    private func naming(_ book: RuleBook, _ declined: Set<String>) throws -> Suggestion? {
        let all = Dictionary(grouping: try store.names(), by: \.rule)
        for var rule in book.rules where rule.on {
            // Only since its pattern last changed.
            let mine = (all[rule.id] ?? []).suffix(Self.decisionsNeeded), key = "name \(rule.id)\n\(mine.first?.pattern ?? "")"
            guard Set(mine.map(\.file)).count >= Self.decisionsNeeded, Set(mine.map(\.pattern)).count == 1, let pattern = mine.first?.pattern,
                  pattern != (rule.name.isEmpty ? "{title}" : rule.name), !declined.contains(key) else { continue }
            rule.name = pattern
            return Suggestion(rule: rule, files: mine.count, key: key)
        }
        return nil
    }
    public func decline(_ s: Suggestion) throws { try store.decline(s.key) }

    private static func known(_ clue: String, _ book: RuleBook) -> Bool {
        let value = String(clue.dropFirst(5))
        return book.rules.contains { r in
            clue.hasPrefix("word ") ? r.words.contains { Words.plain($0) == Words.plain(value) }
                : r.origins.contains { Words.address(value, contains: $0) }
        }
    }

    /// Sites that hold anything say nothing about a file.
    private static let anySite = ["google.com", "googleusercontent.com", "googleapis.com", "yahoo.com", "icloud.com", "apple.com", "dropbox.com",
                                  "wetransfer.com", "amazonaws.com", "chatgpt.com", "canva.com", "github.com", "ilovepdf.com", "smallpdf.com",
                                  "live.com", "outlook.com", "notion.so", "localhost"]
    private static let anyWord: Set<String> = Set("""
        untitled document documents file files copy copie final draft brouillon scan image images photo picture video page pages print export
        download screenshot screen shot recording capture ecran version updated rempli compressed converted merged with from this that
        pour avec dans sans plus janvier fevrier mars avril juin juillet aout septembre octobre novembre decembre january february march
        april june july august september october november december
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// "page example.org/course", "site example.org", "word algebra"
    static func clues(_ item: Item) -> [String] {
        var clues: Set<String> = []
        for address in item.origins.map({ Words.address($0) }) {
            let parts = address.split(separator: "/").map(String.init)
            guard let site = parts.first, site.contains("."), !anySite.contains(where: { Words.address(site, contains: $0) }) else { continue }
            clues.insert("site \(site)")
            let page = parts.dropLast().joined(separator: "/")
            if parts.count > 2 { clues.insert("page \(page)") }
        }
        for word in Words.plain((item.name as NSString).deletingPathExtension).split(separator: " ").map(String.init)
        where word.count >= 4 && !anyWord.contains(word) && !word.contains(where: \.isNumber) {
            clues.insert("word \(word)")
        }
        return clues.sorted()
    }
}
