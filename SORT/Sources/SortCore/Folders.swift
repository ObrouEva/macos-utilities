import Foundation

/// A folder on the disk, as a possible destination.
public struct Folder: Equatable, Sendable {
    /// From the home folder.
    public let path: String
    /// Why nothing may be moved into it, or nil.
    public let closed: String?
    /// Whether what is inside may be looked at.
    public let opens: Bool
    public init(path: String, closed: String?, opens: Bool) { self.path = path; self.closed = closed; self.opens = opens }
    public var name: String { (path as NSString).lastPathComponent }
}

/// The folders as they are now. Each is read only when it is opened.
public struct Folders: Sendable {
    let home: Home, protection: Protection
    public init(home: Home, protected: [String]) {
        self.home = home
        protection = Protection(home: home, named: protected)
    }
    /// macOS asks before these are read, so that waits until they are opened.
    private static let asked: Set<String> = ["documents", "downloads", "desktop", "pictures", "movies", "music"]

    /// The folders of the home folder that lead somewhere.
    public func top() -> [Folder] { inside("").filter(\.opens) }

    /// Protected folders are listed, closed, and never entered.
    public func inside(_ parent: String) -> [Folder] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: home.url(parent), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return urls.filter {
            guard let v = try? $0.resourceValues(forKeys: keys) else { return false }
            return v.isDirectory == true && v.isPackage != true && v.isSymbolicLink != true
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        .map { url in
            let path = (parent.isEmpty ? "" : parent + "/") + url.lastPathComponent
            // Not a destination itself, but its folders can be.
            if path.lowercased() == "downloads" { return Folder(path: path, closed: protection.whyNameClosed(path), opens: true) }
            let known = parent.isEmpty && Self.asked.contains(path.lowercased())
            let why = protection.whyNameClosed(path) ?? (known ? nil : protection.whyLevelClosed(path))
            return Folder(path: path, closed: why, opens: why == nil)
        }
    }

    /// Every possible destination, for searching. Nil if it was stopped.
    public func all(limit: Int = 20_000, stop: () -> Bool = { false }) -> [Folder]? {
        var found: [Folder] = [], next = top(), i = 0
        while i < next.count, i < limit {
            if stop() { return nil }
            let f = next[i]
            i += 1
            if f.closed == nil { found.append(f) }
            next += inside(f.path).filter(\.opens)
        }
        return found
    }

    /// Each word has to be somewhere in the path, and one of them in the name.
    public static func search(_ text: String, in all: [Folder], limit: Int = 50) -> [Folder] {
        let words = Words.plain(text).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        func rank(_ f: Folder) -> Int? {
            let name = Words.plain(f.name), path = Words.plain(f.path)
            guard words.allSatisfy({ path.contains($0) }), words.contains(where: { name.contains($0) }) else { return nil }
            return name.hasPrefix(" " + words[0]) ? 0 : name.contains(" " + words[0]) ? 1 : 2
        }
        return all.compactMap { f in rank(f).map { ($0, f.path.count, f) } }.sorted { ($0.0, $0.1, $0.2.path) < ($1.0, $1.1, $1.2.path) }.prefix(limit).map(\.2)
    }
}
