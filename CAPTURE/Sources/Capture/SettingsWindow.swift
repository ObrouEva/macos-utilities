import AppKit
import CaptureCore
import ServiceManagement
import UniformTypeIdentifiers

final class SettingsWindow: UtilityPanel {
    private let store: Store
    private let shortcuts: Shortcuts
    private let onRestored: () -> Void
    private let onShortcut: () -> Void

    private var recording: Shortcuts.Role?
    private var recorders: [Shortcuts.Role: TextButton] = [:]
    private lazy var login = TextButton("Off", bordered: true) { [unowned self] _ in toggleLogin() }
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")

    init(store: Store, shortcuts: Shortcuts, onShortcut: @escaping () -> Void, onRestored: @escaping () -> Void) {
        self.store = store
        self.shortcuts = shortcuts
        self.onShortcut = onShortcut
        self.onRestored = onRestored
        super.init(size: NSSize(width: 460, height: 384), style: [.closable])
        title = "CAPTURE Settings"
        isMovableByWindowBackground = true
        build()
    }

    private func build() {
        for role in Shortcuts.Role.allCases {
            recorders[role] = TextButton("", bordered: true) { [unowned self] _ in record(role) }
            recorders[role]?.setAccessibilityLabel(role == .capture ? "Capture shortcut" : "History shortcut")
        }
        login.setAccessibilityLabel("Open at login")
        for l in [hint, message] {
            l.font = .systemFont(ofSize: 12)
            l.textColor = l === hint ? Style.muted : Style.text
            l.isSelectable = false
        }
        let backup = TextButton("Back Up…", bordered: true) { [unowned self] _ in backUp() }
        let restore = TextButton("Restore…", bordered: true) { [unowned self] _ in chooseBackup() }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"

        let name = Style.name(size: 11)
        let about = Style.label("Version \(version)", font: .systemFont(ofSize: 12))
        let lines = [Hairline(), Hairline(), Hairline()]
        let rows: [(NSTextField, [NSButton], CGFloat)] = [
            (Style.label("New capture", color: Style.text), [recorders[.capture]!], 52),
            (Style.label("History", color: Style.text), [recorders[.history]!], 90),
            (Style.label("Open at login", color: Style.text), [login], 206),
            (Style.label("Data", color: Style.text), [backup, restore], 268),
        ]
        let content = TopView()
        ([name, hint, message, about] + lines).forEach(content.addSubview)
        for (label, buttons, _) in rows { ([label] + buttons).forEach(content.addSubview) }
        content.onLayout = { [unowned self] b in
            name.frame = NSRect(x: 34, y: 8, width: 120, height: 15)
            for (label, buttons, y) in rows {
                label.frame = NSRect(x: 26, y: y + 5, width: 160, height: 18)
                var x = b.width - 28
                for button in buttons.reversed() {
                    let w = max(button.intrinsicContentSize.width, 84)
                    x -= w
                    button.frame = NSRect(x: x, y: y, width: w, height: 28)
                    x -= 10
                }
            }
            hint.frame = NSRect(x: 26, y: 130, width: b.width - 52, height: 50)
            for (line, y) in zip(lines, [192, 248, 310]) { line.frame = NSRect(x: 28, y: CGFloat(y), width: b.width - 56, height: 1) }
            message.frame = NSRect(x: 26, y: 322, width: b.width - 52, height: 34)
            about.frame = NSRect(x: 26, y: b.height - 32, width: 200, height: 16)
        }
        contentView = content
    }

    func open() {
        if !isVisible, let area = Self.mouseScreen?.visibleFrame {
            setFrameOrigin(NSPoint(x: (area.midX - frame.width / 2).rounded(), y: (area.midY - frame.height / 2).rounded()))
        }
        message.stringValue = Shortcuts.Role.allCases.compactMap { shortcuts.problems[$0] }.joined(separator: " ")
        showState()
        present()
        makeFirstResponder(nil)
    }

    private func showState() {
        for (role, button) in recorders {
            button.title = recording == role ? "Type a shortcut" : shortcuts.current[role]!.label
            button.emphasised = recording == role
        }
        let hidden = Shortcuts.Role.allCases.compactMap { r in
            shortcuts.current[r]!.hides.map { "\(shortcuts.current[r]!.label) for \($0)" }
        }
        hint.stringValue = "These work in every app, before the app's own shortcuts."
            + (hidden.isEmpty ? "" : " They replace \(hidden.joined(separator: ", and ")). Those commands stay in the menus.")
        login.title = SMAppService.mainApp.status == .enabled ? "On" : "Off"
        contentView?.needsLayout = true
    }

    // MARK: Shortcuts

    private func record(_ role: Shortcuts.Role) {
        guard recording != role else { return stopRecording() }
        recording = role
        message.stringValue = ""
        shortcuts.pause()
        makeKey()
        makeFirstResponder(nil)
        showState()
    }

    private func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        shortcuts.resume()
        onShortcut()
        showState()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, recording != nil { return recorded(event) }
        super.sendEvent(event)
    }
    /// Command combinations arrive here before any menu sees them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, recording != nil {
            recorded(event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func recorded(_ event: NSEvent) {
        guard let role = recording, !event.isARepeat else { return }
        guard let new = Shortcut(event: event) else {
            if event.keyCode == 53 { stopRecording() } else { message.stringValue = "Include ⌃, ⌥ or ⌘." }
            return
        }
        stopRecording()
        message.stringValue = ""
        guard new != shortcuts.current[role] else { return }
        if let problem = shortcuts.change(role, to: new) {
            message.stringValue = problem
        } else {
            do { try store.setMeta(role.storageKey, new.stored) } catch { message.stringValue = "Not saved: \(error.localizedDescription)" }
        }
        onShortcut()
        showState()
    }

    override func resignKey() {
        super.resignKey()
        stopRecording()
    }
    override func dismiss() {
        stopRecording()
        super.dismiss()
    }

    // MARK: Login

    private func toggleLogin() {
        message.stringValue = ""
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            message.stringValue = "Not changed: \(error.localizedDescription)"
        }
        if service.status == .requiresApproval {
            message.stringValue = "Allow CAPTURE in System Settings, under General > Login Items."
        }
        showState()
    }

    // MARK: Backup

    private func backUp() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CAPTURE Backup \(Format.fileDate(Date()))"
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        panel.beginSheetModal(for: self) { [unowned self] response in
            guard response == .OK, let url = panel.url else { return }
            attempt("Not backed up") {
                let all = try store.all()
                try Backup.encode(all).write(to: url, options: .atomic)
                return "Backed up \(count(all.count))."
            }
        }
    }

    private func chooseBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Missing captures are added. Nothing you have now is removed."
        panel.prompt = "Restore"
        NSApp.activate(ignoringOtherApps: true)
        panel.beginSheetModal(for: self) { [unowned self] response in
            guard response == .OK, let url = panel.url else { return }
            attempt("Not restored") {
                let changed = try store.merge(Backup.decode(Data(contentsOf: url)))
                onRestored()
                return changed == 0 ? "Everything in this backup is already here." : "Restored \(count(changed))."
            }
        }
    }

    private func count(_ n: Int) -> String { n == 1 ? "1 capture" : "\(n) captures" }
    private func attempt(_ failure: String, _ body: () throws -> String) {
        do { message.stringValue = try body() } catch { message.stringValue = "\(failure): \(error.localizedDescription)" }
    }
}
