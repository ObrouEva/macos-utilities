import CryptoKit
import Foundation

public typealias Millis = Int64
public extension Date { var millis: Millis { Millis((timeIntervalSince1970 * 1000).rounded()) } }

/// One format of one clipboard item, exactly as the other app offered it.
public struct Format: Equatable, Sendable {
    public let type: String
    public let data: Data
    public init(_ type: String, _ data: Data) {
        self.type = type
        self.data = data
    }

    public static let plain = "public.utf8-plain-text"
    public static let wide = ["public.utf16-external-plain-text", "public.utf16-plain-text"]
    public static let rtf = "public.rtf", rtfd = "com.apple.flat-rtfd", html = "public.html"
    public static let url = "public.url", urlName = "public.url-name", tiff = "public.tiff"
    /// Compact image formats, kept as they are.
    public static let pictures = ["public.png", "public.jpeg", "public.heic", "public.heif", "com.compuserve.gif", "org.webmproject.webp"]
    /// Everything CLIP keeps. Private formats of single apps are left out.
    public static let kept = Set([plain, rtf, rtfd, html, url, urlName, tiff] + wide + pictures)
    /// Of the formats offered, those worth keeping. macOS makes TIFF of any
    /// picture and UTF-16 of any text, so these only count when they are alone.
    static func wanted(_ types: [String]) -> Set<String> {
        var found = kept.intersection(types)
        if !found.isDisjoint(with: pictures) { found.remove(tiff) }
        if found.contains(plain) { found.subtract(wide) }
        return found
    }
    public var isPicture: Bool { type == Self.tiff || Self.pictures.contains(type) }
}

public enum Kind: Int, Sendable, CaseIterable { case text = 0, image, link, code }

/// What was copied: usually one item, each with one or more formats.
public struct Clipping: Sendable {
    public let items: [[Format]]
    public let kind: Kind
    /// The words in it, empty for a picture.
    public let text: String
    public let isRich: Bool
    /// The picture that stands for it, if it is one.
    public let picture: Picture?
    /// Equal only for the same formats with the same content.
    public let identity: Data

    public enum Problem: Error, Equatable { case empty, tooLarge, unreadable }
    public static let largest = 100 << 20

    public init(_ offered: [[Format]]) throws {
        items = offered.map { item in
            let wanted = Format.wanted(item.map(\.type))
            return item.filter { wanted.contains($0.type) && !$0.data.isEmpty }
        }.filter { !$0.isEmpty }
        let all = items.joined()
        guard !all.isEmpty else { throw Problem.empty }
        guard all.reduce(0, { $0 + $1.data.count }) <= Self.largest else { throw Problem.tooLarge }

        let words = Words.plain(items)
        isRich = all.contains { [Format.rtf, Format.rtfd, Format.html].contains($0.type) }
        var hash = SHA256()
        var first: Picture?
        for item in items {
            hash.update(data: Data("item".utf8))
            for f in item.sorted(by: { $0.type < $1.type }) {
                var content = Data(SHA256.hash(data: f.data))
                if f.isPicture {
                    let p = try Picture(f.data, type: f.type)
                    if first == nil { first = p }
                    content = p.identity
                }
                hash.update(data: Data("\(f.type) \(content.count) ".utf8))
                hash.update(data: content)
            }
        }
        identity = Data(hash.finalize())
        // Browsers send the address along with a picture; spreadsheets a picture along with the text.
        if let first, Words.isBlank(words) || Classifier.isLink(words) {
            kind = .image
            picture = first
            text = ""
        } else {
            guard !Words.isBlank(words) else { throw Problem.empty }
            kind = Classifier.kind(of: words)
            picture = nil
            text = words
        }
    }
}

/// Reads the words out of the formats that carry them.
public enum Words {
    public static func isBlank(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }

    public static func plain(_ items: [[Format]]) -> String {
        items.compactMap { item -> String? in
            func data(_ type: String) -> Data? { item.first { $0.type == type }?.data }
            if let d = data(Format.plain) { return String(decoding: d, as: UTF8.self) }
            for t in Format.wide { if let d = data(t), let s = String(data: d, encoding: .utf16) { return s } }
            if let d = data(Format.url) { return String(decoding: d, as: UTF8.self) }
            return item.lazy.compactMap(formatted).first
        }.joined(separator: "\n")
    }

    /// Every wording in it, for the search for credentials: a formatted copy may say more than the plain one.
    public static func all(_ items: [[Format]]) -> [String] {
        var seen = Set<String>(), result: [String] = []
        func add(_ s: String?) { if let s, !s.isEmpty, seen.insert(s).inserted { result.append(s) } }
        for f in items.joined() where !f.isPicture {
            if Format.wide.contains(f.type) { add(String(data: f.data, encoding: .utf16)) }
            else if f.type == Format.rtf || f.type == Format.rtfd { add(formatted(f)) }
            else {
                let s = String(decoding: f.data, as: UTF8.self)
                add(s)
                if f.type == Format.html { add(stripped(s)) }
            }
        }
        return result
    }

    private static func formatted(_ f: Format) -> String? {
        switch f.type {
        case Format.rtf: return attributed(f.data, rtfd: false)
        case Format.rtfd: return attributed(f.data, rtfd: true)
        case Format.html: return stripped(String(decoding: f.data, as: UTF8.self))
        default: return nil
        }
    }

    /// Tags out, common entities back to characters. No web engine: that could load what the page refers to.
    static func stripped(_ html: String) -> String {
        var s = html
        for (pattern, with) in [("(?is)<(style|script|head)\\b.*?</\\1\\s*>|<!--.*?-->", ""), ("(?i)<br\\s*/?>|</(p|div|li|tr|h[1-6]|pre)\\s*>", "\n"), ("<[^>]*>", "")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        for (entity, c) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&#61;", "="), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: c)
        }
        return s
    }
}
