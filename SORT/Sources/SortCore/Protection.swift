import Foundation

/// What SORT must leave alone, whatever a rule or a click says.
public struct Protection: Sendable {
    let home: Home
    let named: [String]
    public init(home: Home, named: [String]) {
        self.home = home
        self.named = named.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() }.filter { !$0.isEmpty }
    }

    static let markers: Set<String> = [
        ".git", ".hg", ".svn", ".github", ".gitignore", ".obsidian", ".venv", "venv", "node_modules", ".vscode", ".idea", ".env",
        "package.swift", "package.json", "cargo.toml", "pyproject.toml", "requirements.txt", "go.mod", "gemfile", "pom.xml",
        "build.gradle", "makefile", "cmakelists.txt", "dockerfile", "docker-compose.yml", "pyvenv.cfg",
    ]
    static let markerTypes: Set<String> = ["xcodeproj", "xcworkspace", "photoslibrary", "fcpbundle", "logicx", "band"]
    public static let databases: Set<String> = ["db", "sqlite", "sqlite3", "sqlitedb", "realm", "db-wal", "db-shm"]
    static let closed: Set<String> = ["library", "applications", "projects"]

    private static func marks(_ name: String) -> Bool {
        let type = (name as NSString).pathExtension.lowercased()
        return markers.contains(name.lowercased()) || markerTypes.contains(type) || databases.contains(type)
    }
    private func isNamed(_ path: String) -> Bool {
        let p = path.lowercased()
        return named.contains { p == $0 || p.hasPrefix($0 + "/") }
    }

    /// Files that are not even compared: named folders, _to_delete, and databases.
    func isKeptApart(_ path: String) -> Bool {
        isNamed(path) || path.lowercased().split(separator: "/").contains("_to_delete")
            || Self.databases.contains((path as NSString).pathExtension.lowercased())
    }

    /// Why this item may not be moved, or nil.
    public func whyKept(_ item: Item) -> String? {
        // Documents may itself be a project or a vault. Then its loose files belong to it.
        if item.source == .documents, (try? FileManager.default.contentsOfDirectory(atPath: home.url("Documents").path))?
            .contains(where: { Self.marks($0) && !Self.databases.contains(($0 as NSString).pathExtension.lowercased()) }) != false { return "Part of a project" }
        if isNamed(item.path) || item.name.lowercased() == "_to_delete" { return "Protected" }
        if item.stamp.isLink { return "A link to something else" }
        if Self.databases.contains(item.type) { return "May belong to an application" }
        guard item.stamp.isFolder else { return nil }
        if Self.marks(item.name) { return "Contains a project" }
        // A folder that cannot be checked to the end is treated as protected.
        var left = 20_000, unreadable = false
        let walk = FileManager.default.enumerator(at: home.url(item.path), includingPropertiesForKeys: nil, options: [],
                                                  errorHandler: { _, _ in unreadable = true; return false })
        while let url = walk?.nextObject() as? URL {
            if Self.marks(url.lastPathComponent) { return "Contains a project" }
            left -= 1
            if left == 0 { return "Too large to check" }
        }
        return walk == nil || unreadable ? "Could not be checked" : nil
    }

    /// Why nothing may be moved into this folder, or nil. It need not exist yet.
    public func whyClosed(_ destination: String) -> String? {
        if let why = whyNameClosed(destination) { return why }
        // The folder, or a folder around it, may be a link elsewhere or a project.
        let parts = destination.split(separator: "/").map(String.init)
        for i in parts.indices {
            let path = parts[...i].joined(separator: "/")
            // Subject folders are the user's to create; SORT only adds folders inside them.
            guard Stamp(home.url(path).path) != nil else {
                return i < min(2, parts.count - 1) || parts.count == 1 ? "\(Home.spoken(path)) does not exist yet" : nil
            }
            if let why = whyLevelClosed(path) { return why }
        }
        return nil
    }

    /// What the path alone rules out, without looking at the disk.
    func whyNameClosed(_ destination: String) -> String? {
        let parts = destination.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let lower = parts.map { $0.lowercased() }
        let shown = Home.spoken(destination)
        guard !destination.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return "Not a folder in your home folder" }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "\(shown) is hidden" }
        if Self.closed.contains(lower[0]) || lower.contains("_to_delete") || isNamed(destination) { return "\(shown) is protected" }
        if lower[0] == "desktop" { return "The Desktop stays clear" }
        return lower == ["downloads"] ? "Downloads is not a destination" : nil
    }

    /// What this one folder rules out, whatever is around it.
    func whyLevelClosed(_ path: String) -> String? {
        let url = home.url(path), shown = Home.spoken(path)
        guard let stamp = Stamp(url.path) else { return "\(shown) does not exist yet" }
        if stamp.isLink { return "\(shown) goes through a link" }
        guard stamp.isFolder else { return "\(shown) is not a folder" }
        if ["app", "bundle", "framework"].contains(url.pathExtension.lowercased()) { return "\(shown) is protected" }
        guard let inside = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return "\(shown) could not be read" }
        return inside.contains(where: Self.marks) ? "\(shown) contains a project" : nil
    }
}
