import AppKit
import CaptureCore

/// One field, above everything, on the monitor holding the pointer.
final class CaptureWindow: UtilityPanel {
    private static let size = NSSize(width: 540, height: 180)
    private static let margin = NSEdgeInsets(top: 26, left: 26, bottom: 48, right: 26)

    private let store: Store
    private let onKept: () -> Void
    private let writing: WritingView
    private let message = Style.label(font: .systemFont(ofSize: 12), color: Style.text)
    private var fitting = false

    init(store: Store, onKept: @escaping () -> Void) {
        self.store = store
        self.onKept = onKept
        let (scroll, view) = WritingView.make(font: .systemFont(ofSize: 17))
        writing = view
        super.init(size: Self.size)
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = true
        worksWhenModal = true
        standardWindowButton(.closeButton)?.isHidden = true

        let name = Style.name(size: 10)
        let content = TopView()
        [scroll, name, message].forEach(content.addSubview)
        content.onLayout = { b in
            let m = Self.margin
            scroll.frame = NSRect(x: m.left, y: m.top, width: b.width - m.left - m.right, height: b.height - m.top - m.bottom)
            name.frame = NSRect(x: m.left - 2, y: b.height - 31, width: 110, height: 14)
            self.message.frame = NSRect(x: 140, y: b.height - 33, width: b.width - 140 - m.right, height: 16)
        }
        message.alignment = .right
        contentView = content

        writing.placeholder = "What's on your mind?"
        writing.setAccessibilityLabel("Capture")
        writing.onKeep = { [unowned self] in keep() }
        writing.onLeave = { [unowned self] in leave() }
        writing.onChange = { [unowned self] in fit() }
        writing.start(with: (try? store.meta("draft")) ?? "")
        content.layoutSubtreeIfNeeded()
        watchOtherApps()
    }

    /// The shortcut opens the window, and closes it again.
    func toggle() {
        if isVisible && isKeyWindow { leave() } else { open() }
    }

    func open() {
        message.stringValue = ""
        if let area = Self.mouseScreen?.visibleFrame {
            let top = area.maxY - area.height * 0.22
            setFrame(NSRect(x: (area.midX - Self.size.width / 2).rounded(), y: (top - Self.size.height).rounded(),
                            width: Self.size.width, height: Self.size.height), display: false)
        }
        fit()
        makeFirstResponder(writing)
        present()
    }

    /// On disk first, then out of the way.
    private func keep() {
        do {
            guard try store.add(writing.string) != nil else { return }
        } catch {
            message.stringValue = "Not saved: \(error.localizedDescription)"
            message.toolTip = message.stringValue
            return
        }
        writing.start(with: "")
        dismiss()
        DispatchQueue.main.async(execute: onKept)
    }

    /// The text stays for the next time.
    private func leave() {
        dismiss()
        saveDraft()
    }

    func saveDraft() {
        let text = writing.string
        try? store.setMeta("draft", text.isEmpty ? nil : text)
    }

    override func performClose(_ sender: Any?) { leave() }
    override func cancelOperation(_ sender: Any?) { leave() }
    // Going to another app is leaving too. Losing the keyboard is not enough to
    // tell: the emoji picker takes it for a moment, and gives it back.
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [self] in if NSApp.keyWindow is UtilityPanel, !isKeyWindow { leave() } }
    }

    private func watchOtherApps() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [unowned self] note in
            leaveIfOrdinary(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        // Clicks in other apps, without their content, need no permission.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [unowned self] _ in
            guard isVisible else { return }
            let clicked = CGWindowID(NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0))
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, clicked) as? [[String: Any]]
            let pid = info?.first?[kCGWindowOwnerPID as String] as? pid_t
            leaveIfOrdinary(pid.flatMap(NSRunningApplication.init(processIdentifier:)))
        }
    }
    private func leaveIfOrdinary(_ app: NSRunningApplication?) {
        if isVisible, let app, app != .current, app.activationPolicy == .regular { leave() }
    }

    /// Grows downwards with the text, up to a point; then the text scrolls.
    private func fit() {
        guard !fitting, let area = (screen ?? Self.mouseScreen)?.visibleFrame else { return }
        fitting = true
        defer { fitting = false }
        let wanted = writing.textHeight + Self.margin.top + Self.margin.bottom
        let height = min(max(wanted, Self.size.height), (area.height * 0.6).rounded(), max(frame.maxY - area.minY, Self.size.height))
        guard height != frame.height else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
        contentView?.layoutSubtreeIfNeeded()
        writing.scrollRangeToVisible(writing.selectedRange())
    }
}
