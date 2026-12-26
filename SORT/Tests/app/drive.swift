// Drives the packaged application like a person would, in a home folder of its
// own. See tools/test-app.sh.
import AppKit
import Carbon

setvbuf(stdout, nil, _IOLBF, 0)
let appPath = CommandLine.arguments[1]
let files = FileManager.default
let scratch = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("sort-drive-\(getpid())")
let home = scratch.appendingPathComponent("home"), data = scratch.appendingPathComponent("data")
let frontBefore = NSWorkspace.shared.frontmostApplication
var sort: Process?
var passed = 0, failed = 0

func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { passed += 1; print("  ok    \(what)") } else { failed += 1; print("  FAIL  \(what)  \(detail())") }
}
func section(_ s: String) { print(s) }
func finish(_ why: String? = nil) -> Never {
    if let why { failed += 1; print("  STOPPED  \(why)\n  running: \(sort?.isRunning ?? false), window: \(windowNumber() ?? 0), on screen: \(texts())") }
    if let sort, sort.isRunning { kill(sort.processIdentifier, SIGKILL) }
    frontBefore?.activate(options: [])
    try? files.removeItem(at: scratch)
    print("\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}
func wait(_ seconds: Double = 4, _ condition: () -> Bool) -> Bool {
    let end = Date() + seconds
    while Date() < end { if condition() { return true }; RunLoop.current.run(until: Date() + 0.02) }
    return condition()
}

// MARK: The throwaway home

/// A page without text, so that a PDF made here opens like any other.
func sheet(_ note: String) -> String {
    "%PDF-1.4\n%\(note)\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 99 99]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n"
}
/// Shapes without text. The same steps give the same picture; `mark` changes a few pixels.
func picture(_ path: String, _ steps: Int, mark: CGFloat = 0) {
    let c = CGContext(data: nil, width: 1200, height: 750, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1200, height: 750))
    for i in 0..<steps {
        c.setFillColor(CGColor(srgbRed: CGFloat(i) / CGFloat(steps), green: 0.5, blue: 0.8, alpha: 1))
        c.fill(CGRect(x: i * 1200 / steps, y: 100, width: 1200 / steps - 8, height: 100 + i * 40))
    }
    if mark > 0 { c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 4, y: 4, width: mark, height: 4)) }
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: home.appendingPathComponent(path))
}
func write(_ path: String, _ given: String? = nil, from: String? = nil) {
    let url = home.appendingPathComponent(path)
    try! files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let text = given ?? path
    try! Data((path.hasSuffix(".pdf") ? sheet(text) : text).utf8).write(to: url)
    if let from {
        let d = try! PropertyListSerialization.data(fromPropertyList: [from], format: .binary, options: 0)
        _ = d.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, d.count, 0, 0) }
    }
}
func folder(_ path: String) { try! files.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true) }
func has(_ path: String) -> Bool { files.fileExists(atPath: home.appendingPathComponent(path).path) }
func everything() -> [String: String] {
    var all: [String: String] = [:]
    for case let p as String in files.enumerator(atPath: home.path)! {
        all[p] = (try? String(contentsOf: home.appendingPathComponent(p), encoding: .utf8)) ?? "folder"
    }
    return all
}

// MARK: The application

func launch() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: appPath + "/Contents/MacOS/Sort")
    p.environment = ProcessInfo.processInfo.environment.merging(["SORT_HOME": home.path, "SORT_DATA": data.path]) { $1 }
    try! p.run()
    sort = p
    if !wait(8, { windowNumber() != nil && !elements().isEmpty }) { finish("SORT did not open") }
}
var pid: pid_t { sort?.processIdentifier ?? 0 }
func quit() {
    check("SORT is still running", sort?.isRunning ?? false)
    kill(pid, SIGKILL)
    sort?.waitUntilExit()
}
func ax(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] {
    depth > 25 ? [e] : [e] + (ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { all($0, depth + 1) }
}
func elements() -> [AXUIElement] {
    (ax(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { all($0) }
}
func labels(_ e: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { ax(e, $0) as? String }.filter { !$0.isEmpty }
}
func texts() -> [String] { elements().flatMap(labels) }
func hints(_ s: String) -> Bool { wait { elements().contains { (ax($0, kAXHelpAttribute) as? String ?? "").contains(s) } } }
func shows(_ s: String, _ seconds: Double = 4) -> Bool { wait(seconds) { texts().contains { $0.contains(s) } } }
func find(_ label: String) -> AXUIElement? {
    elements().first { [kAXButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole].contains(ax($0, kAXRoleAttribute) as? String ?? "") && labels($0).contains(label) }
}
func value(_ label: String) -> String? { find(label).flatMap { ax($0, kAXValueAttribute) as? String } }
func enabled(_ label: String) -> Bool { find(label).flatMap { ax($0, kAXEnabledAttribute) as? Bool } ?? false }
func press(_ label: String) {
    var e: AXUIElement?
    if !wait(4, { e = find(label); return e != nil }) { finish("no button “\(label)”") }
    AXUIElementSetMessagingTimeout(e!, 0.5)   // A menu keeps the call from returning; the press still happens.
    AXUIElementPerformAction(e!, kAXPressAction as CFString)
    RunLoop.current.run(until: Date() + 0.1)
}
func act(_ item: String, on name: String) {
    press("Actions for \(name)")
    // Only the menu of that button, never the menu bar.
    func items() -> [AXUIElement] { elements().filter { ax($0, kAXRoleAttribute) as? String == kAXMenuItemRole } }
    var found: AXUIElement?
    func opened() -> Bool {
        wait(2) {
            found = items().first { ax($0, kAXTitleAttribute) as? String == item }
            return found != nil
        }
    }
    var ok = opened()
    if !ok && items().isEmpty {
        print("  (pressed again: \(name))")
        press("Actions for \(name)")
        ok = opened()
    }
    if !ok { finish("no menu item “\(item)” for \(name), only \(items().compactMap { ax($0, kAXTitleAttribute) as? String })") }
    AXUIElementPerformAction(found!, kAXPressAction as CFString)
    RunLoop.current.run(until: Date() + 1)   // The menu fades out before another can open.
}
/// Opens the tree and goes down to the folder, one level at a time.
func choose(_ spoken: String, for name: String) {
    openTree(name)
    let parts = spoken.components(separatedBy: " / ")
    for i in 1..<parts.count { expand(parts[..<i].joined(separator: " / ")) }
    press("Folder " + spoken)
    if !wait(3, { !treeIsOpen() }) { finish("the tree stayed open") }
    RunLoop.current.run(until: Date() + 0.5)
}
func treeIsOpen() -> Bool { elements().contains { ax($0, kAXRoleAttribute) as? String == kAXOutlineRole } }
func openTree(_ name: String) {
    press("Destination for \(name)")
    if !wait(4, treeIsOpen) { finish("no tree for \(name)") }
}
func row(_ spoken: String) -> AXUIElement? {
    elements().first { e in ax(e, kAXRoleAttribute) as? String == kAXRowRole && all(e).contains { labels($0).contains("Folder " + spoken) } }
}
func expand(_ spoken: String, _ open: Bool = true) {
    var r: AXUIElement?
    if !wait(3, { r = row(spoken); return r != nil }) {
        // A click anywhere else closes the tree, as it should.
        let touched = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!
        finish(treeIsOpen() ? "no folder \(spoken) in the tree" : "the tree was closed; last key or click \(Int(touched)) s ago")
    }
    AXUIElementSetAttributeValue(r!, kAXDisclosingAttribute as CFString, open ? kCFBooleanTrue : kCFBooleanFalse)
    RunLoop.current.run(until: Date() + 0.2)
}
func fieldValue(_ field: String) -> String? {
    elements().first { ax($0, kAXRoleAttribute) as? String == kAXTextFieldRole && labels($0).contains(field) }.flatMap { ax($0, kAXValueAttribute) as? String }
}
func set(_ field: String, _ text: String) {
    guard let e = elements().first(where: { ax($0, kAXRoleAttribute) as? String == kAXTextFieldRole && labels($0).contains(field) }) else { finish("no field “\(field)”") }
    AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    var whole = CFRange(location: 0, length: ((ax(e, kAXValueAttribute) as? String) ?? "").utf16.count)
    AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, AXValueCreate(.cfRange, &whole)!)
    for c in text { key(kVK_ANSI_A, text: String(c)) }
    if !wait(2, { ax(e, kAXValueAttribute) as? String == text }) { finish("“\(field)” holds \(ax(e, kAXValueAttribute) ?? "nothing" as AnyObject)") }
}
/// Straight to SORT, so that no key can reach another application.
func key(_ code: Int, _ flags: CGEventFlags = [], text: String? = nil) {
    let source = CGEventSource(stateID: .privateState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
        e.postToPid(pid)
    }
    usleep(8_000)
}
func windowNumber() -> Int? {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).first {
        $0["kCGWindowOwnerPID"] as? pid_t == pid && $0["kCGWindowLayer"] as? Int == 0
    }?["kCGWindowNumber"] as? Int
}
if !AXIsProcessTrusted() { finish("the terminal needs Accessibility permission") }
for f in ["Downloads", "Desktop", "Inbox/Screenshots", "Inbox/To review", "Documents/04 Code/App/.git", "Documents/01 Courses/Mathematics", "Documents/02 Hobbies/Pottery",
          "Documents/03 Office", "Documents/06 Pictures"] { folder(f) }
try! files.createDirectory(at: data, withIntermediateDirectories: true)

/// Its own folders, whatever this Mac uses.
try! Data(#"{"screenshots": "Inbox/Screenshots", "review": "Inbox/To review", "rules": [{"id": "screenshots", "words": ["Screenshot"], "types": ["image", "video"], "destination": "Documents/06 Pictures/Screenshots/{month}", "inside": false}]}"#.utf8).write(to: data.appendingPathComponent("rules.json"))

func launchAgain() { quit(); launch() }

// MARK: - 1. Select

for f in ["notes one", "notes two", "notes three", "lonely", "taken"] { write("Downloads/\(f).pdf", f) }
picture("Desktop/Screenshot 2026-12-01 at 10.00.00.png", 5)
write("Desktop/Site/package.json", "{}")
write("Desktop/Trip/a.txt", "a")
write("Downloads/bank statement.pdf")
write("Downloads/half.zip.crdownload")
let original = everything()
launch()

section("select")
check("all three folders are ticked", ["Downloads", "Desktop", "Screenshots"].allSatisfy { value($0) == "on" })
check("Documents is there, but not ticked", value("Documents") == "off" && hints("Loose files only"))
check("today is chosen", value("Today") == "on" && value("Last 7 days") == "off")
for s in ["Downloads", "Desktop", "Screenshots"] { press(s) }
check("nothing to scan without a folder", !enabled("Organise files"))
for s in ["Downloads", "Desktop", "Screenshots"] { press(s) }
press("All unorganised files")
check("the choice of files changes", value("All unorganised files") == "on" && value("Today") == "off")
check("nothing moved", everything() == original)

// MARK: - 2. Preview

section("preview")
press("Organise files")
check("the plan is shown", shows("Proposed organisation") && shows("1 proposed movement · No files moved yet"))
check("the screenshot has its month", shows("Documents / 06 Pictures / Screenshots / 2026-12"))
check("with a reason", shows("Name contains “Screenshot”"))
check("unidentified files are separate", shows("Unidentified files") && shows("lonely.pdf"))
check("a personal record is not proposed", shows("May be a personal record"))
check("a project is protected", shows("Contains a project") && find("Destination for Site") == nil)
check("an unfinished download is left out", !texts().contains { $0.contains("crdownload") })
check("scanning moved nothing", everything() == original)

press("Screenshot 2026-12-01 at 10.00.00.png")
check("nothing ticked, nothing to approve", wait { !enabled("Approve 0 movements") && find("Approve 0 movements") != nil })
press("Screenshot 2026-12-01 at 10.00.00.png")
choose("Inbox / To review", for: "Trip")
check("a chosen folder joins the plan", shows("Approve 2 movements") && shows("Chosen by you"))

section("tree")
openTree("lonely.pdf")
check("it says where the file is now", shows("Now: stays where it is"))
check("it shows the real folders, closed at first", row("Documents") != nil && row("Inbox") != nil && row("Documents / 01 Courses") == nil)
check("the last choice is offered first", shows("Recent") && find("Shortcut Inbox / To review") != nil, texts().filter { !$0.contains("Name") }.joined(separator: " | "))
check("the Desktop is not offered", row("Desktop") == nil)
expand("Documents"); expand("Documents / 04 Code")
check("folders open", row("Documents / 01 Courses") != nil && row("Documents / 04 Code / App") != nil)
check("a project is locked", !enabled("Folder Documents / 04 Code / App"))
folder("Documents/07 New/Inside")
expand("Documents", false)
check("and close", wait { row("Documents / 01 Courses") == nil })
set("Search folders", "mathem")
check("search finds a nested folder", wait { find("Shortcut Documents / 01 Courses / Mathematics") != nil })
set("Search folders", "App")
check("search does not offer a project", shows("No folder found"))
key(kVK_Escape)
check("Esc closes only the tree", wait { !treeIsOpen() } && shows("Proposed organisation"))
openTree("lonely.pdf")
expand("Documents")
check("a folder made meanwhile is there", row("Documents / 07 New") != nil)
key(kVK_Escape)
_ = wait { !treeIsOpen() }
try! files.removeItem(at: home.appendingPathComponent("Documents/07 New"))
openTree("Trip")
check("the current folder is marked", shows("Now ↳ Inbox / To review") && wait { row("Inbox / To review") != nil && value("Folder Inbox / To review") == "current" })
key(kVK_Escape)
_ = wait { !treeIsOpen() }
check("looking changed nothing", shows("Approve 2 movements") && everything() == original)

key(kVK_Return)
RunLoop.current.run(until: Date() + 0.5)
check("Return does not approve", shows("Approve 2 movements") && everything() == original)
key(kVK_Escape)
check("Esc goes back", shows("Source folders"))
check("and moves nothing", everything() == original)

// MARK: - A rule by hand

section("rules")
press("Settings")
press("New rule")
_ = wait { find("Save rule") != nil }
set("Name contains", "notes, taken")
set("Destination", "Library/x")
press("Save rule")
check("a protected destination is refused", shows("Library / x is protected"))
set("Destination", "Documents/01 Courses/Mathematics")
press("Save rule")
check("the rule is listed", shows("Name contains “notes” or “taken”") && find("Save rule") == nil)
press("Back")
press("Organise files")
check("and is used", shows("Approve 5 movements"), texts().joined(separator: " | "))

// MARK: - 3. Approve

section("approve")
press("notes three.pdf")
check("a file can be left out", shows("Approve 4 movements"))
write("Documents/01 Courses/Mathematics/taken.pdf", "already here")
press("Approve 4 movements")
check("completion is shown", shows("Organisation complete") && shows("3 files organised") && shows("1 file skipped"), texts().joined(separator: " | "))
check("with the reason", shows("That name is already taken there"))
check("and what remains", shows("3 files still unclassified"), texts().joined(separator: " | "))
check("approved files moved", has("Documents/01 Courses/Mathematics/notes one.pdf") && has("Documents/06 Pictures/Screenshots/2026-12/Screenshot 2026-12-01 at 10.00.00.png"))
check("the others did not", has("Downloads/notes three.pdf") && has("Downloads/taken.pdf") && has("Desktop/Site/package.json") && has("Desktop/Trip/a.txt"))
check("nothing was overwritten", everything()["Documents/01 Courses/Mathematics/taken.pdf"] == sheet("already here"))

section("undo")
press("Undo organisation")
check("undo is reported", shows("Organisation undone") && shows("3 files returned"))
func withoutExtras() -> [String: String] {
    everything().filter { !["Documents/01 Courses/Mathematics/taken.pdf", "Documents/06 Pictures/Screenshots", "Documents/06 Pictures/Screenshots/2026-12"].contains($0.key) }
}
check("every file is back", withoutExtras() == original)
press("Done")
check("Done closes the window", wait { windowNumber() == nil } && sort!.isRunning)

// MARK: - After a restart

section("restart")
launchAgain()
check("the choices are remembered", value("All unorganised files") == "on")
press("Organise files")
_ = shows("Approve")
// "taken" already exists at its destination, so it is not proposed this time.
press("Approve 4 movements")
check("moved again", shows("4 files organised"))
launchAgain()
press("Settings")
check("the history survives", shows("4 files organised") && shows("3 files returned"))
let undo = elements().compactMap { labels($0).first { $0.hasPrefix("Undo ") } }
check("only the last can be undone", undo.count == 1, "\(undo)")
if let u = undo.first { press(u) }
check("undone from the history", wait { withoutExtras() == original })

// MARK: - Learning

section("learning")
press("Back")
press("Settings")
press("Rule: Name contains “notes” or “taken”")
press("Back")
press("Organise files")
for f in ["notes one.pdf", "notes two.pdf", "notes three.pdf"] { choose("Documents / 01 Courses / Mathematics", for: f) }
press("Approve 4 movements")
check("no rule is offered that already exists", shows("4 files organised") && !shows("New rule?", 1))
press("Done")
quit()
for i in 1...3 { write("Downloads/seminar \(["alpha", "beta", "gamma"][i - 1]).pdf") }
launch()
press("Organise files")
for f in ["alpha", "beta", "gamma"] { choose("Documents / 01 Courses / Mathematics", for: "seminar \(f).pdf") }
press("Approve 3 movements")
check("a rule is offered", shows("New rule?") && shows("Name contains “seminar”"), texts().joined(separator: " | "))
press("Add rule")
check("and leaves once added", wait { find("Add rule") == nil })
press("Done")
quit()
write("Downloads/seminar delta.pdf")
launch()
press("Organise files")
check("then used, still waiting for approval", shows("Approve 1 movement") && has("Downloads/seminar delta.pdf"))

// MARK: - Names

section("names")
press("Back")
quit()
write("Downloads/ghj.md", "# Seminar on groups\n\nBody.")
write("Downloads/asdf.md", "# Seminar on rings\n\nBody.")
write("Downloads/untitled.md", "# Reading list\n\nBody.")
let beforeNames = everything()
launch()
press("Organise files")
check("names are suggested from the headings", shows("3 suggested names") && fieldValue("New name for ghj.md") == "Seminar on groups", texts().joined(separator: " | "))
check("and explained", shows("Named after its heading") && shows("“seminar” in its heading"))
check("a good name is kept", shows("seminar delta.pdf") && shows("Name kept") && fieldValue("New name for seminar delta.pdf") == nil)
check("an unidentified file's name is not ticked", value("Rename untitled.md") == "off")
check("both are counted", shows("Approve 3 movements, 2 new names"), texts().joined(separator: " | "))
press("asdf.md")
press("Rename ghj.md")
check("each is approved apart", shows("Approve 2 movements, 1 new name"))
set("New name for asdf.md", "Seminar on groups")
press("Rename ghj.md")
check("the same name in two folders is allowed", enabled("Approve 2 movements, 2 new names"))
press("asdf.md")
check("a clash is shown and cannot be approved", shows("Another file here would get the same name") && !enabled("Approve 3 movements, 2 new names"))
press("asdf.md")
set("New name for asdf.md", "Rings, by hand")
key(kVK_Escape)
check("Esc in a name only leaves the field", shows("Approve 2 movements, 2 new names") && fieldValue("New name for asdf.md") == "Rings, by hand")
check("nothing has changed yet", everything() == beforeNames)
press("seminar delta.pdf")
press("Approve 1 movement, 2 new names")
check("the result counts names", shows("2 files organised · 2 renamed"), texts().joined(separator: " | "))
check("renamed and moved", has("Documents/01 Courses/Mathematics/Seminar on groups.md") && !has("Downloads/ghj.md"))
check("renamed in place", has("Downloads/Rings, by hand.md") && !has("Downloads/asdf.md"))
press("Undo organisation")
check("undo restores names and places", shows("2 files returned") && wait { everything() == beforeNames })
press("Done")

// The real Bin, with files made here and named after this run. Undo takes them out again.
section("bin")
quit()
let junk = ["sort-test-\(getpid())-one.txt", "sort-test-\(getpid())-two.txt"]
for j in junk { write("Downloads/" + j, j) }
let beforeBin = everything()
launch()
press("Organise files")
_ = shows("Proposed organisation")
for j in junk { act("Move to Bin", on: j) }
check("staged, and counted", shows("2 to Bin · No files changed yet") && hints("Can be undone until you empty the Bin."), texts().joined(separator: " | "))
check("the row says so", value(junk[0]) == "on" && shows("\(junk[0]), Downloads · Chosen by you"))
check("a proposed file can be staged too", { act("Move to Bin", on: "seminar delta.pdf"); return shows("3 to Bin") }())
act("Do Not Move to Bin", on: "seminar delta.pdf")
press(junk[1])
check("a removal can be unticked", shows("1 to Bin · No files"))
check("staging moved nothing", everything() == beforeBin)
let approve = elements().compactMap { labels($0).first { $0.hasPrefix("Approve ") } }.first ?? ""
check("the approval names the Bin", approve.hasSuffix(", 1 to Bin"), approve)
press(approve)
check("completion reports it", shows("1 file moved to the Bin") && !has("Downloads/" + junk[0]) && has("Downloads/" + junk[1]), texts().joined(separator: " | "))
launchAgain()
press("Settings")
check("the history has it", shows("1 in the Bin"))
if let u = elements().compactMap({ labels($0).first { $0.hasPrefix("Undo ") } }).first { press(u) }
check("undone after a restart", wait { everything() == beforeBin })
press("Back")

section("reading")
quit()
func page(_ heading: String, _ c: CGContext, _ size: CGSize) {
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
    for (i, line) in [heading, "First line of the text", "Second line of the text", "Third line of the text"].enumerated() {
        (line as NSString).draw(at: NSPoint(x: 50, y: size.height - 120 - CGFloat(i) * 70),
                                withAttributes: [.font: NSFont.systemFont(ofSize: i == 0 ? 44 : 20), .foregroundColor: NSColor.black])
    }
}
let paperSize = CGSize(width: 900, height: 700)
var box = CGRect(origin: .zero, size: paperSize)
let paper = CGContext(home.appendingPathComponent("Downloads/scan 7.pdf") as CFURL, mediaBox: &box, nil)!
paper.beginPDFPage(nil); page("Seminar on fields", paper, paperSize); paper.endPDFPage(); paper.closePDF()
let canvas = CGContext(data: nil, width: 900, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
page("Seminar on modules", canvas, paperSize)
try! NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!.write(to: home.appendingPathComponent("Downloads/IMG_0007.png"))
launch()
press("Organise files")
check("a PDF is read", shows("Proposed organisation", 20) && fieldValue("New name for scan 7.pdf") == "Seminar on fields", texts().joined(separator: " | "))
check("an image is read", fieldValue("New name for IMG_0007.png") == "Seminar on modules" && shows("Named after the largest text in the image"))
press("Back")
press("Settings")
press("Read text in images")
press("Read documents")
press("Back")
press("Organise files")
check("reading can be switched off", shows("Proposed organisation", 20) && fieldValue("New name for scan 7.pdf") == nil && fieldValue("New name for IMG_0007.png") == nil)
press("Back")

section("review")
quit()
for f in try! files.contentsOfDirectory(atPath: home.appendingPathComponent("Downloads").path) { try! files.removeItem(at: home.appendingPathComponent("Downloads/" + f)) }
try! files.removeItem(at: home.appendingPathComponent("Desktop/Site"))
try! files.removeItem(at: home.appendingPathComponent("Desktop/Trip"))
let run = "sort-test-\(getpid())"
write("Documents/01 Courses/Mathematics/seminar omega.pdf", "omega"); write("Downloads/seminar omega (1).pdf", "omega")
write("Downloads/\(run).txt", run); write("Downloads/\(run) (1).txt", run)
write("Downloads/empty.txt", ""); picture("Downloads/black.png", 0)
picture("Downloads/view a.png", 7, mark: 4); picture("Downloads/view b.png", 7, mark: 8)
let beforeReview = everything()
launch()
press("Organise files")
check("duplicates are grouped", shows("Proposed organisation", 20) && value("Section Duplicates") == "open" && shows("2 identical files"), texts().joined(separator: " | "))
check("an organised copy is found, and preferred", shows("Keep: already in its folder") && shows("Documents / 01 Courses / Mathematics · "))
check("a spare copy waits for a decision", value("seminar omega (1).pdf") == "off" && enabled("Approve 0 movements") == false)
check("what could be freed is shown", hints("recoverable, once you empty the Bin"))
check("empty and black files are to be checked", value("Section To check") == "open" && shows("Empty file") && shows("Entirely black"), texts().joined(separator: " | "))
check("similar pictures are apart", value("Section Similar, not identical") == "open" && shows("Look almost the same"))
check("nothing is staged for the Bin by SORT", find("Section Move to Bin") == nil)
press("Section Duplicates")
check("a section closes", wait { value("Section Duplicates") == "closed" } && !shows("2 identical files", 0.5))
press("Section Duplicates")
check("and opens", shows("2 identical files"))
press("Others to Bin, keeping \(run).txt")
check("the other copy is staged, not the kept one", shows("1 to Bin") && value("\(run) (1).txt") == "on" && value("\(run).txt") == nil, texts().joined(separator: " | "))
act("Keep This Copy", on: "\(run).txt")
act("Do Not Move to Bin", on: "\(run) (1).txt")
act("Keep This Copy", on: "\(run) (1).txt")
check("another copy can be kept", shows("Keep: chosen by you") && find("Others to Bin, keeping \(run) (1).txt") != nil)
act("Keep This Copy", on: "\(run).txt")

func previewIsOpen() -> Bool { (ax(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []).count > 1 }
key(kVK_DownArrow)
key(kVK_Space, text: " ")
check("Space opens Quick Look", wait { previewIsOpen() })
key(kVK_Space, text: " ")
check("and closes it", wait { !previewIsOpen() })
key(kVK_DownArrow, .maskShift); key(kVK_DownArrow, .maskShift)
check("Shift extends the selection", shows("selected") && find("Clear the selection") != nil, texts().joined(separator: " | "))
press("Clear the selection")
check("and it can be cleared", wait { find("Clear the selection") == nil })
/// A real click, on the name of a file. Only when nobody is using the mouse; the pointer goes back.
func click(_ name: String, _ flags: CGEventFlags = []) {
    guard let e = elements().first(where: { ax($0, kAXRoleAttribute) as? String == kAXStaticTextRole && labels($0).contains { $0.hasPrefix(name + ",") } }),
          let p = ax(e, kAXPositionAttribute), let s = ax(e, kAXSizeAttribute) else { finish("no row \(name)") }
    var origin = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &origin); AXValueGetValue(s as! AXValue, .cgSize, &size)
    let at = CGPoint(x: origin.x + 20, y: origin.y + size.height / 2), pointer = CGEvent(source: nil)!.location
    var under: AXUIElement?, owner: pid_t = 0
    AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(at.x), Float(at.y), &under)
    if let under { AXUIElementGetPid(under, &owner) }
    if owner != pid { finish("\(name) at \(at), \(size) is not visible: process \(owner) is there") }
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        let event = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: type, mouseCursorPosition: at, mouseButton: .left)!
        event.flags = flags
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cgSessionEventTap)
        usleep(30_000)
    }
    CGWarpMouseCursorPosition(pointer)
    RunLoop.current.run(until: Date() + 0.6)
}
if ([CGEventType.keyDown, .leftMouseDown, .mouseMoved].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!) < 3 { finish("someone is using this Mac; run again when it is idle") }
click("\(run).txt"); click("\(run) (1).txt", .maskCommand)
check("Command adds to the selection", shows("2 selected"), texts().joined(separator: " | "))
choose("Inbox / To review", for: "the selection")
check("they get one destination", shows("Approve 2 movements"), texts().joined(separator: " | "))
press("Leave the selection untouched")
check("or are left out", shows("Approve 0 movements"))
press("Move the selection to the Bin")
check("or staged for the Bin", shows("2 to Bin"))
press("Leave the selection untouched")
press("Clear the selection")
check("reviewing changed nothing", everything() == beforeReview)
act("Move to Bin", on: "\(run) (1).txt")
press("Approve 1 to Bin")
check("the spare copy went, the other stayed", shows("1 file moved to the Bin") && !has("Downloads/\(run) (1).txt") && has("Downloads/\(run).txt"), texts().joined(separator: " | "))
check("no rule is learned from it", !shows("New rule?", 1))
press("Undo organisation")
check("and came back", wait { everything() == beforeReview })
press("Done")

section("documents")
picture("Documents/Screenshot 2026-11-02 at 10.00.00.png", 9)
picture("Documents/Screenshot 2026-11-02 at 10.00.00 (1).png", 9)
write("Documents/03 Office/Screenshot 2026-11-03 at 10.00.00.png", "deep")
let beforeDocuments = everything()
launchAgain()
for s in ["Downloads", "Desktop", "Screenshots", "Documents"] { press(s) }
launchAgain()
check("the choice is remembered", value("Documents") == "on" && value("Downloads") == "off")
press("Organise files")
check("only its loose files are listed", shows("2 identical files", 20) && !shows("2026-11-03", 0.5), texts().joined(separator: " | "))
check("they get a proposal", shows("Approve 1 movement"))
press("Approve 1 movement")
check("and move once approved", shows("1 file organised") && has("Documents/06 Pictures/Screenshots/2026-11/Screenshot 2026-11-02 at 10.00.00.png"))
check("its folders are as they were", has("Documents/03 Office/Screenshot 2026-11-03 at 10.00.00.png") && has("Documents/Screenshot 2026-11-02 at 10.00.00 (1).png"))
press("Undo organisation")
check("and back", wait { everything().filter { !$0.key.hasPrefix("Documents/06 Pictures/Screenshots") } == beforeDocuments.filter { !$0.key.hasPrefix("Documents/06 Pictures/Screenshots") } })
press("Done")
quit()
launch()
for s in ["Downloads", "Desktop", "Screenshots", "Documents"] { press(s) }

section("robustness")
quit()
try! Data("{ broken".utf8).write(to: data.appendingPathComponent("rules.json"))
launch()
press("Organise files")
check("a broken rules file stops the scan", shows("rules.json could not be read") && shows("Source folders"))
check("and is kept as it is", (try? String(contentsOf: data.appendingPathComponent("rules.json"), encoding: .utf8)) == "{ broken")
let second = Process()
second.executableURL = sort!.executableURL; second.environment = sort!.environment
try! second.run()
check("a second copy leaves at once", wait(4) { !second.isRunning })
if second.isRunning { second.terminate() }

// The one key that goes through the whole system. Only when nobody is typing.
section("shortcut")
let idle = [CGEventType.keyDown, .leftMouseDown, .mouseMoved].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!
if idle < 3 { finish("someone is using this Mac; run again when it is idle") }
func shortcut() {
    let source = CGEventSource(stateID: .privateState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_O), keyDown: down)!
        e.flags = [.maskCommand, .maskShift]
        e.post(tap: .cgSessionEventTap)
    }
}
key(kVK_Escape)
check("Esc closes the first screen", wait { windowNumber() == nil })
shortcut()
check("⇧⌘O opens it", wait { windowNumber() != nil })
_ = wait(1) { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
shortcut()
check("and closes it", wait { windowNumber() == nil })
finish()
