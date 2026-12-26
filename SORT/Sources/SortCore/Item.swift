import CoreServices
import Foundation

/// The folder everything is relative to: the user's, or a test's.
public struct Home: Sendable {
    public let url: URL
    public init(_ url: URL) { self.url = URL(fileURLWithPath: Self.real(url.path) ?? url.path, isDirectory: true) }

    /// The Bin can be elsewhere, so a full path stays as it is.
    public func url(_ path: String) -> URL {
        path.isEmpty ? url : path.hasPrefix("/") ? URL(fileURLWithPath: path) : url.appendingPathComponent(path)
    }

    /// "Documents/01 Courses", or nil outside the home folder.
    public func path(_ other: URL) -> String? {
        let base = url.path, full = Self.real(other.path) ?? other.standardizedFileURL.path
        if full == base { return "" }
        return full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : nil
    }

    static func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
    /// "Documents / 01 Courses"
    public static func spoken(_ path: String) -> String { path.split(separator: "/").joined(separator: " / ") }
}

public enum Source: String, CaseIterable, Codable, Sendable {
    case downloads, desktop, screenshots, documents
    /// Ticked until the user chooses. Documents is organised already, but for what lies loose in it.
    public static let standard: Set<Source> = [.downloads, .desktop, .screenshots]
    public var title: String { rawValue.capitalized }
    /// Where macOS puts screenshots on this Mac.
    public static let standardScreenshots = screenshots(
        at: UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), home: Home(FileManager.default.homeDirectoryForCurrentUser))
    /// The Desktop, unless another folder in the home folder was chosen.
    static func screenshots(at location: String?, home: Home) -> String {
        guard let location, !location.isEmpty else { return "Desktop" }
        let full = location.hasPrefix("~/") ? home.url(String(location.dropFirst(2))) : URL(fileURLWithPath: location)
        return home.path(full).flatMap { $0.isEmpty ? nil : $0 } ?? "Desktop"
    }
    public func folder(screenshots: String) -> String {
        switch self {
        case .downloads: return "Downloads"
        case .desktop: return "Desktop"
        case .screenshots: return screenshots
        case .documents: return "Documents"
        }
    }
}

public enum Scope: String, CaseIterable, Sendable {
    case today, week, month, all
    public var title: String {
        switch self {
        case .today: return "Today"
        case .week: return "Last 7 days"
        case .month: return "Last 30 days"
        case .all: return "All unorganised files"
        }
    }
    /// Whole days, today included.
    func start(_ now: Date, _ calendar: Calendar) -> Date {
        let days: Int
        switch self {
        case .today: days = 0
        case .week: days = 6
        case .month: days = 29
        case .all: return .distantPast
        }
        return calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))!
    }
}

/// Which file this is, and whether it is still as it was.
public struct Stamp: Equatable, Sendable {
    public let device: Int64, inode: Int64, size: Int64, modified: Int64
    public let isFolder: Bool, isLink: Bool

    public init(device: Int64, inode: Int64, size: Int64, modified: Int64, isFolder: Bool, isLink: Bool = false) {
        self.device = device; self.inode = inode; self.size = size; self.modified = modified
        self.isFolder = isFolder; self.isLink = isLink
    }
    public init?(_ path: String) {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
        self.init(device: Int64(s.st_dev), inode: Int64(bitPattern: s.st_ino), size: Int64(s.st_size),
                  modified: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec),
                  isFolder: s.st_mode & S_IFMT == S_IFDIR, isLink: s.st_mode & S_IFMT == S_IFLNK)
    }
    func isSameFile(as o: Stamp) -> Bool { device == o.device && inode == o.inode && isFolder == o.isFolder }
    /// A folder's own size and date say nothing about what is inside it.
    func isUnchanged(since o: Stamp) -> Bool { isSameFile(as: o) && (isFolder || (size == o.size && modified == o.modified)) }
}

public struct Item: Sendable {
    public let source: Source
    /// From the home folder: "Downloads/notes.pdf"
    public let path: String
    public let added: Date, created: Date
    /// Addresses it was downloaded from, as macOS recorded them.
    public let origins: [String]
    public let creator: String?
    /// The title its author gave it, if Spotlight already knows.
    public let title: String?
    public let stamp: Stamp

    public init(source: Source, path: String, added: Date, created: Date, origins: [String], creator: String?,
                title: String? = nil, stamp: Stamp) {
        self.source = source; self.path = path; self.added = added; self.created = created
        self.origins = origins; self.creator = creator; self.title = title; self.stamp = stamp
    }
    public var name: String { (path as NSString).lastPathComponent }
    public var type: String { stamp.isFolder ? "" : (name as NSString).pathExtension.lowercased() }
}

/// Looks at the top level of the chosen folders. It never writes and never opens a document.
public struct Scanner {
    public struct Result {
        public var items: [Item] = []
        /// Folders that could not be read, in words.
        public var problems: [String] = []
    }
    let home: Home
    let screenshots: String
    public init(home: Home, screenshots: String) { self.home = home; self.screenshots = screenshots }

    static let unfinished: Set<String> = ["crdownload", "download", "part", "partial", "opdownload", "aria2"]

    public func scan(_ sources: Set<Source>, _ scope: Scope, now: Date = Date(), calendar: Calendar = .current) -> Result {
        var result = Result(), seen: Set<String> = []
        let start = scope.start(now, calendar)
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .isPackageKey]
        for source in Source.allCases where sources.contains(source) {
            let folder = source.folder(screenshots: screenshots)
            guard seen.insert(folder).inserted else { continue }
            let urls: [URL]
            do {
                urls = try FileManager.default.contentsOfDirectory(
                    at: home.url(folder), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            } catch {
                let e = error as NSError
                result.problems.append(e.code == NSFileReadNoSuchFileError
                    ? "\(Home.spoken(folder)) does not exist."
                    : "\(Home.spoken(folder)) could not be read. Allow SORT in System Settings, under Privacy & Security > Files and Folders.")
                continue
            }
            for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                guard let stamp = Stamp(url.path) else { continue }
                let values = try? url.resourceValues(forKeys: keys)
                // In Documents only plain files: its folders, and what macOS shows as one file, stay as they are.
                if stamp.isFolder, source == .documents { continue }
                // Folders are only looked at on the Desktop, which should end up clear.
                if stamp.isFolder, values?.isPackage != true, source != .desktop { continue }
                if stamp.isLink && source != .desktop { continue }
                if Self.unfinished.contains(url.pathExtension.lowercased()) { continue }
                let created = values?.creationDate ?? Date(timeIntervalSince1970: Double(stamp.modified) / 1e9)
                let added = values?.addedToDirectoryDate ?? created
                guard added >= start else { continue }
                let known = Self.metadata(url)
                result.items.append(Item(source: source, path: folder + "/" + url.lastPathComponent, added: added, created: created,
                                         origins: Self.origins(url.path), creator: known.creator, title: known.title, stamp: stamp))
            }
        }
        return result
    }

    static func origins(_ path: String) -> [String] {
        let key = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(path, key, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0, size < 1_000_000 else { return [] }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, key, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read == size, let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return [] }
        return list.filter { !$0.isEmpty }
    }

    /// What Spotlight already knows about the document.
    static func metadata(_ url: URL) -> (creator: String?, title: String?) {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return (nil, nil) }
        return (MDItemCopyAttribute(item, kMDItemCreator) as? String, MDItemCopyAttribute(item, kMDItemTitle) as? String)
    }
}
