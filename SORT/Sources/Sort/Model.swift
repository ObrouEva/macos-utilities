import AppKit
import ServiceManagement
import SortCore

/// Select, scan, preview, approve, done. Files move in `approve` and `undo` only.
@MainActor final class Model: ObservableObject {
    enum Screen { case select, preview, done, settings }

    @Published private(set) var screen = Screen.select
    @Published private(set) var busy: String?
    @Published var message: String?

    @Published var sources: Set<Source> { didSet { save("sources", sources.map(\.rawValue).sorted().joined(separator: ",")) } }
    @Published var scope: Scope { didSet { save("scope", scope.rawValue) } }
    @Published var proposals: [Proposal] = [] { didSet { problems = Proposal.problems(proposals, home) } }
    /// Why a ticked change cannot be made, by file.
    @Published private(set) var problems: [String: String] = [:]
    /// Duplicates, similar files and doubts, as found by the last scan.
    @Published var findings = Findings()
    var identicalPaths: Set<String> = [], similarPaths: Set<String> = []
    /// The copy the user would rather keep, by group.
    @Published var keepers: [String: String] = [:]
    @Published var collapsed: Set<Section> = []
    @Published var selection: Set<String> = []
    /// Where a range of selected files starts, and the row the keyboard is on.
    var anchor: String?
    var focus: String?
    /// Where the arrow keys went, to bring it into view. A click never scrolls.
    @Published var stepped: String?
    var onQuickLook: () -> Void = {}
    private let hashes = Hashes()
    @Published private(set) var batch: Batch?
    @Published private(set) var undone = false
    @Published private(set) var suggestion: Learning.Suggestion?

    @Published private(set) var book = RuleBook.standard
    @Published private(set) var history: [Batch] = []
    @Published private(set) var shortcutLabel = ""
    @Published private(set) var recording = false
    @Published private(set) var opensAtLogin = false

    let home: Home, directory: URL
    var hotKey: HotKey! { didSet { shortcutLabel = hotKey.current.label } }
    var onLeave: () -> Void = {}
    var onShortcut: () -> Void = {}
    private let store: Store, mover: Mover, learning: Learning
    private var before = Screen.select
    private var rulesURL: URL { directory.appendingPathComponent("rules.json") }

    init(home: Home, directory: URL) throws {
        self.home = home; self.directory = directory
        store = try Store(directory: directory)
        mover = try Mover(home: home, store: store)
        learning = Learning(store: store)
        let saved = try store.meta("sources")
        sources = saved.map { Set($0.split(separator: ",").compactMap { Source(rawValue: String($0)) }) } ?? Source.standard
        scope = try store.meta("scope").flatMap(Scope.init) ?? .today
        loadRules()
    }

    // MARK: Select

    func exists(_ source: Source) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: home.url(source.folder(screenshots: book.screenshots)).path, isDirectory: &folder) && folder.boolValue
    }
    var canScan: Bool { busy == nil && sources.contains(where: exists) }

    func scan() {
        guard canScan, loadRules() else { return }
        let home = home, book = book, scope = scope, sources = sources.filter(exists)
        let stop = Stop(), reader = book.readDocuments || book.readImages ? Reader(home: home, book: book) : nil
        let hashes = hashes, used = usedFolders
        reading = stop
        work("Scanning…") {
            let found = Scanner(home: home, screenshots: book.screenshots).scan(sources, scope)
            let plan = Planner(home: home, book: book).plan(found.items, reader: reader) { done, all in
                DispatchQueue.main.async { if self.reading === stop, !stop.isSet { self.busy = "Reading \(done + 1) of \(all) · Cancel" } }
                return !stop.isSet
            }
            guard let plan, book.compare, !stop.isSet else { return (stop.isSet ? nil : plan, Findings(), found.problems) }
            let findings = Inspector(home: home, book: book, used: used, hashes: hashes).inspect(plan, sources: sources, stop: { stop.isSet }) { done, all in
                DispatchQueue.main.async { if self.reading === stop, !stop.isSet { self.busy = "Comparing \(done + 1) of \(all) · Cancel" } }
            }
            return (findings == nil ? nil : plan, findings ?? Findings(), found.problems)
        } then: { [self] (plan: [Proposal]?, found: Findings, problems: [String]) in
            reading = nil
            guard let plan else { return }
            clearSelection()
            proposals = plan
            apply(found)
            message = problems.isEmpty ? nil : problems.joined(separator: " ")
            screen = .preview
        }
    }

    /// The scan can be left at any time; it has changed nothing.
    var canCancel: Bool { reading != nil }
    func cancelScan() {
        reading?.set()
        busy = "Cancelling…"
    }
    private final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func set() { lock.lock(); on = true; lock.unlock() }
    }
    private var reading: Stop?

    // MARK: Preview

    struct Group: Identifiable { let destination: String; let ids: [String]; var id: String { destination } }
    var groups: [Group] {
        Dictionary(grouping: proposals.filter { section($0) == nil }, by: { $0.destination! })
            .map { Group(destination: $0.key, ids: $0.value.map(\.id)) }
            .sorted { $0.destination.localizedStandardCompare($1.destination) == .orderedAscending }
    }
    var moving: Int { proposals.filter(\.isMoving).count }
    var renaming: Int { proposals.filter(\.isRenaming).count }
    var binning: Int { proposals.filter(\.isBinning).count }
    var canApprove: Bool { moving + renaming + binning > 0 && problems.isEmpty && busy == nil }
    /// "4 movements, 2 new names, 1 to Bin"
    var approval: String {
        [moving > 0 || renaming + binning == 0 ? count(moving, "movement") : nil, renaming > 0 ? count(renaming, "new name") : nil,
         binning > 0 ? "\(binning) to Bin" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    func proposal(_ id: String) -> Proposal? { proposals.first { $0.id == id } }
    func include(_ ids: [String], _ on: Bool) {
        let ids = Set(ids)
        for i in proposals.indices where ids.contains(proposals[i].id) { proposals[i].included = on }
    }
    /// Stages it for the Bin, or takes it off again.
    func bin(_ ids: [String], _ on: Bool) {
        message = nil
        let ids = Set(ids)
        for i in proposals.indices where ids.contains(proposals[i].id) { proposals[i].bin(on) }
    }
    func rename(_ id: String, to stem: String) {
        guard let i = proposals.firstIndex(where: { $0.id == id }) else { return }
        proposals[i].rename(stem)
    }
    func keepName(_ id: String, _ keep: Bool) {
        guard let i = proposals.firstIndex(where: { $0.id == id }) else { return }
        proposals[i].renamed = !keep
    }
    /// Nil leaves the files untouched.
    func choose(_ folder: String?, for ids: [String]) {
        message = nil
        if let folder, let why = Protection(home: home, named: book.protected).whyClosed(folder) { return message = why + "." }
        let ids = Set(ids)
        for i in proposals.indices where ids.contains(proposals[i].id) { proposals[i].choose(folder) }
        if let folder { picked = [folder] + picked.filter { $0 != folder } }
    }
    /// The last destinations of approved movements, and those picked since.
    var recentFolders: [String] {
        let allowed = Protection(home: home, named: book.protected)
        var recent: [String] = []
        for folder in picked + usedFolders where recent.count < 4 && !recent.contains(folder) && allowed.whyClosed(folder) == nil { recent.append(folder) }
        return recent
    }
    private var picked: [String] = []
    /// Destinations of approved movements, the latest first.
    private var usedFolders: [String] {
        ((try? store.batches()) ?? []).flatMap { b in b.organised.filter(\.isMoving).map { ($0.to as NSString).deletingLastPathComponent } }
    }
    /// Folders worth offering first for one file.
    func suggestions(_ file: Proposal?) -> [String] {
        let review = file?.item.source == .desktop && !book.review.isEmpty ? book.review : nil
        let allowed = Protection(home: home, named: book.protected)
        return [file?.first, file?.suggestion, review].compactMap { $0 }.filter { $0 != file?.destination && allowed.whyClosed($0) == nil }
    }
    func pickFolder(from start: String? = nil, _ then: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = home.url(start.flatMap { FileManager.default.fileExists(atPath: home.url($0).path) ? $0 : nil } ?? "Documents")
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            if let path = home.path(url) { then(path) } else { message = "Choose a folder inside your home folder." }
        }
    }
    func reveal(_ id: String) { NSWorkspace.shared.activateFileViewerSelecting([home.url(id)]) }

    func back() {
        message = nil
        clearSelection()
        proposals = []
        apply(Findings())
        screen = .select
    }

    /// The only way to move files. The user pressed Approve.
    func approve() {
        guard screen == .preview, canApprove else { return }
        let plan = proposals, named = book.protected, mover = mover
        message = nil
        work("Organising…") { try mover.organise(plan, protected: named) } then: { [self] (result: Batch) in
            batch = result
            undone = false
            attempt { try saveRules(learning.record(plan, result, book)) }
            suggestion = attempt { try learning.suggestion(book) } ?? nil
            screen = .done
        }
    }

    // MARK: Done

    var remaining: Int {
        let done = Set(batch?.organised.map(\.from) ?? [])
        return proposals.filter { $0.destination == nil && $0.status != .protected && !done.contains($0.id) }.count
    }
    func addSuggestion() {
        guard let s = suggestion else { return }
        var new = book
        if let i = new.rules.firstIndex(where: { $0.id == s.rule.id }) { new.rules[i] = s.rule } else { new.rules.append(s.rule) }
        if attempt({ try saveRules(new) }) != nil { suggestion = nil }
    }
    func declineSuggestion() {
        guard let s = suggestion else { return }
        attempt { try learning.decline(s) }
        suggestion = nil
    }
    func undo(_ id: Int64) {
        guard busy == nil else { return }
        let mover = mover
        message = nil
        work("Undoing…") { try mover.undo(id) } then: { [self] (result: Batch) in
            attempt { try saveRules(learning.undone(result, book)) }
            if batch?.id == id {
                batch = result
                undone = true
                suggestion = nil
            }
            loadHistory()
        }
    }
    func finish() {
        batch = nil
        suggestion = nil
        back()
        onLeave()
    }

    // MARK: Settings

    func openSettings() {
        guard busy == nil, screen != .settings else { return }
        before = screen
        message = hotKey?.problem
        loadRules()
        loadHistory()
        opensAtLogin = SMAppService.mainApp.status == .enabled
        screen = .settings
    }
    func closeSettings() {
        stopRecording()
        message = nil
        screen = before
    }
    private func loadHistory() { history = attempt { try store.batches() } ?? history }

    /// Keeps the file as it is if it cannot be read, and says so.
    @discardableResult private func loadRules() -> Bool {
        do {
            book = try RuleBook.load(rulesURL)
            return true
        } catch {
            message = "rules.json could not be read, so nothing was scanned. Correct it, or remove it to start again."
            return false
        }
    }
    private func saveRules(_ new: RuleBook) throws {
        guard new != book else { return }
        try new.save(rulesURL)
        book = new
    }
    private func changeRules(_ change: (inout RuleBook) -> Void) {
        guard loadRules() else { return }
        var new = book
        change(&new)
        attempt { try saveRules(new) }
    }
    func setRule(_ rule: Rule) -> Bool {
        if rule.words.isEmpty && rule.origins.isEmpty && rule.types.isEmpty && rule.creators.isEmpty {
            message = "A rule needs at least one condition."
            return false
        }
        let folder = rule.destination.replacingOccurrences(of: "{month}", with: "2000-01")
        if let why = Protection(home: home, named: book.protected).whyClosed(folder) {
            message = why + "."
            return false
        }
        message = nil
        changeRules { b in
            if let i = b.rules.firstIndex(where: { $0.id == rule.id }) { b.rules[i] = rule } else { b.rules.append(rule) }
        }
        return true
    }
    func switchRule(_ id: String, _ on: Bool) {
        changeRules { b in
            guard let i = b.rules.firstIndex(where: { $0.id == id }) else { return }
            b.rules[i].on = on
            b.rules[i].corrections = 0
        }
    }
    func removeRule(_ id: String) { changeRules { $0.rules.removeAll { $0.id == id } } }
    func toggleDocuments() { changeRules { $0.readDocuments.toggle() } }
    func toggleCompare() { changeRules { $0.compare.toggle() } }
    func toggleImages() { changeRules { $0.readImages.toggle() } }
    func pickScreenshots() { pickFolder { [self] folder in changeRules { $0.screenshots = folder } } }
    func showData() {
        if !FileManager.default.fileExists(atPath: rulesURL.path) { attempt { try book.save(rulesURL) } }
        NSWorkspace.shared.activateFileViewerSelecting([rulesURL])
    }

    func toggleRecording() {
        if recording { return stopRecording() }
        message = "Type a shortcut."
        recording = true
        hotKey.pause()
    }
    func stopRecording() {
        guard recording else { return }
        recording = false
        message = nil
        hotKey.resume()
    }
    func record(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        guard let new = Shortcut(event: event) else {
            if event.keyCode == 53 { stopRecording() } else { message = "Include ⌃, ⌥ or ⌘." }
            return
        }
        stopRecording()
        message = hotKey.change(to: new)
        if message == nil { save("shortcut", new.stored) }
        shortcutLabel = hotKey.current.label
        onShortcut()
    }
    var savedShortcut: Shortcut? { Shortcut(stored: (try? store.meta("shortcut")) ?? nil) }

    func toggleLogin() {
        message = nil
        let service = SMAppService.mainApp
        attempt { if service.status == .enabled { try service.unregister() } else { try service.register() } }
        if service.status == .requiresApproval { message = "Allow SORT in System Settings, under General > Login Items." }
        opensAtLogin = service.status == .enabled
    }

    // MARK: Work

    private func save(_ key: String, _ value: String) { attempt { try store.setMeta(key, value) } }
    @discardableResult private func attempt<T>(_ body: () throws -> T) -> T? {
        do { return try body() } catch {
            message = error.localizedDescription
            return nil
        }
    }
    private func work<T>(_ title: String, _ body: @escaping () throws -> T, then: @escaping (T) -> Void) {
        busy = title
        DispatchQueue.global(qos: .userInitiated).async { [mover] in
            let result = Result { try body() }
            DispatchQueue.main.async { [self] in
                busy = nil
                switch result {
                case .success(let value): then(value)
                case .failure(let error):
                    // What was done is on disk; the history shows it.
                    try? mover.recover()
                    message = "SORT stopped: \(error.localizedDescription) What had already moved is in the history."
                }
            }
        }
    }
}
