import AppKit
import ClipCore

/// The selected item at its full size. The keyboard stays with the history.
final class PreviewPanel: NSPanel {
    private let store: Store
    private let scroll = NSScrollView(), caption = Style.label(font: .systemFont(ofSize: 12))
    private let picture = PictureView(), text = NSTextView()
    /// Decoding happens here, one picture at a time.
    private let queue = DispatchQueue(label: "clip.preview", qos: .userInitiated)
    /// Changes with every request, so that a late answer is dropped.
    private var request = 0
    private(set) var entry: Entry?
    private var actual = false
    private static let footer: CGFloat = 34, longest = 200_000

    init(store: Store) {
        self.store = store
        super.init(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "CLIP Preview"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = Style.background
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        for b in [.closeButton, .miniaturizeButton, .zoomButton] as [NSWindow.ButtonType] { standardWindowButton(b)?.isHidden = true }

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        text.isEditable = false
        text.isSelectable = false
        text.drawsBackground = false
        text.textColor = Style.text
        text.textContainerInset = NSSize(width: 22, height: 22)
        text.isVerticallyResizable = true
        text.autoresizingMask = .width
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.setAccessibilityLabel("Preview")
        picture.setAccessibilityElement(true)
        picture.setAccessibilityRole(.image)
        picture.onClick = { [unowned self] in zoom() }
        caption.alignment = .center
        let content = TopView()
        content.addSubview(scroll)
        content.addSubview(caption)
        content.onLayout = { [unowned self] b in
            scroll.frame = NSRect(x: 0, y: 0, width: b.width, height: b.height - Self.footer)
            caption.frame = NSRect(x: 20, y: b.height - 25, width: b.width - 40, height: 16)
        }
        contentView = content
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ e: Entry) {
        guard e.id != entry?.id || !isVisible else { return }
        entry = e
        actual = false
        load()
    }

    /// The displays changed.
    func replace() { if isVisible { load() } }

    func hide() {
        request += 1
        entry = nil
        orderOut(nil)
        // Nothing stays in memory for a window that is closed.
        picture.layer?.contents = nil
        text.string = ""
        scroll.documentView = nil
    }

    /// Between fitted and one pixel of the picture on one pixel of the display.
    func zoom() {
        guard isVisible, let e = entry, e.kind == .image, actual || fitted(e).1 < 1 else { return }
        actual.toggle()
        load()
    }

    private var screenBeside: NSScreen { UtilityPanel.sidebarScreen ?? NSScreen.screens[0] }
    /// What the history leaves free on its display.
    private var area: NSRect {
        var free = screenBeside.visibleFrame
        free.size.width = max(320, free.width - Sidebar.width)
        return free
    }
    private var density: CGFloat { screenBeside.backingScaleFactor }
    private var largest: NSSize { NSSize(width: (area.width * 0.86).rounded(), height: (area.height * 0.9).rounded() - Self.footer) }
    private func natural(_ e: Entry) -> NSSize { NSSize(width: CGFloat(e.width) / density, height: CGFloat(e.height) / density) }
    private func fitted(_ e: Entry) -> (NSSize, CGFloat) {
        let n = natural(e), scale = min(1, largest.width / n.width, largest.height / n.height)
        return (NSSize(width: max(1, (n.width * scale).rounded()), height: max(1, (n.height * scale).rounded())), scale)
    }

    private func load() {
        guard let e = entry else { return }
        request += 1
        let mine = request, store = store
        guard e.kind == .image else {
            queue.async {
                let words = (try? store.content(e.id)).map(Words.plain)
                DispatchQueue.main.async { [weak self] in
                    guard let self, request == mine else { return }
                    show(words: words, of: e)
                }
            }
            return
        }
        let size = actual ? natural(e) : fitted(e).0, pixels = Int(max(size.width, size.height) * density)
        queue.async {
            let image = autoreleasepool { (try? store.picture(e.id)).flatMap { $0 }.flatMap { Picture.decode($0, side: pixels) } }
            DispatchQueue.main.async { [weak self] in
                guard let self, request == mine else { return }
                show(image, of: e, size: size)
            }
        }
    }

    private func show(_ image: CGImage?, of e: Entry, size: NSSize) {
        text.string = ""
        picture.layer?.contents = image
        let visible = NSSize(width: min(size.width, largest.width), height: min(size.height, largest.height))
        place(NSSize(width: max(visible.width, 360), height: max(visible.height, 160)))
        picture.frame = NSRect(x: 0, y: 0, width: max(size.width, scroll.contentSize.width), height: max(size.height, scroll.contentSize.height))
        if scroll.documentView !== picture { scroll.documentView = picture }
        picture.setAccessibilityLabel("Image, \(e.width) by \(e.height) pixels")
        scroll.contentView.scroll(to: .zero)
        let more = fitted(e).1 < 1 ? (actual ? " · Click to fit" : " · \(Int(fitted(e).1 * 100))% · Click for actual size") : ""
        caption.stringValue = image == nil ? "This image could not be read" : "\(e.width) × \(e.height) · \(Look.size(e.bytes))\(more)"
    }

    private func show(words: String?, of e: Entry) {
        picture.layer?.contents = nil
        let all = words ?? "", some = all.utf16.count > Self.longest ? String(all.prefix(Self.longest)) : all
        text.font = e.kind == .code ? .monospacedSystemFont(ofSize: 13, weight: .regular) : Style.body
        let width = min(largest.width, 680)
        text.frame = NSRect(x: 0, y: 0, width: width, height: 100)
        text.string = some
        // Only as much is measured as could be seen.
        let head = NSAttributedString(string: String(some.prefix(6000)), attributes: [.font: text.font!])
        let tall = head.boundingRect(with: NSSize(width: width - 56, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        place(NSSize(width: width, height: min(max(ceil(tall) + 50, 120), min(largest.height, 640))))
        if scroll.documentView !== text { scroll.documentView = text }
        text.scroll(.zero)
        caption.stringValue = words == nil ? "This item could not be read"
            : "\(ItemRow.about(e)) · \(all.count) characters" + (some.utf16.count < all.utf16.count ? " · Only the beginning is shown" : "")
    }

    private func place(_ size: NSSize) {
        let whole = NSSize(width: size.width, height: size.height + Self.footer)
        setFrame(NSRect(x: (area.midX - whole.width / 2).rounded(), y: (area.midY - whole.height / 2).rounded(), width: whole.width, height: whole.height), display: false)
        contentView?.layoutSubtreeIfNeeded()
        orderFrontRegardless()
    }
}

private final class PictureView: TopView {
    var onClick: () -> Void = {}
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspect
        layer?.minificationFilter = .trilinear
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { onClick() }
}
