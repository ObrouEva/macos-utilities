// Draws the application icon: swift tools/icon.swift app/icon.icns
import AppKit

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func grey(_ v: CGFloat) -> NSColor { NSColor(srgbRed: v / 255, green: v / 255, blue: v / 255, alpha: 1) }

func draw(_ pixels: Int, _ name: String) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(pixels) / 512)
    t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 50, y: 50, width: 412, height: 412), xRadius: 92, yRadius: 92)
    grey(0x17).setFill()
    tile.fill()
    grey(0x30).setStroke()
    tile.lineWidth = 2
    tile.stroke()
    // Two sheets, one over the other.
    let back = NSBezierPath(roundedRect: NSRect(x: 214, y: 196, width: 150, height: 176), xRadius: 26, yRadius: 26)
    let front = NSBezierPath(roundedRect: NSRect(x: 148, y: 140, width: 150, height: 176), xRadius: 26, yRadius: 26)
    grey(0x4a).setStroke()
    back.lineWidth = 10
    back.stroke()
    grey(0x17).setFill()
    front.fill()
    NSColor(srgbRed: 0xe9 / 255, green: 0xe6 / 255, blue: 0xdf / 255, alpha: 1).setStroke()
    front.lineWidth = 10
    front.stroke()
    try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}

for size in [16, 32, 128, 256, 512] {
    try draw(size, "icon_\(size)x\(size).png")
    try draw(size * 2, "icon_\(size)x\(size)@2x.png")
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", folder.path, "-o", CommandLine.arguments[1]]
try task.run()
task.waitUntilExit()
try FileManager.default.removeItem(at: folder)
exit(task.terminationStatus)
