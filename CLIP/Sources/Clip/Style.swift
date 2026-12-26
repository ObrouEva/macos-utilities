import AppKit

enum Style {
    static let background = grey(0x17)
    static let selected = grey(0x28)
    static let line = grey(0x2c)
    static let strongLine = grey(0x4a)
    static let text = NSColor(srgbRed: 0xe9 / 255, green: 0xe6 / 255, blue: 0xdf / 255, alpha: 1)
    static let muted = NSColor(srgbRed: 0x92 / 255, green: 0x91 / 255, blue: 0x8b / 255, alpha: 1)
    static let selection = grey(0x42)

    static let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .light)
    static let small = NSFont.systemFont(ofSize: 13)
    static let body = NSFont.systemFont(ofSize: 14)

    private static func grey(_ v: CGFloat) -> NSColor { NSColor(srgbRed: v / 255, green: v / 255, blue: v / 255, alpha: 1) }

    static func label(_ text: String = "", font: NSFont = small, color: NSColor = muted) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    static func name(size: CGFloat) -> NSTextField {
        let l = label()
        l.attributedStringValue = NSAttributedString(string: "CLIP", attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: muted, .kern: size * 0.4,
        ])
        l.setAccessibilityLabel("CLIP")
        return l
    }
}

/// Plain words that can be clicked, optionally in a thin border.
final class TextButton: NSButton {
    private let framed: Bool
    private let onPress: (TextButton) -> Void
    private var hovered = false { didSet { restyle() } }
    var emphasised = false { didSet { restyle() } }

    init(_ title: String, bordered: Bool = false, onPress: @escaping (TextButton) -> Void) {
        framed = bordered
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        focusRingType = .none
        setButtonType(.momentaryChange)
        target = self
        action = #selector(press)
        wantsLayer = true
        if bordered {
            layer?.borderWidth = 1
            layer?.cornerRadius = 4
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var title: String { didSet { restyle() } }
    override var isEnabled: Bool { didSet { restyle() } }
    override var intrinsicContentSize: NSSize {
        let s = attributedTitle.size()
        return NSSize(width: ceil(s.width) + (framed ? 24 : 2), height: framed ? 28 : 20)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func becomeFirstResponder() -> Bool { defer { restyle() }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool {
        defer { DispatchQueue.main.async { [weak self] in self?.restyle() } }
        return super.resignFirstResponder()
    }
    @objc private func press() { onPress(self) }

    private func restyle() {
        let lit = isEnabled && (hovered || emphasised || (window?.firstResponder === self))
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Style.small, .foregroundColor: lit || framed ? Style.text : Style.muted,
        ])
        layer?.borderColor = (framed ? (lit ? Style.strongLine : Style.line) : .clear).cgColor
        invalidateIntrinsicContentSize()
    }
}

/// A small circle to select an item with. Filled, with a tick, once it is.
final class SelectionCircle: NSButton {
    static let size: CGFloat = 13
    var onPress: () -> Void = {}
    var isPicked = false { didSet { if isPicked != oldValue { needsDisplay = true } } }
    private var hovered = false { didSet { needsDisplay = true } }

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        focusRingType = .none
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        target = self
        action = #selector(press)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel("Select")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityValue() -> Any? { isPicked ? 1 : 0 }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    @objc private func press() { onPress() }

    override func draw(_ dirtyRect: NSRect) {
        let d = Self.size, r = NSRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        guard isPicked else {
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
            (hovered ? Style.text : Style.muted.withAlphaComponent(0.55)).setStroke()
            ring.lineWidth = 1
            return ring.stroke()
        }
        Style.text.withAlphaComponent(hovered ? 1 : 0.85).setFill()
        NSBezierPath(ovalIn: r).fill()
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: r.minX + 3.7, y: r.minY + 6.8))
        tick.line(to: NSPoint(x: r.minX + 5.7, y: r.minY + 8.8))
        tick.line(to: NSPoint(x: r.minX + 9.4, y: r.minY + 4.6))
        tick.lineWidth = 1.4
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        Style.background.setStroke()
        tick.stroke()
    }
}

final class Hairline: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Style.line.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Coordinates from the top, like reading.
class TopView: NSView {
    var onLayout: ((NSRect) -> Void)?
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        onLayout?(bounds)
    }
}

/// A clipboard: CLIP in the menu bar. Struck through while
/// paused, with a dot while there is no room for anything new.
enum Mark {
    enum State { case watching, paused, full }
    static func menuBar(_ state: State) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            // A clipboard: the board, its clip, and two lines of writing.
            NSColor.black.withAlphaComponent(state == .paused ? 0.5 : 1).set()
            let board = NSBezierPath(roundedRect: NSRect(x: 3.5, y: 1.5, width: 11, height: 13.5), xRadius: 2, yRadius: 2)
            board.lineWidth = 1.2
            board.stroke()
            NSBezierPath(roundedRect: NSRect(x: 6, y: 13.2, width: 6, height: 3.6), xRadius: 1.2, yRadius: 1.2).fill()
            if state == .full { NSBezierPath(ovalIn: NSRect(x: 6.8, y: 5.4, width: 4.4, height: 4.4)).fill() } else {
                for (y, width) in [(9.6, 6), (6.4, 4)] as [(CGFloat, CGFloat)] { NSBezierPath(roundedRect: NSRect(x: 6, y: y - 0.55, width: width, height: 1.1), xRadius: 0.55, yRadius: 0.55).fill() }
            }
            if state == .paused {
                let strike = NSBezierPath()
                strike.move(to: NSPoint(x: 1.5, y: 16))
                strike.line(to: NSPoint(x: 16.5, y: 1.5))
                strike.lineCapStyle = .round
                // Cut free from what is behind it.
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSColor.black.set()
                strike.lineWidth = 3.4
                strike.stroke()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                strike.lineWidth = 1.4
                strike.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = ["CLIP", "CLIP, paused", "CLIP, storage full"][state == .watching ? 0 : state == .paused ? 1 : 2]
        return image
    }
}

/// A word on the screen for a moment. It takes neither the keyboard nor clicks.
final class Notice: NSPanel {
    private static var shown: Notice?
    private static let widest: CGFloat = 460
    static func show(_ text: String, for seconds: Double = 1.6) {
        shown?.orderOut(nil)
        let notice = Notice(text)
        shown = notice
        notice.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            notice.orderOut(nil)
            if shown === notice { shown = nil }
        }
    }
    private init(_ text: String) {
        let label = Style.label(text, color: Style.text)
        // The cell needs a little more than the text, or the last word is cut. What is
        // too long for one line, such as an error, goes on in the next.
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.cell?.wraps = true
        let need = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: Self.widest, height: 1000))
        let size = NSSize(width: ceil(need.width) + 32, height: ceil(need.height) + 20)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "CLIP Notice"
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        level = .statusBar
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.backgroundColor = Style.background.cgColor
        content.layer?.cornerRadius = 8
        content.layer?.borderWidth = 1
        content.layer?.borderColor = Style.line.cgColor
        label.frame = NSRect(x: 16, y: 10, width: size.width - 32, height: size.height - 20)
        content.addSubview(label)
        contentView = content
        if let area = UtilityPanel.mouseScreen?.visibleFrame {
            setFrameOrigin(NSPoint(x: (area.midX - size.width / 2).rounded(), y: (area.minY + area.height * 0.12).rounded()))
        }
    }
    override var canBecomeKey: Bool { false }
}
