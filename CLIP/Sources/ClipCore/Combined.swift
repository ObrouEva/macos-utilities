import AppKit
import UniformTypeIdentifiers

/// Several items as one, in the order given. Most apps take only the first of
/// several texts, and many take either texts or images. As one document they
/// stay together.
public struct Combined {
    public struct Part {
        let content: [[Format]]
        /// Type and data, for a picture.
        let picture: (type: String, data: Data)?
        public init(content: [[Format]], picture: (type: String, data: Data)? = nil) { (self.content, self.picture) = (content, picture) }
    }
    /// Beyond this, web pages get the images only as files.
    static let largestPage = 20_000_000

    private let parts: [Part]
    public init(_ parts: [Part]) { self.parts = parts }

    private var texts: [Part] { parts.filter { $0.picture == nil } }
    public var hasPictures: Bool { parts.contains { $0.picture != nil } }

    /// One line each if they are single lines, otherwise with an empty line between
    /// them. What was copied stays as it is. No line break is added at the end: in a
    /// terminal, that would run a command.
    public var plain: String {
        let all = texts.map { Words.plain($0.content) }
        guard all.count > 1 else { return all.first ?? "" }
        let trimmed = all.map { s in String(s.reversed().drop { $0.isNewline }.reversed()) }
        return trimmed.joined(separator: gap(trimmed))
    }
    private func gap(_ all: [String]) -> String { all.contains { $0.contains(where: \.isNewline) } ? "\n\n" : "\n" }

    private func formats(_ p: Part, _ type: String) -> Data? { p.content.first { !$0.isEmpty }?.first { $0.type == type }?.data }
    /// Formatting that only a web engine could read is left to the page version.
    private func attributed(_ p: Part) -> NSAttributedString {
        if p.content.filter({ !$0.isEmpty }).count == 1 {
            if let d = formats(p, Format.rtfd), let s = NSAttributedString(rtfd: d, documentAttributes: nil) { return s }
            if let d = formats(p, Format.rtf), let s = NSAttributedString(rtf: d, documentAttributes: nil) { return s }
        }
        return NSAttributedString(string: Words.plain(p.content), attributes: [.font: NSFont.systemFont(ofSize: 13)])
    }
    private var isFormatted: Bool { texts.contains { formats($0, Format.rtf) != nil || formats($0, Format.rtfd) != nil } }
    private var isPage: Bool { texts.contains { formats($0, Format.html) != nil } }

    private func document(pictures: Bool) -> NSAttributedString {
        let whole = NSMutableAttributedString(), used = pictures ? parts : texts
        let gap = gap(texts.map { Words.plain($0.content) })
        var n = 0
        for (i, p) in used.enumerated() {
            if i > 0 { whole.append(NSAttributedString(string: p.picture != nil || used[i - 1].picture != nil ? "\n" : gap)) }
            guard let picture = p.picture else { whole.append(attributed(p)); continue }
            n += 1
            let file = FileWrapper(regularFileWithContents: picture.data)
            file.preferredFilename = "Image \(n).\(UTI.ending(picture.type))"
            whole.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: file)))
        }
        return whole
    }

    /// Text without images; nil if none of it is formatted.
    public var rtf: Data? {
        guard isFormatted else { return nil }
        let d = document(pictures: false)
        return d.rtf(from: NSRange(location: 0, length: d.length), documentAttributes: [:])
    }
    /// Everything in one document, the images byte for byte.
    public var rtfd: Data? {
        let d = document(pictures: true)
        return d.rtfd(from: NSRange(location: 0, length: d.length), documentAttributes: [:])
    }
    /// The same for web pages; nil if there is neither formatting nor an image.
    public var html: String? {
        guard hasPictures || isPage || isFormatted else { return nil }
        let withPictures = parts.reduce(0) { $0 + ($1.picture?.data.count ?? 0) } <= Self.largestPage
        return "<meta charset=\"utf-8\">" + parts.compactMap { p -> String? in
            if let picture = p.picture {
                return withPictures ? "<div><img src=\"data:\(UTI.mime(picture.type));base64,\(picture.data.base64EncodedString())\"></div>" : nil
            }
            if p.content.filter({ !$0.isEmpty }).count == 1 {
                if let d = formats(p, Format.html) { return "<div>\(Self.body(String(decoding: d, as: UTF8.self)))</div>" }
                if let d = formats(p, Format.rtf), let s = NSAttributedString(rtf: d, documentAttributes: nil), let page = Self.page(s) { return page }
            }
            return Words.plain(p.content).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.isEmpty ? "<div><br></div>" : Self.kept(Self.escaped(String($0))) }.joined()
        }.joined(separator: gap(texts.map { Words.plain($0.content) }) == "\n" ? "" : "<div><br></div>")
    }

    static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
    /// Pages fold spaces unless told not to. Non-breaking spaces would look right, but break code.
    private static func kept(_ s: String) -> String { "<div style=\"white-space: pre-wrap\">\(s)</div>" }
    /// macOS would write some spaces as non-breaking ones, so they are hidden from it.
    static func page(_ text: NSAttributedString) -> String? {
        let hidden = "\u{f8f0}", m = NSMutableAttributedString(attributedString: text)
        m.mutableString.replaceOccurrences(of: " ", with: hidden, range: NSRange(location: 0, length: m.length))
        guard let d = try? m.data(from: NSRange(location: 0, length: m.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue]) else { return nil }
        // Its own line breaks are only between tags.
        return kept(body(String(decoding: d, as: UTF8.self)).replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: hidden, with: " "))
    }
    /// Without the frame of a whole page around it.
    static func body(_ html: String) -> String {
        var s = html
        for pattern in ["(?is)<!--.*?-->", "(?is)<head\\b.*?</head\\s*>", "(?is)<!doctype[^>]*>", "(?i)</?(html|body|meta)\\b[^>]*>"] {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// As one clipboard item. The document is only worth its size if there are images.
    public var formats: [Format] {
        var all: [Format] = []
        if hasPictures, let d = rtfd { all.append(Format(Format.rtfd, d)) }
        if let s = html { all.append(Format(Format.html, Data(s.utf8))) }
        if let d = rtf { all.append(Format(Format.rtf, d)) }
        if !texts.isEmpty { all.append(Format(Format.plain, Data(plain.utf8))) }
        return all
    }
    /// The types of `formats`, without making them.
    public static func types(pictures: Bool, formatted: Bool, page: Bool, texts: Bool = true) -> [String] {
        (pictures ? [Format.rtfd] : []) + (pictures || formatted || page ? [Format.html] : []) + (formatted ? [Format.rtf] : []) + (texts ? [Format.plain] : [])
    }
}

private enum UTI {
    static func ending(_ type: String) -> String { UTType(type)?.preferredFilenameExtension ?? "png" }
    static func mime(_ type: String) -> String { UTType(type)?.preferredMIMEType ?? "image/png" }
}
