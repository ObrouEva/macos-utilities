import AppKit
@testable import ClipCore
import Testing

/// Credentials that never worked anywhere, put together here so that no scanner takes this file for a leak.
private let z = String(repeating: "aB3dE6gH9j", count: 5)
private let secrets: [String] = [
    "-----BEGIN OPENSSH " + "PRIVATE KEY-----\nb3BlbnNz\n", "-----BEGIN " + "PRIVATE KEY-----", "-----BEGIN PGP " + "PRIVATE KEY BLOCK-----",
    "gh" + "p_" + z.prefix(36), "git clone https://x:" + "gh" + "o_" + z.prefix(36) + "@example.org/a", "gl" + "pat-" + z.prefix(20), "AK" + "IA" + "ABCDEFGHIJKLMNOP",
    "aws_secret_access_key = " + z.prefix(40), "sk" + "-ant-" + z.prefix(40), "sk" + "_live_" + z.prefix(24), "xo" + "xb-1234567890-" + z.prefix(12), "AI" + "za" + z.prefix(35),
    "ey" + "JhbGciOiJI.ey" + "JzdWIiOiIx.abc", "Authorization: Bearer " + z, "authorization: basic " + z.prefix(16), "postgres://admin:hunter22@db.example/x",
    "DB_PASSWORD=hunter22", "password: Tr0ub4dor&3", "\"client_secret\": \"abcdefgh\"", "let apiKey = \"correcthorse\"", "root:$6$" + z.prefix(12) + "$" + z,
    "enable secret 5 $1$abcd$" + z.prefix(22), "username admin privilege 15 secret 0 Cisco12", "crypto isakmp key 6 x\n pre-shared-key address Shared1", "snmp-server community priv8 RW",
    "sshpass -p hunter22 ssh a@b", "curl -u admin:hunter22 https://example.org", "mysqldump --password=hunter22 db", "PrivateKey = " + z.prefix(43) + "=", "otp" + "auth://totp/a?secret=ABCDEF",
]
private let harmless = [
    "password", "What is a private key?", "The password policy: use long words", "token: String", "password = request.body.password", "API_KEY=$API_KEY", "password=<your password>", "export TOKEN=${TOKEN}",
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI" + z + " me@example", "-----BEGIN CERTIFICATE-----\nMIIB", "-----BEGIN PUBLIC KEY-----", "5956361acd7b9dc84e44228c0e9533fb3eadd95f", "sha256:" + String(repeating: "0123456789abcdef", count: 4),
    "https://example.org:8443/a@b", "https://example.org/?q=token", "550e8400-e29b-41d4-a716-446655440000", "let key = dictionary.keys.first", "the key = the first column", "f(x) = 3x + 2", "task-force-of-the-city-of-paris",
    "apiKey: process.env.API_KEY", "password = \"changeme\"", "ip address 192.0.2.1 255.255.255.0",
]

@Suite struct SecretTests {
    @Test(arguments: secrets) func finds(s: String) { #expect(Secrets.find(in: "Some text before\n" + s + "\nand after") != nil && Secrets.find(in: s) != nil) }
    @Test(arguments: harmless) func leaves(s: String) { #expect(Secrets.find(in: s) == nil) }
    @Test func looksInEveryFormat() {
        let token = "gh" + "p_" + z.prefix(36), plain = Format(Format.plain, Data("click here".utf8))
        #expect(Secrets.find(in: [[plain, Format(Format.html, Data("<a href='https://x/?t=\(token)'>click here</a>".utf8))]]) != nil)
        #expect(Secrets.find(in: [[plain, Format(Format.html, Data("DB_PASS<b>WORD</b>=<i>hunter22</i>".utf8))]]) != nil)
        #expect(Secrets.find(in: [[plain, Format(Format.rtf, Data("{\\rtf1 \(token.prefix(8)){\\b \(token.dropFirst(8))}}".utf8))]]) != nil)
        #expect(Secrets.find(in: [[plain], [Format("public.utf16-external-plain-text", token.data(using: .utf16)!)]]) != nil)
    }
    @Test func largeTextTakesLittleTime() {
        let text = String(repeating: "The key idea: a token of thanks = something, pass it on. let x = foo(bar) && baz\n", count: 25_000)
        let start = Date()
        #expect(Secrets.find(in: text) == nil)
        print("2 megabytes searched for credentials in \(Int(-start.timeIntervalSinceNow * 1000)) ms")
        #expect(-start.timeIntervalSinceNow < 10, "\(-start.timeIntervalSinceNow) s for 2 MB")
    }
}

@Suite(.serialized) struct MonitorTests {
    private struct Setting {
        let dir = folder(), name = board(), events = Events(), store: Store, monitor: Monitor, pb: NSPasteboard
        init() throws {
            let store = try Store(directory: dir), events = events
            self.store = store
            pb = NSPasteboard(name: name)
            monitor = Monitor(store: store, board: name) { events.add($0) }
        }
        func copy(_ s: String, marks: [String] = []) {
            pb.clearContents()
            let i = NSPasteboardItem()
            i.setString(s, forType: .string)
            for m in marks { i.setString("", forType: .init(m)) }
            pb.writeObjects([i])
        }
        /// Looks, and waits for what comes of it.
        func look() -> Monitor.Event? {
            let n = events.all.count
            monitor.look()
            return wait { events.all.count > n } ? events.all.last : nil
        }
        func quiet() -> Bool { let n = events.all.count; monitor.look(); usleep(300_000); return events.all.count == n }
        func titles() throws -> [String] { try store.entries().map(\.title) }
    }

    @Test func keepsWhatIsCopied() throws {
        let s = try Setting()
        s.copy("first"); #expect(s.look() == .kept)
        s.copy("line 1\nline 2"); #expect(s.look() == .kept)
        #expect(s.quiet())
        s.copy("first"); #expect(s.look() == .kept)
        #expect(try s.titles() == ["first", "line 1\nline 2"])
    }

    @Test func givesBackTheSameBytesUnnoticed() throws {
        let s = try Setting(), png = page(1500, 1000)
        s.pb.clearContents(); s.pb.setData(png, forType: .png)
        #expect(s.look() == .kept)
        s.copy("something else"); #expect(s.look() == .kept)
        let id = try s.store.entries(.images)[0].id
        #expect(s.monitor.put(try s.store.content(id)))
        #expect(s.pb.data(forType: .png) == png && s.pb.data(forType: .tiff) != nil)
        #expect(s.quiet())
        #expect(try s.store.entries().count == 2)
    }

    @Test(arguments: Array(Monitor.marks)) func leavesMarkedContents(mark: String) throws {
        let s = try Setting()
        s.copy("marked-content", marks: [mark])
        #expect(s.look() == .concealed && !holds(s.dir, "marked-content"))
    }

    @Test func rejectedContentsNeverReachTheDisk() throws {
        let s = try Setting()
        s.monitor.exclude(["com.example.vault"])
        s.copy("DB_PASSWORD=hunter22-sentinel"); #expect(s.look() == .secret("a password or key"))
        s.monitor.cameToFront("com.example.vault"); s.copy("vault-sentinel"); #expect(s.look() == .excluded)
        // It left the front just before the look.
        s.copy("vault-sentinel-2"); s.monitor.cameToFront("com.example.editor"); #expect(s.look() == .excluded)
        s.pb.clearContents()
        let i = NSPasteboardItem(); i.setString("source-sentinel", forType: .string); i.setString("com.example.vault", forType: .init(Monitor.origin)); s.pb.writeObjects([i])
        #expect(s.look() == .excluded)
        // A picture from an excluded app leaves no thumbnail.
        s.monitor.cameToFront("com.example.vault"); s.pb.clearContents(); s.pb.setData(page(), forType: .png); #expect(s.look() == .excluded)
        #expect(!holds(s.dir, "sentinel") && files(s.dir, "images").isEmpty && files(s.dir, "thumbnails").isEmpty)
        s.monitor.cameToFront("com.example.editor"); #expect(s.quiet())
        s.copy("fine"); #expect(s.look() == .kept)
        #expect(try s.titles() == ["fine"])
    }

    /// The counter moves when the clipboard is cleared, not when it is filled.
    @Test func waitsUntilTheClipboardIsFilled() throws {
        let s = try Setting()
        s.pb.clearContents(); s.monitor.look(); usleep(150_000); s.pb.setString("filled later", forType: .string)
        #expect(try wait(3) { try s.titles() == ["filled later"] })
        s.pb.declareTypes([.string], owner: nil); s.pb.setString("marked-later", forType: .string); s.monitor.look(); usleep(15_000)
        s.pb.addTypes([.init("org.nspasteboard.ConcealedType")], owner: nil); s.pb.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        #expect(wait(3) { s.events.all.last == .concealed } && !holds(s.dir, "marked-later"))
    }

    @Test func pausing() throws {
        let s = try Setting()
        s.copy("before"); #expect(s.look() == .kept)
        s.monitor.pause(true)
        s.copy("paused-sentinel"); #expect(s.quiet())
        s.monitor.pause(false); #expect(s.quiet())
        s.monitor.pause(true); s.copy("paused-sentinel-2"); s.monitor.pause(false); #expect(s.quiet())
        s.copy("after"); #expect(s.look() == .kept)
        #expect(try s.titles() == ["after", "before"] && !holds(s.dir, "sentinel"))
    }

    @Test func ignoresWhatWasThereBefore() throws {
        let name = board(), events = Events()
        NSPasteboard(name: name).setString("old", forType: .string)
        let m = Monitor(store: try Store(directory: folder()), board: name) { events.add($0) }
        m.look(); usleep(150_000)
        #expect(events.all.isEmpty)
    }

    @Test func namesWhatItCannotKeep() throws {
        let s = try Setting()
        s.pb.clearContents(); s.pb.setData(Data([1, 2]), forType: .init("com.adobe.pdf")); #expect(s.look() == .unsupported)
        s.pb.clearContents(); s.pb.writeObjects([URL(fileURLWithPath: "/tmp/made-up.txt") as NSURL]); #expect(s.look() == .unsupported)
        s.pb.clearContents(); #expect(s.quiet())
        #expect(try s.titles().isEmpty)
    }

    /// Another process that promises text and then takes three seconds to give it.
    @Test func aSlowAppBlocksNothing() throws {
        let s = try Setting()
        s.copy("earlier"); #expect(s.look() == .kept)
        let slow = Process(), out = Pipe()
        slow.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        slow.arguments = ["-l", "JavaScript", "-e", """
            ObjC.import('AppKit')
            ObjC.registerSubclass({name: 'Slow', protocols: ['NSPasteboardItemDataProvider'], methods: {'pasteboard:item:provideDataForType:': {
                types: ['void', ['id', 'id', 'id']], implementation: function (p, i, t) { $.NSThread.sleepForTimeInterval(3); i.setStringForType('late', t) }}}})
            var b = $.NSPasteboard.pasteboardWithName('\(s.name.rawValue)'), i = $.NSPasteboardItem.alloc.init, d = $.Slow.alloc.init
            b.clearContents; i.setDataProviderForTypes(d, ['public.utf8-plain-text']); b.writeObjects([i])
            $.NSFileHandle.fileHandleWithStandardOutput.writeData($('ready').dataUsingEncoding(4))
            $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(9))
            """]
        slow.standardOutput = out
        try slow.run()
        defer { slow.terminate() }
        _ = out.fileHandleForReading.readData(ofLength: 5)
        let start = Date()
        s.monitor.look(); usleep(300_000)
        // While that read waits: the list, the search, the contents, and copying.
        #expect(try s.store.entries(matching: "earlier").count == 1)
        #expect(s.monitor.put(try s.store.content(1)) && s.pb.string(forType: .string) == "earlier")
        s.copy("meanwhile"); #expect(s.look() == .kept)
        #expect(-start.timeIntervalSinceNow < 2, "\(-start.timeIntervalSinceNow) s")
        usleep(3_500_000)
        #expect(try s.titles() == ["meanwhile", "earlier"])
    }

    @Test func theTimerNotices() throws {
        let s = try Setting()
        s.monitor.start(every: 0.1)
        for i in 0..<5 { s.copy("timed \(i)"); #expect(try wait(3) { try s.store.entries().count == i + 1 }) }
    }
}
