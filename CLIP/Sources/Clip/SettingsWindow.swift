import AppKit
import ClipCore
import UniformTypeIdentifiers

final class SettingsWindow: UtilityPanel {
    private let store: Store, shortcuts: Shortcuts, apps: Exclusions
    private let paster: Paster
    private let onShortcut: () -> Void, onChange: () -> Void, onClear: () -> Void, onHandOver: () -> Void

    private var recording: Shortcuts.Role?
    private var recorders: [Shortcuts.Role: TextButton] = [:]
    private lazy var days = TextButton("", bordered: true) { [unowned self] in choose($0, Self.dayChoices.map { ($0, Self.days($0)) }, store.limits.days) { $0.days = $1 } }
    private lazy var items = TextButton("", bordered: true) { [unowned self] in choose($0, Self.itemChoices.map { ($0, Self.items($0)) }, store.limits.items) { $0.items = $1 } }
    private lazy var bytes = TextButton("", bordered: true) { [unowned self] in choose($0, Self.sizeChoices.map { ($0, Look.size(Int64($0))) }, Int(store.limits.bytes)) { $0.bytes = Int64($1) } }
    private lazy var excluded = TextButton("", bordered: true) { [unowned self] in chooseApps($0) }
    private lazy var login = TextButton("Off", bordered: true) { [unowned self] _ in toggleLogin() }
    private lazy var paste = TextButton("Off", bordered: true) { [unowned self] _ in togglePaste() }
    private let hint = NSTextField(wrappingLabelWithString: ""), used = Style.label(font: .systemFont(ofSize: 12)), message = NSTextField(wrappingLabelWithString: "")

    private static let dayChoices = [1, 7, 30, 90, 365], itemChoices = [100, 500, 1000, 5000, 10_000]
    private static let sizeChoices = [100, 250, 500, 1000, 2000, 5000].map { $0 * 1_000_000 }
    private static func days(_ n: Int) -> String { n == 1 ? "1 day" : n == 365 ? "1 year" : "\(n) days" }
    private static func items(_ n: Int) -> String { NumberFormatter.localizedString(from: n as NSNumber, number: .decimal) + " items" }

    init(store: Store, shortcuts: Shortcuts, apps: Exclusions, paster: Paster, onShortcut: @escaping () -> Void, onChange: @escaping () -> Void, onClear: @escaping () -> Void, onHandOver: @escaping () -> Void) {
        self.store = store
        self.shortcuts = shortcuts
        self.paster = paster
        self.apps = apps
        self.onShortcut = onShortcut
        self.onChange = onChange
        self.onClear = onClear
        self.onHandOver = onHandOver
        super.init(size: NSSize(width: 460, height: 594), style: [.closable])
        title = "CLIP Settings"
        isMovableByWindowBackground = true
        build()
    }

    private func build() {
        for role in Shortcuts.Role.allCases {
            recorders[role] = TextButton("", bordered: true) { [unowned self] _ in record(role) }
            recorders[role]?.setAccessibilityLabel(role == .history ? "History shortcut" : "Pause shortcut")
        }
        for (b, name) in [(days, "Keep for"), (items, "At most"), (bytes, "Storage"), (excluded, "Excluded apps"), (login, "Open at login"), (paste, "Add text after a mixed drop")] { b.setAccessibilityLabel(name) }
        for l in [hint, message] {
            l.font = .systemFont(ofSize: 12)
            l.textColor = l === hint ? Style.muted : Style.text
            l.isSelectable = false
        }
        let clear = TextButton("Clear…", bordered: true) { [unowned self] _ in onClear() }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let name = Style.name(size: 11), about = Style.label("Version \(version)", font: .systemFont(ofSize: 12))
        let lines = [Hairline(), Hairline(), Hairline()]
        let rows: [(NSTextField, NSButton, CGFloat)] = [
            (Style.label("History", color: Style.text), recorders[.history]!, 52),
            (Style.label("Pause and resume", color: Style.text), recorders[.pause]!, 90),
            (Style.label("Keep for", color: Style.text), days, 204), (Style.label("At most", color: Style.text), items, 242),
            (Style.label("Storage", color: Style.text), bytes, 280), (Style.label("Excluded apps", color: Style.text), excluded, 364),
            (Style.label("Open at login", color: Style.text), login, 402),
            (Style.label("Add text after a mixed drop", color: Style.text), paste, 440), (Style.label("History data", color: Style.text), clear, 478),
        ]
        let content = TopView()
        ([name, hint, used, message, about] + lines).forEach(content.addSubview)
        for (label, button, _) in rows { [label, button].forEach(content.addSubview) }
        content.onLayout = { [unowned self] b in
            name.frame = NSRect(x: 34, y: 8, width: 120, height: 15)
            for (label, button, y) in rows {
                let w = max(button.intrinsicContentSize.width, 96)
                label.frame = NSRect(x: 26, y: y + 5, width: 220, height: 18)
                button.frame = NSRect(x: b.width - 28 - w, y: y, width: w, height: 28)
            }
            hint.frame = NSRect(x: 26, y: 130, width: b.width - 52, height: 50)
            used.frame = NSRect(x: 26, y: 318, width: b.width - 52, height: 16)
            for (line, y) in zip(lines, [190, 350, 520]) { line.frame = NSRect(x: 28, y: CGFloat(y), width: b.width - 56, height: 1) }
            message.frame = NSRect(x: 26, y: 530, width: b.width - 52, height: 32)
            about.frame = NSRect(x: 26, y: b.height - 26, width: 200, height: 16)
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

    func showState() {
        for (role, button) in recorders {
            button.title = recording == role ? "Type a shortcut" : shortcuts.current[role]!.label
            button.emphasised = recording == role
        }
        let hidden = Shortcuts.Role.allCases.compactMap { r in shortcuts.current[r]!.hides.map { "\(shortcuts.current[r]!.label) for \($0)" } }
        hint.stringValue = "These work in every app, before the app's own shortcuts."
            + (hidden.isEmpty ? "" : " In some, they replace \(hidden.joined(separator: ", and ")).")
        days.title = Self.days(store.limits.days)
        items.title = Self.items(store.limits.items)
        bytes.title = Look.size(store.limits.bytes)
        if let u = try? store.usage() {
            used.stringValue = "In use: \(Self.items(u.items)), \(Look.size(u.bytes)). Pinned: \(u.pinned), \(Look.size(u.pinnedBytes)). Pinned items do not expire."
        }
        excluded.title = apps.list.count == 1 ? "1 app" : "\(apps.list.count) apps"
        login.title = Login.isOn ? "On" : "Off"
        paste.title = !paster.isOn ? "Off" : Paster.isAllowed ? "On" : "Needs permission"
        if paster.isOn, Paster.isAllowed, message.stringValue == Self.permission { message.stringValue = Self.pastes }
        contentView?.needsLayout = true
    }

    private static let permission = "Allow CLIP in System Settings, under Privacy & Security, Accessibility."
    private static let pastes = "If ChatGPT or Claude takes only the images, CLIP adds the text to the message. It never sends."
    private func togglePaste() {
        // On, but not allowed yet: the question once more, instead of off.
        let on = paster.isOn && !Paster.isAllowed ? true : !paster.isOn
        do { try paster.turn(on) } catch { message.stringValue = "Not saved: \(error.localizedDescription)"; return }
        message.stringValue = !on ? "" : Paster.isAllowed ? Self.pastes : Self.permission
        if on, !Paster.isAllowed { Paster.ask() }
        showState()
    }

    // MARK: Limits

    private var actions: [() -> Void] = []
    private func pop(_ entries: [(String, Bool, (() -> Void)?)?], under button: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        actions = []
        for e in entries {
            guard let (title, on, action) = e else { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: title, action: #selector(picked(_:)), keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            item.isEnabled = action != nil
            item.tag = actions.count
            actions.append(action ?? {})
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }
    @objc private func picked(_ sender: NSMenuItem) { actions[sender.tag]() }

    private func choose(_ button: NSButton, _ choices: [(Int, String)], _ now: Int, set: @escaping (inout Limits, Int) -> Void) {
        pop(choices.map { n, title in (title, n == now, { [unowned self] in
            var limits = store.limits
            set(&limits, n)
            message.stringValue = ""
            do { try store.setLimits(limits) } catch { message.stringValue = "Not saved: \(error.localizedDescription)" }
            if (try? store.isFull()) == true { message.stringValue = "Pinned items fill this. They stay, but nothing new is kept until there is room." }
            onChange()
            showState()
        }) }, under: button)
    }

    // MARK: Excluded apps

    private func chooseApps(_ button: NSButton) {
        func toggle(_ id: String) -> () -> Void {
            { [unowned self] in
                do { try apps.toggle(id) } catch { message.stringValue = "Not saved: \(error.localizedDescription)" }
                showState()
            }
        }
        let known = apps.list.sorted { Exclusions.name($0).localizedStandardCompare(Exclusions.name($1)) == .orderedAscending }
        let running = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(Exclusions.id)).subtracting(apps.list)
            .sorted { Exclusions.name($0).localizedStandardCompare(Exclusions.name($1)) == .orderedAscending }
        pop([("Nothing copied in these is kept:", false, nil)] + known.map { (Exclusions.name($0), true, toggle($0)) }
            + [nil, ("Running now:", false, nil)] + running.map { (Exclusions.name($0), false, toggle($0)) }
            + [nil, ("Choose…", false, { [unowned self] in addApp() })], under: button)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Exclude"
        NSApp.activate(ignoringOtherApps: true)
        panel.beginSheetModal(for: self) { [unowned self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let id = Bundle(url: url)?.bundleIdentifier else { message.stringValue = "This app has no identifier."; return }
            if !apps.list.contains(id) { do { try apps.toggle(id) } catch { message.stringValue = "Not saved: \(error.localizedDescription)" } }
            showState()
        }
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
        message.stringValue = Login.toggle(handOver: onHandOver)
        showState()
    }
}

/// The apps whose copies are never read.
final class Exclusions {
    private let store: Store, onChange: (Set<String>) -> Void
    private(set) var list: Set<String>

    init(store: Store, onChange: @escaping (Set<String>) -> Void) throws {
        self.store = store
        self.onChange = onChange
        list = Set(try store.meta("excluded").map { $0.split(separator: "\n").map(String.init) } ?? Monitor.usuallyExcluded)
        onChange(list)
    }
    func toggle(_ id: String) throws {
        let new = list.symmetricDifference([id])
        try store.setMeta("excluded", new.sorted().joined(separator: "\n"))
        list = new
        onChange(new)
    }
    static func id(_ app: NSRunningApplication) -> String? { app.bundleIdentifier ?? app.executableURL?.path }
    static func name(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
