import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PDFKit

/// A file on the disk that is compared with others.
public struct Copy: Equatable, Sendable, Identifiable {
    /// From the home folder.
    public let path: String
    public let stamp: Stamp
    public let added: Date
    /// In this scan, so something can be proposed for it. The others are only shown.
    public let isScanned: Bool
    public var id: String { path }
    public var size: Int64 { stamp.size }
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }
}

/// Files that belong together, and which of them SORT would keep.
public struct CopyGroup: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// Every byte is the same.
        case identical
        /// Something is alike. It proves nothing.
        case similar(String)
    }
    public let kind: Kind
    /// The one to keep comes first.
    public let copies: [Copy]
    /// Why the first one, for identical files only.
    public let why: String
    public var id: String { copies[0].path }
    /// What is freed if one copy stays. Never more than this: copies made by Finder can share their storage.
    public var recoverable: Int64 { kind == .identical ? copies.dropFirst().filter(\.isScanned).reduce(0) { $0 + $1.size } : 0 }
}

public struct Findings: Sendable {
    public var identical: [CopyGroup] = []
    public var similar: [CopyGroup] = []
    /// What looks wrong with a file, by path.
    public var doubts: [String: String] = [:]
    public init() {}
}

/// What was worked out while SORT is open, so that a second scan reads nothing twice.
/// It holds hashes and small grey pictures, and is never written to the disk.
public final class Hashes: @unchecked Sendable {
    private struct Key: Hashable { let device, inode, size, modified: Int64, whole: Bool }
    private var known: [Key: Data] = [:]
    private var seen: [Key: Look] = [:]
    private let lock = NSLock()
    public init() {}

    /// Unchanged files are looked at once. One that could not be read is tried again.
    func look(_ stamp: Stamp, _ make: () -> Look) -> Look {
        let key = Key(device: stamp.device, inode: stamp.inode, size: stamp.size, modified: stamp.modified, whole: true)
        lock.lock()
        let had = seen[key]
        lock.unlock()
        if let had { return had }
        let new = make()
        guard new.isFinal else { return new }
        lock.lock()
        seen[key] = new
        lock.unlock()
        return new
    }

    /// The ends of a file, or all of it. Nil if it cannot be read, or if it was stopped.
    func hash(_ path: String, _ stamp: Stamp, whole: Bool, stop: () -> Bool) -> Data? {
        let key = Key(device: stamp.device, inode: stamp.inode, size: stamp.size, modified: stamp.modified, whole: whole)
        lock.lock()
        let had = known[key]
        lock.unlock()
        if let had { return had }
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        // A large file should not push everything else out of the memory.
        _ = fcntl(fd, F_NOCACHE, 1)
        var hash = SHA256(), buffer = [UInt8](repeating: 0, count: whole ? 1 << 20 : 1 << 16)
        func take(from offset: Int64) -> Int {
            let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, offset) }
            if n > 0 { buffer.withUnsafeBytes { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<n])) } }
            return n
        }
        if whole {
            var offset: Int64 = 0
            while true {
                if stop() { return nil }
                let n = take(from: offset)
                if n < 0 { return nil }
                if n == 0 { break }
                offset += Int64(n)
            }
            guard offset == stamp.size else { return nil }
        } else {
            guard take(from: 0) >= 0, take(from: max(0, stamp.size - Int64(buffer.count))) >= 0 else { return nil }
        }
        let result = Data(hash.finalize())
        lock.lock()
        known[key] = result
        lock.unlock()
        return result
    }
}

/// What one file looks like: a doubt about it, or a small grey version to compare.
struct Look: Sendable {
    var doubt: String?
    var grey: [UInt8]?
    var ratio = 0.0
    var isFinal = true
}

/// Compares files and looks for damage, on this Mac. It writes nothing and
/// decides nothing. Personal records are never opened, not even to compare them.
public struct Inspector: Sendable {
    let home: Home, book: RuleBook, protection: Protection, hashes: Hashes
    /// Folders used by earlier organisations, besides those in the rules.
    let used: [String]
    public init(home: Home, book: RuleBook, used: [String] = [], hashes: Hashes = Hashes()) {
        self.home = home; self.book = book; self.used = used; self.hashes = hashes
        protection = Protection(home: home, named: book.protected)
    }

    /// Nil if it was stopped.
    public func inspect(_ plan: [Proposal], sources: Set<Source>, stop: () -> Bool = { false }, progress: (Int, Int) -> Void = { _, _ in }) -> Findings? {
        let scanned = plan.filter { $0.status != .protected && !$0.item.stamp.isFolder && $0.reason != Planner.record && !protection.isKeptApart($0.item.path) }
            .map { Copy(path: $0.item.path, stamp: $0.item.stamp, added: $0.item.added, isScanned: true) }
        var found = Findings(), pictures: [(copy: Copy, look: [UInt8], ratio: Double)] = []
        for (i, copy) in scanned.enumerated() {
            if stop() { return nil }
            progress(i, scanned.count)
            autoreleasepool {
                let look = hashes.look(copy.stamp) { examine(copy) }
                found.doubts[copy.path] = look.doubt
                if let grey = look.grey { pictures.append((copy, grey, look.ratio)) }
            }
        }
        guard let others = others(than: scanned, sources, stop), let same = identical(scanned + others, plan, stop) else { return nil }
        found.identical = same
        // Of identical files, one stands for all when looking for similar ones.
        let spare = Set(same.flatMap { $0.copies.dropFirst().map(\.path) })
        found.similar = repeated((scanned + others).filter { !spare.contains($0.path) })
        let paired = Set(found.similar.flatMap { $0.copies.map(\.path) })
        found.similar += alike(pictures.filter { !spare.contains($0.copy.path) && !paired.contains($0.copy.path) && found.doubts[$0.copy.path] == nil })
        return found
    }

    // MARK: Which files

    /// Files that were not scanned: the rest of the source folders, and the folders SORT organises into.
    func others(than scanned: [Copy], _ sources: Set<Source>, _ stop: () -> Bool) -> [Copy]? {
        var seen = Set(scanned.map(\.path)), found: [Copy] = []
        func add(_ folder: String) {
            let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .isPackageKey]
            for url in (try? FileManager.default.contentsOfDirectory(at: home.url(folder), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? [] {
                let path = folder + "/" + url.lastPathComponent
                guard let s = Stamp(url.path), !s.isFolder, !s.isLink, s.size > 0, !protection.isKeptApart(path), !Planner.isPersonal(url.lastPathComponent), seen.insert(path).inserted else { continue }
                let v = try? url.resourceValues(forKeys: keys)
                found.append(Copy(path: path, stamp: s, added: v?.addedToDirectoryDate ?? v?.creationDate ?? .distantPast, isScanned: false))
            }
        }
        for s in Source.allCases where sources.contains(s) { add(s.folder(screenshots: book.screenshots)) }
        // "Documents/01 Courses" for a rule that files into "Documents/01 Courses/Mathematics".
        let subjects = Set((book.rules.filter(\.on).map(\.destination) + used).map { $0.split(separator: "/").prefix(2).joined(separator: "/") })
            .filter { $0.contains("/") && !$0.contains("{") && protection.whyClosed($0) == nil }
        let folders = Folders(home: home, protected: book.protected)
        var next = subjects.sorted(), i = 0
        while i < next.count, i < 20_000 {
            if stop() { return nil }
            add(next[i])
            next += folders.inside(next[i]).filter(\.opens).map(\.path)
            i += 1
        }
        return found
    }

    // MARK: Identical files

    /// Reads only files of the same size, first their ends, and all of them only if those agree.
    func identical(_ all: [Copy], _ plan: [Proposal], _ stop: () -> Bool) -> [CopyGroup]? {
        let proposals = Dictionary(plan.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var groups = Dictionary(grouping: all.filter { $0.size > 0 }, by: { $0.size }).values.filter { Self.worth($0) }
        for whole in [false, true] {
            var next: [[Copy]] = []
            for group in groups {
                var by: [Data: [Copy]] = [:]
                // Two names of one file share everything, and take no more room.
                var inodes: Set<Int64> = []
                for c in group where inodes.insert(c.stamp.inode).inserted {
                    if stop() { return nil }
                    let path = home.url(c.path).path
                    guard !Self.isElsewhere(path), let h = hashes.hash(path, c.stamp, whole: whole, stop: stop) else { continue }
                    // Changed while it was read: nothing can be said.
                    if Stamp(path)?.isUnchanged(since: c.stamp) == true { by[h, default: []].append(c) }
                }
                next += by.values.filter { Self.worth($0) }
            }
            groups = next
        }
        return groups.map { copies in
            let (best, why) = Self.keep(copies, proposals)
            return CopyGroup(kind: .identical, copies: [best] + copies.filter { $0 != best }.sorted { $0.path < $1.path }, why: why)
        }.sorted { ($0.recoverable, $1.id) > ($1.recoverable, $0.id) }
    }
    private static func worth(_ g: [Copy]) -> Bool { g.count > 1 && g.contains(where: \.isScanned) }

    /// The copy that is already in its place, then the one whose name says most, then the oldest.
    static func keep(_ copies: [Copy], _ plan: [String: Proposal]) -> (Copy, String) {
        func points(_ c: Copy) -> [Int] {
            let stem = Naming.split(c.name).stem
            let loose = Source.allCases.contains { c.folder == $0.folder(screenshots: Source.standardScreenshots) }
            return [c.isScanned || loose ? 0 : 1, Naming.isGeneric(stem) ? 0 : 1, original(stem) == nil ? 1 : 0, plan[c.path]?.destination != nil ? 1 : 0]
        }
        let ranked = copies.map { ($0, points($0)) }.sorted {
            $0.1 != $1.1 ? $1.1.lexicographicallyPrecedes($0.1) : ($0.0.added, $0.0.path) < ($1.0.added, $1.0.path)
        }
        let first = ranked[0].1, rest = ranked.dropFirst().map(\.1)
        let reasons = ["already in its folder", "clearer name", "original name", "a rule knows its place"]
        let i = first.indices.first { n in first[n] == 1 && rest.contains { $0[n] == 0 } }
        return (ranked[0].0, i.map { reasons[$0] } ?? "the oldest")
    }

    // MARK: Similar files

    /// "notes" for "notes (1)", "notes copy 2" and "notes - Copie". Nil if the name has no such ending.
    static func original(_ stem: String) -> String? {
        let ending = #"(?i)( ?\(\d{1,3}\)|[ _-]+(copy|copie)( \d{1,3})?)$"#
        var s = stem
        while let r = s.range(of: ending, options: .regularExpression), r.lowerBound > s.startIndex { s.removeSubrange(r) }
        s = s.trimmingCharacters(in: .whitespaces)
        return s == stem || s.isEmpty ? nil : s
    }

    /// One name downloaded several times, with contents that differ.
    private func repeated(_ all: [Copy]) -> [CopyGroup] {
        func key(_ c: Copy) -> String? {
            let (stem, ending) = Naming.split(c.name), base = Self.original(stem) ?? stem
            // Macs with two displays number their screenshots, and "document (3)" says nothing.
            return Naming.isGeneric(base) || Naming.isAutomatic(base) ? nil : Words.plain(base) + ending.lowercased()
        }
        return Dictionary(grouping: all.compactMap { c in key(c).map { ($0, c) } }, by: \.0).values.map { $0.map(\.1) }
            .filter { Self.worth($0) }
            .map { CopyGroup(kind: .similar("Same name, different content"), copies: $0.sorted { ($0.added, $0.path) > ($1.added, $1.path) }, why: "") }
            .sorted { $0.id < $1.id }
    }

    /// Pictures that look almost the same, each compared with the first of its group, so that small steps do not add up.
    private func alike(_ pictures: [(copy: Copy, look: [UInt8], ratio: Double)]) -> [CopyGroup] {
        var groups: [[(copy: Copy, look: [UInt8], ratio: Double)]] = []
        for p in pictures.sorted(by: { ($0.copy.added, $0.copy.path) < ($1.copy.added, $1.copy.path) }) {
            if let i = groups.firstIndex(where: { abs($0[0].ratio - p.ratio) < 0.02 && Self.isAlike($0[0].look, p.look) }) { groups[i].append(p) } else { groups.append([p]) }
        }
        return groups.filter { $0.count > 1 }.map { CopyGroup(kind: .similar("Look almost the same"), copies: $0.map(\.copy), why: "") }
    }
    static func isAlike(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        var total = 0, far = 0
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                for i in 0..<a.count {
                    let d = abs(Int(a[i]) - Int(b[i]))
                    total += d
                    if d > 24 { far += 1 }
                }
            }
        }
        return Double(total) / Double(a.count) < 1.5 && Double(far) / Double(a.count) < 0.005
    }

    // MARK: Empty, damaged and blank files

    /// Only in iCloud: opening it would download it.
    static func isElsewhere(_ path: String) -> Bool {
        var s = stat()
        return lstat(path, &s) != 0 || s.st_flags & UInt32(SF_DATALESS) != 0
    }

    private func examine(_ c: Copy) -> Look {
        let url = home.url(c.path), type = url.pathExtension.lowercased()
        if c.size == 0 { return Look(doubt: "Empty file") }
        if Self.isElsewhere(url.path) { return Look(isFinal: false) }
        guard let file = FileHandle(forReadingAtPath: url.path) else { return Look(doubt: "Cannot be read: macOS gives no access to it", isFinal: false) }
        defer { try? file.close() }
        func end(_ n: UInt64) -> Data {
            guard (try? file.seek(toOffset: UInt64(c.size) > n ? UInt64(c.size) - n : 0)) != nil else { return Data() }
            return (try? file.readToEnd()) ?? Data()
        }
        switch type {
        case "pdf":
            // One with a password is not damaged.
            guard let d = PDFDocument(url: url) else { return Look(doubt: "May be damaged: does not open as a PDF") }
            return Look(doubt: !d.isLocked && d.pageCount == 0 ? "May be damaged: no page in it" : nil)
        case "zip", "docx", "xlsx", "pptx", "odt", "ods", "odp", "epub", "jar":
            // Office files with a password are kept in another format.
            if (try? file.read(upToCount: 4)) == Data([0xD0, 0xCF, 0x11, 0xE0]) { return Look() }
            // The table of contents comes last, so a file that was cut has none.
            return Look(doubt: end(66_000).range(of: Data([0x50, 0x4B, 0x05, 0x06])) == nil ? "May be damaged: incomplete, or not a .\(type) file" : nil)
        case "mp4", "mov", "m4v", "m4a": return Look(doubt: Self.isWholeMovie(file, c.size) ? nil : "May be damaged: incomplete, or not a .\(type) file")
        case let t where Reader.imageTypes.contains(t): return picture(url, type: t, end: end(1 << 16))
        default: return Look()
        }
    }

    /// Follows the parts of the file, each of which says how long it is.
    private static func isWholeMovie(_ file: FileHandle, _ size: Int64) -> Bool {
        var at: UInt64 = 0, index = false, first = true
        while at < UInt64(size) {
            guard (try? file.seek(toOffset: at)) != nil, let head = try? file.read(upToCount: 16) else { return false }
            // A few closing zeros are allowed.
            guard head.count >= 8 else { return index }
            func number(_ r: Range<Int>) -> UInt64 { head[r].reduce(0) { $0 << 8 | UInt64($1) } }
            let name = String(decoding: head[4..<8], as: UTF8.self)
            if first, !["ftyp", "moov", "mdat", "wide", "free", "skip", "pnot"].contains(name) { return false }
            first = false
            if name == "moov" { index = true }
            var length = number(0..<4)
            if length == 1, head.count == 16 { length = number(8..<16) }
            if length == 0 { return index }   // To the end of the file.
            guard length >= 8, length <= UInt64(size) - at else { return false }
            at += length
        }
        return index
    }

    private func picture(_ url: URL, type: String, end: Data) -> Look {
        let damaged = "May be damaged: does not open as a picture"
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(source) > 0,
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0,
              let small = Self.thumbnail(source, 512) else { return Look(doubt: damaged) }
        // macOS shows what it can of a file that was cut, so the end is looked at too.
        let kind = CGImageSourceGetType(source) as String?
        let closing: Data? = kind == "public.png" ? Data("IEND".utf8) : kind == "public.jpeg" ? Data([0xFF, 0xD9]) : nil
        if let closing, end.range(of: closing) == nil { return Look(doubt: "May be damaged: the end is missing") }
        guard let pixels = Self.pixels(small, small.width, small.height) else { return Look() }
        if Self.plainColour(pixels) != nil, width * height <= 80_000_000,
           let full = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
           let every = Self.pixels(full, width, height), let colour = Self.plainColour(every) {
            // Every pixel was looked at, so that nothing small is missed.
            return Look(doubt: colour)
        }
        return Look(grey: Self.grey(small), ratio: Double(width) / Double(height))
    }

    private static func thumbnail(_ source: CGImageSource, _ size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: size,
                                                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCache: false] as CFDictionary)
    }
    private static func pixels(_ image: CGImage, _ width: Int, _ height: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? data : nil
    }
    /// What there is to say if every pixel is the same, within what compression changes.
    private static func plainColour(_ p: [UInt8]) -> String? {
        var low = [UInt8](repeating: 255, count: 4), high = [UInt8](repeating: 0, count: 4)
        let same = p.withUnsafeBufferPointer { p -> Bool in
            var i = 0
            while i < p.count {
                for k in 0..<4 { low[k] = min(low[k], p[i + k]); high[k] = max(high[k], p[i + k]) }
                if i % 4096 == 0, (0..<4).contains(where: { high[$0] - low[$0] > 3 }) { return false }
                i += 4
            }
            return (0..<4).allSatisfy { high[$0] - low[$0] <= 3 }
        }
        guard same else { return nil }
        if high[3] <= 3 { return "Entirely transparent" }
        if high[0] <= 5, high[1] <= 5, high[2] <= 5 { return "Entirely black" }
        return low[0] >= 250 && low[1] >= 250 && low[2] >= 250 ? "Entirely white" : "One plain colour"
    }
    private static func grey(_ image: CGImage) -> [UInt8]? {
        let side = 96
        var data = [UInt8](repeating: 0, count: side * side)
        let ok = data.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? data : nil
    }
}
