import AppKit
@testable import ClipCore
import Foundation
import Testing

@Suite struct ContentTests {
    @Test func keepsEveryByteOfEveryFormat() throws {
        let store = try Store(directory: folder())
        let rtf = Data(#"{\rtf1\ansi {\b bold} text}"#.utf8), html = Data("<b>bold</b> text".utf8), text = Data("bold text\n\n  é 日本 👩‍👩‍👧 \0 end ".utf8)
        let item = [Format(Format.rtf, rtf), Format(Format.html, html), Format(Format.plain, text)]
        guard case .new(let id) = try store.add(Clipping([item, [Format(Format.plain, Data("second".utf8))]])) else { Issue.record("not new"); return }
        #expect(try store.content(id) == [item, [Format(Format.plain, Data("second".utf8))]])
        #expect(try store.entries()[0].isRich)
    }

    @Test(arguments: [("public.png", 0), ("public.tiff", 1), ("public.jpeg", 2)]) func keepsPicturesExactly(type: String, n: Int) throws {
        let dir = folder(), store = try Store(directory: dir)
        let data = page(2732, 2048, type: [.png, .tiff, .jpeg][n])
        try store.add(picture(data, type))
        let e = try store.entries(.images)[0]
        #expect(try store.content(e.id) == [[Format(type, data)]] && store.picture(e.id) == data)
        #expect(e.width == 2732 && e.height == 2048)
        #expect(files(dir, "images").count == 1 && files(dir, "thumbnails") == [e.file!])
        let small = Picture.decode(try Data(contentsOf: store.thumbnail(e.file!)), side: 5000)!
        #expect(small.height == 528 && small.width == 705)
        if type == "public.tiff" { #expect(e.bytes < Int64(data.count / 4)) }
    }

    @Test func leavesOutWhatMacOSDerives() throws {
        let c = try Clipping([[Format("public.png", page()), Format(Format.tiff, page(type: .tiff)), Format("com.example.private", Data([1]))]])
        #expect(c.items[0].map(\.type) == ["public.png"])
        let wide = Format("public.utf16-external-plain-text", "words".data(using: .utf16)!), plain = Format(Format.plain, Data("words".utf8))
        #expect(try Clipping([[plain, wide]]).identity == Clipping([[plain]]).identity && Clipping([[wide]]).text == "words")
    }

    @Test func tellsPicturesFromText() throws {
        let png = Format("public.png", page())
        #expect(try Clipping([[png, Format(Format.html, Data("<img src='https://a.example/x.png'>".utf8))]]).kind == .image)
        #expect(try Clipping([[png, Format(Format.url, Data("https://a.example/x.png".utf8))]]).kind == .image)
        let cells = try Clipping([[Format(Format.plain, Data("1\t2".utf8)), png]])
        #expect(cells.kind == .text && cells.items[0].count == 2)
    }

    @Test func refusesWhatCannotBeUsed() {
        #expect(throws: Clipping.Problem.empty) { try clip(" \n\t") }
        #expect(throws: Clipping.Problem.empty) { try Clipping([[Format("com.example.x", Data([1]))]]) }
        #expect(throws: Clipping.Problem.unreadable) { try picture(Data("no picture".utf8)) }
        #expect(throws: Clipping.Problem.tooLarge) { try Clipping([[Format(Format.plain, Data(count: Clipping.largest + 1))]]) }
    }
}

@Suite struct DuplicateTests {
    @Test func movesToTheTopInstead() throws {
        let store = try Store(directory: folder())
        for (i, s) in ["one", "two", "three"].enumerated() { try store.add(clip(s), at: Date().millis + Millis(i)) }
        let first = try store.entries().last!.id
        #expect(try store.add(clip("one")) == .moved(first))
        #expect(try store.entries().map(\.title) == ["one", "three", "two"])
        #expect(try store.add(clip("one ")) != .moved(first))
    }

    @Test func alikeIsNotTheSame() throws {
        let store = try Store(directory: folder())
        // One stroke, one pixel further.
        for i in 0..<5 { #expect(try store.add(picture(page(step: i))) != .full) }
        #expect(try store.entries().count == 5)
        #expect(try store.add(picture(page(step: 2))) == .moved(3))
    }

    @Test func formatsAndMetadataCount() throws {
        let store = try Store(directory: folder())
        let plain = Format(Format.plain, Data("same".utf8))
        let all: [Clipping] = [
            try Clipping([[plain]]), try Clipping([[plain, Format(Format.html, Data("<b>same</b>".utf8))]]),
            try Clipping([[plain, Format(Format.html, Data("<i>same</i>".utf8))]]), try Clipping([[plain], [plain]]),
            try picture(page()), try picture(page(dpi: 144)), try picture(page(type: .tiff), "public.tiff"), try picture(page(type: .jpeg), "public.jpeg"),
        ]
        for c in all { guard case .new = try store.add(c) else { Issue.record("taken for another"); return } }
        for (i, c) in all.enumerated() { #expect(try store.add(c) == .moved(Int64(i + 1))) }
    }

    @Test func samePixelsPackedDifferentlyAreTheSame() throws {
        // The same picture, with the unused end of the file changed.
        let png = page()
        #expect(try picture(png).identity == picture(png + Data([0, 0, 0])).identity)
    }
}

@Suite struct SidebarTests {
    private func display(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, builtIn: Bool = false, bar: CGFloat = 25, dock: CGFloat = 0) -> Sidebar.Display {
        .init(frame: CGRect(x: x, y: y, width: w, height: h), visible: CGRect(x: x, y: y + dock, width: w, height: h - dock - bar), isBuiltIn: builtIn)
    }
    @Test func standsOnTheRightDisplay() {
        let left = display(-2560, 0, 2560, 1440), right = display(0, 0, 2560, 1440, dock: 59), laptop = display(0, 0, 1512, 982, builtIn: true, bar: 38)
        #expect(Sidebar.choose([right, left]) == 0 && Sidebar.choose([left, right]) == 1)
        // One monitor disconnected, whichever it was.
        #expect(Sidebar.choose([right]) == 0 && Sidebar.choose([left]) == 0 && Sidebar.choose([laptop]) == 0 && Sidebar.choose([]) == nil)
        // An external monitor comes before the MacBook's own display, also from its left.
        #expect(Sidebar.choose([laptop, left]) == 1 && Sidebar.choose([laptop, display(1512, 0, 1920, 1080)]) == 1)
        #expect(Sidebar.choose([laptop, left, display(1512, 0, 1920, 1080)]) == 2)
    }
    @Test func fillsTheRightEdge() {
        #expect(Sidebar.frame(on: display(0, 0, 2560, 1440, dock: 59)) == CGRect(x: 2050, y: 0, width: 510, height: 1415))
        #expect(Sidebar.frame(on: display(-1920, 200, 1920, 1080, bar: 0)) == CGRect(x: -510, y: 200, width: 510, height: 1080))
        // A Dock on the right.
        #expect(Sidebar.frame(on: .init(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 0, width: 1400, height: 944), isBuiltIn: true)) == CGRect(x: 890, y: 0, width: 510, height: 944))
    }
}

@Suite struct ListTests {
    @Test func searchesAndFilters() throws {
        let store = try Store(directory: folder())
        for s in ["Théorème de Pythagore", "https://example.org/pythagore", "git commit -m 'Pythagore'", "100% _literal_"] { try store.add(clip(s)) }
        try store.add(picture(page()))
        func n(_ f: Filter, _ q: String = "") throws -> Int { try store.entries(f, matching: q).count }
        #expect(try Filter.allCases.map { try n($0) } == [5, 2, 1, 1, 1, 0])
        #expect(try n(.all, "PYTHAGORE") == 3 && n(.all, "pythagore theoreme") == 1 && n(.code, "pythagore") == 1)
        #expect(try n(.all, "%") == 1 && n(.all, "_l") == 1 && n(.all, "nothing") == 0 && n(.all, "'") == 1)
        try store.pin(1, true)
        #expect(try n(.pinned) == 1 && n(.pinned, "git") == 0)
    }

    @Test(arguments: [
        ("https://example.org/a?b=c#d", Kind.link), ("www.example.org", .link), ("see https://example.org", .text), ("Remember the milk; and bread", .text),
        ("f(x) = 2x + 1\nf'(x) = 2", .text), ("If x > 0 then the limit exists.", .text), ("find the derivative of f", .text), ("Let x = 3, so y = 4", .text),
        ("find . -name '*.txt'", .code), ("ssh admin@192.0.2.1", .code), ("$ ls", .code), ("git status", .code), ("def f(x):\n    return x + 1", .code),
        ("func a() {\n    b()\n}", .code), ("{\n  \"a\": 1,\n  \"b\": 2\n}", .code), ("SELECT * FROM t WHERE a = 1", .code), ("interface GigabitEthernet0/1\n ip address 192.0.2.1 255.255.255.0", .code),
        ("import numpy as np\nx = np.array([1])", .code), ("kubectl get pods", .code), ("Dear all,\n\nthe class is moved to Monday.\n\nBest", .text),
    ]) func classifies(text: String, kind: Kind) { #expect(Classifier.kind(of: text) == kind) }

    @Test func survivesRestart() throws {
        let dir = folder()
        var store: Store? = try Store(directory: dir)
        try store!.add(clip("kept")); try store!.add(picture(page())); try store!.pin(1, true)
        try store!.setLimits(Limits(days: 7, items: 50, bytes: 9_000_000))
        let before = try store!.entries()
        store = nil
        store = try Store(directory: dir)
        #expect(try store!.entries() == before && store!.limits == Limits(days: 7, items: 50, bytes: 9_000_000))
    }

    @Test func isPrivate() throws {
        let dir = folder(), store = try Store(directory: dir)
        try store.add(picture(page())); try store.add(clip("x"))
        func mode(_ u: URL) -> Int { (try! FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as! NSNumber).intValue }
        #expect(mode(dir) == 0o700)
        for u in FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)!.compactMap({ $0 as? URL }) {
            #expect(mode(u) == (u.hasDirectoryPath ? 0o700 : 0o600), "\(u.lastPathComponent)")
        }
        #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(["clip.db", "clip.db-wal", "clip.db-shm"].allSatisfy { files(dir, "").contains($0) })
    }
}

@Suite struct RemovalTests {
    /// Something of each sort: long enough for pages of its own in the database, and a picture.
    private func fill(_ store: Store, _ mark: String, at now: Millis = Date().millis) throws -> [Int64] {
        let html = Format(Format.html, Data("<p>\(mark)-html</p>".utf8))
        var ids: [Int64] = []
        for c in [try clip("\(mark)-short"), try clip(String(repeating: "\(mark)-long ", count: 4000)), try Clipping([[Format(Format.plain, Data("\(mark)-rich".utf8)), html]]),
                  try picture(page(step: mark.utf8.reduce(0) { $0 + Int($1) } % 97))] {
            if case .new(let id) = try store.add(c, at: now) { ids.append(id) }
        }
        return ids
    }
    private func nothingLeft(_ dir: URL, _ mark: String) -> Bool { !holds(dir, mark) && files(dir, "images").isEmpty && files(dir, "thumbnails").isEmpty }

    @Test func deletingCanBeUndoneUntilPurged() throws {
        let dir = folder(), store = try Store(directory: dir)
        let ids = try fill(store, "zebra")
        #expect(ids.count == 4 && holds(dir, "zebra-long"))
        let before = try store.entries()
        for id in ids { try store.delete(id) }
        #expect(try store.entries().isEmpty && store.usage().items == 0)
        for id in ids.reversed() { try store.restore(id) }
        #expect(try store.entries() == before)
        for id in ids { try store.delete(id) }
        try store.purge()
        // Database, journal, shared memory, pictures and thumbnails.
        #expect(nothingLeft(dir, "zebra"), "\(disk(dir).map(\.name))")
    }

    @Test func expiringLeavesNothing() throws {
        let dir = folder(), store = try Store(directory: dir), now = Date().millis
        let ids = try fill(store, "giraffe", at: now - 29 * day)
        try store.expire(at: now)
        #expect(try store.entries().count == ids.count)
        try store.pin(ids[0], true)
        #expect(try store.expire(at: now + 2 * day) == 3)
        #expect(try store.entries().map(\.id) == [ids[0]])
        #expect(!holds(dir, "giraffe-long") && !holds(dir, "giraffe-html") && files(dir, "images").isEmpty && files(dir, "thumbnails").isEmpty)
        try store.pin(ids[0], false)
        try store.expire(at: now + 2 * day)
        #expect(nothingLeft(dir, "giraffe"))
    }

    @Test func clearing() throws {
        let dir = folder(), store = try Store(directory: dir)
        let ids = try fill(store, "walrus")
        try store.pin(ids[3], true)
        try store.clear(pinnedToo: false)
        #expect(try store.entries().map(\.id) == [ids[3]] && !holds(dir, "walrus") && files(dir, "images").count == 1)
        try store.clear(pinnedToo: true)
        #expect(nothingLeft(dir, "walrus"))
    }

    @Test func countLimitDropsTheOldest() throws {
        let store = try Store(directory: folder())
        try store.setLimits(Limits(items: 10))
        for i in 0..<15 { try store.add(clip("n\(i)")); if i == 0 { try store.pin(1, true) } }
        #expect(try store.entries().map(\.title) == (6...14).reversed().map { "n\($0)" } + ["n0"])
    }

    @Test func storageLimitDropsTheOldest() throws {
        let dir = folder(), store = try Store(directory: dir)
        try store.setLimits(Limits(bytes: 2_000_000))
        for i in 0..<8 { try store.add(picture(page(300, 300, step: i, noise: true))) }
        let n = try store.entries().count
        #expect(try n > 1 && n < 8 && store.usage().bytes <= 2_000_000)
        #expect(files(dir, "images").count == n && files(dir, "thumbnails").count == n)
        #expect(disk(dir).filter { !$0.name.hasPrefix("clip.db") }.reduce(0) { $0 + $1.data.count } <= 2_000_000)
    }

    @Test func pinnedStayAndSuspendStorage() throws {
        let dir = folder(), store = try Store(directory: dir)
        for i in 0..<3 { try store.add(picture(page(300, 300, step: i, noise: true))); try store.pin(Int64(i + 1), true) }
        try store.add(clip("loose"))
        #expect(try !store.isFull())
        try store.setLimits(Limits(bytes: 100_000))
        #expect(try store.isFull() && store.entries().map(\.pinned) == [true, true, true])
        let before = files(dir, "images")
        #expect(try store.add(clip("suspended-marker")) == .full && store.add(picture(page(step: 9))) == .full)
        #expect(!holds(dir, "suspended-marker") && files(dir, "images") == before)
        // What is already there can still be copied again.
        #expect(try store.add(picture(page(300, 300, step: 0, noise: true))) == .moved(1))
        try store.pin(1, false); try store.pin(2, false); try store.pin(3, false); try store.expire()
        #expect(try !store.isFull() && store.add(clip("again")) != .full)
        try store.setLimits(Limits(items: 1)); try store.pin(store.entries()[0].id, true)
        #expect(try store.isFull() && store.add(clip("other")) == .full)
    }

    @Test func tidiesUpAfterAnInterruption() throws {
        let dir = folder()
        var store: Store? = try Store(directory: dir)
        try store!.add(picture(page())); try store!.add(picture(page(step: 1))); try store!.add(clip("deleted-marker"))
        try store!.delete(3)
        let gone = try store!.content(1).count
        #expect(gone == 1)
        store = nil
        for sub in ["images", "thumbnails"] { try Data("orphan".utf8).write(to: dir.appendingPathComponent("\(sub)/orphan")) }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("images/\(files(dir, "images").first { $0 != "orphan" }!)"))
        store = try Store(directory: dir)
        #expect(try store!.entries().count == 1 && files(dir, "images").count == 1 && files(dir, "thumbnails") == [store!.entries()[0].file!])
        #expect(!holds(dir, "deleted-marker") && !holds(dir, "orphan"))
    }
}

/// Files for a drag.
@Suite struct HandoutTests {
    private func mode(_ url: URL) throws -> Int { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! Int }

    @Test(arguments: [("public.png", 0, "png"), ("public.jpeg", 2, "jpeg")]) func isTheOriginal(type: String, n: Int, ext: String) throws {
        let dir = folder(), store = try Store(directory: dir), data = page(1200, 900, type: [.png, .tiff, .jpeg][n], dpi: 144)
        try store.add(picture(data, type))
        let file = try store.handOut(store.entries()[0].id, name: "Image one")
        #expect(try Data(contentsOf: file) == data && file.lastPathComponent == "Image one.\(ext)")
        #expect(try mode(file) == 0o600 && mode(file.deletingLastPathComponent()) == 0o700)
        #expect(file.path.hasPrefix(dir.path + "/dragged/"))
        store.takeBack([file])
        #expect(files(dir, "dragged").isEmpty)
        #expect(try store.picture(store.entries()[0].id) == data)
    }

    @Test func tiffBecomesPNGWithEveryPixel() throws {
        let store = try Store(directory: folder()), data = page(900, 700, type: .tiff, dpi: 144)
        try store.add(picture(data, Format.tiff))
        let file = try store.handOut(store.entries()[0].id, name: "Image")
        #expect(file.pathExtension == "png")
        let a = NSBitmapImageRep(data: data)!, b = NSBitmapImageRep(data: try Data(contentsOf: file))!
        #expect(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh)
        #expect(a.size == b.size)
        for (x, y) in [(0, 0), (5, 233), (300, 233), (899, 699)] { #expect(a.colorAt(x: x, y: y) == b.colorAt(x: x, y: y)) }
    }

    @Test func goesWithItsItem() throws {
        let dir = folder(), store = try Store(directory: dir)
        try store.add(picture(page())); try store.add(picture(page(step: 1)))
        let e = try store.entries()
        _ = try store.handOut(e[0].id, name: "a"); _ = try store.handOut(e[0].id, name: "a"); let kept = try store.handOut(e[1].id, name: "b")
        #expect(files(dir, "dragged").count == 3)
        try store.delete(e[0].id); try store.purge()
        #expect(files(dir, "dragged").count == 1 && FileManager.default.fileExists(atPath: kept.path))
        try store.clear(pinnedToo: true)
        #expect(files(dir, "dragged").isEmpty)
    }

    @Test func nothingIsLeftAfterACrash() throws {
        let dir = folder()
        var store: Store? = try Store(directory: dir)
        try store!.add(picture(page()))
        _ = try store!.handOut(store!.entries()[0].id, name: "a")
        store = nil
        store = try Store(directory: dir)
        #expect(files(dir, "dragged").isEmpty)
        #expect(try store!.entries().count == 1)
    }

    @Test func leavesOtherFilesAlone() throws {
        let store = try Store(directory: folder()), other = folder().appendingPathComponent("inside/file")
        try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: other)
        store.takeBack([other])
        #expect(FileManager.default.fileExists(atPath: other.path))
        try store.add(clip("words"))
        #expect(throws: (any Error).self) { try store.handOut(1, name: "a") }
        #expect(try store.types(1) == [[Format.plain]])
    }
}

/// Several items as one.
@Suite struct CombinedTests {
    private func text(_ s: String, _ more: [Format] = []) -> Combined.Part { Combined.Part(content: [more + [Format(Format.plain, Data(s.utf8))]]) }
    private let rtf = Data(#"{\rtf1\ansi {\b bold} words}"#.utf8)
    private func attachments(_ s: NSAttributedString) -> [Data] {
        var found: [Data] = []
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, _, _ in if let d = (v as? NSTextAttachment)?.fileWrapper?.regularFileContents { found.append(d) } }
        return found
    }

    @Test func keepsOrderAndLines() {
        #expect(Combined([text("b"), text("a"), text("é 日本")]).plain == "b\na\né 日本")
        #expect(Combined([text("if x {\n    y()\n}\n"), text("last\n")]).plain == "if x {\n    y()\n}\n\nlast")
        #expect(Combined([text("alone\n")]).plain == "alone\n")
        #expect(Combined([text("a")]).html == nil && Combined([text("a")]).rtf == nil)
    }

    @Test func oneDocumentHoldsEverything() throws {
        let a = page(), b = page(500, 300, step: 3)
        let c = Combined([Combined.Part(content: [], picture: ("public.png", a)), text("bold words", [Format(Format.rtf, rtf)]), Combined.Part(content: [], picture: ("public.png", b)), text("x < y & z")])
        let whole = try #require(NSAttributedString(rtfd: c.rtfd!, documentAttributes: nil))
        #expect(attachments(whole) == [a, b])
        #expect(whole.string == "\u{fffc}\nbold words\n\u{fffc}\nx < y & z")
        let html = c.html!
        #expect(html.contains(a.base64EncodedString()) && html.contains(b.base64EncodedString()))
        #expect(html.contains("<b>bold</b>") && html.contains("x &lt; y &amp; z"))
        let words = try #require(NSAttributedString(rtf: c.rtf!, documentAttributes: nil))
        #expect(words.string == "bold words\nx < y & z")
        #expect(c.plain == "bold words\nx < y & z")
        #expect(c.formats.map(\.type) == Combined.types(pictures: true, formatted: true, page: false))
    }

    @Test func pagesLoseOnlyTheirFrame() {
        let c = Combined([text("one", [Format(Format.html, Data("<!DOCTYPE html><html><head><style>p{}</style></head><body class=x><i>one</i></body></html>".utf8))]), text("  two\n\tthree")])
        #expect(c.html!.contains("<div><i>one</i></div>") && c.html!.contains(">  two</div>") && c.html!.contains(">\tthree</div>"))
        // Spaces stay spaces: others would break code.
        let spaced = Combined([text("bold  a", [Format(Format.rtf, Data(#"{\rtf1\ansi {\b bold}  a\par   b}"#.utf8))]), text("x")]).html!
        #expect(spaced.contains("<b>bold</b>  a") && spaced.contains(">  b<") && !spaced.contains("\u{a0}") && !spaced.contains("nbsp"))
        #expect(c.rtf == nil)
    }

    @Test func textFileGoesWithAnyOfItsItems() throws {
        let dir = folder(), store = try Store(directory: dir)
        try store.add(clip("one")); try store.add(clip("two")); try store.add(clip("three"))
        let e = try store.entries()
        let file = try store.handOut("zwei\n日本", of: [e[0].id, e[1].id], name: "Text")
        #expect(try String(contentsOf: file, encoding: .utf8) == "zwei\n日本" && file.lastPathComponent == "Text.txt")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! Int == 0o600)
        try store.delete(e[2].id); try store.purge(); #expect(files(dir, "dragged").count == 1)
        try store.delete(e[1].id); try store.purge(); #expect(files(dir, "dragged").isEmpty)
    }
}
