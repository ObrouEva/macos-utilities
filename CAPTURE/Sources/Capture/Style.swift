import AppKit

enum Style {
    static let background = grey(0x17)
    static let selected = grey(0x20)
    static let line = grey(0x2c)
    static let strongLine = grey(0x4a)
    static let strike = grey(0x62)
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
        l.attributedStringValue = NSAttributedString(string: "CAPTURE", attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: muted, .kern: size * 0.4,
        ])
        l.setAccessibilityLabel("CAPTURE")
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

/// The rounded field with a caret that stands for CAPTURE in the menu bar.
enum Mark {
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let field = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 4, width: 15, height: 10), xRadius: 2.5, yRadius: 2.5)
            field.lineWidth = 1.1
            field.stroke()
            NSRect(x: 4.5, y: 6.5, width: 1.1, height: 5).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "CAPTURE"
        return image
    }()
}
