import Foundation

/// Names for files whose own name says nothing. A name is only ever taken from
/// what is already recorded about the file, never guessed.
public enum Naming {
    public struct Suggestion: Equatable, Sendable {
        /// Without the extension.
        public let stem: String
        public let why: String
        /// The title on its own, without what a rule or a date added.
        public var title: String?
    }

    /// The part that can be edited, and the extension, dot included, that cannot.
    public static func split(_ name: String) -> (stem: String, ending: String) {
        let ns = name as NSString, type = ns.pathExtension
        guard !type.isEmpty, !ns.deletingPathExtension.isEmpty else { return (name, "") }
        var stem = ns.deletingPathExtension, ending = "." + type
        if stem.lowercased().hasSuffix(".tar"), stem.count > 4 {
            ending = String(stem.suffix(4)) + ending
            stem.removeLast(4)
        }
        return (stem, ending)
    }

    private static let empty: Set<String> = Set("""
        untitled document documents doc docs file files download downloads downloaded copy copie copia final draft scan scanned scanner
        img image images photo picture pic dsc dscn dcim pxl mvi vid video movie audio recording new nouveau nouvelle sans titre title no name
        unnamed noname export exported output print page pages pdf attachment piece jointe temp tmp test version microsoft word powerpoint
        excel presentation slide slides diapositive layout template default blank unknown of the de a and
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm", "azertyuiop", "qsdfghjklm", "wxcvbn"]

    /// True for "IMG_0042", "Untitled document (3)", "ghj" or "9f3c1a7b22". Anything that may mean something is kept.
    public static func isGeneric(_ stem: String) -> Bool {
        // A date is information.
        if stem.range(of: #"(19|20)\d\d[-_. ]?(0[1-9]|1[0-2])[-_. ]?([0-2]\d|3[01])(?!\d)"#, options: .regularExpression) != nil { return false }
        let words = Words.plain(stem).split(separator: " ").map(String.init)
        if words.count == 1, let w = words.first {
            if w.range(of: #"^(19|20)\d\d$"#, options: .regularExpression) != nil { return false }
            if w.count >= 3, rows.contains(where: { $0.contains(w) }) { return true }
        }
        let joined = words.joined()
        if joined.count >= 8, joined.allSatisfy(\.isHexDigit), joined.contains(where: \.isNumber) { return true }
        return words.allSatisfy { w in
            empty.contains(w) || w.allSatisfy(\.isNumber)
                || w.range(of: #"^(img|dsc|dscn|pxl|mvi|vid|scan|v)\d+$"#, options: .regularExpression) != nil
        }
    }

    /// Why a name cannot be used, or nil.
    public static func problem(_ stem: String, ending: String) -> String? {
        if stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "A name is needed" }
        if stem.hasPrefix(".") { return "A name cannot start with a dot" }
        if stem.contains(where: { "/:".contains($0) }) || stem.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "A name cannot contain / or :"
        }
        return (stem + ending).utf8.count > 255 ? "This name is too long" : nil
    }

    /// "Screenshot 2026-12-24 at 10.12.41": a date worth keeping, and nothing about the subject.
    static func isAutomatic(_ stem: String) -> Bool {
        stem.range(of: #"^(Screenshot|Capture d.écran) (19|20)\d\d-\d\d-\d\d (at|à) [\d.]+( [AP]M)?( \(\d+\))?$"#, options: .regularExpression) != nil
    }

    /// The title recorded with the file, the name it had where it came from, or its own heading. Nil when none is clear.
    static func title(_ item: Item, _ excerpt: Excerpt? = nil) -> Suggestion? {
        let (stem, ending) = split(item.name)
        func usable(_ raw: String) -> String? {
            var s = raw
            for prefix in ["Microsoft Word - ", "Microsoft PowerPoint - "] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
            for end in [ending, ".docx", ".doc", ".pptx", ".ppt", ".odt", ".pages", ".tex", ".dvi", ".indd"]
            where !end.isEmpty && s.lowercased().hasSuffix(end.lowercased()) { s.removeLast(end.count); break }
            s = tidy(s)
            guard s.filter(\.isLetter).count >= 4, s.count <= 120, !isGeneric(s), !isAutomatic(s),
                  Words.plain(s) != Words.plain(stem), !s.contains("--"), problem(s, ending: ending) == nil else { return nil }
            return s
        }
        if let s = item.title.flatMap(usable) { return Suggestion(stem: s, why: "Named after its title") }
        let names = Set(item.origins.compactMap { origin -> String? in
            guard let last = URL(string: origin)?.lastPathComponent, !item.type.isEmpty,
                  (last as NSString).pathExtension.lowercased() == item.type else { return nil }
            return usable(last)
        })
        // Two different answers are no answer.
        if names.count == 1 { return Suggestion(stem: names.first!, why: "Its name where it was downloaded") }
        guard names.isEmpty, let excerpt, let s = excerpt.heading.flatMap(usable) else { return nil }
        return Suggestion(stem: s, why: excerpt.fromImage ? "Named after the largest text in the image" : "Named after its heading")
    }

    /// A name for a file whose own says nothing. The pattern comes from a rule
    /// the user approved, and {date} is the one written in the document.
    static func suggest(_ item: Item, pattern: String?, excerpt: Excerpt? = nil, calendar: Calendar = .current) -> Suggestion? {
        let (stem, ending) = split(item.name)
        guard !item.stamp.isFolder else { return nil }
        if isAutomatic(stem) {
            guard let t = title(item, excerpt), problem(stem + " - " + t.stem, ending: ending) == nil else { return nil }
            return Suggestion(stem: stem + " - " + t.stem, why: t.why)
        }
        guard isGeneric(stem) else { return nil }
        let title = title(item, excerpt)
        guard let pattern, !pattern.isEmpty else {
            return title?.stem == stem ? nil : title.map { Suggestion(stem: $0.stem, why: $0.why, title: $0.stem) }
        }
        if pattern.contains("{title}") && title == nil || pattern.contains("{date}") && excerpt?.date == nil { return nil }
        let c = calendar.dateComponents([.year, .month], from: item.created)
        let made = clean(pattern.replacingOccurrences(of: "{month}", with: String(format: "%04d-%02d", c.year!, c.month!))
            .replacingOccurrences(of: "{date}", with: excerpt?.date ?? "")
            .replacingOccurrences(of: "{title}", with: title?.stem ?? ""))
        guard made != stem, problem(made, ending: ending) == nil else { return nil }
        return Suggestion(stem: made, why: (title.map { $0.why + ", " } ?? "") + "by your rule", title: title?.stem)
    }

    /// Whether opening the file could give a name that nothing else can.
    static func needsReading(_ item: Item, pattern: String?) -> Bool {
        let stem = split(item.name).stem
        return isAutomatic(stem) || isGeneric(stem) && (title(item) == nil || pattern?.contains("{date}") == true)
    }

    private static func clean(_ s: String) -> String {
        let safe = String(s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : "/:".unicodeScalars.contains($0) ? "-" : Character($0) })
        return safe.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
    /// Spaces between words and a capital first, in the language of the document.
    private static func tidy(_ s: String) -> String {
        var s = s.replacingOccurrences(of: "_", with: " ")
        if !s.contains(" ") { s = s.replacingOccurrences(of: #"(?<=\p{L})-(?=\p{L})"#, with: " ", options: .regularExpression) }
        s = clean(s)
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}
