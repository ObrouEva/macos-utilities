import AppKit
import ClipCore

/// Everything copied, newest first. The search field always has the keyboard;
/// the keys that move through the list or act on it are taken out before.
final class HistoryWindow: UtilityPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSDraggingSource {
    private enum Row {
        case day(String)
        case item(Entry)
    }

    private let store: Store
    private let onCopy: ([Entry], _ plain: Bool) throws -> Void, onCopyText: ([Entry]) throws -> String
    private let paster: Paster
    private let onSettings: () -> Void, onResume: () -> Void, onChange: () -> Void

    private var rows: [Row] = []
    private var filter = Filter.all
    /// Arrows were used last, so Space and Delete belong to the list and not to the search.
    private var walking = false
    /// The selection was made with the mouse. Otherwise the one selected row is only
    /// where the keyboard is, and does not count as selected.
    private var picked = false { didSet { showPicked() } }
    /// The selected items, in the order in which they were selected.
    private var order: [Int64] = []
    private var deleted: [Int64] = []
    private var leaving = false
    private let thumbnails = NSCache<NSString, CGImage>()

    /// Files made for drags, until the other app has had time to read them.
    private var handedOut: [URL] = [], names: Set<String> = []
    private var carried: [Dragged] = []
    /// What the rows carry during a drag, in the order in which other apps see it.
    private var cargo: [Cargo]?
    private var reported = false
    private enum Cargo { case texts([Entry]), image(Entry) }
    private var isDragging = false, missedRefresh = false
    /// Uploads read a dropped file at their own pace, and some apps only on sending.
    private static let grace: TimeInterval = 3600

    private let table = HistoryTable(), scroll = NSScrollView(), search = NSTextField()
    private let empty = Style.label(), message = Style.label(color: Style.text)
    private var filters: [TextButton] = []
    private let count = Style.label(color: Style.text)
    private lazy var clear = TextButton("Clear Selection") { [unowned self] _ in clearSelection() }
    private lazy var copyText = TextButton("Copy Text") { [unowned self] _ in copySelectedText() }
    private let dragImages = DragHandle("Drag Images"), dragFile = DragHandle("Drag Text File")
    private lazy var state = TextButton("Paused") { [unowned self] _ in onResume() }
    private lazy var undoButton = TextButton("Undo") { [unowned self] _ in undoOutsideText() }
    private let preview: PreviewPanel

    init(store: Store, onCopy: @escaping ([Entry], Bool) throws -> Void, onCopyText: @escaping ([Entry]) throws -> String, paster: Paster, onSettings: @escaping () -> Void, onResume: @escaping () -> Void, onChange: @escaping () -> Void) {
        self.store = store
        self.onCopy = onCopy
        self.onCopyText = onCopyText
        self.paster = paster
        self.onSettings = onSettings
        self.onResume = onResume
        self.onChange = onChange
        preview = PreviewPanel(store: store)
        super.init(size: NSSize(width: Sidebar.width, height: 800))
        title = "CLIP"
        isFloatingPanel = true
        isMovable = false
        // A drag from here should leave the keyboard where it is; see sendEvent.
        becomesKeyOnlyIfNeeded = true
        // It stays, whichever space is shown.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        thumbnails.totalCostLimit = 32 << 20
        build()
        // Another resolution, a monitor more or less, or a Dock of another size.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [unowned self] _ in
            guard isVisible else { return }
            place()
            preview.replace()
        }
        // "Today" is another day after midnight.
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [unowned self] _ in refresh() }
    }

    // MARK: Layout

    private func build() {
        let name = Style.name(size: 11), settings = TextButton("Settings") { [unowned self] _ in onSettings() }, line = Hairline()
        let hide = TextButton("Hide") { [unowned self] _ in dismiss() }
        standardWindowButton(.closeButton)?.isHidden = true
        undoButton.emphasised = true
        state.emphasised = true
        state.isHidden = true
        state.setAccessibilityLabel("Paused. Resume")

        for v in [count, clear, copyText, dragImages, dragFile] as [NSView] { v.isHidden = true }
        for b in [clear, copyText] { b.refusesFirstResponder = true }
        copyText.toolTip = "Puts the selected text on the clipboard, in the order of selection"
        for h in [dragImages, dragFile] {
            h.onDrag = { [unowned self] event, handle in drag(from: handle, event) }
            h.onClick = { [unowned self] in say("Hold it and drag it into the other app.") }
        }

        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = Style.body
        search.textColor = Style.text
        search.placeholderAttributedString = NSAttributedString(string: "Search", attributes: [.font: Style.body, .foregroundColor: Style.muted])
        search.cell?.isScrollable = true
        search.cell?.usesSingleLineMode = true
        search.setAccessibilityLabel("Search")
        search.delegate = self

        for f in Filter.allCases {
            let b = TextButton(f.name) { [unowned self] _ in choose(f) }
            b.refusesFirstResponder = true
            filters.append(b)
        }

        let column = NSTableColumn(identifier: .init("item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = Style.background
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.allowsMultipleSelection = true
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        table.setAccessibilityLabel("History")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.doubleAction = #selector(copyClicked)
        let menu = NSMenu()
        for (title, action) in [("Copy", #selector(copyClicked)), ("Copy as Plain Text", #selector(copyPlainClicked)), ("Preview", #selector(previewClicked)),
                                ("Pin or Unpin", #selector(pinClicked)), ("Delete", #selector(deleteClicked))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        table.menu = menu

        scroll.documentView = table
        scroll.drawsBackground = false
        // With a mouse, macOS would show a wide bar beside the rows all the time.
        scroll.hasVerticalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        empty.alignment = .center

        let content = TopView()
        ([name, state, settings, hide, search, line, scroll, empty, message, undoButton, count, clear, copyText, dragImages, dragFile] + filters).forEach(content.addSubview)
        content.onLayout = { [unowned self] b in
            name.frame = NSRect(x: 26, y: 9, width: 70, height: 15)
            let s = settings.intrinsicContentSize.width, p = state.intrinsicContentSize.width
            let h = hide.intrinsicContentSize.width
            hide.frame = NSRect(x: b.width - 28 - h, y: 6, width: h, height: 20)
            settings.frame = NSRect(x: hide.frame.minX - 20 - s, y: 6, width: s, height: 20)
            state.frame = NSRect(x: settings.frame.minX - 20 - p, y: 6, width: p, height: 20)
            search.frame = NSRect(x: 26, y: 44, width: b.width - 54, height: 20)
            line.frame = NSRect(x: 28, y: 72, width: b.width - 56, height: 1)
            var x: CGFloat = 28
            for f in filters {
                let w = f.intrinsicContentSize.width
                f.frame = NSRect(x: x, y: 81, width: w, height: 20)
                x += w + 18
            }
            let footer: CGFloat = message.stringValue.isEmpty ? 0 : 38
            // At the bottom, below what else there may be to say: a message must not move what is about to be pressed.
            let bar: CGFloat = count.isHidden ? 0 : 38, c = clear.intrinsicContentSize.width
            scroll.frame = NSRect(x: 0, y: 106, width: b.width, height: b.height - 106 - footer - bar)
            count.frame = NSRect(x: 26, y: b.height - 28, width: 160, height: 18)
            clear.frame = NSRect(x: b.width - 28 - c, y: b.height - 29, width: c, height: 20)
            var left = clear.frame.minX - 14
            for v in [dragFile, dragImages, copyText] as [NSView] where !v.isHidden {
                let w = v.intrinsicContentSize.width
                v.frame = NSRect(x: left - w, y: clear.frame.minY, width: w, height: 20)
                left -= w + 14
            }
            empty.frame = NSRect(x: 28, y: 106 + (b.height - 106) * 0.38, width: b.width - 56, height: 20)
            let u = undoButton.intrinsicContentSize.width
            undoButton.frame = NSRect(x: b.width - 28 - u, y: b.height - bar - 29, width: u, height: 20)
            message.frame = NSRect(x: 26, y: b.height - bar - 28, width: (undoButton.isHidden ? b.width - 28 : undoButton.frame.minX - 12) - 26, height: 18)
        }
        contentView = content
        choose(.all, load: false)
        say("")
    }

    /// One quiet line at the bottom, only when there is something to say.
    func say(_ text: String, undo: Bool = false) {
        message.stringValue = text
        message.toolTip = text.isEmpty ? nil : text
        undoButton.isHidden = !undo
        contentView?.needsLayout = true
    }

    func showPaused(_ on: Bool) {
        state.isHidden = !on
        contentView?.needsLayout = true
    }

    // MARK: Opening

    func toggle(_ notice: String) { if isVisible { dismiss() } else { open(notice) } }

    func open(_ notice: String) {
        if !isVisible {
            place()
            search.stringValue = ""
            say(notice)
            choose(.all)
        }
        present()
        makeFirstResponder(search)
    }

    private func place() {
        guard let screen = Self.sidebarScreen else { return }
        setFrame(Sidebar.frame(on: Self.display(screen)), display: isVisible)
        contentView?.layoutSubtreeIfNeeded()
    }

    override func dismiss() {
        guard isVisible, !leaving else { return }
        leaving = true
        defer { leaving = false }
        preview.hide()
        super.dismiss()
        rows = []
        picked = false
        table.reloadData()
        thumbnails.removeAllObjects()
        if !deleted.isEmpty {
            deleted = []
            let store = store
            DispatchQueue.global(qos: .userInitiated).async { try? store.purge() }
        }
    }

    /// The history stays while another app is used. The preview would be in the way.
    override func resignKey() {
        super.resignKey()
        if !leaving { preview.hide() }
    }

    /// Something was copied, or expired, while the window may be open.
    func refresh() {
        // Rows must not change under a drag.
        if isDragging { missedRefresh = true; return }
        if isVisible { load(keeping: walking || picked ? chosen.map(\.id) : [], scrolling: false) }
    }

    private func load(keeping ids: [Int64] = [], scrolling: Bool = true) {
        var found: [Entry] = []
        do { found = try store.entries(filter, matching: search.stringValue) } catch { say("Could not read the history: \(error.localizedDescription)") }
        rows = []
        rows.reserveCapacity(found.count + 32)
        let calendar = Calendar.current, now = Date()
        var from = Date.distantFuture, to = Date.distantFuture
        for e in found {
            let d = Look.date(e.used)
            if d < from || d >= to {
                let day = calendar.dateInterval(of: .day, for: d) ?? DateInterval(start: d, duration: 1)
                (from, to) = (day.start, day.end)
                rows.append(.day(Look.day(d, now: now)))
            }
            rows.append(.item(e))
        }
        loading = true
        table.reloadData()
        let wanted = Set(ids), kept = ids.isEmpty ? [] : IndexSet(rows.indices.filter { entry(at: $0).map { wanted.contains($0.id) } ?? false })
        if !kept.isEmpty { table.selectRowIndexes(kept, byExtendingSelection: false) }
        else if !rows.isEmpty { table.selectRowIndexes([1], byExtendingSelection: false) }
        loading = false
        order = ids.filter { id in kept.contains { entry(at: $0)?.id == id } }
        picked = picked && !kept.isEmpty
        if scrolling { top() }
        empty.stringValue = !rows.isEmpty ? "" : !search.stringValue.isEmpty ? "Nothing found" : filter == .all ? "Nothing copied yet" : filter == .pinned ? "Nothing pinned" : "No \(filter.name.lowercased())"
        updatePreview()
    }
    private func top() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func choose(_ f: Filter, load now: Bool = true) {
        filter = f
        for (i, b) in filters.enumerated() {
            b.emphasised = i == f.rawValue
            b.setAccessibilityValue(i == f.rawValue ? "selected" : "")
        }
        walking = false
        if now { load() }
    }
    @objc func chooseFilter(_ sender: NSMenuItem) { if isVisible { choose(Filter(rawValue: sender.tag) ?? .all) } }

    func controlTextDidChange(_ notification: Notification) {
        walking = false
        load()
    }
    @objc func findItem(_ sender: Any?) {
        walking = false
        makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    // MARK: Rows

    private func entry(at row: Int) -> Entry? {
        guard rows.indices.contains(row), case let .item(e) = rows[row] else { return nil }
        return e
    }
    private var selected: Entry? { entry(at: table.selectedRow) }
    /// All that is selected, in the order in which it was; a range from top to bottom.
    private var chosen: [Entry] {
        let found = table.selectedRowIndexes.compactMap(entry(at:))
        guard found.count > 1 else { return found }
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return found.enumerated().sorted { (place[$0.element.id] ?? order.count + $0.offset) < (place[$1.element.id] ?? order.count + $1.offset) }.map(\.element)
    }
    private var loading = false
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !loading else { return }
        let now = table.selectedRowIndexes.compactMap { entry(at: $0)?.id }, known = Set(now), had = Set(order)
        order = order.filter(known.contains) + now.filter { !had.contains($0) }
    }
    private func row(of id: Int64) -> Int? { rows.firstIndex { if case let .item(e) = $0 { return e.id == id } else { return false } } }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { entry(at: row).map(ItemRow.height) ?? (row == 0 ? 36 : 44) }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { entry(at: row) != nil }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ItemRowView() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let e = entry(at: row) else {
            guard rows.indices.contains(row), case let .day(name) = rows[row] else { return nil }
            let view = TopView(), label = Style.label(name)
            view.addSubview(label)
            view.onLayout = { b in label.frame = NSRect(x: 26, y: b.height - 25, width: b.width - 56, height: 18) }
            return view
        }
        let id = NSUserInterfaceItemIdentifier("item")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? ItemRow ?? ItemRow(id)
        view.set(e, thumbnail: e.file.flatMap(thumbnail))
        view.isPicked = picked && tableView.isRowSelected(row)
        view.onPick = { [unowned self, unowned view] in toggle(table.row(for: view)) }
        return view
    }

    /// Read when a row comes into view. The cache is bounded, and emptied on closing.
    private func thumbnail(_ name: String) -> CGImage? {
        if let known = thumbnails.object(forKey: name as NSString) { return known }
        guard let data = try? Data(contentsOf: store.thumbnail(name)), let image = Picture.decode(data, side: 910) else { return nil }
        thumbnails.setObject(image, forKey: name as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    // MARK: Selecting

    /// The circle of a row: in or out, whatever else is selected.
    private func toggle(_ row: Int) {
        guard entry(at: row) != nil else { return }
        if picked, table.isRowSelected(row) {
            table.deselectRow(row)
            if table.selectedRowIndexes.isEmpty { return clearSelection() }
        } else {
            table.selectRowIndexes([row], byExtendingSelection: picked)
        }
        walking = true
        picked = true
        updatePreview()
    }

    /// As when the history opens: nothing selected, the keyboard at the first item.
    private func clearSelection() {
        table.selectRowIndexes(rows.isEmpty ? [] : [1], byExtendingSelection: false)
        walking = false
        picked = false
        updatePreview()
    }

    private func showPicked() {
        table.enumerateAvailableRowViews { [unowned self] view, row in
            (view.view(atColumn: 0) as? ItemRow)?.isPicked = picked && table.isRowSelected(row)
        }
        let n = picked ? table.selectedRowIndexes.count : 0
        count.stringValue = "\(n) selected"
        let all = picked ? chosen : [], texts = all.contains { $0.kind != .image }
        for v in [count, clear] as [NSView] { v.isHidden = n == 0 }
        for v in [copyText, dragFile] as [NSView] { v.isHidden = !texts }
        dragImages.isHidden = !texts || !all.contains { $0.kind == .image }
        contentView?.needsLayout = true
    }

    // MARK: Keys

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, key(event) { return }
        guard event.type == .leftMouseDown else { return super.sendEvent(event) }
        dragged = false
        names = []
        carried = []
        cargo = nil
        // These leave the keyboard where the text or the image is wanted.
        let quiet = contentView?.hitTest(event.locationInWindow).map { $0 is DragHandle || $0 === copyText } ?? false
        // For the list this returns when the button is up again, or a drag begins.
        super.sendEvent(event)
        if isVisible, !dragged, !quiet, !isKeyWindow, !(NSApp.keyWindow is UtilityPanel) {
            makeKey()
            makeFirstResponder(search)
        }
    }

    private var dragged = false

    private func key(_ event: NSEvent) -> Bool {
        let editor = search.currentEditor() as? NSTextView
        // Letters that are still being composed come first.
        guard editor?.hasMarkedText() != true, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        let free = walking || search.stringValue.isEmpty
        switch event.keyCode {
        case 125: move(1)
        case 126: move(-1)
        case 121: move(8)
        case 116: move(-8)
        case 36, 76: if !event.isARepeat { copy(chosen, plain: event.modifierFlags.contains(.shift)) }
        case 53: if preview.isVisible { preview.hide() } else { dismiss() }
        case 49 where free: if !event.isARepeat { togglePreview() }
        case 51 where walking, 117 where free: if !event.isARepeat { delete(chosen) }
        case 48: break
        default: return false
        }
        return true
    }

    private func move(_ step: Int) {
        walking = true
        var row = table.selectedRow, left = abs(step), next = row
        while left > 0 {
            next += step.signum()
            guard rows.indices.contains(next) else { break }
            if entry(at: next) != nil { row = next; left -= 1 }
        }
        guard entry(at: row) != nil else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        picked = false
        if row == 1 { top() } else { table.scrollRowToVisible(row) }
        updatePreview()
    }

    private func togglePreview() { if preview.isVisible { preview.hide() } else if let e = selected { preview.show(e) } }
    private func updatePreview() {
        guard preview.isVisible else { return }
        if let e = selected { preview.show(e) } else { preview.hide() }
    }
    @objc func zoomPreview(_ sender: Any?) { preview.zoom() }

    // MARK: Actions

    /// The row under the pointer, with the others if it is one of the selected.
    private var targets: [Entry] {
        guard let e = entry(at: table.clickedRow), !table.isRowSelected(table.clickedRow) else { return chosen }
        return [e]
    }
    @objc private func clicked() {
        // Beside the items, a click selects nothing.
        guard !chosen.isEmpty else { return clearSelection() }
        walking = true
        picked = true
        updatePreview()
    }
    @objc private func copyClicked() { copy(targets, plain: false) }
    @objc private func copyPlainClicked() { copy(targets, plain: true) }
    @objc private func previewClicked() { if let e = entry(at: table.clickedRow) ?? selected { select(e.id); preview.show(e) } }
    @objc private func pinClicked() { pin(targets) }
    @objc private func deleteClicked() { delete(targets) }
    private func select(_ id: Int64) { if let r = row(of: id) { table.selectRowIndexes([r], byExtendingSelection: false); picked = false } }

    @objc func copyItem(_ sender: Any?) {
        if let editor = search.currentEditor() as? NSTextView, editor.selectedRange().length > 0 { return editor.copy(sender) }
        copy(chosen, plain: false)
    }
    @objc func pinItem(_ sender: Any?) { pin(chosen) }
    @objc func deleteItem(_ sender: Any?) { delete(chosen) }

    private func copy(_ entries: [Entry], plain: Bool) {
        guard !entries.isEmpty else { return }
        do { try onCopy(entries, plain) } catch { return say("Not copied: \(error.localizedDescription)") }
        dismiss()
    }

    /// The sidebar and the selection stay, for the other half of the transfer.
    private func copySelectedText() {
        let texts = chosen.filter { $0.kind != .image }
        guard !texts.isEmpty else { return }
        do { _ = try onCopyText(texts) } catch { return say("Not copied: \(error.localizedDescription)") }
        say("Copied \(Self.texts(texts.count)). ⌘V puts \(texts.count == 1 ? "it" : "them") where you are typing.")
        releaseKeyboard()
    }
    private static func texts(_ n: Int) -> String { n == 1 ? "1 text" : "\(n) texts" }
    private static func images(_ n: Int) -> String { n == 1 ? "1 image" : "\(n) images" }

    /// Pins all, or unpins them if they all are.
    private func pin(_ entries: [Entry]) {
        guard !entries.isEmpty else { return }
        let on = entries.contains { !$0.pinned }
        do {
            for e in entries { try store.pin(e.id, on) }
            try store.expire()
        } catch { say("Not saved: \(error.localizedDescription)") }
        load(keeping: entries.map(\.id), scrolling: false)
        onChange()
    }

    private func delete(_ entries: [Entry]) {
        guard let r = entries.compactMap({ row(of: $0.id) }).max() else { return }
        do { for e in entries { try store.delete(e.id); deleted.append(e.id) } } catch { say("Not deleted: \(error.localizedDescription)"); return load(scrolling: false) }
        let gone = Set(entries.map(\.id))
        picked = false
        let next = rows[(r + 1)...].lazy.compactMap { if case let .item(x) = $0, !gone.contains(x.id) { return x.id } else { return nil } }.first
            ?? rows[..<r].lazy.reversed().compactMap { if case let .item(x) = $0, !gone.contains(x.id) { return x.id } else { return nil } }.first
        load(keeping: next.map { [$0] } ?? [], scrolling: false)
        say(deleted.count == 1 ? "Deleted" : "Deleted \(deleted.count)", undo: true)
        onChange()
    }

    // MARK: Dragging

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()

    private func picture(_ e: Entry) -> NSPasteboardItem? {
        let base = "Image " + Self.stamp.string(from: Look.date(e.used))
        var name = base, n = 2
        while !names.insert(name).inserted { name = "\(base) (\(n))"; n += 1 }
        return carry(Dragged.picture(e, store: store, name: name) { [weak self] in self?.handedOut.append($0) })
    }
    private func carry(_ made: (NSPasteboardItem, Dragged)?) -> NSPasteboardItem? {
        guard let made else { return nil }
        carried.append(made.1)
        return made.0
    }

    /// What goes along when this row is dragged: the selection, if it is part of it.
    private func along(_ row: Int) -> [Entry] { table.isRowSelected(row) ? chosen : entry(at: row).map { [$0] } ?? [] }

    /// The text goes first: Finder refuses files that come before a text. It is one
    /// item, since many apps read only one.
    private func load(_ row: Int) -> [Cargo] {
        if let cargo { return cargo }
        let all = along(row), texts = all.filter { $0.kind != .image }
        let new = (texts.isEmpty ? [] : [Cargo.texts(texts)]) + all.filter { $0.kind == .image }.map { Cargo.image($0) }
        cargo = new
        return new
    }

    /// Rows give one thing each, from the top. Which row gives what makes no difference to other apps.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard entry(at: row) != nil else { return nil }
        dragged = true
        let all = load(row), n = table.isRowSelected(row) ? table.selectedRowIndexes.count(in: 0..<row) : 0
        guard all.indices.contains(n) else { return nil }
        switch all[n] {
        case .image(let e): return picture(e)
        case .texts(let some): return carry(some.count == 1 && all.count == 1 ? Dragged.text(some[0], store: store) : Dragged.combined(along(row), store: store))
        }
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        walking = true
        let all = cargo ?? []
        begin(session, all.count)
        session.enumerateDraggingItems(options: [], for: table, classes: [NSPasteboardItem.self], searchOptions: [:]) { [unowned self] item, i, _ in
            guard all.indices.contains(i) else { return }
            let e: Entry, texts: Int
            switch all[i] {
            case .image(let one): (e, texts) = (one, 0)
            case .texts(let some): (e, texts) = (some[0], some.count)
            }
            guard let r = self.row(of: e.id), let view = table.view(atColumn: 0, row: r, makeIfNecessary: true) as? ItemRow, var (frame, image) = view.dragged() else { return }
            if texts > 1 {
                image = ItemRow.words(Self.texts(texts))
                frame.size = image.size
            }
            item.setDraggingFrame(table.convert(frame, from: view), contents: image)
        }
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { end(session, operation, screenPoint) }

    /// Only the images, or only the text as a file.
    private func drag(from handle: DragHandle, _ event: NSEvent) {
        dragged = true
        names = []
        carried = []
        let texts = chosen.filter { $0.kind != .image }, isFile = handle === dragFile
        let items: [NSPasteboardItem] = isFile
            ? [carry(Dragged.textFile(texts, store: store, name: "Text " + Self.stamp.string(from: Date())) { [weak self] in self?.handedOut.append($0) })].compactMap { $0 }
            : chosen.filter { $0.kind == .image }.compactMap(picture)
        guard !items.isEmpty else { return }
        let image = ItemRow.words(isFile ? "\(Self.texts(texts.count)).txt" : Self.images(items.count)), at = handle.convert(event.locationInWindow, from: nil)
        let session = handle.beginDraggingSession(with: items.map {
            let d = NSDraggingItem(pasteboardWriter: $0)
            d.setDraggingFrame(NSRect(x: at.x - 20, y: at.y - 10, width: image.size.width, height: image.size.height), contents: image)
            return d
        }, event: event, source: self)
        begin(session, items.count)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .outsideApplication ? .copy : [] }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { end(session, operation, screenPoint) }

    private func begin(_ session: NSDraggingSession, _ count: Int) {
        // What was said about the last drop would seem to be about this one.
        if reported { say("") }
        reported = false
        isDragging = true
        if let cargo, cargo.count > 1, cargo.contains(where: { if case .texts = $0 { return true } else { return false } }) { paster.prepare() }
        // It could cover the place to drop on.
        preview.hide()
        session.draggingFormation = count > 1 ? .stack : .none
    }

    private func end(_ session: NSDraggingSession, _ operation: NSDragOperation, _ point: NSPoint) {
        let drop = Paster.Drop(point)
        isDragging = false
        names = []
        let files = handedOut, board = session.draggingPasteboard, count = board.changeCount, store = store
        handedOut = []
        let dropped = !operation.isEmpty
        // Nothing dragged stays readable for longer than it has to.
        DispatchQueue.main.asyncAfter(deadline: .now() + (dropped ? 5 : 0)) { if board.changeCount == count { board.clearContents() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (dropped ? Self.grace : 0)) { store.takeBack(files) }
        if dropped {
            releaseKeyboard()
            let what = carried, texts = chosen.filter { $0.kind != .image }
            // Some apps ask for the contents a moment later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.report(what, texts, drop) }
        }
        paster.close(after: 8)
        carried = []
        if missedRefresh {
            missedRefresh = false
            refresh()
        }
    }

    /// macOS says that something was taken, but not what. CLIP knows what was asked
    /// for: what nobody asked for has not arrived. The rest only the user can see.
    private func report(_ what: [Dragged], _ texts: [Entry], _ drop: Paster.Drop) {
        reported = true
        let pictures = what.filter(\.hasPicture), words = what.filter(\.hasText), missing = pictures.filter { $0.asked.isEmpty }.count
        guard !pictures.isEmpty, !words.isEmpty else {
            if missing > 0 { say("\(Self.images(missing)) not taken by that app.") }
            else if !words.isEmpty, words.allSatisfy({ $0.asked.isEmpty }) { say("That app left the text. Copy it, then press ⌘V there.") }
            return
        }
        // It read the document that holds all of it. Not every app keeps the images of one.
        if words.contains(where: { $0.asked.contains(Dragged.document) }) { return say("Dropped as one. Images missing there? Use Drag Images.") }
        if missing == pictures.count { return say("That app asked only for the text. For the rest, use Drag Images.") }
        // Many chats take the files and leave the text. One key adds it.
        guard let text = try? onCopyText(texts) else { return say("If the text is missing there, use Copy Text.") }
        guard paster.isOn else { return offer(words) }
        // That an app asked for an image does not show that it attached it. The text was looked up in the message.
        let images = missing > 0 ? "\(Self.images(missing)) not taken by that app." : "Check the images."
        say("Adding the text…")
        paster.add(text, at: drop) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .added: say("Text added, not sent. \(images)")
            case .wasThere: say("The text is there, not sent. \(images)")
            case .unsure:
                say("The text was pasted, but CLIP cannot see it. Look before you press ⌘V.")
                Notice.show("Check that the text is there.", for: 4)
            case .stopped:
                say("Not added, because you went on working. ⌘V adds the text.")
                Notice.show("Text not added. ⌘V adds it.", for: 4)
            case .no(let why):
                offer(words)
                if !why.isEmpty { say("\(why) ⌘V adds the text.") }
            }
        }
    }
    private func offer(_ words: [Dragged]) {
        let isGone = words.allSatisfy { $0.asked.isEmpty }
        say(isGone ? "That app left the text. Press ⌘V, or use Drag Text File." : "Text missing there? Press ⌘V. Images missing? Use Drag Images.")
        Notice.show(isGone ? "The text was left out. ⌘V adds it." : "If the text is missing, press ⌘V.", for: 4)
    }

    override func undoOutsideText() {
        guard let id = deleted.last else { return }
        do { try store.restore(id) } catch { return say("Not restored: \(error.localizedDescription)") }
        deleted.removeLast()
        load(keeping: [id], scrolling: false)
        table.scrollRowToVisible(max(0, table.selectedRow))
        say(deleted.isEmpty ? "" : "Deleted \(deleted.count)", undo: !deleted.isEmpty)
        onChange()
    }
    /// A deletion is undone before anything typed in the search.
    override func undo(_ sender: Any?) { if deleted.isEmpty { super.undo(sender) } else { undoOutsideText() } }
}
