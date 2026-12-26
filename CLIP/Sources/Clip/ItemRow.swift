import AppKit
import ClipCore

/// One line of the history. Its height follows from the entry alone, so the
/// list never has to guess or measure.
final class ItemRow: TopView {
    /// The most room for a picture: the width of the history between its margins.
    private static let picture = NSSize(width: Sidebar.width - 56, height: 264)
    private static let line: CGFloat = 17, padding: CGFloat = 9

    static func height(_ e: Entry) -> CGFloat {
        guard e.kind != .image else { return line + 6 + shown(e).height + padding * 2 }
        return line * CGFloat(max(1, e.title.split(separator: "\n").count)) + padding * 2
    }
    /// As large as fits, but never enlarged.
    private static func shown(_ e: Entry) -> NSSize {
        let w = max(1, CGFloat(e.width)), h = max(1, CGFloat(e.height)), scale = min(1, picture.height / h, picture.width / w)
        return NSSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
    }

    private let time = Style.label(font: Style.mono), content = Style.label(font: Style.body, color: Style.text)
    private let about = Style.label(font: .systemFont(ofSize: 12)), pin = NSImageView(), image = NSView()
    private let circle = SelectionCircle()
    private var entry: Entry?
    var onPick: () -> Void { get { circle.onPress } set { circle.onPress = newValue } }
    var isPicked: Bool { get { circle.isPicked } set { circle.isPicked = newValue } }

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        content.maximumNumberOfLines = 3
        content.cell?.wraps = false
        about.alignment = .right
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        pin.contentTintColor = Style.muted
        image.wantsLayer = true
        image.layer?.contentsGravity = .resizeAspect
        image.layer?.minificationFilter = .trilinear
        image.layer?.cornerRadius = 3
        image.layer?.masksToBounds = true
        [time, content, image, about, pin, circle].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ e: Entry, thumbnail: CGImage?) {
        entry = e
        time.stringValue = Look.time(e.used)
        let isPicture = e.kind == .image
        content.isHidden = isPicture
        image.isHidden = !isPicture
        content.font = e.kind == .code ? .monospacedSystemFont(ofSize: 12.5, weight: .regular) : Style.body
        content.stringValue = isPicture ? "" : e.title
        image.layer?.contents = thumbnail
        about.stringValue = Self.about(e)
        pin.isHidden = !e.pinned
        setAccessibilityLabel("\(isPicture ? "Image" : e.title), \(about.stringValue), \(time.stringValue)\(e.pinned ? ", pinned" : "")")
        needsLayout = true
    }

    static func about(_ e: Entry) -> String {
        switch e.kind {
        case .image: return "\(e.width) × \(e.height)"
        case .link: return "Link"
        case .text, .code:
            let name = e.kind == .code ? "Code" : e.isRich ? "Rich text" : "Text"
            return e.lines > 3 ? "\(name), \(e.lines) lines" : name
        }
    }

    /// What follows the pointer: the picture itself, or the words.
    func dragged() -> (frame: NSRect, image: NSImage)? {
        guard let e = entry else { return nil }
        if e.kind == .image, let picture = image.layer?.contents {
            let scale = min(1, 180 / image.frame.width, 140 / image.frame.height)
            let size = NSSize(width: image.frame.width * scale, height: image.frame.height * scale)
            return (NSRect(origin: image.frame.origin, size: size), NSImage(cgImage: picture as! CGImage, size: size))
        }
        let image = Self.words(e.title, font: content.font ?? Style.body)
        return (NSRect(origin: NSPoint(x: content.frame.minX - 10, y: 2), size: image.size), image)
    }
    static func words(_ s: String, font: NSFont = Style.body) -> NSImage {
        let text = NSAttributedString(string: String(s.prefix(300)), attributes: [.font: font, .foregroundColor: Style.text])
        let words = text.boundingRect(with: NSSize(width: 260, height: 54), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]).size
        return NSImage(size: NSSize(width: ceil(words.width) + 20, height: min(ceil(words.height), 54) + 14), flipped: true) { rect in
            Style.selected.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            text.draw(with: rect.insetBy(dx: 10, dy: 7), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        guard let e = entry else { return }
        let right = bounds.width - 28, w = ceil(about.intrinsicContentSize.width) + 2
        // More than the circle can be clicked, but not the picture below it.
        circle.frame = NSRect(x: 34.5 - 13, y: Self.padding + 9 - 13, width: 26, height: 26)
        time.frame = NSRect(x: 48, y: Self.padding + 1, width: 44, height: 16)
        about.frame = NSRect(x: right - w, y: Self.padding + 1, width: w + 2, height: 16)
        pin.frame = NSRect(x: about.frame.minX - 16, y: Self.padding + 2, width: 12, height: 14)
        let edge = (e.pinned ? pin.frame.minX : about.frame.minX) - 12
        content.frame = NSRect(x: 100, y: Self.padding, width: max(20, edge - 100), height: bounds.height - Self.padding * 2 + 1)
        image.frame = NSRect(origin: NSPoint(x: 28, y: Self.padding + Self.line + 6), size: Self.shown(e))
    }
}

final class ItemRowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        Style.selected.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 14, dy: 1), xRadius: 5, yRadius: 5).fill()
    }
}
