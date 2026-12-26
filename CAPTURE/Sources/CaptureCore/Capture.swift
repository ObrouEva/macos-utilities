import Foundation

/// Milliseconds since 1970, UTC.
public typealias Millis = Int64

public extension Date {
    var millis: Millis { Millis((timeIntervalSince1970 * 1000).rounded()) }
    init(millis: Millis) { self.init(timeIntervalSince1970: Double(millis) / 1000) }
}

public struct Capture: Codable, Equatable, Identifiable {
    public let id: String
    public var content: String
    public let created: Millis
    public var modified: Millis
    /// When it was marked as completed. Nil, as for most captures, when it was not.
    public var completed: Millis?

    public init(id: String = UUID().uuidString, content: String, created: Millis, modified: Millis, completed: Millis? = nil) {
        self.id = id
        self.content = content
        self.created = created
        self.modified = modified
        self.completed = completed
    }

    public var isEdited: Bool { modified != created }

    /// Text as it is kept: exactly as written, without blank space at the end.
    /// Nil when there is nothing to keep.
    public static func kept(_ text: String) -> String? {
        guard let last = text.lastIndex(where: { !$0.isWhitespace }) else { return nil }
        return String(text[...last])
    }
}

// MARK: - History

public struct Day: Equatable {
    public let date: Date
    public let captures: [Capture]
}

public enum Filter: Int, CaseIterable {
    case all, unchecked, completed

    public func includes(_ c: Capture) -> Bool {
        switch self {
        case .all: return true
        case .unchecked: return c.completed == nil
        case .completed: return c.completed != nil
        }
    }
}

public enum History {
    /// Days in the order given; captures are expected newest first.
    public static func days(_ captures: [Capture], calendar: Calendar = .current) -> [Day] {
        var days: [(Date, [Capture])] = []
        for c in captures {
            let day = calendar.startOfDay(for: Date(millis: c.created))
            if days.last?.0 == day { days[days.count - 1].1.append(c) } else { days.append((day, [c])) }
        }
        return days.map { Day(date: $0.0, captures: $0.1) }
    }

    /// Text without case, accents or width, for comparison only.
    public static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Every word of the query must appear, in any order.
    public static func matches(_ foldedText: String, query: String) -> Bool {
        folded(query).split(whereSeparator: \.isWhitespace).allSatisfy { foldedText.contains($0) }
    }
}

// MARK: - Dates

/// A choice of local calendar days. The last seven days are today and the six before.
public enum Period: Equatable {
    case today, yesterday, last7Days, last30Days, all
    /// Both days included, in either order.
    case custom(Date, Date)

    /// From the first instant of the first day up to, not including, the first
    /// instant after the last. Nil for everything. Days are counted by the
    /// calendar, since one can last 23 or 25 hours.
    public func range(now: Date = Date(), calendar: Calendar = .current) -> Range<Date>? {
        func start(_ date: Date, plus days: Int = 0) -> Date {
            // From the middle of the day: some days have no midnight, or two.
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
            return calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: noon) ?? noon)
        }
        switch self {
        case .today: return start(now)..<start(now, plus: 1)
        case .yesterday: return start(now, plus: -1)..<start(now)
        case .last7Days: return start(now, plus: -6)..<start(now, plus: 1)
        case .last30Days: return start(now, plus: -29)..<start(now, plus: 1)
        case let .custom(a, b): return start(min(a, b))..<start(max(a, b), plus: 1)
        case .all: return nil
        }
    }

    public func select(_ captures: [Capture], now: Date = Date(), calendar: Calendar = .current) -> [Capture] {
        guard let r = range(now: now, calendar: calendar) else { return captures }
        let days = r.lowerBound.millis..<r.upperBound.millis
        return captures.filter { days.contains($0.created) }
    }
}

public enum Format {
    public static func day(_ date: Date, zone: TimeZone = .current) -> String { string(date, "EEEE, d MMMM yyyy", zone) }
    public static func time(_ date: Date, zone: TimeZone = .current) -> String { string(date, "HH:mm:ss", zone) }
    public static func fileDate(_ date: Date, zone: TimeZone = .current) -> String { string(date, "yyyy-MM-dd", zone) }

    private static var formatters: [String: DateFormatter] = [:]
    /// Main thread only, like everything else in the application.
    private static func string(_ date: Date, _ format: String, _ zone: TimeZone) -> String {
        let f = formatters[format] ?? {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            formatters[format] = f
            return f
        }()
        f.timeZone = zone
        return f.string(from: date)
    }
}

// MARK: - Export

public enum Export {
    public static func plainText(_ captures: [Capture], zone: TimeZone = .current) -> String {
        document(captures, zone, title: "CAPTURE", day: { $0 }, time: { $0 + "\n" }, content: { $0 })
    }

    public static func markdown(_ captures: [Capture], zone: TimeZone = .current) -> String {
        document(captures, zone, title: "# CAPTURE", day: { "## " + $0 }, time: { "**\($0)**\n\n" }) { text in
            // Two spaces keep a line break that Markdown would otherwise join.
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            return lines.enumerated().map { i, line in
                let joins = i + 1 < lines.count && !line.isEmpty && !lines[i + 1].isEmpty
                return joins ? line + "  " : String(line)
            }.joined(separator: "\n")
        }
    }

    // MARK: Lists, for the clipboard

    public static func bullets(_ captures: [Capture]) -> String { list(captures) { _ in "" } }

    public static func timestamped(_ captures: [Capture], zone: TimeZone = .current) -> String {
        list(captures) { c in
            let date = Date(millis: c.created)
            return "\(Format.fileDate(date, zone: zone)) \(Format.time(date, zone: zone))  "
        }
    }

    public static func checklist(_ captures: [Capture]) -> String {
        list(captures) { $0.completed == nil ? "[ ] " : "[x] " }
    }

    /// Further lines are set in under the first, so that a capture stays one
    /// item. The words, line breaks and blank lines are otherwise untouched.
    private static func list(_ captures: [Capture], lead: (Capture) -> String) -> String {
        captures.map { c in
            var item = "- " + lead(c), newLine = false
            for character in c.content {
                if newLine && !character.isNewline { item += "  " }
                newLine = character.isNewline
                item.append(character)
            }
            return item
        }.joined(separator: "\n")
    }

    // MARK: Documents

    private static func document(
        _ captures: [Capture], _ zone: TimeZone, title: String,
        day: (String) -> String, time: (String) -> String, content: (String) -> String
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var parts = [title]
        for d in History.days(captures, calendar: calendar) {
            parts.append(day(Format.day(d.date, zone: zone)))
            for c in d.captures {
                parts.append(time(Format.time(Date(millis: c.created), zone: zone)) + content(c.content))
            }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }
}

// MARK: - Backup

public struct Backup: Codable {
    var app = "CAPTURE"
    var version = 1
    public let captures: [Capture]

    public struct Invalid: LocalizedError {
        public var errorDescription: String? { "This file is not a CAPTURE backup." }
    }

    public static func encode(_ captures: [Capture]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Backup(captures: captures))
    }

    public static func decode(_ data: Data) throws -> [Capture] {
        guard let b = try? JSONDecoder().decode(Backup.self, from: data), b.app == "CAPTURE", b.version == 1,
              b.captures.allSatisfy({ !$0.id.isEmpty }) else { throw Invalid() }
        return b.captures
    }
}
