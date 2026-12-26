import AppKit
import PDFKit
import Vision

/// What a file says about itself. It lives in memory during one scan and is
/// never stored; only a name or a folder the user approves is kept.
public struct Excerpt: Sendable {
    /// Its title or main heading, if it clearly has one.
    public var heading: String?
    /// The first lines, where a document says what it is.
    public var top: String
    public var text: String
    public var fromImage = false

    public init(heading: String?, top: String, text: String, fromImage: Bool = false) {
        self.heading = heading; self.top = top; self.text = text; self.fromImage = fromImage
    }

    /// The only complete date near the top. Day and month must be unmistakable.
    var date: String? {
        var found: Set<String> = []
        func add(_ y: String, _ m: Int, _ d: String) {
            guard let y = Int(y), let d = Int(d), (1...12).contains(m), (1...31).contains(d) else { return }
            found.insert(String(format: "%04d-%02d-%02d", y, m, d))
        }
        let s = Words.plain(top.replacingOccurrences(of: "1er ", with: "1 "))
        for m in Self.all(#"(?<!\d)((?:19|20)\d\d) (\d\d) (\d\d)(?!\d)"#, s) { add(m[1], Int(m[2])!, m[3]) }
        for m in Self.all(#"(?<!\d)(\d\d?) (\d\d?) ((?:19|20)\d\d)(?!\d)"#, s) {
            let a = Int(m[1])!, b = Int(m[2])!
            if a == b || a > 12 { add(m[3], b, m[1]) } else if b > 12 { add(m[3], a, m[2]) } else { return nil }
        }
        let names = Self.months.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        for m in Self.all("(?<!\\d)(\\d\\d?) (\(names)) ((?:19|20)\\d\\d)(?!\\d)", s) { add(m[3], Self.months[m[2]]!, m[1]) }
        for m in Self.all("\\b(\(names)) (\\d\\d?) ((?:19|20)\\d\\d)(?!\\d)", s) { add(m[3], Self.months[m[1]]!, m[2]) }
        return found.count == 1 ? found.first : nil
    }
    private static let months: [String: Int] = {
        var all: [String: Int] = [:]
        for list in ["january february march april may june july august september october november december",
                     "janvier fevrier mars avril mai juin juillet aout septembre octobre novembre decembre"] {
            for (i, m) in list.split(separator: " ").enumerated() { all[String(m)] = i + 1 }
        }
        return all
    }()
    private static func all(_ pattern: String, _ s: String) -> [[String]] {
        let ns = s as NSString
        return try! NSRegularExpression(pattern: pattern).matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
        }
    }

    /// Signs of a record that only its owner should file. Stricter in the body, where ordinary words mean little.
    var isPersonal: Bool {
        if Planner.isPersonal([top, heading ?? ""].joined(separator: " ")) { return true }
        let body = Words.plain(text)
        return Self.records.contains(where: body.contains)
            || text.range(of: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}(?: ?[A-Z0-9]{1,3})?\b"#, options: .regularExpression) != nil
            || text.contains("-----BEGIN ")
    }
    private static let records = [
        "relevé de compte", "bulletin de paie", "bulletin de salaire", "sécurité sociale", "avis d'impôt", "numéro fiscal", "carte vitale", "iban",
        "carte d'identité", "acte de naissance", "titre de séjour", "mot de passe", "compte rendu médical", "certificat médical", "ordonnance",
        "social security number", "bank statement", "account number", "sort code", "payslip", "password", "passport number", "date of birth",
        "medical record", "seed phrase", "recovery phrase", "recovery code", "recovery codes", "private key", "api key", "secret key",
    ].map { Words.plain($0) }
}

/// Reads a file on this Mac with what macOS provides. No network, no copy, no log.
public struct Reader: Sendable {
    let home: Home, documents: Bool, images: Bool, vocabulary: [String]
    public init(home: Home, book: RuleBook) {
        self.home = home
        documents = book.readDocuments; images = book.readImages
        vocabulary = Array(Set(book.rules.flatMap(\.words))).sorted()
    }

    static let plainTypes: Set<String> = ["txt", "md", "markdown"]
    static let wordTypes: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument]
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tif", "tiff", "gif", "bmp"]
    private static let mostText = 40_000, mostPages = 5

    func canRead(_ item: Item) -> Bool {
        guard !item.stamp.isFolder, !item.stamp.isLink, item.stamp.size > 0 else { return false }
        if Self.imageTypes.contains(item.type) { return images && item.stamp.size < 60_000_000 }
        guard documents else { return false }
        if item.type == "pdf" { return item.stamp.size < 300_000_000 }
        return Self.plainTypes.contains(item.type) || (Self.wordTypes[item.type] != nil && item.stamp.size < 30_000_000)
    }

    /// Nil if it holds no text that can be relied on.
    public func read(_ item: Item) -> Excerpt? {
        let url = home.url(item.path)
        var s = stat()
        // Opening a file that is only in iCloud would download it.
        guard canRead(item), lstat(url.path, &s) == 0, s.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let result: Excerpt? = autoreleasepool {
            switch item.type {
            case "pdf": return pdf(url)
            case let t where Self.plainTypes.contains(t): return plain(url, markdown: t != "txt")
            case let t where Self.wordTypes[t] != nil: return word(url, Self.wordTypes[t]!)
            default: return picture(url)
            }
        }
        guard let result, result.text.filter(\.isLetter).count >= 12 else { return nil }
        return result
    }

    // MARK: Documents

    private func pdf(_ url: URL) -> Excerpt? {
        guard let document = PDFDocument(url: url), !document.isLocked, let first = document.page(at: 0) else { return nil }
        var text = ""
        for i in 0..<min(document.pageCount, Self.mostPages) where text.count < Self.mostText { text += (document.page(at: i)?.string ?? "") + "\n" }
        if text.filter(\.isLetter).count < 12 {
            // A scan: only its first page, as a picture.
            guard images else { return nil }
            let box = first.bounds(for: .cropBox), longest = max(box.width, box.height)
            guard longest > 0 else { return nil }
            let scale = 2200 / longest
            let page = first.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .cropBox)
            return page.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(recognise)
        }
        let given = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        return styled(first.attributedString ?? NSAttributedString(string: text), text, title: given)
    }

    private func word(_ url: URL, _ type: NSAttributedString.DocumentType) -> Excerpt? {
        var about: NSDictionary?
        guard let s = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: &about) else { return nil }
        return styled(s, s.string, title: about?[NSAttributedString.DocumentAttributeKey.title] as? String)
    }

    /// The heading is the text set clearly larger than the rest, near the top.
    private func styled(_ s: NSAttributedString, _ text: String, title: String?) -> Excerpt {
        var lines: [(text: String, size: CGFloat)] = [], sizes: [CGFloat: Int] = [:]
        let ns = s.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: min(ns.length, 6000)), options: .byLines) { line, range, _, _ in
            guard let line = line?.trimmingCharacters(in: .whitespaces), !line.isEmpty else { return }
            var size: CGFloat = 0
            s.enumerateAttribute(.font, in: range) { font, _, _ in size = max(size, ((font as? NSFont)?.pointSize ?? 0).rounded()) }
            lines.append((line, size))
            sizes[size, default: 0] += line.count
        }
        let body = sizes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0
        let head = lines.prefix(12), largest = head.map(\.size).max() ?? 0
        var heading: String?
        if body > 0, largest >= body * 1.2, let from = head.firstIndex(where: { $0.size == largest }) {
            heading = head[from...].prefix(3).prefix { $0.size == largest }.map(\.text).joined(separator: " ")
        }
        // The title in the properties is often left from another document; it counts only if the text repeats it.
        if let title, Words.plain(title).count > 5, Words.plain(text).contains(Words.plain(title)) { heading = title }
        return Excerpt(heading: heading, top: lines.prefix(10).map(\.text).joined(separator: "\n"), text: String(text.prefix(Self.mostText)))
    }

    private func plain(_ url: URL, markdown: Bool) -> Excerpt? {
        guard let file = try? FileHandle(forReadingFrom: url), let data = try? file.read(upToCount: 64_000) else { return nil }
        try? file.close()
        guard !data.contains(0) else { return nil }
        // The end may be in the middle of a character.
        let text = String(decoding: data, as: UTF8.self)
        guard text.filter({ $0 == "\u{FFFD}" }).count < 4 else { return nil }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let used = lines.filter { !$0.isEmpty }
        var heading: String?
        if markdown {
            if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
                heading = lines[1..<end].first { $0.lowercased().hasPrefix("title:") }.map { String($0.dropFirst(6)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            }
            heading = heading ?? lines.first { $0.hasPrefix("# ") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# *_")) }
        } else if let i = lines.firstIndex(where: { !$0.isEmpty }), i + 1 < lines.count, lines[i].count <= 80, !".,;:".contains(lines[i].last!),
                  lines[i + 1].isEmpty || lines[i + 1].allSatisfy({ "=-".contains($0) }), used.count > 1 {
            heading = lines[i]   // A short first line that stands alone.
        }
        return Excerpt(heading: heading, top: used.prefix(10).joined(separator: "\n"), text: text)
    }

    // MARK: Images

    private func picture(_ url: URL) -> Excerpt? {
        // Reduced while decoding, so that a large photo does not fill the memory.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2600,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return recognise(image)
    }

    private func recognise(_ image: CGImage) -> Excerpt? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["fr-FR", "en-US"]
        request.customWords = vocabulary
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
        // Only what Vision is sure of.
        let lines = (request.results ?? []).compactMap { r -> (text: String, box: CGRect)? in
            guard let best = r.topCandidates(1).first, best.confidence >= 0.5 else { return nil }
            return (best.string, r.boundingBox)
        }.sorted { $0.box.midY > $1.box.midY }
        guard !lines.isEmpty else { return nil }
        let heights = lines.map(\.box.height).sorted(), usual = heights[heights.count / 2]
        var heading: String?
        // One line, clearly larger than the others. Two of the same size say nothing.
        if lines.count >= 3, let tall = lines.max(by: { $0.box.height < $1.box.height }), tall.box.height >= usual * 1.5,
           lines.filter({ $0.box.height >= tall.box.height * 0.85 }).count == 1 {
            heading = tall.text
        }
        return Excerpt(heading: heading, top: lines.prefix(10).map(\.text).joined(separator: "\n"),
                       text: String(lines.map(\.text).joined(separator: "\n").prefix(Self.mostText)), fromImage: true)
    }
}
