import AppKit
import CaptureCore

/// Lives in the menu bar. Its windows come and go; it does not.
final class CaptureApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store: Store
    private var shortcuts: Shortcuts!
    private var captureWindow: CaptureWindow!
    private var historyWindow: HistoryWindow!
    private var settingsWindow: SettingsWindow!
    private var statusItem: NSStatusItem!

    init(store: Store) { self.store = store }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UtilityPanel.trackActiveApp()
        NSApp.mainMenu = mainMenu()
        // Built now, so that the shortcut only has to show them.
        captureWindow = CaptureWindow(store: store) { [unowned self] in historyWindow.refresh() }
        historyWindow = HistoryWindow(store: store) { [unowned self] in settingsWindow.open() }

        var saved: [Shortcuts.Role: Shortcut] = [:]
        for role in Shortcuts.Role.allCases { saved[role] = Shortcut(stored: (try? store.meta(role.storageKey)) ?? nil) }
        shortcuts = Shortcuts(saved) { [unowned self] role in
            switch role {
            case .capture: captureWindow.toggle()
            case .history: historyWindow.toggle()
            }
        }
        settingsWindow = SettingsWindow(store: store, shortcuts: shortcuts,
                                        onShortcut: { [unowned self] in fillStatusMenu() },
                                        onRestored: { [unowned self] in historyWindow.refresh() })

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Mark.menuBar
        statusItem.menu = NSMenu()
        fillStatusMenu()
        // A shortcut that silently does nothing would be worse than a window.
        if !shortcuts.problems.isEmpty { settingsWindow.open() }
    }

    /// Opening the application again, from Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        historyWindow.open()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        captureWindow.saveDraft()
        historyWindow.dismiss()
    }

    // MARK: Menus

    private func fillStatusMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()
        for problem in Shortcuts.Role.allCases.compactMap({ shortcuts.problems[$0] }) {
            menu.addItem(withTitle: problem, action: nil, keyEquivalent: "")
        }
        if !shortcuts.problems.isEmpty { menu.addItem(.separator()) }
        for (title, action, role) in [("New Capture", #selector(newCapture), Shortcuts.Role.capture),
                                      ("History", #selector(openHistory), .history)] {
            let s = shortcuts.current[role]!
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: s.character?.lowercased() ?? "")
            item.keyEquivalentModifierMask = s.flags
            item.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit CAPTURE", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    @objc private func newCapture() { captureWindow.open() }
    @objc private func openHistory() { historyWindow.open() }
    @objc private func openSettings() { settingsWindow.open() }

    /// Never shown, but it gives CAPTURE's windows their usual keys. Quit has
    /// none: the shortcuts should not disappear by accident.
    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("CAPTURE", [
            ("Settings…", #selector(openSettings), ","),
            ("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add("Edit", [
            ("Undo", #selector(UtilityPanel.undo(_:)), "z"),
            ("Redo", #selector(UtilityPanel.redo(_:)), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
            ("Find", #selector(HistoryWindow.findCapture(_:)), "f"),
        ])
        return bar
    }
}

// CAPTURE_DATA points a development copy, or a test, at its own data.
let directory = ProcessInfo.processInfo.environment["CAPTURE_DATA"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("local.capture.app")

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

// One copy at a time on the same data, decided before the data is opened: a
// second copy must not update it under the first. Held until the process ends.
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
let lock = open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
if lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }

let store: Store
do {
    store = try Store(directory: directory)
} catch {
    let alert = NSAlert()
    alert.messageText = "CAPTURE could not open its data"
    alert.informativeText = "\(error.localizedDescription)\n\nNothing was changed. The file is in \(directory.path)."
    application.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(1)
}

if lock < 0 { exit(0) }

let delegate = CaptureApp(store: store)
application.delegate = delegate
application.run()
