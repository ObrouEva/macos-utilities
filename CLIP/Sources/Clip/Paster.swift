import AppKit
import Carbon
import ClipCore

/// Adds the text of a mixed drop to the message box it was dropped on, where the app took
/// only the images. It presses ⌘V once, and there is no other key in this file.
///
/// This needs the Accessibility permission, and happens only if all is certain: a known
/// app, a known field, the keyboard in that field, and nobody using the Mac since the
/// drop. Otherwise it does nothing and says why.
final class Paster {
    enum Outcome { case added, wasThere, unsure, no(String), stopped }

    private let store: Store, board: NSPasteboard.Name, isExcluded: (String) -> Bool
    private let queue = DispatchQueue(label: "local.clip.paster", qos: .userInitiated)
    /// What CLIP turned on in which app, so that it turns off only that.
    private var opened: [pid_t: [String]] = [:], closing: Timer?

    init(store: Store, board: NSPasteboard.Name, isExcluded: @escaping (String) -> Bool) { (self.store, self.board, self.isExcluded) = (store, board, isExcluded) }

    var isOn: Bool { ((try? store.meta("paste")) ?? nil) == "1" }
    func turn(_ on: Bool) throws { try store.setMeta("paste", on ? "1" : nil) }
    static var isAllowed: Bool { AXIsProcessTrusted() }
    /// Shows the question of macOS, once. The answer is given in System Settings.
    static func ask() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }

    /// A copy with data of its own, like a test, can name a stand-in for an app.
    private func id(_ pid: pid_t) -> String? {
        if let folder = ProcessInfo.processInfo.environment["CLIP_DATA"], let s = try? String(contentsOfFile: folder + "/stand-in", encoding: .utf8) {
            let p = s.split(separator: " ").map(String.init)
            if p.count == 2, pid_t(p[0]) == pid { return p[1] }
        }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    // MARK: The other app

    private static func get(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        get(e, name).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func field(_ e: AXUIElement, _ role: String) -> Composer.Field {
        Composer.Field(role: role, subrole: get(e, kAXSubroleAttribute) as? String ?? "", classes: get(e, "AXDOMClassList") as? [String] ?? [], label: get(e, kAXDescriptionAttribute) as? String ?? "")
    }
    private static func frame(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, z = CGSize.zero
        if let v = get(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        if let v = get(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &z) }
        return CGRect(origin: p, size: z)
    }

    /// Apps made of web pages describe their fields only when asked to, and need a moment
    /// for it. So this begins with the drag, and ends soon after the drop.
    func prepare() {
        guard isOn, Self.isAllowed else { return }
        for app in NSWorkspace.shared.runningApplications { if let i = id(app.processIdentifier), Composer.supported.contains(i), !isExcluded(i) { open(app.processIdentifier) } }
    }
    private func open(_ pid: pid_t) {
        closing?.invalidate()
        guard !NSWorkspace.shared.isVoiceOverEnabled, opened[pid] == nil else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let off = ["AXManualAccessibility", "AXEnhancedUserInterface"].filter { Self.get(app, $0) as? Bool != true }
        for name in off { AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue) }
        opened[pid] = off
    }
    func close(after seconds: Double) {
        closing?.invalidate()
        closing = .scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            for (pid, names) in self?.opened ?? [:] {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.5)
                for name in names { AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanFalse) }
            }
            self?.opened = [:]
        }
    }
    /// The app whose window is under this point, below nothing but CLIP's own. From level 20
    /// on there are only the Dock, which covers a whole display unseen, menus and the like.
    private static func app(at p: CGPoint) -> pid_t? {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in all {
            guard let pid = w["kCGWindowOwnerPID"] as? pid_t, pid != getpid(), let layer = w["kCGWindowLayer"] as? Int, (0..<20).contains(layer), (w["kCGWindowAlpha"] as? Double ?? 1) > 0,
                  let b = w["kCGWindowBounds"], let r = CGRect(dictionaryRepresentation: b as! CFDictionary), r.contains(p) else { continue }
            return pid
        }
        return nil
    }

    /// The nearest known message boxes: outwards from the drop, up to the window.
    private static func boxes(_ app: AXUIElement, _ id: String, at p: CGPoint, until: Date) -> [AXUIElement] {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &hit) == .success, var here = hit else { return [] }
        var seen: AXUIElement?, budget = 12_000
        func search(_ e: AXUIElement, _ depth: Int) -> [AXUIElement] {
            budget -= 1
            guard budget > 0, depth < 80, Date() < until else { return [] }
            if let seen, CFEqual(seen, e) { return [] }
            let role = get(e, kAXRoleAttribute) as? String ?? ""
            if role == kAXTextAreaRole { return Composer.accepts(field(e, role), in: id) ? [e] : [] }
            return children(e).flatMap { search($0, depth + 1) }
        }
        while true {
            let found = search(here, 0)
            if !found.isEmpty { return found }
            seen = here
            guard get(here, kAXRoleAttribute) as? String != kAXWindowRole, let up = element(here, kAXParentAttribute), budget > 0, Date() < until else { return [] }
            here = up
        }
    }

    // MARK: Whether anybody uses the Mac

    fileprivate struct Watch {
        private static let kinds: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        private static func counts() -> [UInt32] { kinds.map { CGEventSource.counterForEventType(.combinedSessionState, eventType: $0) } }
        private let start = Watch.counts()
        let before: pid_t
        init() { before = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
        var isQuiet: Bool { Watch.counts() == start }
    }

    /// Has to be made at the moment of the drop: anything pressed later stops this.
    struct Drop {
        fileprivate let point: CGPoint, watch = Watch(), time = Date()
        /// In the coordinates of AppKit.
        init(_ p: NSPoint) { point = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y) }
    }

    // MARK: Adding

    /// The text is already on the clipboard. Answers on the main thread.
    func add(_ text: String, at drop: Drop, then: @escaping (Outcome) -> Void) {
        func answer(_ o: Outcome) { DispatchQueue.main.async { [self] in close(after: 2); then(o) } }
        guard Self.isAllowed else { return answer(.no("CLIP is not allowed in System Settings, Privacy & Security, Accessibility.")) }
        guard let pid = Self.app(at: drop.point), let id = id(pid), Composer.supported.contains(id), !isExcluded(id) else { return answer(.no("")) }
        open(pid)
        let board = board, copied = NSPasteboard(name: board).changeCount, name = Composer.name(id) ?? ""
        queue.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1)
            func front() -> pid_t { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 } }
            func isStill() -> Bool { let f = front(); return drop.watch.isQuiet && (f == pid || f == drop.watch.before) && NSPasteboard(name: board).changeCount == copied }
            func wait(_ seconds: Double, _ done: () -> Bool) -> Bool? {
                let end = Date() + seconds
                repeat { if !isStill() { return nil }; if done() { return true }; usleep(60_000) } while Date() < end
                return false
            }
            var found: [AXUIElement] = []
            guard let seen = wait(5, { found = Self.boxes(app, id, at: drop.point, until: Date() + 2); return !found.isEmpty }) else { return answer(.stopped) }
            guard seen else { return answer(.no("No message box of \(name) that CLIP knows was found there.")) }
            // With several equally near, only the one it was dropped on is certain.
            let on = found.count == 1 ? found : found.filter { Self.frame($0).contains(drop.point) }
            guard on.count == 1, let box = on.first else { return answer(.no("There is more than one message box there.")) }
            func holds() -> Bool { Composer.holds(Self.get(box, kAXValueAttribute) as? String ?? "", text) }
            // An app that takes the text itself gets the time to do so.
            guard let there = wait(max(0.3, 1.2 + drop.time.timeIntervalSinceNow), holds) else { return answer(.stopped) }
            if there { return answer(.wasThere) }

            if let window = Self.element(box, kAXWindowAttribute) { AXUIElementPerformAction(window, kAXRaiseAction as CFString); AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue) }
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            guard let isFront = wait(1.5, { front() == pid }) else { return answer(.stopped) }
            guard isFront else { return answer(.no("\(name) did not come to the front.")) }
            AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            func isFocused() -> Bool { Self.element(app, kAXFocusedUIElementAttribute).map { CFEqual($0, box) } ?? (Self.get(box, kAXFocusedAttribute) as? Bool ?? false) }
            guard let focused = wait(1, isFocused) else { return answer(.stopped) }
            guard focused else { return answer(.no("The message box of \(name) did not take the keyboard.")) }
            // Behind a draft that is there already, and never over a selection.
            var end = CFRange(location: Self.get(box, kAXNumberOfCharactersAttribute) as? Int ?? 0, length: 0), now = CFRange()
            if let v = AXValueCreate(.cfRange, &end) { AXUIElementSetAttributeValue(box, kAXSelectedTextRangeAttribute as CFString, v) }
            usleep(80_000)
            if let v = Self.get(box, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetValue(v as! AXValue, .cfRange, &now), now.length > 0 { return answer(.no("Text is selected in the message box.")) }

            // Once more, all of it, immediately before the only key.
            guard isStill(), front() == pid else { return answer(.stopped) }
            // Terminal and password fields can hold the keyboard for themselves.
            guard !IsSecureEventInputEnabled() else { return answer(.no("Another app protects the keyboard, as for a password.")) }
            guard isFocused(), let role = Self.get(box, kAXRoleAttribute) as? String, Composer.accepts(Self.field(box, role), in: id) else { return answer(.no("The message box of \(name) changed.")) }
            if holds() { return answer(.wasThere) }
            Self.pressPaste(pid)
            let limit = Date() + 2
            while Date() < limit { if holds() { return answer(.added) }; usleep(80_000) }
            answer(.unsure)
        }
    }

    /// ⌘V, to this app only.
    private static func pressPaste(_ pid: pid_t) {
        let source = CGEventSource(stateID: .privateState), v = DispatchQueue.main.sync { key(for: "v") }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: down)
            e?.flags = .maskCommand
            e?.postToPid(pid)
            usleep(12_000)
        }
    }
    /// Where this letter is on the keyboard in use, with ⌘ held.
    private static func key(for letter: String) -> CGKeyCode {
        guard let layout = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return CGKeyCode(kVK_ANSI_V) }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw in
            let keys = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            for code in [UInt16(kVK_ANSI_V)] + Array(0..<50) where code != UInt16(kVK_Return) {
                var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
                if UCKeyTranslate(keys, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out) == noErr, String(utf16CodeUnits: out, count: n) == letter { return CGKeyCode(code) }
            }
            return CGKeyCode(kVK_ANSI_V)
        }
    }
}
