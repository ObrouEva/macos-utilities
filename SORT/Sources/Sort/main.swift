import AppKit
import Combine
import Quartz
import SortCore
import SwiftUI

final class MainWindow: NSWindow {
    static let width: CGFloat = 560
    private let model: Model
    private var watching: AnyCancellable?
    private let quickLook: QuickLook

    init(model: Model) {
        self.model = model
        quickLook = QuickLook(model: model)
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                   styleMask: [.titled, .fullSizeContentView, .closable], backing: .buffered, defer: false)
        title = "SORT"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(Style.background)
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        for b in [.closeButton, .miniaturizeButton, .zoomButton] as [NSWindow.ButtonType] { standardWindowButton(b)?.isHidden = true }
        let host = NSHostingView(rootView: RootView(model: model).ignoresSafeArea())
        host.sizingOptions = []
        contentView = host
        // After the change has been drawn, so that its size is known.
        watching = model.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.fit(); self?.quickLook.refresh() } }
        model.onQuickLook = { [weak self] in
            // The menu it was chosen from has to be gone first.
            DispatchQueue.main.async { if !QuickLook.isOpen { self?.quickLook.toggle() } }
        }
    }

    /// Lists take a fixed height and scroll; the other screens are as tall as they need. The top stays in place.
    private func fit() {
        let room = (screen ?? .main)?.visibleFrame ?? .zero
        var height = min(660, room.height - 40)
        if model.screen == .select || model.screen == .done {
            let probe = NSHostingView(rootView: RootView(model: model).fixedSize(horizontal: false, vertical: true).ignoresSafeArea())
            height = min(probe.fittingSize.height, room.height - 40)
        }
        guard abs(frame.height - height) > 0.5 else { return }
        var f = frame
        f.origin.y = max(room.minY, f.maxY - height)
        f.size = NSSize(width: Self.width, height: height)
        setFrame(f, display: true)
    }

    func present() {
        // A folder may have been made since.
        model.objectWillChange.send()
        fit()
        if !isVisible {
            let p = NSEvent.mouseLocation
            let area = (NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? .main)?.visibleFrame ?? .zero
            setFrameOrigin(NSPoint(x: (area.midX - frame.width / 2).rounded(), y: (area.midY - frame.height / 2 + area.height * 0.06).rounded()))
        }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(nil)
    }
    /// Hiding the application gives the keyboard back to the one before.
    func leave() {
        quickLook.close()
        orderOut(nil)
        NSApp.hide(nil)
    }
    override func performClose(_ sender: Any?) { leave() }
    override func close() { leave() }

    /// Esc goes back one step and closes from the first. It never moves files.
    override func cancelOperation(_ sender: Any?) {
        guard model.busy == nil else { return }
        // While typing, it only leaves the field.
        if firstResponder is NSTextView {
            makeFirstResponder(nil)
            return
        }
        switch model.screen {
        case .select: leave()
        case .preview: model.back()
        case .done: model.finish()
        case .settings: model.closeSettings()
        }
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, model.recording { return model.record(event) }
        if event.type == .keyDown, isReviewing, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            switch event.keyCode {
            case 49 where !model.selection.isEmpty: return quickLook.toggle()
            case 125: return model.step(1, extending: event.modifierFlags.contains(.shift))
            case 126: return model.step(-1, extending: event.modifierFlags.contains(.shift))
            default: break
            }
        }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, model.recording {
            model.record(event)
            return true
        }
        if event.type == .keyDown, isReviewing, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            // Command-Delete only stages, like the menu.
            if event.keyCode == 51, !model.selected.isEmpty {
                model.bin(model.selected, true)
                return true
            }
            if event.charactersIgnoringModifiers == "a" {
                model.selectAll()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    /// The list has the keyboard: nothing is being typed.
    private var isReviewing: Bool { model.screen == .preview && model.busy == nil && !(firstResponder is NSTextView) && attachedSheet == nil }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { model.screen == .preview }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { quickLook.begin(panel) }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { quickLook.end(panel) }
    override func resignKey() {
        super.resignKey()
        model.stopRecording()
    }
}

/// Waits in the menu bar without looking at any file.
@MainActor final class SortApp: NSObject, NSApplicationDelegate {
    private let model: Model
    private var window: MainWindow!
    private var statusItem: NSStatusItem!
    init(model: Model) { self.model = model }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        window = MainWindow(model: model)
        model.onLeave = { [unowned self] in window.leave() }
        model.onShortcut = { [unowned self] in fillStatusMenu() }
        model.hotKey = HotKey(model.savedShortcut) { [unowned self] in toggle() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Mark.menuBar
        statusItem.menu = NSMenu()
        fillStatusMenu()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin { window.present() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.present()
        return false
    }
    /// Never in the middle of a move.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { model.busy == nil ? .terminateNow : .terminateCancel }

    private func toggle() { if window.isVisible && window.isKeyWindow { window.leave() } else { window.present() } }
    @objc private func open() { window.present() }
    @objc private func openSettings() {
        window.present()
        model.openSettings()
    }

    private func fillStatusMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()
        if let problem = model.hotKey.problem {
            menu.addItem(withTitle: problem, action: nil, keyEquivalent: "")
            menu.addItem(.separator())
        }
        let s = model.hotKey.current
        let item = menu.addItem(withTitle: "Organise Files…", action: #selector(open), keyEquivalent: s.character?.lowercased() ?? "")
        item.keyEquivalentModifierMask = s.flags
        item.target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit SORT", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    /// Never shown, but it gives the window its usual keys.
    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("SORT", [("Settings…", #selector(openSettings), ","), ("Close", #selector(NSWindow.performClose(_:)), "w")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"),
                     ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                     ("Select All", #selector(NSText.selectAll(_:)), "a")])
        return bar
    }
}

// SORT_HOME and SORT_DATA point a development copy, or a test, at its own files.
let environment = ProcessInfo.processInfo.environment
let home = Home(environment["SORT_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser)
let directory = environment["SORT_DATA"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("local.sort.app")

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

func stop(_ message: String) -> Never {
    let alert = NSAlert()
    alert.messageText = "SORT could not open its data"
    alert.informativeText = "\(message)\n\nNo file was moved. The data is in \(directory.path)."
    application.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(1)
}

// One copy at a time on the same data, before anything reads it. Held until the process ends.
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
let lock = Darwin.open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
if lock < 0 { stop("The folder cannot be written to.") }
if flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }

let delegate: SortApp = MainActor.assumeIsolated {
    do { return SortApp(model: try Model(home: home, directory: directory)) } catch { stop(error.localizedDescription) }
}
application.delegate = delegate
application.run()
