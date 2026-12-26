// Drives the packaged application like a person would: real key events and drags, real
// windows, throwaway data, and a clipboard with a name of its own. The real
// clipboard is never touched. See tools/test-app.sh.
//
// It works against a small text window of its own ("the other app"). Before
// every key it checks that nobody is using the keyboard or mouse, and that the
// key can only reach that window or CLIP. If not, it stops.
import AppKit
import Carbon
import CryptoKit
import SQLite3
import WebKit

// MARK: - The other app

final class OtherApp: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 60, y: 120, width: 700, height: 300), styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.title = "CLIP test"
        let text = NSTextView(frame: window.contentView!.bounds)
        text.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(text)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
    }
}
if CommandLine.arguments.dropFirst().first == "--other-app" {
    let other = OtherApp()
    NSApplication.shared.setActivationPolicy(.regular)
    NSApp.delegate = other
    NSApp.run()
}
/// A window that takes drops, on the display with the given number. Its title says what
/// arrived, so that this also works from inside a sandbox.
final class DropView: NSView {
    var drops = 0
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { .copy }
    /// The images of a document, and its words.
    static func whole(_ d: Data?, _ sum: (Data?) -> String) -> String {
        guard let d, let s = NSAttributedString(rtfd: d, documentAttributes: nil) else { return "" }
        return describe(s, sum)
    }
    static func describe(_ s: NSAttributedString, _ sum: (Data?) -> String) -> String {
        var all: [String] = []
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, _, _ in if let a = v as? NSTextAttachment { all.append(sum(a.fileWrapper?.regularFileContents)) } }
        return all.joined(separator: " ") + "|" + s.string.replacingOccurrences(of: "\u{fffc}", with: "")
    }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        drops += 1
        func sum(_ d: Data?) -> String { d.map { SHA256.hash(data: $0).prefix(6).map { String(format: "%02x", $0) }.joined() } ?? "-" }
        let items = (i.draggingPasteboard.pasteboardItems ?? []).map { p -> [String: String] in
            let link = p.string(forType: .fileURL).flatMap(URL.init(string:))
            return ["types": p.types.map(\.rawValue).joined(separator: " "), "png": sum(p.data(forType: .png)), "rtf": sum(p.data(forType: .rtf)), "html": sum(p.data(forType: .html)),
                    "text": p.string(forType: .string) ?? "", "url": p.string(forType: .URL) ?? "",
                    "doc": Self.whole(p.data(forType: .init("com.apple.flat-rtfd")), sum), "pictures": "\((p.string(forType: .html) ?? "").components(separatedBy: "src=\"data:image").count - 1)",
                    "file": link.map { sum(try? Data(contentsOf: $0)) } ?? "", "name": link?.lastPathComponent ?? ""]
        }
        window!.title = String(decoding: try! JSONSerialization.data(withJSONObject: ["drops": drops, "items": items]), as: UTF8.self)
        return true
    }
}
if CommandLine.arguments.dropFirst().first == "--target" {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let s = NSScreen.screens[Int(CommandLine.arguments[2])!].frame
    let w = NSPanel(contentRect: NSRect(x: s.midX - 200, y: s.midY - 330, width: 400, height: 240), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    w.title = "waiting"; w.level = .statusBar; w.hidesOnDeactivate = false
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let v = DropView(); v.registerForDraggedTypes([.fileURL, .png, .tiff, .rtf, .html, .string, .URL])
    w.contentView = v
    w.orderFrontRegardless()
    NSApp.run()
}
/// One ordinary field, by kind, that takes drops the way macOS does it. Its title says what is in it.
if CommandLine.arguments.dropFirst().first == "--field" {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let kind = CommandLine.arguments[2], s = NSScreen.screens[Int(CommandLine.arguments[3])!].frame, r = NSRect(x: 0, y: 0, width: 400, height: 240)
    let w = NSPanel(contentRect: NSRect(x: s.midX - 200, y: s.midY - 330, width: 400, height: 240), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    w.level = .statusBar; w.hidesOnDeactivate = false; w.title = "waiting"; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    func sum(_ d: Data?) -> String { d.map { SHA256.hash(data: $0).prefix(6).map { String(format: "%02x", $0) }.joined() } ?? "-" }
    var read: () -> Void = {}
    if kind == "webkit" {
        let v = WKWebView(frame: r); w.contentView = v
        v.loadHTMLString("<div id=e contenteditable style='height:220px;font:14px sans-serif'></div>", baseURL: nil)
        read = { v.evaluateJavaScript("[...e.querySelectorAll('img')].map(i=>i.naturalWidth).join(' ') + '|' + e.innerText.trim()") { r, _ in if let r = r as? String, r != "|" { w.title = r } } }
    } else if kind == "field" {
        let v = NSTextField(frame: r); w.contentView = v; read = { if !v.stringValue.isEmpty { w.title = "|" + v.stringValue } }
    } else {
        let v = NSTextView(frame: r); v.isRichText = kind != "plain"; v.importsGraphics = kind == "graphics"; w.contentView = v
        read = { if v.textStorage!.length > 0 { w.title = DropView.describe(v.textStorage!, sum) } }
    }
    w.orderFrontRegardless()
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in read() }
    NSApp.run()
}
/// A made-up chat, in a page. It takes files and, unless it is of the kind "both", leaves
/// the text. ⌘V gives it the clipboard of the test, never the real one. Its title says:
/// drops, files, times ⌘V, times Return, other keys, copies of the text, and the text's start.
enum Chat {
    static func page(_ kind: String, _ text: String) -> String {
        let quoted = String(decoding: try! JSONSerialization.data(withJSONObject: [text]), as: UTF8.self)
        func box(_ label: String, _ draft: String = "") -> String { "<div class='ProseMirror' role=textbox aria-multiline=true aria-label='\(label)' contenteditable style='height:70px;overflow:auto;border:1px solid'>\(draft)</div>" }
        let fields = ["terminal": box("Terminal input"), "two": box("Ask ChatGPT") + box("Ask for changes"), "password": "<input type=password aria-label='Ask ChatGPT' class=ProseMirror>", "draft": box("Ask ChatGPT", "My draft. ")][kind] ?? box("Ask ChatGPT")
        return """
        <meta charset=utf-8><title>waiting</title><body style="margin:0;font:13px sans-serif"><div style="height:230px">Messages</div><div>\(fields)</div><script>
        const want = \(quoted)[0], kind = '\(kind)', bare = t => t.replace(/\\s+/g, ''), box = () => document.querySelector('.ProseMirror');
        let drops = 0, files = 0, pastes = 0, returns = 0, keys = 0;
        const show = () => { const t = bare(box().innerText || box().value || ''); document.title = [drops, files, pastes, returns, keys, t.split(bare(want)).length - 1, t.slice(0, 7)].join(' ') };
        const add = t => { document.execCommand('insertText', false, t); setTimeout(show, 50) };
        const pasted = t => { pastes++; add(t) };
        addEventListener('keydown', e => { if (e.key === 'Meta') return; e.preventDefault(); if (e.metaKey && e.key === 'v') return pasted(want); e.key === 'Enter' ? returns++ : keys++; show() }, true);
        addEventListener('dragover', e => e.preventDefault()); 
        addEventListener('drop', e => { e.preventDefault(); drops++; files += e.dataTransfer.files.length; if (kind === 'both') { box().focus(); add(want) } show() });
        </script>
        """
    }
}
final class ChatView: WKWebView {
    var board = NSPasteboard.general.name
    /// Takes only the first of the images, like an app with a limit.
    var takesOne = false
    // The engine would ask for all of them while they are over it.
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { takesOne ? .copy : super.draggingEntered(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { takesOne ? .copy : super.draggingUpdated(i) }
    override func draggingExited(_ i: NSDraggingInfo?) { if !takesOne { super.draggingExited(i) } }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        guard takesOne else { return super.performDragOperation(i) }
        _ = i.draggingPasteboard.pasteboardItems?.first { $0.types.contains(.png) }?.data(forType: .png)
        evaluateJavaScript("drops++; files++; show()"); return true
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "v", board != .general else { return super.performKeyEquivalent(with: e) }
        let t = NSPasteboard(name: board).string(forType: .string) ?? ""
        evaluateJavaScript("pasted(\(String(decoding: try! JSONSerialization.data(withJSONObject: [t]), as: UTF8.self))[0])")
        return true
    }
}
if CommandLine.arguments.dropFirst().first == "--chat" {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let a = CommandLine.arguments, s = NSScreen.screens[Int(a[3])!].frame
    let w = NSWindow(contentRect: NSRect(x: s.midX - 200, y: s.midY - 330, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    w.level = .floating; w.title = "waiting"; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let v = ChatView(frame: NSRect(x: 0, y: 0, width: 400, height: 400)); v.board = .init(a[4]); v.takesOne = a[2] == "one"; w.contentView = v
    v.loadHTMLString(Chat.page(a[2], a[5]), baseURL: nil)
    w.orderFrontRegardless()
    // As Terminal does with its secure keyboard entry.
    if a[2] == "secure" { EnableSecureEventInput() }
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in if let t = v.title, !t.isEmpty { w.title = t } }
    NSApp.run()
}
/// Holds ⌃⌥V for itself, like a conflicting utility.
if CommandLine.arguments.dropFirst().first == "--hold" {
    var r: EventHotKeyRef?
    _ = NSApplication.shared
    _ = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey), EventHotKeyID(signature: 1, id: 1), GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &r)
    NSApp.run()
}

// MARK: - Leaving nothing behind

/// Ends and removes all that a test run started, whether or not the run still exists.
/// Everything belongs to its folder: programs have it in their arguments or environment,
/// and `opened` lists what was opened in other apps. Nothing else is touched.
enum Tidy {
    static func note(_ what: String, in folder: URL) {
        let f = folder.appendingPathComponent("opened"), old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (old + what + "\n").write(to: f, atomically: true, encoding: .utf8)
    }
    @discardableResult static func shell(_ path: String, _ a: [String], limit: Double = 8) -> String {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: path); p.arguments = a; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        // Never waits for an answer to a dialog.
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if p.isRunning { p.terminate() } }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self)
    }
    static func programs(of folder: URL) -> [pid_t] {
        shell("/bin/ps", ["-axEww", "-o", "pid=,command="]).split(separator: "\n").filter { $0.contains(folder.lastPathComponent) && !$0.contains(" --tidy ") }
            .compactMap { pid_t($0.split(separator: " ")[0]) }.filter { $0 != getpid() }
    }
    static func end(_ find: () -> [pid_t]) {
        for signal in [SIGTERM, SIGKILL] {
            find().forEach { kill($0, SIGCONT); kill($0, signal) }
            let until = Date() + 3
            while !find().isEmpty, Date() < until { usleep(100_000) }
        }
    }
    static func all(_ folder: URL) {
        guard folder.lastPathComponent.hasPrefix("clip-drive-"), FileManager.default.fileExists(atPath: folder.path) else { return }
        let opened = Set(((try? String(contentsOf: folder.appendingPathComponent("opened"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        for s in opened where s.hasPrefix("agent ") { shell("/bin/launchctl", ["bootout", "gui/\(getuid())/\(s.dropFirst(6))"]) }
        end { programs(of: folder) }
        if opened.contains("terminal") {
            reader(folder)
            if opened.contains("terminal started") { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").first?.terminate() }
        }
        // Asking an app that is not running would start it. One by one: Finder cannot close a list.
        func script(_ app: String, _ id: String, _ s: String) { if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { shell("/usr/bin/osascript", ["-e", "tell application \"\(app)\"\n\(s)\nend tell"]) } }
        func each(_ what: String, _ path: String) -> String { "repeat with n from (count of \(what)s) to 1 by -1\ntry\nif \(path) contains \"/\(folder.lastPathComponent)/\" then close \(what) n" }
        if opened.contains("textedit") {
            script("TextEdit", "com.apple.TextEdit", each("document", "path of document n") + " saving no\nend try\nend repeat")
            if opened.contains("textedit started") { script("TextEdit", "com.apple.TextEdit", "if (count of documents) is 0 then quit") }
        }
        if opened.contains("finder") { script("Finder", "com.apple.finder", each("Finder window", "POSIX path of (target of Finder window n as alias)") + "\nend try\nend repeat") }
        // A button that is down on the screen, but not on the mouse.
        if CGEventSource.buttonState(.combinedSessionState, button: .left), !CGEventSource.buttonState(.hidSystemState, button: .left), let at = CGEvent(source: nil)?.location {
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cgSessionEventTap)
        }
        NSPasteboard(name: .init("local.clip.drive.\(folder.lastPathComponent.dropFirst(11))")).releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }
    /// The program in the Terminal window, then the window. It says itself who and where it is.
    static func reader(_ folder: URL) {
        let f = folder.appendingPathComponent("apps/reader"), until = Date() + 3
        var who: [Substring] = []; while who.count != 2, Date() < until { who = ((try? String(contentsOf: f, encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace); if who.count != 2 { usleep(100_000) } }
        guard who.count == 2, let pid = pid_t(who[0]) else { return }
        let tty = String(who[1])
        // Only if it is still that program: numbers are used again.
        end { ["cat", "sh"].contains(shell("/bin/ps", ["-o", "comm=", "-p", "\(pid)"]).split(separator: "/").last.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? "") && tty.hasSuffix(shell("/bin/ps", ["-o", "tty=", "-p", "\(pid)"]).trimmingCharacters(in: .whitespacesAndNewlines)) ? [pid] : [] }
        usleep(700_000)
        // Without a program in it, Terminal does not ask. A window in use never matches.
        shell("/usr/bin/osascript", ["-e", """
        if application "Terminal" is running then tell application "Terminal"
        repeat with i in (get id of every window)
        try
        set w to window id i
        if (count of tabs of w) is 1 and (tty of tab 1 of w) is "\(tty)" and (count of processes of tab 1 of w) is 0 then close w saving no
        end try
        end repeat
        end tell
        """])
    }
}
/// The caretaker: waits for the end of a run, however it ends, even by Force Quit.
if CommandLine.arguments.dropFirst().first == "--tidy" {
    setsid(); [SIGINT, SIGTERM, SIGHUP].forEach { signal($0, SIG_IGN) }
    let pid = pid_t(CommandLine.arguments[3])!
    while kill(pid, 0) == 0 { usleep(200_000) }
    Tidy.all(URL(fileURLWithPath: CommandLine.arguments[2])); exit(0)
}

// MARK: - Reporting

setvbuf(stdout, nil, _IOLBF, 0)
var passed = 0, failed = 0
func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { passed += 1; print("  ok    \(what)") } else { failed += 1; print("  FAIL  \(what)  \(detail())") }
}
func measure(_ s: String) { print("        \(s)") }

// MARK: - Setting

let appPath = CommandLine.arguments[1]
let wanted = Set(CommandLine.arguments.dropFirst(2))
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clip-drive-\(getpid())")
var data = scratch.appendingPathComponent("data")
try! FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
setenv("CLIP_DRIVE", scratch.path, 1) // for all that is started from here
do {
    let c = Process(); c.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); c.arguments = ["--tidy", scratch.path, "\(getpid())"]; try! c.run()
    // The caretaker does the rest.
    for s in [SIGINT, SIGTERM, SIGHUP, SIGALRM] { signal(s) { _ in _exit(130) } }
    // Runs that lost even their caretaker, for example in a power cut.
    for f in (try? FileManager.default.contentsOfDirectory(at: scratch.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [] {
        if f.lastPathComponent.hasPrefix("clip-drive-"), let pid = pid_t(f.lastPathComponent.dropFirst(11)), kill(pid, 0) != 0 { Tidy.all(f) }
    }
}
let startedBy = getppid()
let boardName = "local.clip.drive.\(getpid())"
let board = NSPasteboard(name: .init(boardName))
var realCount = 0
let frontBefore = NSWorkspace.shared.frontmostApplication
let mouseBefore = CGEvent(source: nil)!.location
var other = Process(), holder: Process?, targets: [Process] = []
var clip: NSRunningApplication?
var clipPid: pid_t { clip?.processIdentifier ?? 0 }

func finish(_ why: String? = nil) -> Never {
    if let why { failed += 1; print("  STOPPED  \(why)") }
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: mouseBefore, mouseButton: .left).map { if pressed { $0.post(tap: .cgSessionEventTap) } }
    Tidy.all(scratch)
    CGWarpMouseCursorPosition(mouseBefore)
    if let frontBefore { front(frontBefore.processIdentifier) }
    print("\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}
var pressed = false
func pump(_ seconds: Double) { RunLoop.current.run(until: Date() + seconds) }
func wait(_ seconds: Double = 2, _ condition: () -> Bool) -> Bool {
    let end = Date() + seconds
    while Date() < end { if condition() { return true }; usleep(3_000) }
    return condition()
}

// MARK: - Accessibility and windows

func ax(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}
func children(_ e: AXUIElement) -> [AXUIElement] { ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] { depth > 12 ? [e] : [e] + children(e).flatMap { all($0, depth + 1) } }
func front(_ pid: pid_t) { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue) }
func activePid() -> pid_t { pump(0.002); return NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
/// CLIP takes keys without becoming the active application, so it is asked first. It also
/// answers while its sidebar is only in view: what is typed is the proof of who has the keyboard.
func keyPid() -> pid_t {
    if clipPid != 0, ax(AXUIElementCreateApplication(clipPid), kAXFocusedWindowAttribute) != nil { return clipPid }
    return activePid()
}
func axWindows(_ pid: pid_t) -> [AXUIElement] { ax(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? [] }
func window(_ title: String) -> AXUIElement? { axWindows(clipPid).first { ax($0, kAXTitleAttribute) as? String == title } }
/// On the screen, as the window server sees it.
func shown(_ pid: pid_t) -> [(id: Int, name: String, frame: CGRect)] {
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return l.filter { $0["kCGWindowOwnerPID"] as? pid_t == pid && ($0["kCGWindowLayer"] as! Int) < 25 }.map {
        ($0["kCGWindowNumber"] as! Int, $0["kCGWindowName"] as? String ?? "", CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!)
    }
}
func isOpen() -> Bool { !shown(clipPid).isEmpty }
/// The passing word near the bottom of the screen; the menu bar item is much smaller.
func notice() -> Bool {
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return l.contains { $0["kCGWindowOwnerPID"] as? pid_t == clipPid && CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!.width > 100 && ($0["kCGWindowLayer"] as! Int) >= 25 }
}
func labels(_ title: String = "CLIP") -> [String] {
    window(title).map { all($0) }?.flatMap { e in [kAXValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute].compactMap { ax(e, $0) as? String } } ?? []
}
/// The rows of the history, by what they say.
func listed() -> [String] {
    guard let w = window("CLIP") else { return [] }
    return all(w).filter { ax($0, kAXRoleAttribute) as? String == kAXRowRole as String }.compactMap { row in
        all(row).lazy.compactMap { ax($0, kAXDescriptionAttribute) as? String }.first { !$0.isEmpty }
    }.filter { $0.contains(", ") }
}
func press(_ title: String, in name: String) -> Bool {
    guard let b = window(name).map({ all($0) })?.first(where: {
        ax($0, kAXRoleAttribute) as? String == kAXButtonRole as String && [ax($0, kAXTitleAttribute) as? String, ax($0, kAXDescriptionAttribute) as? String].contains(title)
    }) else { return false }
    AXUIElementSetMessagingTimeout(b, 0.5)
    AXUIElementPerformAction(b, kAXPressAction as CFString)
    return true
}
func typed() -> String {
    axWindows(other.processIdentifier).flatMap { all($0) }.first { ax($0, kAXRoleAttribute) as? String == kAXTextAreaRole as String }.flatMap { ax($0, kAXValueAttribute) as? String } ?? ""
}

// MARK: - Keys

func idle() -> Double {
    [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!
}
var started = Date()
func guardUser() {
    if getppid() != startedBy { finish("the program that started this is gone") }
    if idle() < -started.timeIntervalSinceNow { finish("someone is using this Mac; run again when it is idle") }
    let p = keyPid()
    if p != 0 && p != other.processIdentifier && p != clipPid { finish("another app came to the front (\(p))") }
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
    usleep(4_000)
}
func type(_ s: String) { for c in s { key(c == " " ? kVK_Space : kVK_ANSI_A, text: String(c)) } }
let hot: CGEventFlags = [.maskControl, .maskAlternate], pauseKeys: CGEventFlags = [.maskControl, .maskAlternate, .maskShift]
func open() {
    if !isOpen() { key(kVK_ANSI_V, hot) }
    if !wait(3, { isOpen() && keyPid() == clipPid }) { finish("the history did not open") }
    pump(0.08)
}
func closed() -> Bool { wait { !isOpen() && keyPid() == other.processIdentifier } }
func close() { if isOpen(), keyPid() != clipPid { key(kVK_ANSI_V, hot) }; if isOpen() { key(kVK_Escape); if isOpen() { usleep(100_000); if isOpen() { key(kVK_Escape) } } }; _ = closed() }

// MARK: - The clipboard and the data

func put(_ formats: [(String, Data)]) {
    board.clearContents()
    let i = NSPasteboardItem()
    for (t, d) in formats { i.setData(d, forType: .init(t)) }
    board.writeObjects([i])
    // With several formats, macOS asks this process again when they are read.
    pump(0.7)
}
func put(_ s: String) { put([("public.utf8-plain-text", Data(s.utf8))]) }
func text() -> String { board.string(forType: .string) ?? "" }
func query(_ sql: String) -> [String] {
    var db: OpaquePointer?, s: OpaquePointer?, out: [String] = []
    guard sqlite3_open_v2(data.appendingPathComponent("clip.db").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return [] }
    sqlite3_busy_timeout(db, 2000)
    sqlite3_exec(db, "PRAGMA foreign_keys = ON", nil, nil, nil)
    if sqlite3_prepare_v2(db, sql, -1, &s, nil) != SQLITE_OK { print(String(cString: sqlite3_errmsg(db))) }
    while sqlite3_step(s) == SQLITE_ROW { out.append(sqlite3_column_text(s, 0).map { String(cString: $0) } ?? "") }
    sqlite3_finalize(s); sqlite3_close(db)
    return out
}
func count() -> Int { Int(query("SELECT count(*) FROM items WHERE deleted = 0").first ?? "") ?? -1 }
func top() -> String { query("SELECT title FROM items WHERE deleted = 0 ORDER BY rank DESC LIMIT 1").first ?? "" }
/// Copies, and waits until CLIP has it.
func copied(_ s: String) -> Bool { put(s); return wait(3) { top() == s } }
func names(_ sub: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent(sub).path)) ?? [] }
/// Everywhere CLIP, or macOS on its behalf, could have written something.
func leaks(_ s: String) -> [String] {
    let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
    let places = [data] + ["Caches/local.clip.app", "Saved Application State/local.clip.app.savedState", "HTTPStorages/local.clip.app", "WebKit/local.clip.app",
                           "Preferences/local.clip.app.plist", "Application Support/local.clip.app"].map { home.appendingPathComponent($0) }
    let mine = (try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    let recent = mine.filter { $0 != scratch && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) > started }
    var found: [String] = []
    for place in places + recent {
        let inside = FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for f in [place] + inside {
            guard let d = try? Data(contentsOf: f, options: .mappedIfSafe), d.count < 200 << 20 else { continue }
            if d.range(of: Data(s.utf8)) != nil || d.range(of: s.data(using: .utf16LittleEndian)!) != nil { found.append(f.path) }
        }
    }
    return found
}
func page(_ w: Int, _ h: Int, _ step: Int = 0) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
    let size = CGFloat(h) / 7, ink = NSColor(srgbRed: 0.1, green: 0.13, blue: 0.4, alpha: 1)
    let lines = ["∫ x·eˣ dx", "= x·eˣ − ∫ eˣ dx", "= (x − 1)·eˣ + C", "step \(step)"]
    for (i, l) in lines.enumerated() {
        (l as NSString).draw(at: NSPoint(x: CGFloat(w) / 14, y: CGFloat(h) - size * 1.45 * CGFloat(i + 1)),
                             withAttributes: [.font: NSFont(name: "Bradley Hand", size: size * 0.8) ?? .systemFont(ofSize: size * 0.8), .foregroundColor: ink])
    }
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

// MARK: - Starting

var more: [String: String] = [:]
func launch() {
    let c = NSWorkspace.OpenConfiguration()
    c.environment = ["CLIP_DATA": data.path, "CLIP_PASTEBOARD": boardName].merging(more) { $1 }
    c.activates = false
    c.createsNewApplicationInstance = true
    var done = false
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: c) { app, error in
        clip = app; done = true
        if let error { print(error) }
    }
    while !done { pump(0.02) }
    if clip == nil { finish("CLIP did not start") }
    _ = wait(4) { pump(0.01); return clip!.isFinishedLaunching }
    pump(0.6)
}
func quit() { clip!.terminate(); _ = wait(4) { pump(0.01); return kill(clipPid, 0) != 0 } }
func startOther() {
    other.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    other.arguments = ["--other-app"]
    try! other.run()
    pump(0.7)
    front(other.processIdentifier)
    if !wait(3, { activePid() == other.processIdentifier }) { finish("the test window did not come to the front") }
}
func usage() -> (memory: Double, cpu: Double) {
    var i = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(clipPid, RUSAGE_INFO_V4, $0) } }
    var t = mach_timebase_info(); mach_timebase_info(&t)
    return (Double(i.ri_phys_footprint) / 1_048_576, Double(i.ri_user_time + i.ri_system_time) * Double(t.numer) / Double(t.denom) / 1e9)
}

// MARK: - Tests

if !AXIsProcessTrusted() { print("The terminal needs Accessibility permission."); exit(2) }
/// Opens one of everything but CLIP, and waits to be ended. It sends no input, and an
/// installed CLIP can go on. See tools/test-cleanup.sh.
if wanted.contains("leave") {
    print("leave"); _ = startTarget(0)
    let work = scratch.appendingPathComponent("apps"), folder = work.appendingPathComponent("clip-finder-drop"), text = work.appendingPathComponent("clip-plain.txt"); try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try! Data("made up".utf8).write(to: text)
    noteApp("textedit", "com.apple.TextEdit"); Tidy.note("finder", in: scratch)
    _ = openReader(work, work.appendingPathComponent("terminal.out")); _ = openWith("/System/Applications/TextEdit.app", text); NSWorkspace.shared.open(folder)
    let label = "local.clip.test.\(getpid())", plist = scratch.appendingPathComponent("\(label).plist"); Tidy.note("agent \(label)", in: scratch)
    try! PropertyListSerialization.data(fromPropertyList: ["Label": label, "ProgramArguments": ["/bin/sleep", "600"], "KeepAlive": true, "EnvironmentVariables": ["CLIP_DATA": data.path]] as [String: Any], format: .xml, options: 0).write(to: plist)
    Tidy.shell("/bin/launchctl", ["bootstrap", "gui/\(getuid())", plist.path])
    pump(2); print("READY"); pump(60); finish("nobody ended this")
}
if !NSRunningApplication.runningApplications(withBundleIdentifier: "local.clip.app").isEmpty { print("Quit CLIP first."); exit(2) }
func run(_ name: String, _ body: () -> Void) {
    guard wanted.isEmpty || wanted.contains(name) else { return }
    print(name); body()
}
if !wait(50, { idle() > 15 }) { print("Someone is using this Mac; run again when it is idle."); exit(2) }
started = Date()
// Only now: until here, someone may have copied something.
realCount = NSPasteboard.general.changeCount
startOther()
launch()
if keyPid() != other.processIdentifier { front(other.processIdentifier); pump(0.3) }

/// Worked out here again, from what macOS reports.
func place() -> CGRect {
    func isBuiltIn(_ s: NSScreen) -> Bool { CGDisplayIsBuiltin(s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID) != 0 }
    let external = NSScreen.screens.filter { !isBuiltIn($0) }, s = (external.isEmpty ? NSScreen.screens : external).max { $0.frame.maxX < $1.frame.maxX }!
    return CGRect(x: s.frame.maxX - 510, y: NSScreen.screens[0].frame.height - s.visibleFrame.maxY, width: 510, height: s.visibleFrame.maxY - s.frame.minY)
}
/// The middle of a display, for the pointer.
func middle(_ s: NSScreen) -> CGPoint { CGPoint(x: s.frame.midX, y: NSScreen.screens[0].frame.height - s.frame.midY) }

run("displays") {
    print("        " + NSScreen.screens.map { "\($0.localizedName) \($0.frame) visible \($0.visibleFrame)" }.joined(separator: "\n        "))
    for (i, s) in NSScreen.screens.enumerated() {
        CGWarpMouseCursorPosition(middle(s)); pump(0.2); open()
        check("pointer on display \(i + 1): the same place", shown(clipPid).first?.frame == place(), "\(shown(clipPid))")
        check("the other app stays active", activePid() == other.processIdentifier)
        key(kVK_ANSI_V, hot); check("⌃⌥V hides it completely", closed() && shown(clipPid).isEmpty)
        check("and copies are still noticed", copied("hidden, display \(i + 1)"))
    }
    for i in 0..<12 { put([("public.png", page(1200, 700 + i * 10, i))]); pump(0.25) }
    _ = wait(8) { names("thumbnails").count >= 12 }
    open(); let all = listed().count; let first = listed().first
    for _ in 0..<40 { key(kVK_DownArrow) }; pump(0.2)
    check("scrolls to the end by keyboard", all >= 13 && listed().count > 0 && shown(clipPid).first?.frame == place(), "\(all) \(first ?? "")")
    key(kVK_ANSI_3, .maskCommand); pump(0.1); key(kVK_Space); _ = wait { shown(clipPid).count == 2 }; pump(0.4)
    let p = shown(clipPid).first { $0.frame.width != 510 }?.frame ?? .null
    check("the preview stands beside it, on the same display", !p.isNull && !p.intersects(place()) && p.maxX <= place().minX && NSScreen.screens.contains { $0.frame.minX <= p.minX && $0.frame.maxX >= place().maxX }, "\(p)")
    close()
}

run("open") {
    check("starts without a window", !isOpen())
    let extras = ax(AXUIElementCreateApplication(clipPid), "AXExtrasMenuBar")
    check("has a menu bar item", extras != nil && !children(extras as! AXUIElement).isEmpty)
    open()
    let f = shown(clipPid).first?.frame ?? .zero, expected = place()
    measure("\(NSScreen.screens.count) display(s); the sidebar is at \(f), in coordinates from the top left")
    check("along the right edge of the right display, menu bar to the bottom of the screen", f == expected, "expected \(expected)")
    check("the other app stays active", activePid() == other.processIdentifier)
    check("says that it is empty", labels().contains("Nothing copied yet"))
    key(kVK_ANSI_V, hot); check("⌃⌥V closes it again", closed()); check("and does not pause", query("SELECT value FROM meta WHERE key = 'pause'").isEmpty)
    key(kVK_ANSI_V, [.maskCommand, .maskShift]); pump(0.4); check("⇧⌘V is left to the other app", !isOpen())
    let before = board.changeCount
    open(); key(kVK_Escape); check("Esc closes it", closed()); check("and leaves the clipboard alone", board.changeCount == before)
    type("back"); check("typing continues in the other app", wait { typed() == "back" }, typed())
    var opens: [Double] = [], closes: [Double] = []
    for _ in 0..<15 {
        var t = Date(); key(kVK_ANSI_V, hot); _ = wait { isOpen() }; opens.append(-t.timeIntervalSinceNow * 1000)
        _ = wait { keyPid() == clipPid }
        t = Date(); key(kVK_Escape); _ = wait { !isOpen() }; closes.append(-t.timeIntervalSinceNow * 1000); _ = closed()
    }
    opens.sort(); closes.sort()
    measure(String(format: "opens in %.0f ms (worst %.0f), closes in %.0f ms (worst %.0f)", opens[7], opens[14], closes[7], closes[14]))
    check("opens within 100 ms", opens[7] < 100)
}

let png = page(2732, 2048)
run("keys") {
    check("keeps text", copied("first text")); check("keeps lines", copied("line one\nline two"))
    check("keeps an address", copied("https://example.org/page")); check("keeps a command", copied("ssh admin@192.0.2.1"))
    put([("public.png", png)]); check("keeps a picture", wait(5) { count() == 5 })
    let rtf = Data(#"{\rtf1\ansi {\b bold} words}"#.utf8)
    put([("public.rtf", rtf), ("public.utf8-plain-text", Data("bold words".utf8))]); check("keeps formatted text", wait(3) { top() == "bold words" })

    open()
    check("lists all, newest first", listed().count == 6 && listed()[0].hasPrefix("bold words, Rich text") && listed()[1].hasPrefix("Image, 2732 × 2048"), "\(listed())")
    key(kVK_DownArrow); key(kVK_Return)
    check("↓ Return copies and closes", closed() && board.data(forType: .png) == png)
    pump(1.2); check("without a second entry", count() == 6)
    open(); check("it is now at the top", listed().first?.hasPrefix("Image") == true, "\(listed())")
    key(kVK_DownArrow); key(kVK_Return); _ = closed()
    check("formatting comes back exactly", board.data(forType: .rtf) == rtf && text() == "bold words")
    open(); key(kVK_Return, .maskShift); _ = closed()
    check("⇧ Return gives plain text", board.pasteboardItems?.first?.types.map(\.rawValue) == ["public.utf8-plain-text"] && text() == "bold words")
    pump(1); check("and no second entry either", count() == 6)

    open(); type("ONE two"); pump(0.15)
    check("search, any case and order", listed().count == 1 && listed()[0].hasPrefix("line one"), "\(listed())")
    key(kVK_Return); check("Return takes what was found", closed() && text() == "line one\nline two")
    open(); type("zzz"); pump(0.1); check("says when nothing is found", labels().contains("Nothing found"))
    let c = board.changeCount; key(kVK_Return); usleep(100_000); check("Return then does nothing", isOpen() && board.changeCount == c); close()
    for (k, name, n) in [(kVK_ANSI_2, "Text", 3), (kVK_ANSI_3, "Images", 1), (kVK_ANSI_4, "Links", 1), (kVK_ANSI_5, "Code", 1), (kVK_ANSI_6, "Pinned", 0), (kVK_ANSI_1, "All", 6)] {
        open(); key(k, .maskCommand); pump(0.12); check("⌘ filter \(name)", listed().count == n, "\(listed())")
    }
    close()
    open(); check("opens again without filter or search", listed().count == 6); close()
    // Always in view, never in the way.
    let had = typed()
    open(); let there = shown(clipPid).first?.frame; key(kVK_Space); _ = wait { shown(clipPid).count == 2 }
    clickOther(); pump(0.3)
    check("the sidebar stays, without the preview", wait { shown(clipPid).count == 1 } && shown(clipPid).first?.frame == there)
    type("sidebar"); check("after a click elsewhere, typing goes there", wait { typed().count == had.count + 7 } && !labels().contains("sidebar"), typed())
    key(kVK_Escape); key(kVK_Return); pump(0.2); check("so do Esc and Return", isOpen())
    check("a new copy appears in it", copied("seen while open") && wait { listed().first?.hasPrefix("seen while open") == true }, "\(listed().first ?? "")")
    let then = typed(); type("k"); check("without taking the keyboard", wait { typed() == then + "k" } && activePid() == other.processIdentifier)
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    let mine = l.first { $0["kCGWindowOwnerPID"] as? pid_t == clipPid && ($0["kCGWindowLayer"] as! Int) < 25 }
    check("it floats above ordinary windows", (mine?["kCGWindowLayer"] as? Int ?? 0) > 0)
    key(kVK_ANSI_V, hot); check("⌃⌥V hides it from the other app", wait { !isOpen() } && keyPid() == other.processIdentifier)
    open(); clickOther(); pump(0.3); let still = typed()
    if let f = shown(clipPid).first?.frame { click(CGPoint(x: f.minX + 12, y: f.minY + 14)) }
    pump(0.2); type("seen"); check("a click in it takes the keyboard back", wait { labels().contains("seen") } && typed() == still, typed()); check("the other app stays active", activePid() == other.processIdentifier)
    key(kVK_Escape); check("then Esc hides it", closed())
    let more = typed(); type("again"); check("and typing continues in the other app", wait { typed() == more + "again" }, typed())
    open(); _ = press("Hide", in: "CLIP"); check("Hide hides it", closed()); let last = typed(); type("z"); check("and returns the keyboard", wait { typed() == last + "z" })
}
func clickOther() {
    guardUser()
    guard let f = shown(other.processIdentifier).first?.frame else { finish("the test window is not visible") }
    let p = CGPoint(x: f.minX + 40, y: f.midY)
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    let above = l.first { ($0["kCGWindowLayer"] as! Int) < 20 && CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!.contains(p) }
    if above?["kCGWindowOwnerPID"] as? pid_t != other.processIdentifier { finish("something covers the test window") }
    click(p)
}
func click(_ p: CGPoint, _ flags: CGEventFlags = []) {
    guardUser()
    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
        e.flags = flags
        e.post(tap: .cgSessionEventTap)
        usleep(20_000)
    }
}

let sidebar = place()
run("menubar") {
    func icon() -> AXUIElement { children(ax(AXUIElementCreateApplication(clipPid), "AXExtrasMenuBar") as! AXUIElement)[0] }
    /// The icon, if the pointer would really reach it there.
    func place() -> CGPoint {
        var p = CGPoint.zero, z = CGSize.zero, at: AXUIElement?, pid: pid_t = 0
        AXValueGetValue(ax(icon(), kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(icon(), kAXSizeAttribute) as! AXValue, .cgSize, &z)
        let c = CGPoint(x: p.x + z.width / 2, y: p.y + z.height / 2)
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(c.x), Float(c.y), &at) == .success, let at { AXUIElementGetPid(at, &pid) }
        if pid != clipPid { finish("the menu bar icon cannot be reached at \(c)") }
        return c
    }
    func items() -> [AXUIElement] { children(icon()).flatMap(children) }
    func titles() -> [String] { items().compactMap { ax($0, kAXTitleAttribute) as? String }.filter { !$0.isEmpty } }
    func menu(_ flags: CGEventFlags = [], left: Bool = false) -> Bool {
        let p = place(); guardUser()
        for t in left ? [CGEventType.leftMouseDown, .leftMouseUp] : [.rightMouseDown, .rightMouseUp] {
            let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: left ? .left : .right)!
            e.flags = flags; e.post(tap: .cgSessionEventTap); usleep(20_000)
        }
        return wait { !titles().isEmpty }
    }
    func choose(_ title: String) {
        guard let i = items().first(where: { ax($0, kAXTitleAttribute) as? String == title }) else { return check("menu has \(title)", false, "\(titles())") }
        AXUIElementSetMessagingTimeout(i, 0.5); AXUIElementPerformAction(i, kAXPressAction as CFString); pump(0.4)
    }
    func picture() -> Data {
        var p = CGPoint.zero, z = CGSize.zero; let file = scratch.appendingPathComponent("icon.png")
        AXValueGetValue(ax(icon(), kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(icon(), kAXSizeAttribute) as! AXValue, .cgSize, &z)
        let c = Process(); c.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); c.arguments = ["-x", "-R\(p.x),\(p.y),\(z.width),\(z.height)", file.path]; try! c.run(); c.waitUntilExit()
        return NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data())?.tiffRepresentation ?? Data()
    }
    check("no icon in the Dock", clip!.activationPolicy == .accessory)
    clickOther(); pump(0.2)
    click(place()); check("a click opens the sidebar", wait { isOpen() } && shown(clipPid).first?.frame == sidebar, "\(shown(clipPid))")
    check("the other app stays active", activePid() == other.processIdentifier)
    click(place()); check("another closes it, and typing goes on", closed()); let had = typed(); type("m"); check("in the other app", wait { typed() == had + "m" })
    check("a right-click shows the menu", menu(), "\(titles())"); let t = titles(); measure(t.joined(separator: " | "))
    check("with everything asked for", ["Pause", "Settings…", "Open at Login", "Quit CLIP"].allSatisfy(t.contains) && !isOpen(), "\(t)")
    choose("Pause"); pump(1.8)
    let paused = picture(); check("Pause pauses", query("SELECT value FROM meta WHERE key = 'pause'") == ["0"])
    put("while paused"); pump(1); check("nothing is kept meanwhile", top() != "while paused")
    check("Control-click opens it too", menu(.maskControl, left: true)); check("and offers Resume", titles().contains("Resume")); choose("Resume"); pump(1.8)
    let active = picture(); check("Resume resumes", query("SELECT value FROM meta WHERE key = 'pause'").isEmpty && copied("after the menu"))
    check("the icon looks different while paused", !active.isEmpty && active != paused)
    _ = menu(); choose("Settings…"); check("Settings opens", wait { window("CLIP Settings") != nil }); key(kVK_ANSI_W, .maskCommand); pump(0.3); close()
    click(place()); _ = wait { isOpen() }; key(kVK_ANSI_V, hot); check("the shortcut and the icon work on the same sidebar", closed())
    _ = menu(); choose("Quit CLIP"); check("Quit quits", wait(4) { pump(0.01); return kill(clipPid, 0) != 0 })
    launch(); front(other.processIdentifier); pump(0.3)
}

// MARK: Dragging

func row(_ start: String) -> CGPoint {
    for r in window("CLIP").map({ all($0) }) ?? [] where ax(r, kAXRoleAttribute) as? String == kAXRowRole as String {
        guard all(r).contains(where: { (ax($0, kAXDescriptionAttribute) as? String)?.hasPrefix(start) == true }) else { continue }
        var p = CGPoint.zero, z = CGSize.zero
        AXValueGetValue(ax(r, kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(r, kAXSizeAttribute) as! AXValue, .cgSize, &z)
        return CGPoint(x: p.x + 60, y: p.y + min(z.height / 2, 40))
    }
    finish("no row \(start): \(listed())")
}
func selectedRows() -> Int { (window("CLIP").map { all($0) } ?? []).filter { ax($0, kAXRoleAttribute) as? String == kAXRowRole as String && ax($0, kAXSelectedAttribute) as? Bool == true }.count }
func mouse(_ t: CGEventType, _ p: CGPoint) {
    let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
    e.flags = []; e.post(tap: .cgSessionEventTap); usleep(12_000)
}
/// Presses, moves in small steps, and lets go. `held` runs just before.
func drag(_ a: CGPoint, _ b: CGPoint, held: () -> Void = {}) {
    guardUser()
    pressed = true
    mouse(.leftMouseDown, a); usleep(80_000)
    for i in 1...6 { mouse(.leftMouseDragged, CGPoint(x: a.x - CGFloat(i) * 3, y: a.y + CGFloat(i))) }
    pump(0.15)
    for i in 1...30 { let t = CGFloat(i) / 30; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
    for i in 0..<4 { mouse(.leftMouseDragged, CGPoint(x: b.x + CGFloat(i % 2), y: b.y)) }
    pump(0.25); held()
    if idle() < -started.timeIntervalSinceNow { finish("someone is using this Mac; run again when it is idle") }
    mouse(.leftMouseUp, b); pressed = false
    pump(0.5)
}
/// Windows above all others, such as a notice; not the menu bar icon, which is narrow.
func shownAbove(_ pid: pid_t) -> [CGRect] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).filter { $0["kCGWindowOwnerPID"] as? pid_t == pid && ($0["kCGWindowLayer"] as! Int) >= 25 }.map { CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)! }
}
/// The picture that follows the pointer.
func dragImage() -> CGRect? {
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    return l.first { $0["kCGWindowLayer"] as? Int == Int(CGWindowLevelForKey(.draggingWindow)) }.map { CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)! }
}
func sum(_ d: Data) -> String { SHA256.hash(data: d).prefix(6).map { String(format: "%02x", $0) }.joined() }
func startTarget(_ i: Int) -> Process {
    let p = Process(); p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLIP_DROP_TARGET"] ?? CommandLine.arguments[0])
    p.arguments = ["--target", "\(i)"]; try! p.run(); targets.append(p)
    if !wait(5, { !shown2(p).isEmpty }) { finish("the drop window did not appear") }
    return p
}
func shown2(_ p: Process) -> [(title: String, frame: CGRect)] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).filter { $0["kCGWindowOwnerPID"] as? pid_t == p.processIdentifier && ($0["kCGWindowLayer"] as! Int) <= 25 }
        .map { ($0["kCGWindowName"] as? String ?? "", CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!) }.filter { $0.1.width > 100 }
}
func arrived(_ p: Process) -> (drops: Int, items: [[String: String]]) {
    guard let t = shown2(p).first?.title, let j = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] else { return (0, []) }
    return (j["drops"] as! Int, j["items"] as! [[String: String]])
}
let rich = Data(#"{\rtf1\ansi {\b bold} words}"#.utf8), pages = [page(2732, 2048, 41), page(1366, 720, 42), page(1200, 900, 43)]
func fillForDrags() {
    quit(); _ = query("DELETE FROM items"); launch(); front(other.processIdentifier); pump(0.3)
    put("let total = values.reduce(0, +)\nprint(total)"); pump(0.8); put("https://example.org/drag"); pump(0.8)
    put([("public.rtf", rich), ("public.utf8-plain-text", Data("bold words".utf8))]); pump(0.5); put("plain words"); pump(0.8)
    for (i, p) in pages.enumerated() { put([("public.png", p)]); _ = wait(6) { names("thumbnails").count == i + 1 } }
    if count() != 7 { finish("could not prepare the history: \(count())") }
}

run("drag") {
    fillForDrags()
    for (i, s) in NSScreen.screens.enumerated() {
        let t = startTarget(i), to = CGPoint(x: shown2(t)[0].frame.midX, y: shown2(t)[0].frame.midY), place = "display \(i + 1)\(s.frame.maxX == NSScreen.screens.map(\.frame.maxX).max() ? ", with the sidebar" : ", across")"
        open(); let there = shown(clipPid).first?.frame, clipboard = board.changeCount, order = query("SELECT id FROM items ORDER BY rank")
        clickOther(); pump(0.2); let had = typed()
        var image: CGRect?, visible = false
        drag(row("Image, 2732"), to) { image = dragImage(); visible = shown(clipPid).first?.frame == there }
        var a = arrived(t)
        check("\(place): one image, byte for byte, as data and as a file", a.items.count == 1 && a.items[0]["png"] == sum(pages[0]) && a.items[0]["file"] == sum(pages[0]) && a.items[0]["name"]?.hasSuffix(".png") == true, "\(a)")
        check("with a picture under the pointer", image != nil); if let image { measure("drag picture \(image)") }
        check("the sidebar stays, during and after", visible && shown(clipPid).first?.frame == there)
        type("on"); check("and the keyboard stays with the other app", wait { typed() == had + "on" } && activePid() == other.processIdentifier, typed())
        click(row("Image, 2732")); click(row("Image, 1366"), .maskCommand); click(row("Image, 1200"), .maskCommand); pump(0.2)
        check("⌘-click selects three", selectedRows() == 3, "\(selectedRows())")
        drag(row("Image, 1366"), to); a = arrived(t)
        check("three images in one drag", a.drops == 2 && Set(a.items.map { $0["file"] }) == Set(pages.map { sum($0) }) && a.items.count == 3 && Set(a.items.map { $0["name"] }).count == 3, "\(a)")
        drag(row("bold words"), to); a = arrived(t)
        check("formatted text, with its formats", a.drops == 3 && a.items.count == 1 && a.items[0]["rtf"] == sum(rich) && a.items[0]["text"] == "bold words" && a.items[0]["file"] == "", "\(a)")
        drag(row("https://"), to); a = arrived(t); check("a link", a.drops == 4 && a.items.first?["text"] == "https://example.org/drag", "\(a)")
        drag(row("let total"), to); a = arrived(t); check("code, with its lines", a.drops == 5 && a.items.first?["text"] == "let total = values.reduce(0, +)\nprint(total)", "\(a)")
        check("history and clipboard are as before", board.changeCount == clipboard && query("SELECT id FROM items ORDER BY rank") == order && count() == 7)
        close(); t.terminate()
    }
    open(); clickOther(); pump(0.2)
    let f = shown(other.processIdentifier)[0].frame, had = typed()
    drag(row("plain words"), CGPoint(x: f.midX, y: f.midY)); check("text into an ordinary text view", wait { typed().contains("plain words") && typed().count == had.count + 11 }, typed())
    click(row("plain words")); click(row("let total"), .maskShift); pump(0.2); check("⇧-click selects a range", selectedRows() == 4, "\(selectedRows())")
    let files = names("dragged").count; check("files of finished drags wait in CLIP's own folder", files > 0, "\(files)")
    let before = (board.changeCount, query("SELECT id FROM items ORDER BY rank"), typed())
    drag(row("Image, 1200"), CGPoint(x: f.midX, y: f.midY)) { key(kVK_Escape); pump(0.3) }
    check("Esc cancels: nothing arrives, changes or stays behind", typed() == before.2 && board.changeCount == before.0 && query("SELECT id FROM items ORDER BY rank") == before.1 && names("dragged").count == files && isOpen(), "\(names("dragged").count) \(files) \(isOpen())")
    drag(row("Image, 1200"), row("bold words")); check("so does letting go over CLIP itself", names("dragged").count == files && count() == 7 && isOpen())
    pump(5.2); check("the drag clipboard is emptied", (NSPasteboard(name: .drag).types ?? []).isEmpty, "\(NSPasteboard(name: .drag).types ?? [])")
    close(); quit(); check("quitting removes the files", names("dragged").isEmpty); launch(); front(other.processIdentifier); pump(0.3)
}

run("select") {
    fillForDrags()
    func circle(_ start: String) -> CGPoint { let r = row(start); return CGPoint(x: r.x - 60 + 34, y: rowTop(start) + 18) }
    func rowTop(_ start: String) -> CGFloat {
        let r = all(window("CLIP")!).first { ax($0, kAXRoleAttribute) as? String == kAXRowRole as String && all($0).contains { (ax($0, kAXDescriptionAttribute) as? String)?.hasPrefix(start) == true } }!
        var p = CGPoint.zero; AXValueGetValue(ax(r, kAXPositionAttribute) as! AXValue, .cgPoint, &p); return p.y
    }
    /// The filled circles, and what the line at the bottom says.
    func filled() -> Int { all(window("CLIP")!).filter { ax($0, kAXRoleAttribute) as? String == kAXCheckBoxRole as String && ax($0, kAXValueAttribute) as? Int == 1 }.count }
    func says(_ n: Int) -> Bool { pump(0.15); let l = labels(); return filled() == n && (n == 0 ? !l.contains { $0.hasSuffix(" selected") } : l.contains("\(n) selected") && l.contains("Clear Selection") && selectedRows() == n) }
    func now() -> String { "\(filled()) filled, \(selectedRows()) selected, \(labels().filter { $0.contains("elect") })" }
    let t = startTarget(NSScreen.screens.count - 1), to = CGPoint(x: shown2(t)[0].frame.midX, y: shown2(t)[0].frame.midY)
    open(); let order = query("SELECT id FROM items ORDER BY rank"), there = shown(clipPid).first?.frame
    let circles = all(window("CLIP")!).filter { ax($0, kAXRoleAttribute) as? String == kAXCheckBoxRole as String }.count
    check("a circle beside every item, none filled at first", circles == listed().count && circles == 7 && says(0), "\(circles) \(now())")
    clickOther(); pump(0.2)
    click(circle("Image, 2732")); check("a circle selects its item alone, also from another app", says(1), now())
    click(circle("plain words")); click(circle("Image, 1200")); check("more circles add more, without a key", says(3), now())
    click(circle("plain words")); check("the same circle takes it out again", says(2), now())
    click(circle("Image, 1366")); check("three images", says(3), now())
    check("a new copy leaves the selection alone", copied("arrived meanwhile") && says(3), now())
    for (n, start) in ["Image, 1200", "Image, 1366", "Image, 2732"].enumerated() {
        drag(row(start), to); let a = arrived(t)
        check("dragging selected item \(n + 1) takes all three", a.drops == n + 1 && a.items.count == 3 && Set(a.items.map { $0["file"] }) == Set(pages.map { sum($0) }), "\(a)")
    }
    check("they stay selected, and the sidebar stays", says(3) && shown(clipPid).first?.frame == there, now())
    drag(row("plain words"), to); let a = arrived(t); check("an item that is not selected goes alone", a.items.count == 1 && a.items[0]["text"] == "plain words" && says(3), "\(a) \(now())")
    click(row("bold words"), .maskCommand); check("⌘-click adds to it", says(4), now())
    click(circle("bold words")); check("and a circle takes that out", says(3), now())
    click(row("plain words")); check("a plain click selects one", says(1), now())
    click(row("let total"), .maskShift); check("⇧-click selects a range", says(4), now())
    let b = all(window("CLIP")!).first { ax($0, kAXTitleAttribute) as? String == "Clear Selection" }!
    var p = CGPoint.zero, z = CGSize.zero; AXValueGetValue(ax(b, kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(b, kAXSizeAttribute) as! AXValue, .cgSize, &z)
    click(CGPoint(x: p.x + z.width / 2, y: p.y + z.height / 2)); check("Clear Selection clears it", says(0), now())
    click(circle("https://")); click(circle("https://")); check("so does the last filled circle", says(0), now())
    click(circle("https://")); click(circle("plain words")); key(kVK_DownArrow); check("an arrow moves on with one item, as before", says(0) && selectedRows() == 1, now())
    click(circle("https://")); type("plain"); check("a search ends the selection, and typing goes there", says(0) && listed().count == 1, now())
    check("nothing was copied, moved or removed", text() == "arrived meanwhile" && query("SELECT id FROM items ORDER BY rank").prefix(7) == order[...] && count() == 8)
    close(); open(); click(circle("Image, 1200")); click(circle("Image, 1366")); key(kVK_ANSI_P, .maskCommand); pump(0.2)
    check("⌘P pins what is selected, and keeps it selected", query("SELECT count(*) FROM items WHERE pinned = 1") == ["2"] && says(2), now())
    key(kVK_Delete); pump(0.2); check("Delete removes both", count() == 6 && says(0), now()); key(kVK_ANSI_Z, .maskCommand); key(kVK_ANSI_Z, .maskCommand); pump(0.2); check("and ⌘Z brings them back", count() == 8)
    click(circle("Image, 1200")); close(); open(); check("opens again with nothing selected", says(0), now()); close(); t.terminate()
}

/// Where the pointer selects an item, and where the actions are.
func circleOf(_ start: String) -> CGPoint { let r = all(window("CLIP")!).first { ax($0, kAXRoleAttribute) as? String == kAXRowRole as String && all($0).contains { (ax($0, kAXDescriptionAttribute) as? String)?.hasPrefix(start) == true } }
    guard let r else { finish("no row \(start)") }
    var p = CGPoint.zero; AXValueGetValue(ax(r, kAXPositionAttribute) as! AXValue, .cgPoint, &p); return CGPoint(x: p.x + 34, y: p.y + 18) }
func action(_ name: String) -> CGPoint? {
    guard let e = all(window("CLIP")!).first(where: { [ax($0, kAXTitleAttribute) as? String, ax($0, kAXDescriptionAttribute) as? String].contains(name) }) else { return nil }
    var p = CGPoint.zero, z = CGSize.zero; AXValueGetValue(ax(e, kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(e, kAXSizeAttribute) as! AXValue, .cgSize, &z)
    return CGPoint(x: p.x + z.width / 2, y: p.y + z.height / 2)
}
let code = "let total = values.reduce(0, +)\nprint(total)", address = "https://example.org/drag"
/// In the order in which they are clicked: neither from the top nor from the bottom.
let mix = ["Image, 2732", "plain words", "https://", "Image, 1200", "let total", "bold words"]
let mixText = "plain words\n\n\(address)\n\n\(code)\n\nbold words"
enum Pick: String { case mixed, texts, images }
func pickMix(_ p: Pick = .mixed) { for m in mix where p == .mixed || (p == .images) == m.hasPrefix("Image") { click(circleOf(m)) }; pump(0.2) }
/// How often all four texts are there.
func times(_ s: String) -> Int { ["plain words", address, "print(total)", "bold words"].map { s.components(separatedBy: $0).count - 1 }.min()! }
func openWith(_ app: String, _ file: URL) -> NSRunningApplication? {
    var got: NSRunningApplication?, done = false
    NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: app), configuration: NSWorkspace.OpenConfiguration()) { a, _ in got = a; done = true }
    _ = wait(12) { pump(0.05); return done }; return got
}
/// An app that was not running goes again too.
func noteApp(_ name: String, _ id: String) { Tidy.note(name, in: scratch); if NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { Tidy.note("\(name) started", in: scratch) } }
/// A Terminal window whose only program writes down what it is sent. Nothing can be executed.
func openReader(_ work: URL, _ out: URL) -> NSRunningApplication? {
    let script = work.appendingPathComponent("clip-reader.command")
    try! Data("#!/bin/sh\necho \"$$ $(tty)\" > '\(work.path)/reader'\nprintf '\\033]0;clip-reader\\007'\nstty raw -echo\nexec cat > '\(out.path)'\n".utf8).write(to: script); try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    noteApp("terminal", "com.apple.Terminal")
    return openWith("/System/Applications/Utilities/Terminal.app", script)
}
func startField(_ kind: String, _ i: Int) -> Process {
    let p = Process(); p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); p.arguments = ["--field", kind, "\(i)"]; try! p.run(); targets.append(p)
    if !wait(6, { shown2(p).first?.title == "waiting" }) { finish("no field \(kind)") }; pump(kind == "webkit" ? 1 : 0.2)
    if activePid() != other.processIdentifier { front(other.processIdentifier); pump(0.3) }
    return p
}

run("mixed") {
    fillForDrags()
    let i = NSScreen.screens.count - 1, t = startTarget(i), to = CGPoint(x: shown2(t)[0].frame.midX, y: shown2(t)[0].frame.midY)
    func selected(_ n: Int) -> Bool { labels().contains("\(n) selected") && selectedRows() == n }
    open(); clickOther(); pump(0.2); let before = text(), order = query("SELECT id FROM items ORDER BY rank")
    pickMix(); check("six items of four kinds are selected", selected(6), "\(labels().filter { $0.contains("elect") })")
    check("the actions are there", action("Copy Text") != nil && action("Drag Images") != nil && action("Drag Text File") != nil)
    // Cancelled first: nothing may change.
    drag(row("Image, 2732"), to) { key(kVK_Escape); pump(0.3) }
    check("a cancelled mixed drag leaves the clipboard alone", text() == before && selected(6) && names("dragged").isEmpty, "\(names("dragged").count)")
    for (n, from) in ["Image, 1200", "bold words", "plain words", "let total"].enumerated() {
        drag(row(from), to); let a = arrived(t), all = a.items, w = all.first { $0["text"] != "" } ?? [:]
        check("dragged by \(from): both images as files, byte for byte", a.drops == n + 1 && Set(all.compactMap { $0["file"] }.filter { !$0.isEmpty }) == [sum(pages[0]), sum(pages[2])], "\(a)")
        check("and all the text once, in the order of selection", all.filter { $0["text"] != "" }.count == 1 && w["text"] == mixText, "\(w["text"] ?? "")")
        check("the text first, or Finder refuses the images", all.first?["text"] == mixText)
        if n == 0 {
            check("with one document that holds everything", w["doc"]?.hasPrefix("\(sum(pages[0])) \(sum(pages[2]))|") == true && [address, code, "plain words", "bold words"].allSatisfy { w["doc"]!.contains($0) }, "\(w["doc"] ?? "")")
            check("and a page with both images", w["pictures"] == "2", "\(w["pictures"] ?? "")")
            check("it was taken as a whole, so the clipboard stays, and CLIP says so", wait(2) { labels().contains { $0.hasPrefix("Dropped as one") } } && text() == before, "\(text()) \(labels().suffix(6))")
        }
        check("everything stays selected", selected(6))
        if n == 0 {
            // A chat that leaves the text: see web. Here only the notice itself, which must show every word.
            for t in ["Clipboard history paused", "Clipboard history resumed"] {
                key(kVK_ANSI_V, pauseKeys); pump(0.3)
                let l = NSTextField(labelWithString: t); l.font = .systemFont(ofSize: 13); let need = l.cell!.cellSize.width
                let w = shownAbove(clipPid).first { $0.height < 60 && $0.width > 100 }?.width ?? 0
                check("the notice \u{201C}\(t)\u{201D} is shown whole", w >= need + 32, "\(w) of \(need + 32)")
            }
            clickOther(); pump(0.2)
        }
    }
    guard let images = action("Drag Images"), let file = action("Drag Text File"), let copy = action("Copy Text") else { finish("actions are missing") }
    let places = { ["Copy Text", "Drag Images", "Drag Text File", "Clear Selection"].map { action($0) ?? .zero } }, stood = places()
    drag(images, to); var a = arrived(t); check("Drag Images takes only the images", a.items.count == 2 && Set(a.items.map { $0["file"] }) == [sum(pages[0]), sum(pages[2])] && a.items.allSatisfy { $0["text"] == "" }, "\(a)")
    drag(file, to); a = arrived(t); check("Drag Text File takes the text as a UTF-8 file", a.items.count == 1 && a.items[0]["file"] == sum(Data(mixText.utf8)) && a.items[0]["name"]?.hasSuffix(".txt") == true && a.items[0]["text"] == "", "\(a)")
    check("messages come and go without moving the actions", places() == stood && !stood.contains(.zero), "\(places()) \(stood)")
    check("still selected, and nothing moved", selected(6) && query("SELECT id FROM items ORDER BY rank") == order)
    put("something else"); pump(1.2); clickOther(); pump(0.2)
    click(copy); check("Copy Text puts it on the clipboard", wait(2) { text() == mixText } && board.data(forType: .rtf) != nil && board.pasteboardItems?.count == 1, text())
    let had = typed(); type("v"); check("the keyboard stays where the text is wanted", wait { typed() == had + "v" }); check("the selection stays too, and no second entry appears", selected(6) && count() == 8, "\(count())")
    for m in ["Image, 2732", "Image, 1200"] { click(circleOf(m)) }; pump(0.2)
    drag(row("https://"), to); a = arrived(t); check("several texts alone arrive as one", a.items.count == 1 && a.items[0]["text"] == mixText && a.items[0]["doc"] == "" && a.items[0]["file"] == "", "\(a)")
    check("without images there is no Drag Images", action("Drag Images") == nil && action("Copy Text") != nil)
    click(circleOf("plain words")); click(circleOf("plain words")); drag(row("https://"), to); a = arrived(t)
    check("an item selected again comes last", a.items.first?["text"] == "\(address)\n\n\(code)\n\nbold words\n\nplain words", "\(a)")
    if let f = shown(clipPid).first?.frame { click(CGPoint(x: f.minX + 12, y: f.minY + 14)) }
    key(kVK_Return); check("Return copies all the text as one", closed() && wait { text() == "\(address)\n\n\(code)\n\nbold words\n\nplain words" } && board.pasteboardItems?.count == 1, text())
    t.terminate()
}

run("fields") {
    fillForDrags()
    let two = "\(sum(pages[0])) \(sum(pages[2]))"
    for (n, kind) in ["graphics", "rich", "plain", "field", "webkit"].enumerated() { for pick in [Pick.mixed, .texts, .images] {
        let f = startField(kind, n % NSScreen.screens.count), at = CGPoint(x: shown2(f)[0].frame.midX, y: shown2(f)[0].frame.midY)
        open(); clickOther(); pump(0.2); pickMix(pick); drag(row(pick == .texts ? "https://" : "Image, 2732"), at); _ = wait(2) { shown2(f).first?.title != "waiting" }; pump(0.6)
        let got = shown2(f).first?.title ?? "", all = times(got) == 1, said = labels().filter { $0.contains("Drag Images.") || $0.contains("⌘V") || $0.contains("not taken") }
        measure("\(kind), \(pick): \(got.replacingOccurrences(of: "\u{a0}", with: "[NBSP]").replacingOccurrences(of: "\n", with: "⏎").prefix(200)); CLIP: \(said)")
        switch (kind, pick) {
        case ("graphics", .mixed): check("rich text with images: a complete draft in one drop", got.hasPrefix(two + "|") && all, got)
        case ("graphics", .images): check("rich text with images: both images, byte for byte", got.hasPrefix(two + "|"), got)
        case ("webkit", .mixed): check("editable page of Safari's engine: whatever is missing is offered", all && got.hasPrefix("2732 1200|") || !said.isEmpty, "\(got) \(said)")
        case (_, .mixed): check("\(kind): all the text, and CLIP names what is missing", all && !said.isEmpty, "\(got) \(said)")
        case (_, .texts): check("\(kind): several texts in order", all && got.range(of: "plain words")!.lowerBound < got.range(of: address)!.lowerBound && got.range(of: "print")!.lowerBound < got.range(of: "bold")!.lowerBound, got)
        default: break // A field without images: what it does is measured above.
        }
        close(); f.terminate(); _ = wait(2) { !f.isRunning }; front(other.processIdentifier); pump(0.3)
    } }
}

/// The real applications of this Mac, with files and windows of their own. Only when asked for by name.
if wanted.contains("apps") {
    print("apps"); fillForDrags()
    let work = scratch.appendingPathComponent("apps"); try! FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    func back() { front(other.processIdentifier); if !wait(3, { activePid() == other.processIdentifier }) { finish("the test window could not come back") } }
    // On the display of the sidebar, with the test window on the other one: see Stage Manager below.
    guard NSScreen.screens.count > 1 else { measure("not checked: this needs two displays"); finish() }
    let home = NSScreen.screens.max { $0.frame.maxX < $1.frame.maxX }!, away = NSScreen.screens.first { $0 != home }!, top = NSScreen.screens[0].frame.height
    var corner = CGPoint(x: away.frame.minX + 60, y: top - away.frame.maxY + 900)
    AXUIElementSetAttributeValue(axWindows(other.processIdentifier)[0], kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &corner)!); pump(0.4)
    /// Brings a window with this in its title to a known place and gives its frame.
    func place(_ pid: pid_t, _ title: String, _ size: CGSize = CGSize(width: 700, height: 500)) -> (AXUIElement, CGRect)? {
        guard wait(12, { pump(0.05); return axWindows(pid).contains { (ax($0, kAXTitleAttribute) as? String)?.contains(title) == true } }), let w = axWindows(pid).first(where: { (ax($0, kAXTitleAttribute) as? String)?.contains(title) == true }) else { return nil }
        var p = CGPoint(x: home.frame.minX + 500, y: top - home.frame.maxY + 300), z = size
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!); AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &z)!); pump(0.5)
        AXUIElementPerformAction(w, kAXRaiseAction as CFString); pump(0.3)
        AXValueGetValue(ax(w, kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(w, kAXSizeAttribute) as! AXValue, .cgSize, &z); return (w, CGRect(origin: p, size: z))
    }
    func shut(_ w: AXUIElement) { if let b = ax(w, kAXCloseButtonAttribute) { AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString); pump(0.4) } }
    func menu(_ pid: pid_t, _ title: String) { if let bar = ax(AXUIElementCreateApplication(pid), kAXMenuBarAttribute), let i = all(bar as! AXUIElement).first(where: { ax($0, kAXTitleAttribute) as? String == title && ax($0, kAXRoleAttribute) as? String == kAXMenuItemRole as String }) { AXUIElementPerformAction(i, kAXPressAction as CFString); pump(0.8) } }
    func isRunning(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    /// Selects the mixture, drops it there, and says what CLIP said.
    func drop(_ f: CGRect, _ pick: Pick = .mixed) -> String {
        back(); if !isOpen() { open() }; clickOther(); pump(0.3); if action("Clear Selection") != nil { click(action("Clear Selection")!); clickOther() }; pickMix(pick)
        drag(row(pick == .texts ? "https://" : "Image, 2732"), CGPoint(x: f.midX, y: f.midY + 20)); pump(1); back()
        return labels().first { $0.contains("Drag Images.") || $0.contains("⌘V") || $0.contains("not taken") } ?? "(nothing)"
    }
    func hashes(_ u: URL) -> Set<String> { Set((FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).compactMap { try? Data(contentsOf: $0) }.map(sum)) }
    let both: Set<String> = [sum(pages[0]), sum(pages[2])]
    func texts(_ s: String) -> Int { ["plain words", address, "print(total)", "bold words"].filter { s.contains($0) }.count }

    // TextEdit, formatted and plain.
    noteApp("textedit", "com.apple.TextEdit"); Tidy.note("finder", in: scratch)
    let textEditRan = isRunning("com.apple.TextEdit"), rtfd = work.appendingPathComponent("clip-rich.rtfd"), txt = work.appendingPathComponent("clip-plain.txt")
    try! NSAttributedString(string: " ").rtfdFileWrapper(from: NSRange(location: 0, length: 1), documentAttributes: [:])!.write(to: rtfd, options: [], originalContentsURL: nil); try! Data(" ".utf8).write(to: txt)
    for (file, isRich) in [(rtfd, true), (txt, false)] {
        guard let app = openWith("/System/Applications/TextEdit.app", file), let (w, f) = place(app.processIdentifier, file.deletingPathExtension().lastPathComponent) else { check("TextEdit opens \(file.lastPathComponent)", false); continue }
        _ = drop(f, .texts); _ = drop(f, .images); let said = drop(f); front(app.processIdentifier); pump(0.4); menu(app.processIdentifier, "Save"); back()
        let s = isRich ? (try? NSAttributedString(url: file, options: [:], documentAttributes: nil))?.string ?? "" : (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        measure("TextEdit \(isRich ? "rich" : "plain"): \(texts(s)) of 4 texts, \(both.intersection(hashes(file)).count) of 2 images; CLIP: \(said)"); if !isRich { measure("images alone gave: \(s.replacingOccurrences(of: "\n", with: "⏎").prefix(700))") }
        check("TextEdit \(isRich ? "rich" : "plain") takes several texts too", times(s) == 2, "\(times(s))"); if isRich { print(((try? NSAttributedString(url: file, options: [:], documentAttributes: nil)).map { DropView.describe($0) { $0.map { sum($0) } ?? "-" } } ?? "").replacingOccurrences(of: "\n", with: "⏎")); let n = ((try? NSAttributedString(url: file, options: [:], documentAttributes: nil)).map { DropView.describe($0) { $0.map { sum($0) } ?? "-" } } ?? "").components(separatedBy: sum(pages[0])).count - 1; check("and images alone", n == 2, "\(n)") }
        check("TextEdit \(isRich ? "takes all of it in one drop, images byte for byte" : "takes the text, and CLIP offers the rest")", texts(s) == 4 && (isRich ? both.isSubset(of: hashes(file)) : said != "(nothing)"), s)
        shut(w)
    }
    if !textEditRan { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first?.terminate() }

    // Finder, into a folder that goes away afterwards.
    let folder = work.appendingPathComponent("clip-finder-drop"); try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSWorkspace.shared.open(folder)
    if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first, let (w, f) = place(finder.processIdentifier, "clip-finder-drop") {
        let said = drop(f); _ = wait(4) { hashes(folder).isSuperset(of: both) }; let there = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        measure("Finder: \(there.map { $0.components(separatedBy: ".").last! }); CLIP: \(said)"); check("Finder takes both images as files, and CLIP offers the text", hashes(folder).isSuperset(of: both) && said.contains("⌘V"), "\(there) \(said)")
        if let handle = action("Drag Text File") { drag(handle, CGPoint(x: f.midX, y: f.midY + 60)); check("and the text as a file", wait(4) { hashes(folder).contains(sum(Data(mixText.utf8))) }); back() }
        shut(w)
    } else { check("Finder shows the folder", false) }

    let out = work.appendingPathComponent("terminal.out")
    let terminalRan = isRunning("com.apple.Terminal")
    if let app = openReader(work, out), let (w, f) = place(app.processIdentifier, "clip-reader") {
        pump(1); var had = 0
        func fresh() -> String { pump(0.6); let d = (try? Data(contentsOf: out)) ?? Data(); defer { had = d.count }; return String(decoding: d.dropFirst(had), as: UTF8.self) }
        let said = drop(f); let m = fresh(); measure("Terminal, mixed: \(m.replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\r", with: "⏎").prefix(300)); CLIP: \(said)")
        check("Terminal gets the paths of the images or the text, and CLIP offers the rest", (m.components(separatedBy: ".png").count == 3 || texts(m) == 4) && said != "(nothing)", m)
        click(circleOf("Image, 2732")); click(circleOf("Image, 1200")); pump(0.2); drag(row("https://"), CGPoint(x: f.midX, y: f.midY + 20)); let s = fresh(); back()
        measure("Terminal, text: \(s.replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\r", with: "⏎"))"); check("text arrives whole, without a line break at the end", texts(s) == 4 && s.last?.isNewline != true, s)
        _ = w; Tidy.reader(scratch); check("the Terminal window is gone again", wait(3) { pump(0.1); return !axWindows(app.processIdentifier).contains { (ax($0, kAXTitleAttribute) as? String)?.contains("clip-reader") == true } })
    } else { check("Terminal opens the reader", false) }
    if !terminalRan { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").first?.terminate() }

    // VS Code, with settings, extensions and a file of its own.
    let vs = "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"
    if FileManager.default.isExecutableFile(atPath: vs) {
        let user = work.appendingPathComponent("vs/User"), file = work.appendingPathComponent("clip-code.txt"); try! FileManager.default.createDirectory(at: user, withIntermediateDirectories: true); try! Data("start\n".utf8).write(to: file)
        try! Data(#"{"files.autoSave":"afterDelay","files.autoSaveDelay":200,"telemetry.telemetryLevel":"off","update.mode":"none","extensions.autoUpdate":false,"workbench.startupEditor":"none","security.workspace.trust.enabled":false,"window.restoreWindows":"none"}"#.utf8).write(to: user.appendingPathComponent("settings.json"))
        let p = Process(); p.executableURL = URL(fileURLWithPath: vs); p.arguments = ["--user-data-dir", work.appendingPathComponent("vs").path, "--extensions-dir", work.appendingPathComponent("vs-ext").path, "--disable-extensions", "--skip-welcome", "--skip-release-notes", "--use-mock-keychain", "--new-window", file.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("VSCODE") && !$0.key.hasPrefix("ELECTRON") }; try! p.run(); targets.append(p)
        if let (_, f) = place(p.processIdentifier, "clip-code") {
            pump(3); let one = drop(f, .texts); pump(1); let first = (try? String(contentsOf: file, encoding: .utf8)) ?? ""; measure("VS Code, texts: \(times(first)) times in the file; CLIP: \(one)"); check("VS Code: a text that is left out is not left out silently", times(first) == 1 || one.contains("⌘V"), one)
            let said = drop(f); pump(1); let s = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            let titles = axWindows(p.processIdentifier).compactMap { ax($0, kAXTitleAttribute) as? String }
            measure("VS Code, mixed: \(texts(s)) of 4 texts in the file, now showing \(titles); CLIP: \(said)"); check("VS Code: nothing is lost without a word", times(s) > times(first) || said != "(nothing)", s)
        } else { check("VS Code opens", false) }
        p.terminate(); if !wait(8, { !p.isRunning }) { kill(p.processIdentifier, SIGKILL); pump(0.5) }; back()
    }
    close()
}

run("keeper") {
    // A service of its own, never in ~/Library/LaunchAgents.
    let label = "local.clip.test.\(getpid())", plist = scratch.appendingPathComponent("\(label).plist")
    @discardableResult func ctl(_ a: String...) -> Int32 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit(); return p.terminationStatus }
    func running() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: "local.clip.app").filter { !$0.isTerminated && kill($0.processIdentifier, 0) == 0 } }
    /// The copy that runs now, if it is another one than before.
    func next(_ seconds: Double, after old: pid_t) -> Bool { let ok = wait(seconds) { pump(0.05); return running().contains { $0.processIdentifier != old && $0.isFinishedLaunching } }; if let n = running().first(where: { $0.processIdentifier != old }) { clip = n }; pump(0.8); return ok }
    func stays(_ seconds: Double) -> Bool { !wait(seconds) { pump(0.1); return !running().isEmpty } }
    func choose(_ title: String) {
        let bar = children(ax(AXUIElementCreateApplication(clipPid), "AXExtrasMenuBar") as! AXUIElement)[0]
        var p = CGPoint.zero, z = CGSize.zero; AXValueGetValue(ax(bar, kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(ax(bar, kAXSizeAttribute) as! AXValue, .cgSize, &z)
        var at: AXUIElement?, owner: pid_t = 0; let c = CGPoint(x: p.x + z.width / 2, y: p.y + z.height / 2)
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(c.x), Float(c.y), &at) == .success, let at { AXUIElementGetPid(at, &owner) }
        if owner != clipPid { finish("the menu bar icon cannot be reached") }; guardUser()
        for t in [CGEventType.rightMouseDown, .rightMouseUp] { CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: c, mouseButton: .right)!.post(tap: .cgSessionEventTap); usleep(20_000) }
        guard wait(2, { children(bar).flatMap(children).contains { ax($0, kAXTitleAttribute) as? String == title } }), let i = children(bar).flatMap(children).first(where: { ax($0, kAXTitleAttribute) as? String == title }) else { return check("menu has \(title)", false) }
        AXUIElementSetMessagingTimeout(i, 0.5); AXUIElementPerformAction(i, kAXPressAction as CFString)
    }
    func ready() { front(other.processIdentifier); pump(0.4) }
    Tidy.note("agent \(label)", in: scratch)
    quit(); more = ["CLIP_AGENT": label, "CLIP_AGENT_FOLDER": scratch.path]; launch(); ready()
    check("kept before", copied("kept before"))
    var old = clipPid; choose("Open at Login")
    check("turning it on hands over to the copy that launchd watches", next(8, after: old) && FileManager.default.fileExists(atPath: plist.path) && running().count == 1, "\(running().count)")
    ready(); check("nothing is lost on the way, and copies are noticed", top() == "kept before" && copied("watched"))
    open(); key(kVK_Escape); pump(0.5); check("closing the sidebar does not end it", closed() && running().count == 1 && copied("sidebar closed"))
    old = clipPid; let t = Date(); kill(old, SIGKILL)
    check("after a crash it comes back by itself", next(20, after: old), ""); measure(String(format: "back after %.1f s", -t.timeIntervalSinceNow)); ready()
    check("with its history, and watching", top() == "sidebar closed" && copied("after the crash")); check("once only", running().count == 1)
    old = clipPid; launch(); pump(1.5); check("opened again by hand, there is still one", running().count == 1 && running()[0].processIdentifier == old, "\(running().map(\.processIdentifier)) \(old)"); clip = running().first; ready()
    key(kVK_ANSI_V, pauseKeys); pump(0.4); old = clipPid; pump(10); kill(old, SIGKILL); _ = next(20, after: old); ready()
    put("while paused"); pump(1.2); check("a pause survives a crash", top() == "after the crash" && query("SELECT value FROM meta WHERE key = 'pause'") == ["0"], top()); key(kVK_ANSI_V, pauseKeys); pump(0.3); check("and ends when you end it", copied("resumed"))
    choose("Quit CLIP"); _ = wait(4) { pump(0.05); return running().isEmpty }; check("after Quit it stays closed", running().isEmpty && stays(14))
    old = clipPid; let c = NSWorkspace.OpenConfiguration(); c.environment = ["CLIP_DATA": data.path, "CLIP_PASTEBOARD": boardName].merging(more) { $1 }; c.activates = false; c.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: c) { _, _ in }
    check("opened by hand it is watched again", next(12, after: old) && wait(3) { pump(0.1); return running().count == 1 }); clip = running().first; ready(); check("and working", copied("opened again"))
    // A start that fails again and again.
    let now = Date().timeIntervalSince1970; try! (0..<5).map { "\(now - Double($0) * 20)" }.joined(separator: "\n").write(to: data.appendingPathComponent("starts"), atomically: false, encoding: .utf8)
    old = clipPid; pump(6); kill(old, SIGKILL); _ = wait(25) { pump(0.1); return !FileManager.default.fileExists(atPath: data.appendingPathComponent("starts").path) }; pump(6)
    check("after five crashes in a row it stays closed", running().isEmpty && stays(12), "\(running().count)")
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: c) { _, _ in }; _ = next(12, after: old); _ = wait(3) { pump(0.1); return running().count == 1 }; clip = running().first; ready()
    choose("Open at Login"); pump(0.8); check("turning it off removes the service file, and CLIP goes on", !FileManager.default.fileExists(atPath: plist.path) && running().count == 1 && copied("still here"))
    old = clipPid; kill(old, SIGTERM); _ = wait(5) { pump(0.05); return running().isEmpty }; check("ending it from outside is a proper end", running().isEmpty && stays(5))
    ctl("bootout", "gui/\(getuid())/\(label)"); more = [:]; launch(); ready()
}

/// Adding the text after a mixed drop, into made-up chats of our own. The app under test
/// is started from here, so that it has the permission of this terminal.
run("paste") {
    let i = NSScreen.screens.count - 1, file = data.appendingPathComponent("stand-in")
    func launchHere() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: appPath + "/Contents/MacOS/Clip")
        p.environment = ProcessInfo.processInfo.environment.merging(["CLIP_DATA": data.path, "CLIP_PASTEBOARD": boardName]) { $1 }
        try! p.run(); targets.append(p); clip = nil
        if !wait(5, { pump(0.02); clip = NSRunningApplication(processIdentifier: p.processIdentifier); return clip?.isFinishedLaunching == true }) { finish("CLIP did not start from here") }
        pump(0.6); front(other.processIdentifier); pump(0.3)
    }
    func ready() { front(other.processIdentifier); if !wait(3, { activePid() == other.processIdentifier }) { finish("the test window could not come back") }; pump(0.2) }
    func chat(_ kind: String, as id: String? = "com.openai.codex") -> Process {
        let p = Process(); p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); p.arguments = ["--chat", kind, "\(i)", boardName, mixText]; try! p.run(); targets.append(p)
        if !wait(6, { !shown2(p).isEmpty }) { finish("no chat \(kind)") }; pump(1)
        try! (id.map { "\(p.processIdentifier) \($0)" } ?? "").write(to: file, atomically: true, encoding: .utf8)
        return p
    }
    func now(_ p: Process) -> [String] { (shown2(p).first?.title ?? "").split(separator: " ").map(String.init) }
    func drop(on p: Process) { let f = shown2(p)[0].frame; drag(row("Image, 2732"), CGPoint(x: f.midX, y: f.minY + 130)) }
    func said(_ s: String) -> Bool { labels().contains { $0.contains(s) } }
    /// Dropped, files taken, and then as wanted: times ⌘V, copies of the text. Never a Return or another key.
    func expect(_ what: String, _ p: Process, _ says: String, pastes: Int, copies: Int, files: Int = 2, last: Bool = false, meanwhile: () -> Void = {}) {
        let old = now(p), n = old.count > 5 ? Int(old[0])! : 0, f = old.count > 5 ? Int(old[1])! : 0
        drop(on: p); meanwhile(); let ok = wait(9) { pump(0.05); return said(says) }; pump(0.6)
        let t = now(p)
        check(what, ok && t.count > 5 && t[0] == "\(n + 1)" && t[1] == "\(f + files)" && t[2] == "\(pastes)" && t[5] == "\(copies)", "\(t), said \(labels().filter { $0.contains(" ") && !mix.contains($0) })")
        if failed > 0, ProcessInfo.processInfo.environment["CLIP_FIRST"] != nil { finish("at the first failure") }
        check("  and no Return or other key", t.count > 4 && t[3] == "0" && t[4] == "0", "\(t)")
        check("  the text is on the clipboard for ⌘V", text() == mixText || !says.contains("⌘V") || text() == "copied by someone")
        if last { p.terminate(); p.waitUntilExit() }
        ready()
    }
    func end(_ p: Process) { p.terminate(); p.waitUntilExit(); ready() }
    fillForDrags(); quit(); launchHere(); open(); clickOther(); pump(0.2); pickMix()

    var c = chat("files"); expect("off until it is turned on", c, "⌘V", pastes: 0, copies: 0); end(c)
    let name = "Add text after a mixed drop"
    key(kVK_ANSI_V, hot); pump(0.2); open(); key(kVK_ANSI_Comma, .maskCommand); _ = wait { window("CLIP Settings") != nil }; pump(0.2)
    _ = press(name, in: "CLIP Settings"); pump(0.3)
    check("Settings turns it on and says what it does", query("SELECT value FROM meta WHERE key = 'paste'") == ["1"] && labels("CLIP Settings").contains { $0.contains("It never sends") }, "\(labels("CLIP Settings"))")
    key(kVK_ANSI_W, .maskCommand); pump(0.3); clickOther(); pump(0.2)
    if !labels().contains("6 selected") { if labels().contains(where: { $0.hasSuffix(" selected") }) { click(action("Clear Selection")!) }; pickMix() }

    c = chat("files"); expect("a chat that takes only files gets the text too", c, "Text added, not sent. Check the images.", pastes: 1, copies: 1)
    expect("the same once more: the text is there, and is not added twice", c, "The text is there, not sent. Check the images.", pastes: 1, copies: 1)
    for _ in 0..<(Int(ProcessInfo.processInfo.environment["CLIP_REPEAT"] ?? "") ?? 0) { expect("again", c, "The text is there, not sent. Check the images.", pastes: 1, copies: 1) }
    end(c)
    c = chat("draft"); expect("a draft stays", c, "Text added, not sent. Check the images.", pastes: 1, copies: 1); check("  in front of the text", now(c).last == "Mydraft", "\(now(c))"); end(c)
    c = chat("both"); expect("a chat that takes the text itself gets it once", c, "The text is there, not sent. Check the images.", pastes: 0, copies: 1); end(c)
    c = chat("one"); expect("a chat that takes one of two images: CLIP names the missing one", c, "Text added, not sent. 1 image not taken", pastes: 1, copies: 1, files: 1); end(c)
    c = chat("terminal"); expect("never into a terminal inside a known app", c, "No message box", pastes: 0, copies: 0); end(c)
    c = chat("password"); expect("never into a password field", c, "No message box", pastes: 0, copies: 0); end(c)
    c = chat("two"); expect("with two message boxes it does not guess", c, "more than one", pastes: 0, copies: 0); end(c)
    c = chat("secure"); expect("not while an app protects the keyboard", c, "protects the keyboard", pastes: 0, copies: 0, last: true)
    c = chat("files", as: nil); expect("not into an app it does not know", c, "⌘V", pastes: 0, copies: 0); end(c)
    c = chat("files", as: "com.apple.Terminal"); expect("not into Terminal", c, "⌘V", pastes: 0, copies: 0); end(c)
    c = chat("files"); expect("a key pressed after the drop stops it", c, "you went on working", pastes: 0, copies: 0) { key(kVK_ANSI_X, text: "x") }; end(c)
    c = chat("files"); expect("a click stops it", c, "you went on working", pastes: 0, copies: 0) { clickOther() }; end(c)
    let third = startField("plain", i)
    c = chat("files"); expect("another app coming to the front stops it", c, "you went on working", pastes: 0, copies: 0) { pump(0.1); front(third.processIdentifier) }; end(c); end(third)
    c = chat("files"); expect("a new copy stops it", c, "you went on working", pastes: 0, copies: 0) { pump(0.1); board.clearContents(); board.setString("copied by someone", forType: .string) }; end(c)

    /// Again with other settings, in a new process.
    func again(_ start: () -> Void) { quit(); start(); front(other.processIdentifier); pump(0.3); open(); clickOther(); pump(0.2); pickMix() }
    _ = query("INSERT OR REPLACE INTO meta (key, value) VALUES ('excluded', 'com.openai.codex')")
    again(launchHere); c = chat("files"); expect("not into an excluded app", c, "⌘V", pastes: 0, copies: 0); end(c)
    _ = query("DELETE FROM meta WHERE key = 'excluded'")
    again(launch); open(); key(kVK_ANSI_Comma, .maskCommand); _ = wait { window("CLIP Settings") != nil }; pump(0.2)
    let state = window("CLIP Settings").map { all($0) }?.compactMap { ax($0, kAXTitleAttribute) as? String } ?? []
    key(kVK_ANSI_W, .maskCommand); pump(0.3); clickOther(); pump(0.2)
    if state.contains("Needs permission") {
        c = chat("files"); expect("without the permission it says so, and ⌘V remains", c, "not allowed", pastes: 0, copies: 0); end(c)
    } else { measure("not checked: without permission, because this Mac allows CLIP. Settings says \(state)") }

    // The engine that desktop chats are made with. Its page answers ⌘V itself, so that the real clipboard is not read.
    again(launchHere)
    guard FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app"), NSScreen.screens.count > 1 else { return measure("not checked: Chrome") }
    let html = scratch.appendingPathComponent("chat.html"), s = NSScreen.screens.first { $0.frame.maxX != NSScreen.screens.map(\.frame.maxX).max() } ?? NSScreen.screens[0]
    try! Data(Chat.page("files", mixText).utf8).write(to: html)
    c = Process(); c.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"); c.standardError = FileHandle.nullDevice; c.standardOutput = FileHandle.nullDevice
    c.arguments = ["--user-data-dir=\(scratch.path)/chrome-chat", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--disable-sync", "--disable-background-networking", "--disable-component-update",
                   "--window-position=\(Int(s.frame.midX) - 200),\(Int(NSScreen.screens[0].frame.height - s.frame.maxY) + 500)", "--window-size=400,500", "--app=\(html.absoluteString)"]
    try! c.run(); targets.append(c); try! "\(c.processIdentifier) com.openai.codex".write(to: file, atomically: true, encoding: .utf8)
    if !wait(20, { pump(0.05); return shown2(c).contains { $0.title == "waiting" } }) { finish("no page from Chrome") }
    pump(2); ready()
    expect("a chat made with Chromium, which describes itself only when asked", c, "Text added, not sent. Check the images.", pastes: 1, copies: 1)
    expect("  and not twice", c, "The text is there, not sent. Check the images.", pastes: 1, copies: 1); end(c)
    check("the real clipboard was not touched", NSPasteboard.general.changeCount == realCount)
}

/// Into a page in Chrome, with a new, empty profile. Only when asked for by name.
if wanted.contains("web") {
    print("web"); fillForDrags()
    let html = scratch.appendingPathComponent("drop.html")
    // Chrome shortens long titles, so this one is short: how many drops, how many files, and one sum over all.
    try! Data("""
        <title>waiting</title><body style="margin:0"><div id=c style="height:180px">Drop here</div><div id=e contenteditable style="height:130px;overflow:hidden;border:1px solid"></div><textarea id=a style="height:100px;width:90%"></textarea><script>
        const sum = async d => [...new Uint8Array(await crypto.subtle.digest('SHA-256', d))].slice(0, 6).map(b => b.toString(16).padStart(2, '0')).join('');
        let n = 0; c.ondragover = e => e.preventDefault();
        for (const x of [e, a]) x.addEventListener('drop', () => setTimeout(async () => { const t = x.innerText || x.value; document.title = `${++n} ${[...x.querySelectorAll('img')].map(i => i.naturalWidth).join('+')} ${await sum(new TextEncoder().encode(t.replace(/[ \\n\\r\\t]+/g, ' ').trim()))}`; if (x === e) e.innerHTML = ''; else a.value = '' }, 900));
        c.ondrop = async e => { e.preventDefault(); const text = e.dataTransfer.getData('text/plain'), files = [...e.dataTransfer.files];
          const each = await Promise.all(files.map(async f => await sum(await f.arrayBuffer()) + f.type));
          document.title = `${++n} ${files.length} ${await sum(new TextEncoder().encode(files.length ? each.sort().join(' ') : text))}` }
        </script>
        """.utf8).write(to: html)
    func back() { front(other.processIdentifier); if !wait(3, { activePid() == other.processIdentifier }) { finish("the test window could not come back") } }
    func expected(_ n: Int, _ files: [Data]) -> String { "\(n) \(files.count) \(sum(Data(files.map { sum($0) + "image/png" }.sorted().joined(separator: " ").utf8)))" }
    for (i, s) in NSScreen.screens.enumerated() {
        // A full-screen app on the other display leaves no room for the test window there: CLIP_DISPLAY=2 checks only that one.
        if let only = ProcessInfo.processInfo.environment["CLIP_DISPLAY"], only != "\(i + 1)" { measure("not checked: display \(i + 1)"); continue }
        // Stage Manager puts a window aside when another app comes forward on the same display, so the test window goes to another one.
        guard let away = NSScreen.screens.first(where: { $0 != s }) else { measure("not checked: this needs two displays"); break }
        var corner = CGPoint(x: away.frame.minX + 60, y: NSScreen.screens[0].frame.height - away.frame.maxY + 900)
        AXUIElementSetAttributeValue(axWindows(other.processIdentifier)[0], kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &corner)!); pump(0.5)
        let c = Process(); c.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"); c.standardError = FileHandle.nullDevice; c.standardOutput = FileHandle.nullDevice
        let y = NSScreen.screens[0].frame.height - s.frame.maxY
        c.arguments = ["--user-data-dir=\(scratch.path)/chrome\(i)", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--disable-sync", "--disable-background-networking", "--disable-component-update",
                       "--window-position=\(Int(s.frame.midX) - 300),\(Int(y) + 500)", "--window-size=600,500", "--app=\(html.absoluteString)"]
        try! c.run(); targets.append(c)
        func page() -> (title: String, frame: CGRect)? { shown2(c).first { $0.frame.width > 400 } }
        func all() -> String { (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]]).filter { $0["kCGWindowOwnerPID"] as? pid_t == c.processIdentifier }
            .map { "\($0["kCGWindowName"] ?? "") \($0["kCGWindowBounds"].map { CGRect(dictionaryRepresentation: $0 as! CFDictionary)! } ?? .null) shown \($0["kCGWindowIsOnscreen"] ?? 0)" }.joined(separator: "; ") }
        if !wait(20, { pump(0.05); return page()?.title == "waiting" }) { finish("no page from Chrome on display \(i + 1), running \(c.isRunning): \(all())") }
        // It comes to the front by itself, also a little later.
        pump(2); back(); pump(0.3); open()
        guard let w = page()?.frame else { finish("the page went away on display \(i + 1): \(all())") }
        measure("page on display \(i + 1): \(w)")
        let to = CGPoint(x: w.midX, y: w.maxY - 472 + 90)
        func arrives(_ want: String) -> Bool { let ok = wait(4) { page()?.title.hasPrefix(want) == true }; back(); return ok }
        drag(row("Image, 2732"), to); check("display \(i + 1): one image arrives in a web page as a file, byte for byte", arrives(expected(1, [pages[0]])), "\(page()?.title ?? all()), wanted \(expected(1, [pages[0]]))")
        click(row("Image, 2732")); click(row("Image, 1200"), .maskShift); pump(0.2)
        drag(row("Image, 1366"), to); check("three images in one drop", arrives(expected(2, pages)), "\(page()?.title ?? all()), wanted \(expected(2, pages))")
        drag(row("plain words"), to); let words = "3 0 \(sum(Data("plain words".utf8)))"; check("text", arrives(words), "\(page()?.title ?? all()), wanted \(words)")
        // A chat box that takes only the files, then the two kinds of field.
        let flat = sum(Data(mixText.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).utf8))
        click(action("Clear Selection")!); pickMix()
        drag(row("Image, 2732"), to); check("mixed, into a chat box: both images", arrives(expected(4, [pages[0], pages[2]])), page()?.title ?? all())
        check("the text is ready for ⌘V, and it is still selected", wait(2) { text() == mixText } && labels().contains("6 selected") && labels().contains { $0.contains("⌘V") }, "\(labels().filter { $0.contains("⌘") })")
        drag(row("Image, 2732"), CGPoint(x: w.midX, y: w.maxY - 472 + 250)); check("mixed, into an editable area: images and text in one drop", arrives("5 2732+1200 \(flat)"), "\(page()?.title ?? all()), wanted 5 2732+1200 \(flat)")
        drag(row("Image, 2732"), CGPoint(x: w.midX, y: w.maxY - 472 + 360)); check("mixed, into a text area: all the text", arrives("6 \(flat)"), "\(page()?.title ?? all()), wanted 6 \(flat)")
        for m in ["Image, 2732", "Image, 1200"] { click(circleOf(m)) }; pump(0.2)
        drag(row("https://"), CGPoint(x: w.midX, y: w.maxY - 472 + 250)); check("several texts, into an editable area", arrives("7 \(flat)"), "\(page()?.title ?? all()), wanted 7 \(flat)")
        click(action("Clear Selection")!); pickMix(.images); drag(row("Image, 2732"), to); check("several images, into a chat box", arrives(expected(8, [pages[0], pages[2]])), page()?.title ?? all())
        drag(row("Image, 2732"), CGPoint(x: w.midX, y: w.maxY - 472 + 250)); pump(2); measure("images alone, into an editable area: \(page()?.title ?? all())")
        c.terminate(); c.waitUntilExit(); front(other.processIdentifier); pump(0.4); close()
    }
}

run("preview") {
    if count() < 2 { _ = copied("words to preview"); put([("public.png", png)]); _ = wait(5) { names("images").count == 1 } }
    open(); key(kVK_ANSI_3, .maskCommand); pump(0.1); key(kVK_Space)
    check("Space shows the picture", wait { shown(clipPid).count == 2 })
    _ = wait(3) { labels("CLIP Preview").contains { $0.contains("2732 × 2048") } }
    let about = labels("CLIP Preview").first { $0.contains("2732 × 2048") } ?? ""
    let fitted = shown(clipPid).first { $0.frame.width != 510 }?.frame ?? .zero
    check("with its full size", !about.isEmpty && fitted.width > 700, "\(about) \(fitted)")
    check("the keyboard stays with the history", keyPid() == clipPid)
    key(kVK_ANSI_0, .maskCommand); pump(0.5)
    check("⌘0 shows actual size, if it was reduced", !about.contains("actual") || labels("CLIP Preview").contains { $0.contains("Click to fit") }, about)
    key(kVK_ANSI_1, .maskCommand); pump(0.3); key(kVK_DownArrow); pump(0.3)
    check("arrows change what is shown", shown(clipPid).count == 2 && !labels("CLIP Preview").contains { $0.contains("2732 ×") })
    key(kVK_Escape); check("Esc closes the preview first", wait { shown(clipPid).count == 1 }); key(kVK_Escape); check("then the history", closed())
    open(); type("a b"); pump(0.1)
    check("Space in a search is a space", shown(clipPid).count == 1 && labels().contains("a b"), "\(labels())"); close()
}

run("remove") {
    for s in ["remove-one", "remove-two", "remove-three"] { _ = copied(s) }
    let n = count()
    open(); key(kVK_ANSI_P, .maskCommand); pump(0.15); check("⌘P pins", query("SELECT title FROM items WHERE pinned = 1") == ["remove-three"] && listed()[0].hasSuffix("pinned"))
    key(kVK_ANSI_6, .maskCommand); pump(0.1); check("Pinned shows it", listed().count == 1); key(kVK_ANSI_1, .maskCommand); pump(0.1)
    key(kVK_Delete); pump(0.1); check("Delete before any arrow does nothing", count() == n)
    key(kVK_DownArrow); key(kVK_Delete); key(kVK_Delete); pump(0.15)
    check("Delete removes, one after another", count() == n - 2 && labels().contains("Deleted 2"), "\(count())")
    key(kVK_ANSI_Z, .maskCommand); pump(0.1); key(kVK_ANSI_Z, .maskCommand); pump(0.15); check("⌘Z brings both back", count() == n && !labels().contains { $0.hasPrefix("Deleted") })
    key(kVK_ANSI_P, .maskCommand); key(kVK_DownArrow); pump(0.1)
    let was = listed()
    key(kVK_ANSI_1, .maskCommand); pump(0.1); type("remove-two"); pump(0.1); key(kVK_Delete, .maskCommand); pump(0.1)
    check("⌘⌫ deletes what a search found", !query("SELECT title FROM items WHERE deleted = 1").isEmpty, "\(was)")
    close(); check("closing makes it final, on disk too", wait(3) { leaks("remove-two").isEmpty }, "\(leaks("remove-two"))")
}

run("privacy") {
    check("starts from something kept", copied("ordinary"))
    let n = count()
    key(kVK_ANSI_V, pauseKeys); check("⌃⌥⇧V pauses and says so on the screen", wait(1.2) { notice() } && query("SELECT value FROM meta WHERE key = 'pause'") == ["0"])
    check("without opening the history", !isOpen()); check("and the word goes away", wait(3) { !notice() })
    put("paused-sentinel"); pump(1.2)
    open(); check("the history shows the pause", labels().contains("Paused. Resume") || labels().contains("Paused")); close()
    key(kVK_ANSI_V, pauseKeys); check("⌃⌥⇧V resumes", wait { query("SELECT value FROM meta WHERE key = 'pause'").isEmpty }); pump(1); check("what was copied meanwhile stays out", count() == n)
    put([("public.utf8-plain-text", Data("concealed-sentinel".utf8)), ("org.nspasteboard.ConcealedType", Data())]); pump(1)
    put("DB_PASSWORD=sentinel-hunter22"); pump(1.2)
    open(); check("says why, not what", labels().contains { $0.contains("looks like a password") } && !labels().contains { $0.contains("hunter22") }, "\(labels())"); close()
    // The other app, excluded.
    quit()
    let path = URL(fileURLWithPath: CommandLine.arguments[0]).path
    _ = query("INSERT OR REPLACE INTO meta (key, value) VALUES ('excluded', '\(path)\n\(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)')")
    launch(); front(other.processIdentifier); pump(0.3)
    put("excluded-sentinel"); pump(1.2); put([("public.png", page(500, 400, 77))]); pump(1.2)
    check("nothing from an excluded app", count() == n && names("images").count == Int(query("SELECT count(*) FROM formats WHERE file IS NOT NULL")[0]))
    check("no rejected content anywhere on disk", leaks("sentinel").isEmpty, "\(leaks("sentinel"))")
    _ = query("DELETE FROM meta WHERE key = 'excluded'"); quit(); launch(); front(other.processIdentifier); pump(0.3)
    let extra = labels("CLIP Settings"); check("no window at a normal start", extra.isEmpty)
}

run("restart") {
    _ = copied("before restart"); let n = count()
    key(kVK_ANSI_V, pauseKeys); pump(0.3); quit()
    _ = query("INSERT INTO items (identity, rank, used, kind, bytes, width, height, rich, lines, title, search) VALUES (randomblob(32), 0, 1000, 0, 9, 0, 0, 0, 1, 'expired-marker', 'expired-marker')")
    launch(); front(other.processIdentifier); pump(0.3)
    check("everything is still there, and what is too old is gone", count() == n && top() == "before restart" && leaks("expired-marker").isEmpty, "\(count()) \(n)")
    put("still paused"); pump(1); check("still paused", top() == "before restart")
    key(kVK_ANSI_V, pauseKeys); pump(0.3); check("resumed", copied("after restart"))
    // As in sleep: the process stands still while the clipboard changes.
    kill(clipPid, SIGSTOP); put("asleep one"); usleep(300_000); put("asleep two"); sleep(3); kill(clipPid, SIGCONT)
    check("after standing still, the clipboard is noticed", wait(4) { top() == "asleep two" }, top())
    check("and so is the next copy", copied("awake"))
}

run("settings") {
    open(); key(kVK_ANSI_Comma, .maskCommand)
    check("⌘, opens Settings beside the history", wait { window("CLIP Settings") != nil && shown(clipPid).count == 2 })
    pump(0.2); check("shows what is in use", labels("CLIP Settings").contains { $0.hasPrefix("In use:") })
    // A running application takes its shortcut before CLIP could see it.
    let owners = [("SESSION", "⌃⌥S", kVK_ANSI_S, hot), ("SORT", "⇧⌘O", kVK_ANSI_O, [.maskCommand, .maskShift]), ("CAPTURE", "⇧⌘I", kVK_ANSI_I, [.maskCommand, .maskShift])]
    let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.uppercased() })
    if let (owner, label, code, flags) = owners.first(where: { !running.contains($0.0) }) {
        _ = press("History shortcut", in: "CLIP Settings"); pump(0.2); key(code, flags); pump(0.3)
        check("refuses the shortcut of \(owner)", labels("CLIP Settings").contains("\(label) belongs to \(owner)."), "\(labels("CLIP Settings"))")
    } else { measure("not checked: the shortcuts of the other applications, which are all running") }
    _ = press("Pause shortcut", in: "CLIP Settings"); pump(0.2); key(kVK_ANSI_V, hot); pump(0.3)
    check("refuses the same shortcut twice", labels("CLIP Settings").contains { $0.contains("already used by CLIP") })
    _ = press("History shortcut", in: "CLIP Settings"); pump(0.2); key(kVK_ANSI_B, [.maskControl, .maskAlternate, .maskCommand]); pump(0.3)
    key(kVK_ANSI_W, .maskCommand); check("⌘W closes it, and the history has the keyboard", wait { shown(clipPid).count == 1 } && keyPid() == clipPid); close()
    key(kVK_ANSI_B, [.maskControl, .maskAlternate, .maskCommand]); check("the new shortcut works", wait { isOpen() }); close()
    quit()
    _ = query("DELETE FROM meta WHERE key LIKE 'shortcut%'")
    let h = Process(); h.executableURL = other.executableURL; h.arguments = ["--hold"]; try! h.run(); holder = h; pump(0.7)
    launch(); pump(0.4)
    check("says when another app holds the shortcut", labels("CLIP Settings").contains { $0.contains("held by another app") }, "\(labels("CLIP Settings"))")
    h.terminate(); holder = nil; pump(0.3); quit(); launch(); front(other.processIdentifier); pump(0.3)
}

run("full") {
    quit(); _ = query("UPDATE items SET pinned = 0"); launch(); front(other.processIdentifier); pump(0.3)
    _ = copied("pinned one")
    open(); key(kVK_ANSI_P, .maskCommand); pump(0.1); close()
    quit(); _ = query("INSERT OR REPLACE INTO meta (key, value) VALUES ('limits', '30,1,500000000')"); launch(); front(other.processIdentifier); pump(0.3)
    put("no-room-sentinel"); pump(1.3)
    check("pinned items stay, nothing new is kept", query("SELECT title FROM items") == ["pinned one"] && leaks("no-room-sentinel").isEmpty, "\(query("SELECT title FROM items"))")
    open(); check("and it says so", labels().contains { $0.contains("inned items") && $0.contains("ast copy") || $0.contains("Pinned items fill") }, "\(labels())")
    key(kVK_ANSI_P, .maskCommand); pump(0.2); close(); check("unpinning makes room", copied("room again") && count() == 1)
    quit(); _ = query("DELETE FROM meta WHERE key = 'limits'"); launch(); front(other.processIdentifier); pump(0.3)
}

run("scale") {
    quit()
    _ = query("INSERT OR REPLACE INTO meta (key, value) VALUES ('limits', '30,10000,2000000000')")
    _ = query("DELETE FROM items")
    _ = query("""
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 9950)
        INSERT INTO items (id, identity, rank, used, kind, bytes, width, height, rich, lines, title, search)
        SELECT i + 1000000, randomblob(32), i, \(Int(Date().timeIntervalSince1970 * 1000) - 86_400_000 * 20) + i * 170000, (i % 3) + (i % 3 > 0), 900, 0, 0, 0, 1 + i % 3,
          'Synthetic item ' || i || CASE i % 3 WHEN 0 THEN '' WHEN 1 THEN char(10) || 'second line' ELSE char(10) || 'second' || char(10) || 'third' END,
          'synthetic item ' || i || replace(hex(zeroblob(200)), '00', ' lorem') FROM n
        """)
    _ = query("INSERT INTO formats (item, part, place, type, data) SELECT id, 0, 0, 'public.utf8-plain-text', CAST(title AS BLOB) FROM items")
    launch(); front(other.processIdentifier); pump(0.5)
    for i in 0..<30 { put([("public.png", page(2732, 2048, i))]); if !wait(8, { names("thumbnails").count == i + 1 }) { check("picture \(i)", false) } }
    check("nearly 10,000 items, 30 of them large pictures", count() == 9980, "\(count())")
    pump(1); let first = usage()
    var t = Date(); key(kVK_ANSI_V, hot); _ = wait { isOpen() }; measure(String(format: "opens in %.0f ms", -t.timeIntervalSinceNow * 1000)); pump(0.3)
    t = Date(); type("item 4321"); _ = wait(5) { labels().contains("item 4321") && listed().count == 1 }
    let search = -t.timeIntervalSinceNow * 1000; measure(String(format: "nine letters typed and found in %.0f ms", search)); check("search keeps up", search < 1500, "\(search)"); close()
    open(); for _ in 0..<150 { key(kVK_DownArrow) }; for _ in 0..<60 { key(kVK_PageDown) }; pump(0.2); check("moves through hundreds of rows", isOpen()); close()
    open(); key(kVK_Space); for _ in 0..<29 { key(kVK_DownArrow); pump(0.05) }; pump(0.6); measure(String(format: "%.0f MB while previewing 30 pictures", usage().memory)); close(); pump(1)
    let start = usage()
    var marks: [Double] = []
    for i in 1...300 { key(kVK_ANSI_V, hot); _ = wait { isOpen() }; key(kVK_Escape); _ = wait { !isOpen() }; if i % 100 == 0 { pump(0.5); marks.append(usage().memory) } }
    measure(String(format: "memory: %.0f MB at rest, %.0f MB after use, then %@ MB after 100, 200, 300 openings", first.memory, start.memory, marks.map { String(format: "%.0f", $0) }.joined(separator: ", ")))
    check("memory does not grow with every opening", marks[2] < marks[0] + 12)
    check("memory stays modest", marks[2] < 250)
    pump(2); let a = usage(); pump(20); let b = usage()
    measure(String(format: "idle: %.3f %% of one core", (b.cpu - a.cpu) / 20 * 100)); check("idle below 0.5 %", (b.cpu - a.cpu) / 20 < 0.005)
}

run("clear") {
    _ = copied("clear-marker"); open(); key(kVK_ANSI_Comma, .maskCommand); _ = wait { window("CLIP Settings") != nil }; pump(0.2)
    func dialog() -> [AXUIElement] { axWindows(clipPid).flatMap { all($0) } }
    func answer(_ title: String) { _ = press("Clear…", in: "CLIP Settings"); pump(0.8)
        if let b = dialog().first(where: { ax($0, kAXRoleAttribute) as? String == kAXButtonRole as String && ax($0, kAXTitleAttribute) as? String == title }) { AXUIElementSetMessagingTimeout(b, 0.5); AXUIElementPerformAction(b, kAXPressAction as CFString) } else { check("dialog has \(title)", false) }
        pump(0.6) }
    let n = count(); answer("Cancel"); check("asks first, and Cancel keeps everything", count() == n)
    answer("Clear Everything"); check("clears database, journal, pictures and thumbnails", count() == 0 && leaks("clear-marker").isEmpty && names("images").isEmpty && names("thumbnails").isEmpty)
    key(kVK_ANSI_W, .maskCommand); _ = wait { shown(clipPid).count == 1 }; close(); check("the keyboard returns to the other app", closed()); let before = typed(); type("x"); check("and typing works there", wait { typed() == before + "x" })
}

/// The pictures of the README. Only when asked for by name.
if wanted.contains("docs") {
    print("docs"); quit()
    _ = query("DELETE FROM items"); launch(); front(other.processIdentifier); pump(0.3)
    put("Office hours: Tuesday 14:00, room 2.13"); pump(0.8)
    put("https://docs.example.org/networking/ospf-areas"); pump(0.8)
    put("interface GigabitEthernet0/1\n ip address 192.0.2.1 255.255.255.0\n no shutdown"); pump(0.8)
    put("nmap -sV -p 22,443 192.0.2.10"); pump(0.8)
    put([("public.png", page(1366, 720, 1))]); pump(1.5)
    put([("public.png", page(1366, 720, 2))]); pump(1.5)
    put("Integrate by parts, then check the constant."); pump(0.8)
    _ = query("UPDATE items SET used = used - 86400000 WHERE id <= (SELECT min(id) + 2 FROM items)")
    _ = query("UPDATE items SET pinned = 1 WHERE title LIKE 'nmap%'")
    let out = URL(fileURLWithPath: appPath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs")
    func shoot(_ name: String, _ id: Int?) {
        guard let id else { return check(name, false) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", "\(id)", out.appendingPathComponent(name).path]
        try! p.run(); p.waitUntilExit(); check("picture \(name)", p.terminationStatus == 0)
    }
    open(); click(CGPoint(x: row("Image, 1366").x - 26, y: row("Image, 1366").y - 22)); pump(0.4); shoot("history.png", shown(clipPid).first?.id)
    key(kVK_Space); pump(0.8); shoot("preview.png", shown(clipPid).first { $0.frame.width != 510 }?.id); close()
    open(); key(kVK_ANSI_Comma, .maskCommand); pump(0.6); shoot("settings.png", shown(clipPid).first { $0.frame.width == 460 }?.id); key(kVK_ANSI_W, .maskCommand); pump(0.3); close()
}

check("the real clipboard was not touched", NSPasteboard.general.changeCount == realCount)
finish()
