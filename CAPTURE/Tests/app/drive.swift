// Drives the packaged application like a person would: real key events, real
// windows, its own throwaway data. See tools/test-app.sh.
//
// It works against a small text window of its own ("the other app"). Before
// every key it checks that nobody is using the keyboard or mouse, and that the
// key can only reach that window or CAPTURE. If not, it stops.
import AppKit
import Carbon
import SQLite3

// MARK: - The other app

final class OtherApp: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 700, height: 300),
                          styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.title = "CAPTURE test"
        window.collectionBehavior = .fullScreenPrimary
        let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu(title: "File")
        // Like a document app: Save As on the combination CAPTURE takes.
        sub.addItem(withTitle: "Save As…", action: #selector(saveAs), keyEquivalent: "S").target = self
        item.submenu = sub
        menu.addItem(NSMenuItem()); menu.addItem(item)
        NSApp.mainMenu = menu
        let text = NSTextView(frame: window.contentView!.bounds)
        text.autoresizingMask = [.width, .height]
        text.setAccessibilityIdentifier("typed")
        window.contentView!.addSubview(text)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func saveAs() { window.title = "saved as" }
}
if CommandLine.arguments.dropFirst().first == "--other-app" {
    let other = OtherApp()
    NSApplication.shared.setActivationPolicy(.regular)
    NSApp.delegate = other
    NSApp.run()
}
/// Holds a combination for itself, like a conflicting utility.
if CommandLine.arguments.dropFirst().first == "--hold" {
    var r: EventHotKeyRef?
    _ = NSApplication.shared
    let s = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: 1, id: 1),
                                GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &r)
    print("hold status \(s)"); fflush(stdout)
    NSApp.run()
}

// MARK: - Reporting

setvbuf(stdout, nil, _IOLBF, 0)
var passed = 0, failed = 0
func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { passed += 1; print("  ok    \(what)") } else { failed += 1; print("  FAIL  \(what)  \(detail())") }
}
func section(_ s: String) { print(s) }

// MARK: - Setting

let appPath = CommandLine.arguments[1]
let wanted = Set(CommandLine.arguments.dropFirst(2))
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("capture-drive-\(getpid())")
let data = scratch.appendingPathComponent("data")
try! FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
let frontBefore = NSWorkspace.shared.frontmostApplication
let mouseBefore = CGEvent(source: nil)!.location
let clipboardBefore = (NSPasteboard.general.pasteboardItems ?? []).map { item -> NSPasteboardItem in
    let copy = NSPasteboardItem()
    for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
    return copy
}
var other = Process(), holder: Process?
var capture: NSRunningApplication?

func finish(_ why: String? = nil) -> Never {
    if let why { failed += 1; print("  STOPPED  \(why)") }
    holder?.terminate()
    capture?.forceTerminate()
    other.terminate()
    usleep(300_000)
    CGWarpMouseCursorPosition(mouseBefore)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects(clipboardBefore)
    if let frontBefore { front(frontBefore.processIdentifier) }
    try? FileManager.default.removeItem(at: scratch)
    print("\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}

func wait(_ seconds: Double = 2, _ condition: () -> Bool) -> Bool {
    let end = Date() + seconds
    while Date() < end { if condition() { return true }; usleep(4_000) }
    return condition()
}
func pump(_ seconds: Double) { RunLoop.current.run(until: Date() + seconds) }

// MARK: - Accessibility and windows

func ax(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}
func children(_ e: AXUIElement) -> [AXUIElement] { ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] { depth > 12 ? [e] : [e] + children(e).flatMap { all($0, depth + 1) } }
func front(_ pid: pid_t) { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue) }
/// Who receives keys. CAPTURE takes them without becoming the active application,
/// so its key window is asked first.
func frontmostPid() -> pid_t {
    if capturePid != 0, ax(AXUIElementCreateApplication(capturePid), kAXFocusedWindowAttribute) != nil { return capturePid }
    return activePid()
}
/// The application macOS itself sends keys to. It follows a click with a delay.
func focusedPid() -> pid_t {
    var p: pid_t = 0
    if let f = ax(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute) { AXUIElementGetPid(f as! AXUIElement, &p) }
    return p
}
/// The application that owns the menu bar, read from the window server's side.
func activePid() -> pid_t {
    pump(0.002)
    return NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
}
var capturePid: pid_t { capture?.processIdentifier ?? 0 }
func windows(_ pid: pid_t) -> [(id: Int, layer: Int, frame: CGRect)] {
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return l.filter { $0["kCGWindowOwnerPID"] as? pid_t == pid && ($0["kCGWindowLayer"] as! Int) < 25 }.map {
        ($0["kCGWindowNumber"] as! Int, $0["kCGWindowLayer"] as! Int, CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!)
    }
}
/// The capture window floats; history and settings do not.
func field() -> CGRect? { windows(capturePid).first { $0.layer > 0 }?.frame }
func plainWindows() -> [CGRect] { windows(capturePid).filter { $0.layer == 0 }.map(\.frame) }
func captureElements() -> [AXUIElement] {
    (ax(AXUIElementCreateApplication(capturePid), kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { all($0) }
}
func values(role: String) -> [String] {
    captureElements().filter { ax($0, kAXRoleAttribute) as? String == role }.compactMap { ax($0, kAXValueAttribute) as? String }
}
func press(_ title: String) -> Bool {
    guard let b = captureElements().first(where: {
        ax($0, kAXRoleAttribute) as? String == kAXButtonRole as String
            && [ax($0, kAXTitleAttribute) as? String, ax($0, kAXDescriptionAttribute) as? String].contains(title)
    }) else { return false }
    // Menus and sheets keep the call from returning in time; the press still happens.
    AXUIElementSetMessagingTimeout(b, 0.5)
    AXUIElementPerformAction(b, kAXPressAction as CFString)
    return true
}
/// Opens the export menu, or the menu of another button, and picks by name.
func exportMenu(_ items: String..., from button: String = "Export") {
    _ = press(button); pump(0.35)
    for (i, item) in items.enumerated() {
        if i > 0 { key(kVK_RightArrow); pump(0.15) }
        // Menus select what is typed; typing the whole name leaves no doubt.
        type(item.replacingOccurrences(of: "…", with: "")); pump(0.15)
    }
    returnKey(); pump(0.2)
}
func clipboard() -> String { NSPasteboard.general.string(forType: .string) ?? "" }
func boxes() -> [AXUIElement] { captureElements().filter { ax($0, kAXRoleAttribute) as? String == kAXCheckBoxRole as String } }
func ticks() -> [Int] { boxes().map { (ax($0, kAXValueAttribute) as? NSNumber)?.intValue ?? -1 } }
func click(_ e: AXUIElement) {
    guardUser()
    var p = CGPoint.zero, z = CGSize.zero
    AXValueGetValue(ax(e, kAXPositionAttribute) as! AXValue, .cgPoint, &p)
    AXValueGetValue(ax(e, kAXSizeAttribute) as! AXValue, .cgSize, &z)
    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: CGPoint(x: p.x + z.width / 2, y: p.y + z.height / 2), mouseButton: .left)!
        // Not the modifiers of the last shortcut: with Control it would open a menu.
        e.flags = []
        e.post(tap: .cgSessionEventTap)
        usleep(20_000)
    }
    pump(0.25)
}
/// Answers a save or open dialog with a file in the throwaway folder. ⇧⌘G takes
/// the full path. If the path cannot be confirmed the dialog is cancelled:
/// nothing may be written anywhere else.
func choose(_ name: String) {
    let path = scratch.appendingPathComponent(name).path
    func sheets() -> Int { captureElements().filter { ax($0, kAXRoleAttribute) as? String == kAXSheetRole as String }.count }
    func entered() -> Bool { values(role: kAXTextFieldRole as String).contains(path) }
    // The dialogs belong to macOS and take their time: wait for each step.
    if !wait(8, { activePid() == capturePid && sheets() > 0 }) { print("        (no dialog for \(name))"); return }
    pump(0.7)
    for _ in 0..<4 where !entered() {
        key(kVK_ANSI_G, [.maskCommand, .maskShift]); pump(0.8)
        // Pasted at once: typed, each letter would argue with the completion.
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(path, forType: .string)
        key(kVK_ANSI_A, .maskCommand); key(kVK_ANSI_V, .maskCommand)
        _ = wait(2, entered)
    }
    if entered() {
        pump(0.5); returnKey()
        _ = wait(4) { !entered() }
        pump(0.5); returnKey()
        if wait(6, { sheets() == 0 }) { pump(0.3); return }
    }
    print("        (cancelled: the dialog did not take the path of \(name))")
    for _ in 0..<4 where sheets() > 0 { key(kVK_Escape); pump(0.6) }
}
func typedElsewhere() -> String {
    let e = (ax(AXUIElementCreateApplication(other.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { all($0) }
    return e.first { ax($0, kAXRoleAttribute) as? String == kAXTextAreaRole as String }.flatMap { ax($0, kAXValueAttribute) as? String } ?? ""
}

// MARK: - Keys

/// Seconds since anyone touched the hardware. Keys posted below do not count.
func idle() -> Double {
    [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel]
        .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!
}
var started = Date()
func guardUser() {
    if idle() < -started.timeIntervalSinceNow { finish("someone is using this Mac; run again when it is idle") }
    let p = frontmostPid()
    if p != 0 && p != other.processIdentifier && p != capturePid { finish("another app came to the front (\(p))") }
}
let source = CGEventSource(stateID: .privateState)
func key(_ code: Int, _ flags: CGEventFlags = [], text: String? = nil) {
    guardUser()
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
        e.post(tap: .cgSessionEventTap)
    }
    usleep(3_000)
}
func type(_ s: String) {
    for c in s { if c == "\n" { key(kVK_Return, .maskShift) } else { key(kVK_ANSI_A, text: String(c)) } }
}
/// Clicks into the other app, as one does to leave a floating window.
func clickOther() {
    guardUser()
    guard let f = windows(other.processIdentifier).first(where: { $0.layer == 0 })?.frame else { finish("the test window is not visible") }
    let p = CGPoint(x: f.minX + 40, y: f.midY)
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    let top = l.first { ($0["kCGWindowLayer"] as! Int) < 20 && CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!.contains(p) }
    if top?["kCGWindowOwnerPID"] as? pid_t != other.processIdentifier { finish("something covers the test window") }
    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
        // Not the modifiers of the last shortcut: with Control it would open a menu.
        e.flags = []
        e.post(tap: .cgSessionEventTap)
        usleep(20_000)
    }
}
/// Beside a running CAPTURE, the copy under test answers to other shortcuts.
let beside = !NSRunningApplication.runningApplications(withBundleIdentifier: "local.capture.app").isEmpty
let hot: CGEventFlags = beside ? [.maskCommand, .maskShift, .maskAlternate, .maskControl] : [.maskCommand, .maskShift]
/// The only real proof of where the keyboard is.
func keysReachOther(_ mark: String) -> Bool {
    type(mark)
    return wait(1) { typedElsewhere().hasSuffix(mark) }
}
func openField() -> Bool {
    if field() != nil { return true }
    key(kVK_ANSI_S, hot)
    return wait { field() != nil && frontmostPid() == capturePid }
}
func returnKey() { key(kVK_Return) }
func closed() -> Bool { wait { field() == nil && frontmostPid() == other.processIdentifier } }

// MARK: - Data

func query(_ sql: String) -> [String] {
    var db: OpaquePointer?, s: OpaquePointer?
    var out: [String] = []
    guard sqlite3_open_v2(data.appendingPathComponent("capture.db").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return [] }
    sqlite3_busy_timeout(db, 1000)
    sqlite3_prepare_v2(db, sql, -1, &s, nil)
    while sqlite3_step(s) == SQLITE_ROW { out.append(sqlite3_column_text(s, 0).map { String(cString: $0) } ?? "") }
    sqlite3_finalize(s); sqlite3_close(db)
    return out
}
func saved() -> [String] { query("SELECT content FROM captures ORDER BY created DESC, rowid DESC") }

func launch() {
    let c = NSWorkspace.OpenConfiguration()
    c.environment = ["CAPTURE_DATA": data.path]
    c.activates = false
    c.createsNewApplicationInstance = true
    var done = false
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: c) { app, error in
        capture = app; done = true
        if let error { print(error) }
    }
    while !done { pump(0.02) }
    if capture == nil { finish("CAPTURE did not start") }
    _ = wait(3) { capture!.isFinishedLaunching }
    pump(0.5)
}
func quit() {
    capture!.terminate()
    _ = wait(3) { pump(0.01); return kill(capturePid, 0) != 0 }
}
func startOther() {
    other.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    other.arguments = ["--other-app"]
    try! other.run()
    pump(0.7)
    front(other.processIdentifier)
    if !wait(3, { frontmostPid() == other.processIdentifier }) { finish("the test window did not come to the front") }
}
func point(on s: NSScreen) -> CGPoint {
    let h = NSScreen.screens[0].frame.height
    return CGPoint(x: s.frame.midX + 300, y: h - s.frame.midY + 400)
}
func holds(_ s: NSScreen, _ r: CGRect) -> Bool {
    let h = NSScreen.screens[0].frame.height
    return s.frame.contains(CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height))
}

// MARK: - Tests

if !AXIsProcessTrusted() { print("The terminal needs Accessibility permission."); exit(2) }
if beside {
    if wanted.isEmpty || !wanted.isDisjoint(with: ["shortcuts", "speed"]) {
        print("Quit CAPTURE first: these parts need its shortcuts, or a quiet Mac. Other parts can be named and run beside it."); exit(2)
    }
    // As 1.0.0 left it, with the other shortcuts saved.
    var db: OpaquePointer?
    sqlite3_open(data.appendingPathComponent("capture.db").path, &db)
    let mods = cmdKey | shiftKey | optionKey | controlKey
    sqlite3_exec(db, """
        CREATE TABLE captures (id TEXT PRIMARY KEY NOT NULL, content TEXT NOT NULL, created INTEGER NOT NULL, modified INTEGER NOT NULL);
        CREATE INDEX captures_created ON captures (created);
        CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
        INSERT INTO meta VALUES ('shortcut.capture', '\(kVK_ANSI_S),\(mods)'), ('shortcut.history', '\(kVK_ANSI_I),\(mods)');
        PRAGMA user_version = 1;
        """, nil, nil, nil)
    sqlite3_close(db)
}
func run(_ name: String, _ body: () -> Void) {
    guard wanted.isEmpty || wanted.contains(name) else { return }
    section(name); body()
}
if !wait(45, { idle() > 20 }) { print("Someone is using this Mac; run again when it is idle."); exit(2) }
started = Date()
startOther()
launch()
if frontmostPid() != other.processIdentifier { front(other.processIdentifier); pump(0.3) }

run("capture") {
    check("starts without a window", windows(capturePid).isEmpty)
    let extras = ax(AXUIElementCreateApplication(capturePid), "AXExtrasMenuBar")
    check("has a menu bar item", extras != nil && !children(extras as! AXUIElement).isEmpty)

    for (i, s) in NSScreen.screens.enumerated() {
        CGWarpMouseCursorPosition(point(on: s)); pump(0.1)
        check("monitor \(i + 1): opens and takes the keyboard", openField())
        let f = field() ?? .zero
        check("monitor \(i + 1): on the pointer's monitor, 540 × 180", holds(s, f) && f.size == CGSize(width: 540, height: 180), "\(f)")
        check("monitor \(i + 1): the other app stays active", activePid() == other.processIdentifier)
        type("monitor \(i + 1)"); returnKey()
        check("monitor \(i + 1): saved, closed, keyboard returned", closed() && saved().first == "monitor \(i + 1)", "\(saved())")
    }
    type("back")
    check("typing continues in the other app", wait { typedElsewhere() == "back" }, typedElsewhere())
    check("the other app's Save As did not run",
          (ax(AXUIElementCreateApplication(other.processIdentifier), kAXWindowsAttribute) as? [AXUIElement])?
              .contains { ax($0, kAXTitleAttribute) as? String == "saved as" } == false)
}

run("latency") {
    var opens: [Double] = [], closes: [Double] = []
    for i in 0..<15 {
        var t = Date()
        key(kVK_ANSI_S, hot)
        _ = wait { field() != nil }
        opens.append(-t.timeIntervalSinceNow * 1000)
        _ = wait { frontmostPid() == capturePid }
        type("t\(i)")
        t = Date()
        returnKey()
        _ = wait { field() == nil }
        closes.append(-t.timeIntervalSinceNow * 1000)
        _ = closed()
    }
    opens.sort(); closes.sort()
    print(String(format: "        open: median %.0f ms, worst %.0f ms.  save and close: median %.0f ms, worst %.0f ms",
                 opens[7], opens[14], closes[7], closes[14]))
    check("opens within 100 ms", opens[7] < 100)
    check("saves and closes within 100 ms", closes[7] < 100)
}

run("rapid") {
    let before = saved().count
    let expected = (1...25).map { "rapid \($0)" }
    // No waiting for the window: keys follow the shortcut at once.
    for t in expected { key(kVK_ANSI_S, hot); type(t); returnKey() }
    check("25 captures typed without pausing", wait { saved().count == before + 25 }, "\(saved().count - before)")
    check("all complete and in order", Array(saved().prefix(25)) == expected.reversed(), "\(saved().prefix(25))")
    check("nothing leaked into the other app", !typedElsewhere().contains("rapid"), typedElsewhere())
    _ = closed()
}

run("text") {
    _ = openField()
    type("first line"); key(kVK_Return, .maskShift); type("second line"); key(kVK_Return, .maskShift); key(kVK_Return, .maskShift); type("fourth")
    returnKey()
    check("Shift + Return makes lines", closed() && saved().first == "first line\nsecond line\n\nfourth", "\(saved().first ?? "")")

    let unicode = "é œ ñ 日本語 العربية עברית 👩‍👩‍👧‍👦🇫🇷 “quotes” -- ..."
    _ = openField(); type(unicode); returnKey()
    check("Unicode, unaltered", closed() && saved().first == unicode, saved().first ?? "")

    let long = (1...60).map { "pasted line \($0)" }.joined(separator: "\n")
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(long, forType: .string)
    _ = openField()
    let top = field()?.minY
    key(kVK_ANSI_V, .maskCommand)
    check("grows with the text, from the same top edge", wait { (field()?.height ?? 0) > 400 } && field()?.minY == top, "\(field() ?? .zero)")
    let f = field() ?? .zero
    check("stays on its monitor", NSScreen.screens.contains { holds($0, f) }, "\(f)")
    returnKey()
    check("pastes with ⌘V", closed() && saved().first == long)
    _ = openField()
    check("returns to its size", wait { field()?.height == 180 })
    type("ab"); key(kVK_ANSI_Z, .maskCommand); type("c"); key(kVK_ANSI_A, .maskCommand); key(kVK_ANSI_X, .maskCommand)
    let count = saved().count
    returnKey(); pump(0.2)
    check("ignores Return when empty", saved().count == count)
    type("  "); key(kVK_Return, .maskShift); returnKey(); pump(0.2)
    check("ignores Return when only blank", saved().count == count)
    key(kVK_ANSI_A, .maskCommand); key(kVK_Delete)
    key(kVK_Escape); _ = closed()
    _ = openField(); key(kVK_Escape)
    check("Escape closes and returns the keyboard", closed() && keysReachOther("e2"), typedElsewhere())
}

run("emoji") {
    // The picker borrows the keyboard. macOS then loses track of the app to
    // return it to, unless CAPTURE sees to it.
    for i in 1...3 {
        _ = openField(); key(kVK_Space, [.maskControl, .maskCommand]); pump(0.8)
        if i == 1 { check("the emoji picker does not close the window", field() != nil) }
        // Two to leave the picker, one to leave CAPTURE.
        for _ in 0..<5 where field() != nil { key(kVK_Escape); pump(0.4) }
        check("the keyboard returns after the picker (\(i))", field() == nil && keysReachOther("e\(i)"), typedElsewhere())
    }
}

run("draft") {
    let count = saved().count
    _ = openField(); type("unfinished"); key(kVK_Escape); _ = closed()
    check("Escape saves nothing to the history", saved().count == count)
    quit(); launch(); front(other.processIdentifier); pump(0.3)
    _ = openField(); type(" thought"); key(kVK_ANSI_S, hot)
    check("the shortcut closes it too", closed())
    _ = openField()
    clickOther()
    check("clicking elsewhere closes it", closed())
    _ = openField(); returnKey()
    check("the draft survives all that, and a restart", closed() && saved().first == "unfinished thought", saved().first ?? "")
    _ = openField(); returnKey(); pump(0.2)
    check("and is gone once kept", saved().count == count + 1)
    key(kVK_Escape); _ = closed()
}

run("persistence") {
    _ = openField(); type("before a crash"); returnKey()
    _ = wait { field() == nil }
    kill(capturePid, SIGKILL)
    pump(0.3)
    check("kept when the process is killed as the window closes", saved().first == "before a crash" && query("PRAGMA integrity_check") == ["ok"])
    launch(); front(other.processIdentifier); pump(0.3)
    check("starts again afterwards", openField())
    key(kVK_Escape); _ = closed()
}

run("history") {
    for t in ["Ask Zoë about the crème brûlée", "Second thought\nwith two lines", "A third one"] { _ = openField(); type(t); returnKey(); _ = closed() }
    let count = saved().count
    key(kVK_ANSI_I, hot)
    check("opens and takes the keyboard", wait { plainWindows().count == 1 && frontmostPid() == capturePid })
    check("the other app stays active", activePid() == other.processIdentifier)
    pump(0.3)
    var shown = values(role: kAXStaticTextRole as String)
    let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "EEEE, d MMMM yyyy"
    check("grouped under today", shown.contains(day.string(from: Date())), "\(shown.prefix(8))")
    let clock = DateFormatter(); clock.locale = Locale(identifier: "en_US_POSIX"); clock.dateFormat = "HH:mm:ss"
    let time = Double(query("SELECT max(created) FROM captures").first ?? "") ?? 0
    check("exact local time", shown.contains(clock.string(from: Date(timeIntervalSince1970: time / 1000))))
    let order = ["A third one", "Second thought\nwith two lines", "Ask Zoë about the crème brûlée"].map { shown.firstIndex(of: $0) ?? -1 }
    check("newest first, lines intact", order == order.sorted() && !order.contains(-1), "\(order)")

    type("BRULEE zoe"); pump(0.3)
    shown = values(role: kAXStaticTextRole as String)
    check("search ignores case, accents and order", shown.contains("Ask Zoë about the crème brûlée") && !shown.contains("A third one"), "\(shown)")

    key(kVK_DownArrow); key(kVK_ANSI_C, .maskCommand); pump(0.2)
    check("⌘C copies the selected capture", NSPasteboard.general.string(forType: .string) == "Ask Zoë about the crème brûlée")
    returnKey(); pump(0.2); type(" today"); key(kVK_Return, .maskShift); type("or tomorrow"); returnKey()
    check("Return edits, Return keeps", wait { saved().contains("Ask Zoë about the crème brûlée today\nor tomorrow") }, "\(saved().prefix(4))")
    check("editing keeps the creation time", query("SELECT count(*) FROM captures WHERE modified > created") == ["1"])
    pump(0.2); returnKey(); pump(0.2); type("nonsense"); key(kVK_Escape); pump(0.2)
    check("Escape abandons an edit", !saved().contains { $0.contains("nonsense") } && plainWindows().count == 1)

    let row = query("SELECT id || created || modified || content FROM captures WHERE content LIKE 'Ask%'")
    key(kVK_Delete)
    check("Delete deletes", wait { saved().count == count - 1 })
    pump(0.2); key(kVK_ANSI_Z, .maskCommand)
    check("⌘Z brings it back unchanged", wait { saved().count == count } && query("SELECT id || created || modified || content FROM captures WHERE content LIKE 'Ask%'") == row)

    key(kVK_ANSI_F, .maskCommand); key(kVK_ANSI_A, .maskCommand); key(kVK_Delete); pump(0.2)
    key(kVK_DownArrow); key(kVK_Delete); pump(0.15); key(kVK_Delete); pump(0.15); key(kVK_Delete); pump(0.15)
    check("three deletions", saved().count == count - 3, "\(saved().count) of \(count)")
    for _ in 0..<3 { key(kVK_ANSI_Z, .maskCommand); pump(0.15) }
    check("undone one by one, order restored", saved().count == count && saved().first == "A third one", "\(saved().prefix(3))")

    key(kVK_ANSI_W, .maskCommand)
    check("⌘W closes and returns the keyboard", wait { plainWindows().isEmpty && frontmostPid() == other.processIdentifier })
    check("CAPTURE keeps running", kill(capturePid, 0) == 0)

    key(kVK_ANSI_I, hot)
    check("opens again", wait { plainWindows().count == 1 && frontmostPid() == capturePid })
    pump(0.2)
    clickOther()
    check("the click moves the keyboard", wait { focusedPid() == other.processIdentifier })
    check("history stays open when another window is clicked", keysReachOther("a1") && plainWindows().count == 1)
    _ = openField(); type("with history open"); returnKey()
    check("the keyboard returns to the app, not to the open history", closed() && keysReachOther("a2"))
    pump(0.3)
    check("the open history shows the new capture", values(role: kAXStaticTextRole as String).contains("with history open"))
    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }
    _ = openField(); type("from history"); returnKey()
    check("captured from history, the keyboard returns to history", wait { field() == nil && frontmostPid() == capturePid })
    type("from hist"); pump(0.3)
    check("typing there searches", values(role: kAXTextFieldRole as String).contains("from hist") && !typedElsewhere().contains("from hist"))
    key(kVK_ANSI_I, hot)
    check("the shortcut closes history", wait { plainWindows().isEmpty } && keysReachOther("a3"))
}

run("completion") {
    _ = query("DELETE FROM captures")
    for t in ["alpha one", "alpha two\nsecond line", "beta"] { _ = openField(); type(t); returnKey(); _ = closed() }
    let dates = "SELECT id || created || modified || content FROM captures ORDER BY id"
    let before = query(dates)
    func done() -> [String] { query("SELECT content FROM captures WHERE completed IS NOT NULL ORDER BY created DESC") }
    func shown() -> [String] { pump(0.25); return values(role: kAXStaticTextRole as String).filter { $0.hasPrefix("alpha") || $0 == "beta" } }
    func reopen() { key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }; pump(0.3) }
    reopen()
    check("a checkbox beside each, unchecked", ticks() == [0, 0, 0], "\(ticks())")
    click(boxes()[1])
    check("a click completes", done() == ["alpha two\nsecond line"] && ticks() == [0, 1, 0], "\(done()) \(ticks())")
    check("it stays in the list", shown().count == 3)
    check("with the moment, and nothing else changed", query(dates) == before
        && abs((Double(query("SELECT completed FROM captures WHERE completed IS NOT NULL").first ?? "") ?? 0) / 1000 - Date().timeIntervalSince1970) < 5)
    click(boxes()[1])
    check("a second click reverses it", done().isEmpty && ticks() == [0, 0, 0])
    key(kVK_DownArrow); key(kVK_Space); pump(0.2)
    check("Space does the same for the selected capture", done() == ["beta"], "\(done())")
    key(kVK_DownArrow); key(kVK_Space); pump(0.2)
    returnKey(); pump(0.2); type(" edited"); returnKey(); pump(0.2)
    check("editing keeps it completed", done().contains("alpha two\nsecond line edited"), "\(done())")
    let row = "SELECT id || created || modified || completed || content FROM captures WHERE content LIKE 'alpha two%'"
    let kept = query(row)
    key(kVK_Delete); pump(0.2)
    check("(deleted)", query(row).isEmpty && !kept.isEmpty)
    key(kVK_ANSI_Z, .maskCommand); pump(0.2)
    check("deleted and restored, still completed", query(row) == kept, "\(query(row))")

    exportMenu("Unchecked", from: "Show: All")
    check("filter: unchecked", shown() == ["alpha one"], "\(shown())")
    exportMenu("Completed", from: "Show: Unchecked")
    check("filter: completed", shown().count == 2 && !shown().contains("alpha one"), "\(shown())")
    key(kVK_ANSI_F, .maskCommand); type("alpha")
    check("search within the filter", shown() == ["alpha two\nsecond line edited"], "\(shown())")
    exportMenu("All", from: "Show: Completed")
    check("search across all", shown().count == 2, "\(shown())")
    key(kVK_ANSI_I, hot); _ = closed()
    quit(); launch(); front(other.processIdentifier); pump(0.3)
    reopen()
    check("completion survives a restart, and all are shown again", done().count == 2 && shown().count == 3 && ticks().reduce(0, +) == 2, "\(ticks())")
    key(kVK_ANSI_I, hot); _ = closed()
}

run("clipboard") {
    _ = query("DELETE FROM captures")
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let c = Calendar.current, noon = c.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    let made: [(String, Int, Bool)] = [("now\n\n  two é 👩‍👩‍👧", 0, true), ("day before", 1, false), ("week", 6, false), ("month", 29, true), ("ancient", 400, false)]
    let dates = made.map { c.date(byAdding: .day, value: -$0.1, to: noon)! }
    for (m, d) in zip(made, dates) {
        let ms = Int(d.timeIntervalSince1970 * 1000)
        _ = query("INSERT INTO captures VALUES ('\(m.0.prefix(3))', '\(m.0)', \(ms), \(ms), \(m.2 ? "\(ms)" : "NULL"))")
    }
    func expected(_ which: [Int], _ lead: (Int) -> String) -> String {
        which.map { "- " + lead($0) + (made[$0].0 == made[0].0 ? "now\n\n    two é 👩‍👩‍👧" : made[$0].0) }.joined(separator: "\n")
    }
    let formats: [(String, (Int) -> String)] = [("Copy as Bullet List", { _ in "" }), ("Copy with Timestamps", { f.string(from: dates[$0]) + "  " }),
                                                ("Copy as Checklist", { made[$0].2 ? "[x] " : "[ ] " })]
    let periods: [(String, [Int])] = [("Today", [0]), ("Yesterday", [1]), ("Last 7 Days", [0, 1, 2]), ("Last 30 Days", [0, 1, 2, 3]), ("All Captures", [0, 1, 2, 3, 4])]
    func files() -> [String: Date] {
        var out: [String: Date] = [:]
        for dir in [data, FileManager.default.temporaryDirectory] {
            for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where dir == data || u.path.lowercased().contains("capture") {
                out[u.path] = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date
            }
        }
        return out
    }
    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }; pump(0.4)
    let rows = query("SELECT id || content || created || modified || ifnull(completed, '-') FROM captures ORDER BY id"), filesBefore = files()
    for (period, which) in periods {
        for (format, lead) in formats {
            NSPasteboard.general.clearContents()
            exportMenu(period, format)
            check("\(period), \(format)", wait(1) { clipboard() == expected(which, lead) }, clipboard())
        }
    }
    check("says so", values(role: kAXStaticTextRole as String).contains("Copied 5 captures"))
    check("and stops saying so", wait(3) { !values(role: kAXStaticTextRole as String).contains("Copied 5 captures") })

    exportMenu("Custom Dates"); pump(0.2)
    check("custom dates start with today, counted", values(role: kAXStaticTextRole as String).contains("1 capture"))
    // From: the day a week back, typed into the first field with the arrows of its day part.
    let from = captureElements().first { [ax($0, kAXDescriptionAttribute) as? String, ax($0, kAXTitleAttribute) as? String].contains("From") }
    check("(date field found)", from != nil)
    if let from {
        AXUIElementSetAttributeValue(from, kAXValueAttribute as CFString, dates[2] as CFDate); pump(0.3)
        check("the count follows the dates", values(role: kAXStaticTextRole as String).contains("3 captures"), "\(values(role: kAXStaticTextRole as String))")
        exportMenu("Copy as Checklist", from: "Export these dates")
        check("custom dates, Copy as Checklist", wait(1) { clipboard() == expected([0, 1, 2], formats[2].1) }, clipboard())
    }
    check("copying left the data and the disk alone",
          query("SELECT id || content || created || modified || ifnull(completed, '-') FROM captures ORDER BY id") == rows && Set(files().keys) == Set(filesBefore.keys))

    exportMenu("Custom Dates"); pump(0.2); key(kVK_Escape); pump(0.2)
    check("Escape closes the dates, not the window", plainWindows().count == 1 && !captureElements().contains { ax($0, kAXDescriptionAttribute) as? String == "From" })
    key(kVK_ANSI_I, hot); _ = closed()
}

run("checklist") {
    _ = query("DELETE FROM captures")
    let c = Calendar.current, noon = c.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    for (id, text, days, done) in [("a", "first\n\n  indented é 👩‍👩‍👧\nlast", 0, true), ("b", "# not a title", 0, false), ("c", "yesterday", 1, true), ("d", "week", 6, false), ("e", "older\nstill", 7, true)] {
        let ms = Int(c.date(byAdding: .day, value: -days, to: noon)!.timeIntervalSince1970 * 1000) - (id == "b" ? 1 : 0)
        _ = query("INSERT INTO captures VALUES ('\(id)', '\(text)', \(ms), \(ms), \(done ? "\(ms)" : "NULL"))")
    }
    let today = "- [x] first\n\n    indented é 👩‍👩‍👧\n  last\n- [ ] # not a title\n", yesterday = "- [x] yesterday\n"
    let week = today + yesterday + "- [ ] week\n", everything = week + "- [x] older\n  still\n"
    let rows = "SELECT id || content || created || modified || ifnull(completed, '-') FROM captures ORDER BY id", before = query(rows)
    func file(_ name: String) -> String { (try? String(contentsOf: scratch.appendingPathComponent(name), encoding: .utf8)) ?? "(no file)" }
    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }; pump(0.4)
    for (period, name, expected) in [("Today", "today.md", today), ("Yesterday", "yesterday.md", yesterday), ("Last 7 Days", "week.md", week), ("All Captures", "all.md", everything)] {
        exportMenu(period, "Export as Checklist…"); choose(name)
        check("\(period): the file is exact", wait(3) { file(name) == expected }, file(name))
    }
    exportMenu("Custom Dates")
    // The menu takes a moment to leave, and only then do the dates appear.
    check("custom dates: today, counted", wait { values(role: kAXStaticTextRole as String).contains("2 captures") })
    exportMenu("Export as Checklist…", from: "Export these dates"); choose("custom.md")
    check("custom dates: the file is exact", wait(3) { file("custom.md") == today }, file("custom.md"))
    // The two older formats, whole, with completed captures among them.
    func document(_ title: String, _ day: String, _ time: (String) -> String, _ text: String) -> String {
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = "EEEE, d MMMM yyyy"
        return [title, day + d.string(from: noon), time("12:00:00") + text, time("11:59:59") + "# not a title"].joined(separator: "\n\n") + "\n"
    }
    exportMenu("Today", "Export as Markdown…"); choose("doc.md")
    let md = document("# CAPTURE", "## ", { "**\($0)**\n\n" }, "first\n\n  indented é 👩‍👩‍👧  \nlast")
    check("Markdown is as before", wait(3) { file("doc.md") == md }, file("doc.md"))
    exportMenu("Today", "Export as Plain Text…"); choose("doc.txt")
    let txt = document("CAPTURE", "", { $0 + "\n" }, "first\n\n  indented é 👩‍👩‍👧\nlast")
    check("plain text is as before", wait(3) { file("doc.txt") == txt }, file("doc.txt"))
    check("the captures are untouched", query(rows) == before)
    key(kVK_ANSI_I, hot); _ = closed()
}

run("files") {
    for t in ["one", "two\nlines", "three"] { _ = openField(); type(t); returnKey(); _ = closed() }
    let before = query("SELECT id || created || modified || content FROM captures ORDER BY id")
    check("(three to export)", before.count >= 3)
    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }; pump(0.2)
    for (n, name, start) in [(1, "out.md", "# CAPTURE\n"), (2, "out.txt", "CAPTURE\n")] {
        exportMenu("All Captures", n == 1 ? "Export as Markdown…" : "Export as Plain Text…"); choose(name)
        let f = scratch.appendingPathComponent(name)
        _ = wait(3) { FileManager.default.fileExists(atPath: f.path) }
        let t = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        check("exports \(name)", t.hasPrefix(start) && t.contains("two") && t.contains("three"), t)
    }
    key(kVK_ANSI_I, hot)
    check("the keyboard returns after a save dialog", wait { plainWindows().isEmpty && activePid() == other.processIdentifier && frontmostPid() == other.processIdentifier } && keysReachOther("a4"))

    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }
    key(kVK_ANSI_Comma, .maskCommand); pump(0.4)
    check("⌘, opens settings", plainWindows().count == 2)
    _ = press("Back Up…"); choose("backup.json")
    let backup = scratch.appendingPathComponent("backup.json")
    check("backs up", wait(3) { FileManager.default.fileExists(atPath: backup.path) })
    _ = query("DELETE FROM captures")
    check("(emptied)", saved().isEmpty)
    _ = press("Restore…"); choose("backup.json")
    check("restores every capture exactly", wait(3) { query("SELECT id || created || modified || content FROM captures ORDER BY id") == before }, "\(saved())")
    pump(0.3)
    key(kVK_ANSI_W, .maskCommand); pump(0.2); key(kVK_ANSI_W, .maskCommand)
    check("both windows close, keyboard returned", wait { plainWindows().isEmpty && frontmostPid() == other.processIdentifier })
}

/// The same measurements for any version: run it on two builds and compare.
run("speed") {
    quit()
    let hasCompletion = !query("SELECT 1 FROM pragma_table_info('captures') WHERE name = 'completed'").isEmpty
    _ = query("DELETE FROM captures")
    _ = query("""
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5000)
        INSERT INTO captures (id, content, created, modified) SELECT 'n' || i, 'Capture number ' || i || ' about é' || (i % 97) || char(10) || 'and a second line',
            \(Int(Date().timeIntervalSince1970 * 1000)) - i * 600000, 0 FROM n
        """)
    _ = query("UPDATE captures SET modified = created" + (hasCompletion ? ", completed = CASE WHEN rowid % 3 = 0 THEN created END" : ""))
    func ms(_ s: [Double]) -> String { String(format: "median %.0f ms, worst %.0f ms", s.sorted()[s.count / 2] * 1000, s.max()! * 1000) }
    func timed(_ condition: () -> Bool) -> Double { let t = Date(); _ = wait(5, condition); return -t.timeIntervalSinceNow }
    var starts: [Double] = []
    for _ in 0..<7 {
        let t = Date()
        let c = NSWorkspace.OpenConfiguration()
        c.environment = ["CAPTURE_DATA": data.path]; c.activates = false; c.createsNewApplicationInstance = true
        capture = nil
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: c) { app, _ in DispatchQueue.main.async { capture = app } }
        while capture == nil { pump(0.002) }
        _ = wait(5) { ax(AXUIElementCreateApplication(capturePid), "AXExtrasMenuBar") != nil }
        starts.append(-t.timeIntervalSinceNow)
        pump(0.2)
        quit()
    }
    print("        launch to menu bar: \(ms(starts))")
    launch(); front(other.processIdentifier); pump(0.5)
    func footprint() -> Double {
        var u = rusage_info_v4()
        withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { _ = proc_pid_rusage(capturePid, RUSAGE_INFO_V4, $0) } }
        return Double(u.ri_phys_footprint) / 1_048_576
    }
    print(String(format: "        memory at rest: %.1f MB", footprint()))
    var opens: [Double] = [], searches: [Double] = []
    for _ in 0..<9 {
        key(kVK_ANSI_I, hot)
        opens.append(timed { plainWindows().count == 1 })
        _ = wait { frontmostPid() == capturePid }
        // Finding the table visits every row, which costs CAPTURE memory that
        // ordinary use does not: compare the figures between versions only.
        let table = captureElements().first { [kAXTableRole as String, kAXOutlineRole as String].contains(ax($0, kAXRoleAttribute) as? String) }!
        func shown() -> Int { var n: CFIndex = 0; AXUIElementGetAttributeValueCount(table, kAXRowsAttribute as CFString, &n); return n }
        for letter in ["4", "9", "9"] {
            let before = shown()
            let t = Date()
            key(kVK_ANSI_A, text: letter)
            // Each letter leaves fewer captures.
            _ = wait { shown() != before }
            searches.append(-t.timeIntervalSinceNow)
        }
        if searches.count == 3 { print(String(format: "        memory with 5000 captures shown: %.1f MB", footprint())) }
        key(kVK_ANSI_I, hot); _ = closed()
    }
    print("        history opens, 5000 captures: \(ms(opens))")
    print("        search, per letter: \(ms(searches))")
    pump(0.5)
    print(String(format: "        memory after closing: %.1f MB", footprint()))
    // Opening again and again must settle, not grow.
    var settled: [String] = []
    for i in 1...40 {
        key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }
        key(kVK_ANSI_I, hot); _ = closed()
        if i % 10 == 0 { settled.append(String(format: "%.1f", footprint())) }
    }
    print("        memory after 10, 20, 30 and 40 more openings: \(settled.joined(separator: ", ")) MB")
    check("history opens within 300 ms", opens.sorted()[4] < 0.3)
}

run("shortcuts") {
    func texts() -> String { pump(0.3); return values(role: kAXStaticTextRole as String).joined(separator: " | ") }
    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }
    key(kVK_ANSI_Comma, .maskCommand); pump(0.3)
    check("explains Save As and Duplicate", texts().contains("Save As or Duplicate"), texts())
    let record = "Capture shortcut"
    _ = press(record); pump(0.1); key(kVK_ANSI_I, hot)
    check("refuses its own other shortcut", texts().contains("is already used by CAPTURE."), texts())
    _ = press(record); pump(0.1); key(kVK_ANSI_K)
    check("refuses a plain letter", texts().contains("Include"), texts())
    key(kVK_Escape); pump(0.1)
    let odd: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
    _ = press(record); pump(0.1); key(kVK_ANSI_K, odd); pump(0.2)
    key(kVK_ANSI_W, .maskCommand); pump(0.2); key(kVK_ANSI_W, .maskCommand); _ = closed()
    key(kVK_ANSI_K, odd)
    check("a new shortcut works at once", wait { field() != nil }); key(kVK_Escape); _ = closed()
    key(kVK_ANSI_S, hot); pump(0.3)
    check("the old one no longer opens CAPTURE", field() == nil)
    check("and reaches the other app again", keysReachOther("s1")
        && (ax(AXUIElementCreateApplication(other.processIdentifier), kAXWindowsAttribute) as? [AXUIElement])?
            .contains { ax($0, kAXTitleAttribute) as? String == "saved as" } == true)
    quit(); launch(); front(other.processIdentifier); pump(0.3)
    key(kVK_ANSI_K, odd)
    check("and is remembered", wait { field() != nil }); key(kVK_Escape); _ = closed()
    quit()

    // SESSION and macOS answer to these before a recorder could, so they are
    // given as saved shortcuts rather than typed.
    _ = query("UPDATE meta SET value = '\(kVK_ANSI_S),\(controlKey | optionKey)' WHERE key = 'shortcut.capture'")
    _ = query("INSERT INTO meta VALUES ('shortcut.history', '\(kVK_ANSI_4),\(cmdKey | shiftKey)')")
    launch()
    check("refuses SESSION's ⌃⌥S", texts().contains("⌃⌥S belongs to SESSION."), texts())
    check("refuses the macOS screenshot shortcut", texts().contains("⇧⌘4 is used by macOS."), texts())
    quit()
    _ = query("DELETE FROM meta")

    let h = Process(), out = Pipe()
    h.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); h.arguments = ["--hold"]; h.standardOutput = out
    try! h.run(); holder = h
    print("        " + String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .newlines))
    launch()
    check("says so when another app holds the shortcut", texts().contains("⇧⌘S is held by another app."), texts())
    h.terminate(); holder = nil
    quit(); launch(); front(other.processIdentifier); pump(0.3)
    check("works again once it is free", windows(capturePid).isEmpty && openField())
    key(kVK_Escape); _ = closed()
}

run("fullscreen") {
    guard let w = (ax(AXUIElementCreateApplication(other.processIdentifier), kAXWindowsAttribute) as? [AXUIElement])?.first else { return }
    AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue); pump(2)
    check("(the other app is full screen)", ax(w, "AXFullScreen") as? Bool == true)
    let otherWindow = windows(other.processIdentifier).map(\.id)
    for (i, s) in NSScreen.screens.enumerated() {
        CGWarpMouseCursorPosition(point(on: s)); pump(0.1)
        let ok = openField()
        check("monitor \(i + 1): capture opens over it", ok && holds(s, field() ?? .zero) && windows(other.processIdentifier).map(\.id) == otherWindow)
        type("full screen \(i + 1)"); returnKey()
        check("monitor \(i + 1): saved, keyboard returned", closed() && saved().first == "full screen \(i + 1)")
    }
    key(kVK_ANSI_I, hot)
    check("history opens over it", wait { plainWindows().count == 1 && frontmostPid() == capturePid } && windows(other.processIdentifier).map(\.id) == otherWindow)
    key(kVK_ANSI_I, hot)
    check("and closes", wait { plainWindows().isEmpty })
    check("the keyboard returns", keysReachOther("a5"), typedElsewhere())
    AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanFalse); pump(1.5)
}

run("session") {
    guard let session = NSRunningApplication.runningApplications(withBundleIdentifier: "local.session.app").first else {
        print("  SKIPPED  SESSION is not running"); return
    }
    let pid = session.processIdentifier
    // Hidden or not, whatever it was must be the same afterwards.
    func state() -> [CGRect] { windows(pid).map(\.frame) }
    let before = state()
    print("        SESSION shows \(before.count) window(s)")
    for t in ["beside", "SESSION"] { _ = openField(); type(t); returnKey(); _ = closed() }
    key(kVK_ANSI_I, hot); _ = wait { frontmostPid() == capturePid }; key(kVK_ANSI_I, hot); _ = closed()
    check("SESSION's windows did not change", state() == before, "\(before) \(state())")
    let toggle: CGEventFlags = [.maskControl, .maskAlternate]
    key(kVK_ANSI_S, toggle)
    check("⌃⌥S still hides or shows SESSION", wait { state().isEmpty != before.isEmpty }, "\(before) \(state())")
    check("and opens nothing in CAPTURE", windows(capturePid).isEmpty)
    pump(0.5)
    key(kVK_ANSI_S, toggle)
    check("⌃⌥S again puts it back as it was", wait { state() == before }, "\(before) \(state())")
    check("SESSION is the same running process", kill(pid, 0) == 0 && !session.isTerminated)
}
finish()
