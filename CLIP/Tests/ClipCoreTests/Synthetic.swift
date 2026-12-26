import AppKit
@testable import ClipCore
import SQLite3

// Everything here is made up. Nothing reads the real clipboard.

/// All folders of a run are in one, which goes at its end. What a crash left goes at the next start.
private let all: URL = {
    let files = FileManager.default, temporary = files.temporaryDirectory
    for f in (try? files.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("clip-tests-") {
        if let pid = pid_t(f.lastPathComponent.dropFirst(11)), kill(pid, 0) != 0 { try? files.removeItem(at: f) }
    }
    atexit { try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("clip-tests-\(getpid())")) }
    return temporary.appendingPathComponent("clip-tests-\(getpid())")
}()
func folder() -> URL { all.appendingPathComponent(UUID().uuidString) }
func board() -> NSPasteboard.Name { .init("local.clip.test.\(UUID().uuidString)") }
func words(_ s: String) -> [[Format]] { [[Format(Format.plain, Data(s.utf8))]] }
func clip(_ s: String) throws -> Clipping { try Clipping(words(s)) }
let day: Millis = 86_400_000

/// Handwriting, more or less: strokes on white. `step` moves one small stroke.
func page(_ w: Int = 400, _ h: Int = 300, step: Int = 0, type: NSBitmapImageRep.FileType = .png, dpi: CGFloat = 72, noise: Bool = false) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    memset(rep.bitmapData!, 255, rep.bytesPerRow * h)
    if noise {
        var x = UInt32(truncatingIfNeeded: step &+ 1)
        for i in 0..<(rep.bytesPerRow * h) where i % 4 != 3 { x = x &* 1664525 &+ 1013904223; rep.bitmapData![i] = UInt8(x >> 24) }
    }
    for i in 0..<min(w, h) / 2 { let p = rep.bitmapData! + (h / 3) * rep.bytesPerRow + (i + step) * 4; p[0] = 20; p[1] = 20; p[2] = 40 }
    rep.size = NSSize(width: CGFloat(w) * 72 / dpi, height: CGFloat(h) * 72 / dpi)
    return type == .tiff ? rep.tiffRepresentation! : rep.representation(using: type, properties: [:])!
}
func picture(_ data: Data, _ type: String = "public.png") throws -> Clipping { try Clipping([[Format(type, data)]]) }

/// Every byte CLIP has on disk, whatever the file.
func disk(_ dir: URL) -> [(name: String, data: Data)] {
    let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey])!
    return e.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        .map { ($0.lastPathComponent, try! Data(contentsOf: $0)) }
}
func holds(_ dir: URL, _ s: String) -> Bool {
    disk(dir).contains { $0.data.range(of: Data(s.utf8)) != nil || $0.data.range(of: s.data(using: .utf16LittleEndian)!) != nil }
}
func files(_ dir: URL, _ sub: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(sub).path)) ?? []).sorted() }

final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Monitor.Event] = []
    func add(_ e: Monitor.Event) { lock.lock(); list.append(e); lock.unlock() }
    var all: [Monitor.Event] { lock.lock(); defer { lock.unlock() }; return list }
}
func wait(_ seconds: Double = 5, _ condition: () throws -> Bool) rethrows -> Bool {
    let end = Date() + seconds
    while Date() < end { if try condition() { return true }; usleep(3000) }
    return try condition()
}
