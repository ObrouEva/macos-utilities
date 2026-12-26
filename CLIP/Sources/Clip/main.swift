import AppKit
import ClipCore

/// Lives in the menu bar and watches the clipboard. Its windows come and go.
final class ClipApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store: Store
    private let board: NSPasteboard.Name
    private var monitor: Monitor!
    private var shortcuts: Shortcuts!
    private var history: HistoryWindow!
    private var settings: SettingsWindow!
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var resumeTimer: Timer?, expiryTimer: Timer?
    /// Why the last copy was not kept. Gone with the next one that is.
    private var notice = ""
    private var isFull = false
    private var activity: NSObjectProtocol?, ending: DispatchSourceSignal?

    init(store: Store, board: NSPasteboard.Name) {
        self.store = store
        self.board = board
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UtilityPanel.trackActiveApp()
        NSApp.mainMenu = mainMenu()
        monitor = Monitor(store: store, board: board) { [weak self] event in DispatchQueue.main.async { self?.happened(event) } }
        let apps: Exclusions
        do { apps = try Exclusions(store: store) { [unowned self] in monitor.exclude($0) } } catch { return fail(error) }

        let paster = Paster(store: store, board: board) { apps.list.contains($0) }
        history = HistoryWindow(store: store, onCopy: { [unowned self] in try copy($0, plain: $1) }, onCopyText: { [unowned self] in try copyText($0) }, paster: paster, onSettings: { [unowned self] in settings.open() },
                                onResume: { [unowned self] in pause(nil) }, onChange: { [unowned self] in changed() })
        var saved: [Shortcuts.Role: Shortcut] = [:]
        for role in Shortcuts.Role.allCases { saved[role] = Shortcut(stored: (try? store.meta(role.storageKey)) ?? nil) }
        shortcuts = Shortcuts(saved) { [unowned self] role in
            switch role {
            case .history: history.toggle(footer)
            case .pause: togglePause()
            }
        }
        settings = SettingsWindow(store: store, shortcuts: shortcuts, apps: apps, paster: paster, onShortcut: {}, onChange: { [unowned self] in changed(); history.refresh() },
                                  onClear: { [unowned self] in clearHistory() }, onHandOver: { [unowned self] in
                                      // The next copy goes on where this one was.
                                      try? store.setMeta("reopen", "settings")
                                      NSApp.terminate(nil)
                                  })

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.delegate = self
        // A click opens or closes the sidebar, a right-click the menu.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(iconClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let center = NSWorkspace.shared.notificationCenter
        monitor.cameToFront(NSWorkspace.shared.frontmostApplication.flatMap(Exclusions.id))
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [unowned self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let app, app != .current { monitor.cameToFront(Exclusions.id(app)) }
        }
        // Allowed or not in System Settings, a moment ago.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [unowned self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.changed() }
        }
        // Time passed while asleep: a pause may be over, items may have expired.
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [unowned self] _ in
            readPause()
            expire()
        }
        expiryTimer = .scheduledTimer(withTimeInterval: 3600, repeats: true) { [unowned self] _ in expire() }
        expiryTimer?.tolerance = 300
        readPause()
        changed()
        monitor.start()
        // Without a window in view, macOS would slow the timer down. The Mac can still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching the clipboard")
        // Ending CLIP from the outside is as good as Quit. Only a crash is not.
        signal(SIGTERM, SIG_IGN)
        ending = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        ending?.setEventHandler { NSApp.terminate(nil) }
        ending?.resume()
        if (try? store.meta("reopen")) == "settings" {
            try? store.setMeta("reopen", nil)
            settings.open()
        }
        // A shortcut that silently does nothing would be worse than a window.
        if !shortcuts.problems.isEmpty { settings.open() }
    }

    /// Opening the application again, from Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        history.open(footer)
        return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        try? store.purge()
        store.takeBackAll()
        Restarts.forget(store.directory)
    }

    private func fail(_ error: Error) {
        Notice.show("CLIP could not start: \(error.localizedDescription)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
    }

    // MARK: Copying

    private func copy(_ entries: [Entry], plain: Bool) throws {
        let pictures = entries.filter { $0.kind == .image }
        var content: [[Format]]
        if entries.count == 1 {
            content = try store.content(entries[0].id)
            let words = plain ? Words.plain(content) : ""
            // A picture has no plain version.
            if !Words.isBlank(words) { content = [[Format(Format.plain, Data(words.utf8))]] }
        } else {
            // Most apps paste only the first of several, so all the text is in the first.
            let all = plain && pictures.count < entries.count ? entries.filter { $0.kind != .image } : entries
            let whole = Combined(try all.map { try store.part($0.id, isPicture: $0.kind == .image) })
            content = plain && pictures.count < entries.count ? [[Format(Format.plain, Data(whole.plain.utf8))]]
                : (pictures.count < entries.count ? [whole.formats] : []) + (try pictures.flatMap { try store.content($0.id) })
            if !pictures.isEmpty, content.count > 1 { Notice.show("Some apps paste only a part of this. Dragging keeps it together.", for: 3) }
        }
        try put(content)
        // The first of them ends on top.
        for e in entries.reversed() { try store.use(e.id) }
    }
    /// The history stays as it is: this is one step of a transfer.
    private func copyText(_ entries: [Entry]) throws -> String {
        let whole = Combined(try entries.map { try store.part($0.id, isPicture: false) })
        try put(entries.count == 1 ? store.content(entries[0].id) : [whole.formats])
        return whole.plain
    }
    private func put(_ content: [[Format]]) throws {
        guard monitor.put(content) else { throw NSError(domain: "CLIP", code: 1, userInfo: [NSLocalizedDescriptionKey: "macOS refused it."]) }
    }

    private func happened(_ event: Monitor.Event) {
        let was = notice
        switch event {
        case .kept: notice = ""
        case .secret(let what): notice = "Last copy not kept: it looks like \(what)."
        case .excluded: notice = "Last copy not kept: excluded app."
        case .concealed: notice = "Last copy not kept: marked as private."
        case .unsupported: notice = "Last copy not kept: unsupported format."
        case .tooLarge: notice = "Last copy not kept: it is too large."
        case .busy: notice = "Last copy not kept: other apps are not answering."
        case .denied: notice = "macOS does not let CLIP read the clipboard. See System Settings, Privacy & Security."
        case .full: notice = "Last copy not kept: pinned items leave no room."
        case .failed(let why): notice = "Last copy not kept: \(why)"
        }
        // On the screen only for what needs doing, and once.
        let urgent: Bool
        switch event { case .full, .denied, .failed: urgent = true; default: urgent = false }
        if urgent && notice != was { Notice.show(notice) }
        changed()
        history.refresh()
        if history.isVisible, notice != was { history.say(notice) }
    }

    private var footer: String { !notice.isEmpty ? notice : isFull ? "Pinned items fill the storage. Nothing new is kept." : "" }

    /// Usage may be different now.
    private func changed() {
        isFull = (try? store.isFull()) ?? false
        statusItem?.button?.image = Mark.menuBar(monitor.isPaused ? .paused : isFull ? .full : .watching)
        statusItem?.button?.toolTip = monitor.isPaused ? "CLIP, paused" : "CLIP"
        history.showPaused(monitor.isPaused)
        if settings?.isVisible == true { settings.showState() }
    }

    private func expire() {
        DispatchQueue.global(qos: .utility).async { [store] in
            guard let gone = try? store.expire(), gone > 0 else { return }
            DispatchQueue.main.async { [weak self] in self?.changed(); self?.history.refresh() }
        }
    }

    // MARK: Pausing

    @objc private func togglePause() {
        pause(monitor.isPaused ? nil : .distantFuture)
        Notice.show(monitor.isPaused ? "Clipboard history paused" : "Clipboard history resumed")
    }
    @objc private func pauseFor(_ sender: NSMenuItem) { pause(Date() + Double(sender.tag) * 60) }

    /// Until then, or not at all. It also holds after a restart.
    private func pause(_ until: Date?) {
        monitor.pause(until != nil)
        try? store.setMeta("pause", until.map { $0 == .distantFuture ? "0" : String($0.millis) })
        schedule(until)
        changed()
    }
    private func readPause() {
        guard let saved = (try? store.meta("pause")) ?? nil, let m = Millis(saved) else { return }
        let until = m == 0 ? Date.distantFuture : Look.date(m)
        if until > Date() { monitor.pause(true); schedule(until); changed() } else { pause(nil) }
    }
    private func schedule(_ until: Date?) {
        resumeTimer?.invalidate()
        resumeTimer = nil
        guard let until, until != .distantFuture else { return }
        resumeTimer = .scheduledTimer(withTimeInterval: max(0, until.timeIntervalSinceNow), repeats: false) { [unowned self] _ in readPause() }
    }

    // MARK: Clearing

    @objc private func clearHistory() {
        let u = (try? store.usage()) ?? Usage()
        let alert = NSAlert()
        alert.messageText = "Clear the clipboard history?"
        alert.informativeText = "This cannot be undone. What is on the clipboard now stays there."
        alert.addButton(withTitle: "Cancel")
        for title in u.pinned > 0 ? ["Clear All but \(u.pinned) Pinned", "Clear Everything"] : ["Clear Everything"] { alert.addButton(withTitle: title).hasDestructiveAction = true }
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        if answer != .alertFirstButtonReturn {
            do { try store.clear(pinnedToo: u.pinned == 0 || answer == .alertThirdButtonReturn) } catch { Notice.show("Not cleared: \(error.localizedDescription)") }
            notice = ""
            changed()
            history.refresh()
        }
        if settings.isVisible { settings.present() } else { UtilityPanel.handOver() }
    }

    // MARK: Menus

    @objc private func iconClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true else { return history.toggle(footer) }
        // With a menu of its own, the icon would open it on every click.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let lines = Shortcuts.Role.allCases.compactMap { shortcuts.problems[$0] } + [footer].filter { !$0.isEmpty }
        for l in lines { menu.addItem(withTitle: l, action: nil, keyEquivalent: "") }
        if !lines.isEmpty { menu.addItem(.separator()) }
        func add(_ title: String, _ action: Selector, _ role: Shortcuts.Role? = nil, tag: Int = 0) {
            let s = role.flatMap { shortcuts.current[$0] }
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: s?.character?.lowercased() ?? "")
            if let s { item.keyEquivalentModifierMask = s.flags }
            item.target = self
            item.tag = tag
        }
        add("History", #selector(openHistory), .history)
        add(monitor.isPaused ? "Resume" : "Pause", #selector(togglePause), .pause)
        if !monitor.isPaused {
            add("Pause for 15 Minutes", #selector(pauseFor(_:)), tag: 15)
            add("Pause for 1 Hour", #selector(pauseFor(_:)), tag: 60)
        }
        menu.addItem(.separator())
        add("Clear History…", #selector(clearHistory))
        add("Settings…", #selector(openSettings))
        add("Open at Login", #selector(toggleLogin))
        menu.items.last?.state = Login.isOn ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit CLIP", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    @objc private func openHistory() { history.open(footer) }
    @objc private func openSettings() { settings.open() }
    @objc private func toggleLogin() {
        let problem = Login.toggle { NSApp.terminate(nil) }
        if !problem.isEmpty { Notice.show(problem) }
        changed()
    }

    /// Never shown, but it gives CLIP's windows their usual keys. Quit has
    /// none: the shortcuts should not disappear by accident.
    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("CLIP", [("Settings…", #selector(openSettings), ","), ("Close", #selector(NSWindow.performClose(_:)), "w")])
        add("Edit", [
            ("Undo", #selector(UtilityPanel.undo(_:)), "z"), ("Redo", #selector(UtilityPanel.redo(_:)), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(HistoryWindow.copyItem(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
            ("Find", #selector(HistoryWindow.findItem(_:)), "f"), ("Pin or Unpin", #selector(HistoryWindow.pinItem(_:)), "p"),
            ("Delete", #selector(HistoryWindow.deleteItem(_:)), "\u{8}"), ("Actual Size", #selector(HistoryWindow.zoomPreview(_:)), "0"),
        ])
        add("Show", Filter.allCases.map { ($0.name, #selector(HistoryWindow.chooseFilter(_:)), "\($0.rawValue + 1)") })
        for (item, f) in zip(bar.items.last!.submenu!.items, Filter.allCases) { item.tag = f.rawValue }
        return bar
    }
}

// Files made from here on are for this account only, whoever makes them.
umask(0o077)

// CLIP_DATA and CLIP_PASTEBOARD point a development copy, or a test, at its own data and clipboard.
let environment = ProcessInfo.processInfo.environment
let directory = environment["CLIP_DATA"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("local.clip.app")

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

// One copy at a time on the same data, decided before the data is opened. Held until the process ends.
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
if Login.passOn() { exit(0) }
let lock = open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
// The one that hands over may need a moment to end.
var patience = Login.isWatched ? 50 : 0
while lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) != 0 {
    if patience == 0 { exit(0) }
    patience -= 1
    usleep(100_000)
}
// 0 everywhere: with anything else, launchd would start it again.
if Login.isWatched && !Restarts.mayGoOn(directory) {
    Notice.show("CLIP stopped several times in a row and stays closed. Open it to try again.")
    RunLoop.main.run(until: Date() + 4)
    exit(0)
}

let store: Store
do {
    store = try Store(directory: directory)
} catch {
    let alert = NSAlert()
    alert.messageText = "CLIP could not open its data"
    alert.informativeText = "\(error.localizedDescription)\n\nNothing was changed. The data is in \(directory.path)."
    application.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(0)
}

let delegate = ClipApp(store: store, board: environment["CLIP_PASTEBOARD"].map { .init($0) } ?? .general)
application.delegate = delegate
application.run()
