import Foundation

public enum Look {
    /// For search: without case or accents.
    public static func folded(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }

    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_GB")
        d.dateFormat = f
        return d
    }
    private static let timeFormat = formatter("HH:mm"), dayFormat = formatter("EEEE, d MMMM yyyy")
    public static func time(_ m: Millis) -> String { timeFormat.string(from: date(m)) }
    public static func date(_ m: Millis) -> Date { Date(timeIntervalSince1970: Double(m) / 1000) }
    public static func day(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return "Yesterday" }
        return dayFormat.string(from: d)
    }
    public static func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}
