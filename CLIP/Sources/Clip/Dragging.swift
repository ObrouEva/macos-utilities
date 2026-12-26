import AppKit
import ClipCore

/// Something of the history on its way to another app: one item, or the text of
/// several. It is only prepared when the other app asks for it, and remembers
/// what was asked for.
final class Dragged: NSObject, NSPasteboardItemDataProvider {
    typealias Kind = NSPasteboard.PasteboardType
    static let document = Kind(Format.rtfd)
    let hasText: Bool, hasPicture: Bool
    private(set) var asked: Set<Kind> = []
    private let make: (Kind, NSPasteboardItem) -> Void

    private init(text: Bool, picture: Bool, _ make: @escaping (Kind, NSPasteboardItem) -> Void) { (hasText, hasPicture, self.make) = (text, picture, make) }

    func pasteboard(_ board: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: Kind) {
        asked.insert(type)
        make(type, item)
    }
    private func writer(_ types: [Kind]) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: types)
        return item
    }

    /// A picture, as it was copied and as a file. Nil if it is no longer there.
    static func picture(_ e: Entry, store: Store, name: String, onFile: @escaping (URL) -> Void) -> (NSPasteboardItem, Dragged)? {
        guard let first = try? store.types(e.id).first(where: { !$0.isEmpty }) else { return nil }
        var file: URL?
        let d = Dragged(text: false, picture: true) { type, item in
            if type == .fileURL {
                if file == nil, let new = try? store.handOut(e.id, name: name) { file = new; onFile(new) }
                if let file { item.setString(file.absoluteString, forType: type) }
            } else if let f = try? store.content(e.id).joined().first(where: { $0.type == type.rawValue }) { item.setData(f.data, forType: type) }
        }
        // The address it came from would compete with the file.
        return (d.writer((first.filter { $0 != Format.url && $0 != Format.urlName }).map { Kind($0) } + [.fileURL]), d)
    }

    /// One text, with every format it was copied with.
    static func text(_ e: Entry, store: Store) -> (NSPasteboardItem, Dragged)? {
        // Several things copied at once can only be dragged as one text.
        guard let parts = try? store.types(e.id).filter({ !$0.isEmpty }), let first = parts.first else { return nil }
        let types = parts.count > 1 ? [Format.plain] : first.contains(Format.plain) ? first : first + [Format.plain]
        let d = Dragged(text: true, picture: false) { type, item in
            guard let content = try? store.content(e.id) else { return }
            if parts.count == 1, let f = content.joined().first(where: { $0.type == type.rawValue }) { item.setData(f.data, forType: type) }
            else if type.rawValue == Format.plain { item.setString(Words.plain(content), forType: type) }
        }
        return (d.writer(types.map { Kind($0) }), d)
    }

    /// All the text of a selection, and with images also the whole of it as one document.
    static func combined(_ entries: [Entry], store: Store) -> (NSPasteboardItem, Dragged)? {
        let all = Set(entries.filter { $0.kind != .image }.flatMap { (try? store.types($0.id))?.joined().map { $0 } ?? [] })
        let types = Combined.types(pictures: entries.contains { $0.kind == .image }, formatted: all.contains(Format.rtf) || all.contains(Format.rtfd), page: all.contains(Format.html))
        let d = Dragged(text: true, picture: false) { type, item in
            // The images are read only for the types that hold them.
            let whole = type == document || type == .html
            guard let parts = try? entries.filter({ whole || $0.kind != .image }).map({ try store.part($0.id, isPicture: $0.kind == .image) }) else { return }
            let c = Combined(parts)
            switch type {
            case document: if let d = c.rtfd { item.setData(d, forType: type) }
            case .html: if let s = c.html { item.setString(s, forType: type) }
            case .rtf: if let d = c.rtf { item.setData(d, forType: type) }
            default: item.setString(c.plain, forType: type)
            }
        }
        return (d.writer(types.map { Kind($0) }), d)
    }

    /// The text of a selection as a file, for where only files are taken.
    static func textFile(_ entries: [Entry], store: Store, name: String, onFile: @escaping (URL) -> Void) -> (NSPasteboardItem, Dragged) {
        var file: URL?
        let d = Dragged(text: true, picture: false) { type, item in
            if file == nil, let parts = try? entries.map({ try store.part($0.id, isPicture: false) }),
               let new = try? store.handOut(Combined(parts).plain, of: entries.map(\.id), name: name) { file = new; onFile(new) }
            if let file { item.setString(file.absoluteString, forType: type) }
        }
        return (d.writer([.fileURL]), d)
    }
}

/// The list. A drag can begin while another app has the keyboard, and then
/// leaves it there.
final class HistoryTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Words to drag something by.
final class DragHandle: NSView {
    private let label: NSTextField
    private var start: NSPoint?
    var onDrag: (NSEvent, DragHandle) -> Void = { _, _ in }
    var onClick: () -> Void = {}
    private let title: String

    init(_ title: String) {
        self.title = title
        label = Style.label(title)
        super.init(frame: .zero)
        addSubview(label)
        toolTip = "Drag this into another app"
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: ceil(label.intrinsicContentSize.width), height: 20) }
    override func layout() { super.layout(); label.frame = NSRect(x: 0, y: 1, width: bounds.width + 4, height: 18) }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { NSCursor.openHand.set() }
    override func mouseEntered(with event: NSEvent) { label.textColor = Style.text }
    override func mouseExited(with event: NSEvent) { label.textColor = Style.muted }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard let s = start, hypot(event.locationInWindow.x - s.x, event.locationInWindow.y - s.y) > 3 else { return }
        start = nil
        onDrag(event, self)
    }
    override func mouseUp(with event: NSEvent) { if start != nil { start = nil; onClick() } }
}
