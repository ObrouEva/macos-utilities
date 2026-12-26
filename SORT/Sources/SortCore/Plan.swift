import Foundation

/// One line of the preview. Making a plan moves nothing.
public struct Proposal: Identifiable, Sendable {
    public enum Status: Sendable { case proposed, unidentified, protected }
    public let item: Item
    public let status: Status
    /// Where it would go. Nil leaves it where it is.
    public var destination: String?
    /// The relocation is ticked.
    public var included: Bool
    /// Chosen by the user for the Bin. SORT never proposes it.
    public private(set) var binned = false
    private var includedBefore = false
    /// Unticked by SORT because something about the file needs a look first.
    public private(set) var held = false
    /// Identical files, one of which has to stay when this one goes to the Bin.
    public var twins: [Copy] = []
    /// Its new name, without the extension. Nil keeps the name.
    public var stem: String?
    /// The renaming is ticked, on its own.
    public var renamed: Bool
    /// What SORT itself concluded, to learn from the difference.
    public let first: String?
    public let rule: String?
    private let why: String
    /// A likely folder for an unidentified file.
    public let suggestion: String?
    public let naming: Naming.Suggestion?

    init(_ item: Item, _ status: Status, _ why: String, destination: String? = nil, rule: String? = nil, suggestion: String? = nil,
         naming: Naming.Suggestion? = nil) {
        self.item = item; self.status = status; self.why = why; self.rule = rule; self.suggestion = suggestion; self.naming = naming
        self.destination = destination; first = destination; included = destination != nil
        // An unidentified file stays untouched until the user says otherwise.
        stem = naming?.stem; renamed = naming != nil && status == .proposed
    }
    public var id: String { item.path }
    public var isChosen: Bool { destination != nil && destination != first }
    public var reason: String { isChosen ? "Chosen by you" : why }
    public var ending: String { Naming.split(item.name).ending }
    public var canRename: Bool { status != .protected && !item.stamp.isFolder }

    public var isBinning: Bool { binned && included && status != .protected }
    public var isMoving: Bool { !binned && included && destination != nil && status != .protected }
    public var isRenaming: Bool { !binned && renamed && canRename && stem != nil && stem! + ending != item.name }
    public var isGoing: Bool { isMoving || isRenaming || isBinning }

    /// Where it ends up if everything ticked is approved.
    public var target: String {
        let folder = isMoving ? destination! : (item.path as NSString).deletingLastPathComponent
        return folder + "/" + (isRenaming ? stem! + ending : item.name)
    }

    /// Nil leaves the file untouched.
    public mutating func choose(_ folder: String?) {
        guard status != .protected else { return }
        binned = false
        // Where it already is, there is nothing to move.
        let folder = folder == (item.path as NSString).deletingLastPathComponent ? nil : folder
        destination = folder
        included = folder != nil
        if folder == nil { renamed = false }
    }
    /// Leaves the decision to the user. It says nothing against the rule.
    public mutating func hold() {
        guard included || renamed else { return }
        held = true
        included = false
        renamed = false
    }
    /// Stages the file for the Bin, or takes it off again. Nothing moves until it is approved.
    public mutating func bin(_ on: Bool) {
        guard status != .protected, on != binned else { return }
        if on { includedBefore = included }
        binned = on
        included = on || includedBefore
    }
    /// The extension is kept, also when it was typed again.
    public mutating func rename(_ new: String) {
        guard canRename else { return }
        stem = !ending.isEmpty && new.lowercased().hasSuffix(ending.lowercased()) ? String(new.dropLast(ending.count)) : new
        renamed = true
    }

    /// What stands in the way of the ticked changes, by file.
    public static func problems(_ all: [Proposal], _ home: Home) -> [String: String] {
        let going = all.filter { $0.isMoving || $0.isRenaming }
        func key(_ p: Proposal) -> String { p.target.precomposedStringWithCanonicalMapping.lowercased() }
        let targets = Dictionary(grouping: going, by: key)
        var found: [String: String] = [:]
        for p in going {
            if p.isRenaming, let why = Naming.problem(p.stem!, ending: p.ending) {
                found[p.id] = why
            } else if targets[key(p)]!.count > 1 {
                found[p.id] = "Another file here would get the same name"
            } else if let there = Stamp(home.url(p.target).path), !there.isSameFile(as: p.item.stamp) {
                found[p.id] = "That name is already taken there"
            }
        }
        return found
    }
}

public struct Planner {
    let home: Home, book: RuleBook, protection: Protection
    public init(home: Home, book: RuleBook) {
        self.home = home; self.book = book
        protection = Protection(home: home, named: book.protected)
    }

    /// Records that only their owner should file.
    static let record = "May be a personal record"
    static let personal = [
        "bank", "banque", "rib", "iban", "relevé", "relevés", "statement", "payslip", "salaire", "paie", "impôt", "impôts", "tax", "taxes",
        "facture", "invoice", "reçu", "receipt", "quittance", "loyer", "prêt", "loan", "caution", "garantie", "assurance", "insurance",
        "medical", "médical", "ordonnance", "santé", "health", "mutuelle", "ameli", "vitale", "passeport", "passport", "identité", "identity",
        "cni", "visa", "naissance", "birth", "livret de famille", "mariage", "divorce", "password", "mot de passe", "recovery", "backup codes",
        "contrat de travail", "contrat", "contract", "attestation", "certificat médical", "carrière",
    ].map { Words.plain($0) }

    static func isPersonal(_ s: String) -> Bool {
        let s = Words.plain(s)
        return personal.contains(where: s.contains)
    }

    /// Files are opened one at a time, and only those whose name and origin leave a question.
    /// Returns nil if the user stopped it.
    public func plan(_ items: [Item], reader: Reader? = nil, progress: (Int, Int) -> Bool = { _, _ in true }) -> [Proposal]? {
        var closed: [String: String?] = [:], taken: Set<String> = [], plan: [Proposal] = []
        for (i, item) in items.enumerated() {
            guard progress(i, items.count) else { return nil }
            plan.append(proposal(item, reader, &closed, &taken))
        }
        return plan
    }
    func plan(_ items: [Item]) -> [Proposal] { plan(items, reader: nil)! }

    private func proposal(_ item: Item, _ reader: Reader?, _ closed: inout [String: String?], _ taken: inout Set<String>) -> Proposal {
        // First, so that nothing protected or personal is ever opened.
        if let why = protection.whyKept(item) { return Proposal(item, .protected, why) }
        if item.stamp.isFolder { return Proposal(item, .unidentified, "Folder") }
        if Self.isPersonal(item.name) || Self.isPersonal(item.title ?? "") { return Proposal(item, .unidentified, Self.record) }

        func hits(_ e: Excerpt?) -> [(rule: Rule, why: String, to: String)] {
            book.rules.compactMap { r in r.match(item, e).map { (r, $0, r.destination(for: item)) } }
        }
        func strongest(_ all: [(rule: Rule, why: String, to: String)]) -> [(rule: Rule, why: String, to: String)] {
            let live = all.filter { $0.rule.on }, most = live.map(\.rule.strength).max()
            return live.filter { $0.rule.strength == most }
        }
        var found = hits(nil), best = strongest(found), excerpt: Excerpt?, tried = false
        if let reader, reader.canRead(item), found.isEmpty || Naming.needsReading(item, pattern: best.first?.rule.name) {
            tried = true
            excerpt = reader.read(item)
            if let excerpt {
                if excerpt.isPersonal { return Proposal(item, .unidentified, Self.record) }
                if found.isEmpty { found = hits(excerpt); best = strongest(found) }
            }
        }

        let ending = Naming.split(item.name).ending
        func free(_ path: String) -> Bool { !taken.contains(path.lowercased()) && Stamp(home.url(path).path) == nil }
        /// If the name is in use, the date written in the document may tell the two apart.
        func name(_ pattern: String?, in folder: String) -> Naming.Suggestion? {
            guard let new = Naming.suggest(item, pattern: pattern, excerpt: excerpt) else { return nil }
            if free(folder + "/" + new.stem + ending) { return new }
            guard let date = excerpt?.date, !new.stem.contains(date) else { return nil }
            let dated = Naming.Suggestion(stem: new.stem + " - " + date, why: new.why + " and date", title: new.title)
            return free(folder + "/" + dated.stem + ending) ? dated : nil
        }
        let suggestion = best.first?.to ?? found.first { $0.rule.isPaused }?.to
        func unidentified(_ why: String) -> Proposal {
            let open = suggestion.flatMap { protection.whyClosed($0) == nil ? $0 : nil }
            return Proposal(item, .unidentified, why, suggestion: open, naming: name(nil, in: (item.path as NSString).deletingLastPathComponent))
        }

        guard let hit = best.first else {
            if suggestion != nil { return unidentified("Its rule is paused after corrections") }
            return unidentified(!tried ? "No rule matches" : excerpt == nil ? "No rule matches, and no readable text" : "No rule matches its name or text")
        }
        guard Set(best.map(\.to)).count == 1 else { return unidentified("Rules disagree") }
        let why = closed[hit.to] ?? protection.whyClosed(hit.to)
        closed[hit.to] = why
        if let why { return unidentified(why) }
        let new = name(hit.rule.name, in: hit.to)
        let target = hit.to + "/" + (new.map { $0.stem + ending } ?? item.name)
        guard free(target) else { return unidentified("That name is already in \(Home.spoken(hit.to))") }
        taken.insert(target.lowercased())
        return Proposal(item, .proposed, hit.why, destination: hit.to, rule: hit.rule.id, naming: new)
    }
}
