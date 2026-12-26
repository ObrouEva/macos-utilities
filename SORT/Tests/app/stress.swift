// Uses the preview at random, in throwaway homes of random shapes, and checks
// that it keeps answering. See tools/test-stress.sh. The same seed does the same.
import AppKit
import Carbon

setvbuf(stdout, nil, _IOLBF, 0)
let appPath = CommandLine.arguments[1], seed = UInt64(CommandLine.arguments[2])!, actions = Int(CommandLine.arguments[3])!
struct Random: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}
var random = Random(s: seed)
func pick(_ r: ClosedRange<Int>) -> Int { Int.random(in: r, using: &random) }
let files = FileManager.default
let home = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("sort-stress-\(getpid())")
var sort: Process?

func put(_ path: String, _ data: Data) {
    let url = home.appendingPathComponent(path)
    try! files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}
func picture(_ k: Int, _ mark: Int) -> Data {
    let c = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
    for i in 0..<9 { c.setFillColor(CGColor(gray: CGFloat((i * 37 + k * 91) % 90) / 100, alpha: 1)); c.fill(CGRect(x: i * 65, y: 30, width: 50, height: 40 + (i * 83 + k * 131) % 300)) }
    c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 2, y: 2, width: mark, height: 3))
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
func everything() -> [String: Int] {
    var all: [String: Int] = [:]
    for case let p as String in files.enumerator(atPath: home.path)! where !p.hasPrefix(".data") { all[p] = (try? Data(contentsOf: home.appendingPathComponent(p)))?.hashValue ?? 0 }
    return all
}

for d in ["Downloads", "Desktop", "Documents/01 Courses/Mathematics", "Documents/02 Guides/Notes", "Inbox/Screenshots"] {
    try! files.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true)
}
let loose = pick(0...30), similar = pick(0...5), same = pick(0...5), proposed = pick(0...12), odd = pick(0...4), long = " with a name that is far too long to be shown on one line of the window"
for i in 0..<loose { put("Downloads/file \(i)\(pick(0...3) == 0 ? long : "").dat", Data("u\(i)".utf8)) }
for i in 0..<similar { put("Desktop/view \(i) one.png", picture(i, 4)); put("Desktop/view \(i) two\(i % 2 == 0 ? long : "").png", picture(i, 9)) }
for i in 0..<same { for j in 0...pick(1...3) { put("\(j % 2 == 0 ? "Downloads" : "Desktop")/same \(i)\(j == 0 ? "" : " (\(j))").bin", Data("same \(i)".utf8)) } }
for i in 0..<proposed { put("Downloads/\(i % 3 == 0 ? "networks" : "algebra") \(i).md", Data("# Heading \(i)\n\ntext".utf8)) }
for i in 0..<odd { put("Downloads/empty \(i).txt", Data()) }
// Identical to one file and similar in name to another: it is listed twice.
put("Downloads/report.dat", Data("a".utf8)); put("Desktop/report copy.dat", Data("a".utf8)); put("Downloads/report (1).dat", Data("other".utf8))
let data = home.appendingPathComponent(".data")
try! files.createDirectory(at: data, withIntermediateDirectories: true)
try! Data(#"{"rules":[{"words":["algebra"],"destination":"Documents/01 Courses/Mathematics"},{"words":["networks"],"destination":"Documents/02 Guides/Notes"}]}"#.utf8)
    .write(to: data.appendingPathComponent("rules.json"))
let before = everything()

func ax(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] { depth > 25 ? [e] : [e] + (ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { all($0, depth + 1) } }
func spin(_ s: Double) { RunLoop.current.run(until: Date() + s) }
func finish(_ problem: String?) -> Never {
    let used = sort == nil ? 0 : Int(memory())
    if let p = sort { kill(p.processIdentifier, SIGKILL); p.waitUntilExit() }
    try? files.removeItem(at: home)
    print("seed \(seed): \(loose) loose, \(similar) similar, \(same) identical, \(proposed) proposed, \(odd) empty: \(problem.map { "FAIL " + $0 } ?? "ok, slowest answer \(Int(slowest * 1000)) ms, memory \(used) MB")")
    exit(problem == nil ? 0 : 1)
}
if !AXIsProcessTrusted() { finish("the terminal needs Accessibility permission") }
let p = Process()
p.executableURL = URL(fileURLWithPath: appPath + "/Contents/MacOS/Sort")
p.environment = ProcessInfo.processInfo.environment.merging(["SORT_HOME": home.path, "SORT_DATA": data.path]) { $1 }
p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
try! p.run()
sort = p
let pid = p.processIdentifier, app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 3)
var slowest = 0.0
func memory() -> Double {
    var i = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
    return Double(i.ri_phys_footprint) / 1e6
}
func elements() -> [AXUIElement] { (ax(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { all($0) } }
func labels(_ e: AXUIElement) -> [String] { [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { ax(e, $0) as? String } }
func buttons(_ match: (String) -> Bool) -> [AXUIElement] { elements().filter { ax($0, kAXRoleAttribute) as? String == kAXButtonRole && labels($0).contains(where: match) } }
func key(_ code: Int, _ flags: CGEventFlags = [], text: String? = nil) {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
        e.postToPid(pid)
    }
    usleep(5000)
}
func waitFor(_ s: Double, _ c: () -> Bool) -> Bool { let end = Date() + s; while Date() < end { if c() { return true }; spin(0.05) }; return c() }
if !waitFor(10, { !buttons { $0 == "All unorganised files" }.isEmpty }) { finish("did not open") }
func press(_ e: AXUIElement?) { if let e { AXUIElementPerformAction(e, kAXPressAction as CFString) } }
press(buttons { $0 == "All unorganised files" }.first)
press(buttons { $0 == "Organise files" }.first)
if !waitFor(30, { elements().contains { labels($0).contains("Proposed organisation") } }) { finish("no preview") }

for n in 1...actions {
    var what = ""
    switch pick(0...11) {
    case 0...2: let k = pick(1...40); what = "↓ \(k)"; for _ in 0..<k { key(kVK_DownArrow) }
    case 3...5: let k = pick(1...40); what = "↑ \(k)"; for _ in 0..<k { key(kVK_UpArrow) }
    case 6: let k = pick(1...20), up = pick(0...1) == 1; what = "⇧\(up ? "↑" : "↓") \(k)"; for _ in 0..<k { key(up ? kVK_UpArrow : kVK_DownArrow, .maskShift) }
    case 7, 8: let b = buttons { $0.hasPrefix("Section ") }; what = "section"; press(b.randomElement(using: &random))
    case 9: what = "⌘A"; key(kVK_ANSI_A, .maskCommand, text: "a")
    case 10: what = "⌘⌫"; key(kVK_Delete, .maskCommand)
    default: what = "bar or tick"; press(buttons { ["Leave the selection untouched", "Clear the selection"].contains($0) || $0.hasPrefix("Others to Bin") || $0.hasSuffix(".md") }.randomElement(using: &random))
    }
    let start = Date()
    if ax(app, kAXWindowsAttribute) == nil { spin(3); if ax(app, kAXWindowsAttribute) == nil { finish("stopped answering at action \(n), \(what)") } }
    slowest = max(slowest, Date().timeIntervalSince(start))
    if !p.isRunning { finish("quit at action \(n), \(what)") }
    if memory() > 800 { finish("memory at action \(n), \(what)") }
}
if everything() != before { finish("files changed without approval") }
finish(nil)
