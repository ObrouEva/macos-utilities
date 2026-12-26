import Foundation
import UniformTypeIdentifiers

enum Words {
    /// "Résumé_v2 (1).pdf" becomes " resume v2 1 pdf "
    static func plain(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return " " + folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }
    /// "https://www.example.org/a/b.pdf?x" becomes "example.org/a/b.pdf"
    static func address(_ s: String) -> String {
        var a = s.lowercased()
        if let scheme = a.range(of: "://") { a = String(a[scheme.upperBound...]) }
        if let end = a.firstIndex(where: { $0 == "?" || $0 == "#" }) { a = String(a[..<end]) }
        if a.hasPrefix("www.") { a.removeFirst(4) }
        return a.removingPercentEncoding ?? a
    }
    /// Whole parts only: "x.com" is not in "netflix.com".
    static func address(_ whole: String, contains part: String) -> Bool {
        let part = address(part).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !part.isEmpty else { return false }
        var from = whole.startIndex
        while let r = whole.range(of: part, range: from..<whole.endIndex) {
            let before = r.lowerBound == whole.startIndex || "/.".contains(whole[whole.index(before: r.lowerBound)])
            let after = r.upperBound == whole.endIndex || !(whole[r.upperBound].isLetter || whole[r.upperBound].isNumber)
            if before && after { return true }
            from = whole.index(after: r.lowerBound)
        }
        return false
    }
}

/// Every condition that is given must hold; within one, any entry is enough.
public struct Rule: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var words: [String]
    public var origins: [String]
    public var types: [String]
    public var creators: [String]
    /// From the home folder. "{month}" stands for the file's month, as in 2026-12.
    public var destination: String
    /// How to name generic files, with "{title}", "{date}" or "{month}". Empty takes the title alone.
    public var name: String
    /// Also look for the words in the text of the file, when its name says nothing.
    public var inside: Bool
    public var on: Bool
    public var corrections: Int

    public init(id: String = UUID().uuidString, words: [String] = [], origins: [String] = [], types: [String] = [],
                creators: [String] = [], destination: String, name: String = "", inside: Bool = true, on: Bool = true, corrections: Int = 0) {
        self.id = id; self.words = words; self.origins = origins; self.types = types
        self.creators = creators; self.destination = destination; self.name = name; self.inside = inside; self.on = on; self.corrections = corrections
    }
    /// Forgiving, because the file is meant to be edited by hand.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func list(_ k: CodingKeys) throws -> [String] { try c.decodeIfPresent([String].self, forKey: k) ?? [] }
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString,
                  words: try list(.words), origins: try list(.origins), types: try list(.types), creators: try list(.creators),
                  destination: try c.decode(String.self, forKey: .destination),
                  name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
                  inside: try c.decodeIfPresent(Bool.self, forKey: .inside) ?? true,
                  on: try c.decodeIfPresent(Bool.self, forKey: .on) ?? true,
                  corrections: try c.decodeIfPresent(Int.self, forKey: .corrections) ?? 0)
    }

    public static let correctionsAllowed = 2
    /// Switched off by corrections, not by the user: it still suggests.
    public var isPaused: Bool { !on && corrections >= Self.correctionsAllowed }
    var strength: Int { [words, origins, types, creators].filter { !$0.isEmpty }.count }

    /// Why the file matches, or nil. Its text, if given, can stand in for its name.
    func match(_ item: Item, _ excerpt: Excerpt? = nil) -> String? {
        guard strength > 0 else { return nil }
        var reasons: [String] = []
        if !origins.isEmpty {
            let from = item.origins.map { Words.address($0) }
            guard let hit = origins.first(where: { o in from.contains { Words.address($0, contains: o) } }) else { return nil }
            reasons.append("From \(hit)")
        }
        if !words.isEmpty {
            let name = Words.plain(item.name)
            if let hit = words.first(where: { let w = Words.plain($0); return w.count > 2 && name.contains(w) }) {
                reasons.append("Name contains “\(hit)”")
            } else if inside, let found = excerpt.flatMap({ e in words.lazy.compactMap { Self.find($0, e) }.first }) {
                reasons.append(found)
            } else { return nil }
        }
        if !creators.isEmpty {
            guard let made = item.creator.map({ Words.plain($0) }),
                  let hit = creators.first(where: { let c = Words.plain($0); return c.count > 2 && made.contains(c) }) else { return nil }
            reasons.append("Made with \(hit)")
        }
        if !types.isEmpty {
            guard types.contains(where: { Self.type(item.type, is: $0.lowercased()) }) else { return nil }
            if reasons.isEmpty { reasons.append("\(item.type.uppercased()) file") }
        }
        return reasons.joined(separator: ", ")
    }

    /// A word in the text counts at the top, or when it keeps coming back.
    private static func find(_ word: String, _ e: Excerpt) -> String? {
        let w = Words.plain(word)
        guard w.count > 4 else { return nil }
        let place = e.fromImage ? "the image" : "its text"
        if Words.plain(e.heading ?? "").contains(w) { return "“\(word)” in its heading" }
        if !e.fromImage, Words.plain(e.top).contains(w) { return "“\(word)” at the top of \(place)" }
        // Doubled, because neighbours share the space between them.
        let apart = { (s: String) in s.replacingOccurrences(of: " ", with: "  ") }
        let core = " " + apart(w.trimmingCharacters(in: .whitespaces)) + " "
        let times = apart(Words.plain(e.text)).components(separatedBy: core).count - 1
        return times >= 3 ? "“\(word)” \(times) times in \(place)" : nil
    }

    private static func type(_ type: String, is wanted: String) -> Bool {
        let families: [String: UTType] = ["image": .image, "video": .movie, "audio": .audio]
        guard let family = families[wanted] else { return !type.isEmpty && type == wanted.drop(while: { $0 == "." }) }
        return UTType(filenameExtension: type)?.conforms(to: family) ?? false
    }

    func destination(for item: Item, calendar: Calendar = .current) -> String {
        guard destination.contains("{month}") else { return destination }
        var month: String
        if let r = item.name.range(of: #"(19|20)\d\d-(0[1-9]|1[0-2])(?=-\d\d)"#, options: .regularExpression) {
            month = String(item.name[r])
        } else {
            let c = calendar.dateComponents([.year, .month], from: item.created)
            month = String(format: "%04d-%02d", c.year!, c.month!)
        }
        return destination.replacingOccurrences(of: "{month}", with: month)
    }

    /// The conditions, for people.
    public var summary: String {
        var parts: [String] = []
        if !words.isEmpty { parts.append("Name contains " + words.map { "“\($0)”" }.joined(separator: " or ")) }
        if !origins.isEmpty { parts.append("From " + origins.joined(separator: " or ")) }
        if !creators.isEmpty { parts.append("Made with " + creators.joined(separator: " or ")) }
        if !types.isEmpty { parts.append("Type " + types.joined(separator: ", ")) }
        return parts.isEmpty ? "No condition: never applies" : parts.joined(separator: " · ")
    }
}

/// rules.json: what SORT knows, in a file that can be read and edited.
public struct RuleBook: Codable, Equatable, Sendable {
    public var rules: [Rule]
    /// Never moved, never written into. From the home folder.
    public var protected: [String]
    public var screenshots: String
    /// Offered first for what lies on the Desktop, if it exists. Empty offers nothing.
    public var review: String
    /// Whether files may be opened when their name and origin say nothing.
    public var readDocuments: Bool
    public var readImages: Bool
    /// Whether files are compared, and checked for damage.
    public var compare: Bool

    public init(rules: [Rule], protected: [String] = [], screenshots: String = Source.standardScreenshots, review: String = "",
                readDocuments: Bool = true, readImages: Bool = true, compare: Bool = true) {
        self.rules = rules; self.protected = protected; self.screenshots = screenshots; self.review = review
        self.readDocuments = readDocuments; self.readImages = readImages; self.compare = compare
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(rules: try c.decodeIfPresent([Rule].self, forKey: .rules) ?? [],
                  protected: try c.decodeIfPresent([String].self, forKey: .protected) ?? [],
                  screenshots: try c.decodeIfPresent(String.self, forKey: .screenshots) ?? Source.standardScreenshots,
                  review: try c.decodeIfPresent(String.self, forKey: .review) ?? "",
                  readDocuments: try c.decodeIfPresent(Bool.self, forKey: .readDocuments) ?? true,
                  readImages: try c.decodeIfPresent(Bool.self, forKey: .readImages) ?? true,
                  compare: try c.decodeIfPresent(Bool.self, forKey: .compare) ?? true)
    }
    public static let standard = RuleBook(rules: [
        Rule(id: "screenshots", words: ["Screenshot", "Screen Recording", "Capture d’écran", "Enregistrement de l’écran"],
             types: ["image", "video"], destination: "Pictures/Screenshots", inside: false),
    ])

    public static func load(_ url: URL) throws -> RuleBook {
        guard FileManager.default.fileExists(atPath: url.path) else { return .standard }
        return try JSONDecoder().decode(RuleBook.self, from: Data(contentsOf: url))
    }
    public func save(_ url: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
